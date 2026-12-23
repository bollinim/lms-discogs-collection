package Plugins::DiscogsCollection::OnlineGenres;

# Your genres for the albums of online services (eg. TIDAL), which usually come without one, and for
# your Discogs records (next to the Discogs genres): the genre you use most for the same artist in your
# music files, in the online albums and in the records you've already classified.
# Albums which already have one of your genres are left alone.
# Runs in the scanner, as part of our post-scan importer.
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License, version 2.

use strict;

use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Unicode;

use Plugins::DiscogsCollection::API;

# the genres of Discogs (styles are per record)
# (also their pieces, in case the server splits "Folk, World, & Country" into several genres)
use constant DISCOGS_GENRES => { map { lc($_) => 1 } map { ($_, split(/\s*[,\/]\s*/, $_)) } (
	'Blues', 'Brass & Military', "Children's", 'Classical', 'Electronic', 'Folk, World, & Country',
	'Funk / Soul', 'Hip Hop', 'Jazz', 'Latin', 'Non-Music', 'Pop', 'Reggae', 'Rock', 'Stage & Screen',
) };

my $log   = logger('plugin.discogs');
my $prefs = preferences('plugin.discogs');

sub run { if (main::SCANNER) {
	my $class = shift;

	return unless $prefs->get('onlineGenres');

	my $dbh = Slim::Schema->dbh;

	# Lyrion gives tracks without genre the genre "No Genre": that's no genre for us
	my $noGenre = Slim::Utils::Strings::string('NO_GENRE');
	my ($noGenreId) = $dbh->selectrow_array('SELECT id FROM genres WHERE name = ?', undef, $noGenre);
	$noGenreId ||= -1;

	# the genre the services give all their tracks ("TIDAL"): not a real genre either - it stays, though
	my %placeholder = ($noGenreId => 1);
	foreach (@{ $dbh->selectall_arrayref('SELECT id, name FROM genres') || [] }) {
		$placeholder{$_->[0]} = 1 if lc($_->[1] || '') =~ /^(?:tidal|wimp|qobuz|spotify|deezer|youtube|soundcloud|bandcamp)$/;
	}

	my %report = (time => time(), assigned => 0, missing => 0, discogsAssigned => 0, discogsMissing => 0);

	# online albums (not Discogs) without a real genre
	my $online = [];
	foreach (@{ $dbh->selectall_arrayref(q{
		SELECT albums.id, albums.contributor, GROUP_CONCAT(DISTINCT genre_track.genre)
		FROM albums
		JOIN tracks ON tracks.album = albums.id
		LEFT JOIN genre_track ON genre_track.track = tracks.id
		WHERE albums.extid IS NOT NULL AND albums.extid != '' AND albums.extid NOT LIKE 'discogs:%'
		GROUP BY albums.id
	}) || [] }) {
		my ($albumId, $artist, $genres) = @$_;
		next if grep { !$placeholder{$_} } split /,/, ($genres || '');
		push @$online, [ $albumId, $artist ];
	}

	# The genres Discogs gives a record: its genre and styles. Anything else on a Discogs album is yours.
	# (Your files may use names Discogs uses too, eg. "Jazz": that's not enough to say a record is classified.)
	my %genreName = map { $_->[0] => lc Slim::Utils::Unicode::utf8decode($_->[1]) }
		@{ $dbh->selectall_arrayref('SELECT id, name FROM genres') || [] };

	my %discogsNames;
	foreach (@{ $dbh->selectall_arrayref(q{
		SELECT DISTINCT tracks.album, d.value
		FROM } . Plugins::DiscogsCollection::CTI::TABLE() . q{ d JOIN tracks ON tracks.url = d.url
		WHERE d.field = 'style'
	}) || [] }) {
		$discogsNames{$_->[0]}->{ lc Slim::Utils::Unicode::utf8decode($_->[1]) } = 1;
	}

	my $isDiscogsGenre = sub {
		my ($album, $genre) = @_;
		my $name = $genreName{$genre} // '';
		return DISCOGS_GENRES->{$name} || ($discogsNames{$album} && $discogsNames{$album}->{$name});
	};

	# Discogs albums without any of your genres (they keep the Discogs ones)
	my @discogs;
	my $discogsGenres = $dbh->selectall_arrayref(q{
		SELECT albums.id, albums.contributor, GROUP_CONCAT(DISTINCT genre_track.genre)
		FROM albums
		JOIN tracks ON tracks.album = albums.id
		LEFT JOIN genre_track ON genre_track.track = tracks.id
		WHERE albums.extid LIKE 'discogs:%'
		GROUP BY albums.id
	}) || [];

	foreach (@$discogsGenres) {
		my ($albumId, $artist, $genres) = @$_;
		next if grep { !$placeholder{$_} && !$isDiscogsGenre->($albumId, $_) } split /,/, ($genres || '');
		push @discogs, [ $albumId, $artist ];
	}

	if (!@$online && !@discogs) {
		Plugins::DiscogsCollection::API->cache->set('onlinegenres_report', \%report, '30 days');
		return;
	}

	# the genre each artist has most often (counted by albums) in your files, in your classified
	# online albums and in the records you've classified - only your genres, not those of Discogs
	my %counts;
	my $rows = $dbh->selectall_arrayref(q{
		SELECT contributor_track.contributor, genre_track.genre, tracks.album, (tracks.url LIKE 'discogs://%') AS discogs
		FROM contributor_track
		JOIN tracks ON tracks.id = contributor_track.track
		JOIN genre_track ON genre_track.track = tracks.id
		WHERE contributor_track.role IN (1, 5) AND genre_track.genre != ?
		GROUP BY contributor_track.contributor, genre_track.genre, tracks.album
	}, undef, $noGenreId) || [];

	foreach (@$rows) {
		my ($artist, $genre, $album, $isDiscogs) = @$_;
		next if $placeholder{$genre};
		next if $isDiscogs && $isDiscogsGenre->($album, $genre);
		$counts{$artist}->{$genre}++;
	}

	my %favourite;
	foreach my $artist (keys %counts) {
		my $c = $counts{$artist};
		($favourite{$artist}) = sort { $c->{$b} <=> $c->{$a} || $a <=> $b } keys %$c;
	}

	# other artists of the album, if the album artist isn't classified anywhere
	my $albumArtists = $dbh->prepare_cached(q{
		SELECT DISTINCT contributor_track.contributor
		FROM tracks JOIN contributor_track ON contributor_track.track = tracks.id
		WHERE tracks.album = ? AND contributor_track.role IN (1, 5)
	});

	my $clear = $dbh->prepare_cached(q{
		DELETE FROM genre_track WHERE genre = ? AND track IN (SELECT id FROM tracks WHERE tracks.album = ?)
	});

	my $assign = $dbh->prepare_cached(q{
		INSERT OR IGNORE INTO genre_track (genre, track)
		SELECT ?, tracks.id FROM tracks WHERE tracks.album = ?
	});

	my $genreFor = sub {
		my ($albumId, $mainArtist) = @_;

		return $favourite{$mainArtist} if $mainArtist && $favourite{$mainArtist};

		my $genre;
		$albumArtists->execute($albumId);
		while (my ($artist) = $albumArtists->fetchrow_array) {
			if ($favourite{$artist}) {
				$genre = $favourite{$artist};
				last;
			}
		}
		$albumArtists->finish;

		return $genre;
	};

	foreach (@$online) {
		my ($albumId, $artist) = @$_;

		if (my $genre = $genreFor->($albumId, $artist)) {
			$clear->execute($noGenreId, $albumId);
			$assign->execute($genre, $albumId);
			$report{assigned}++;
		}
		else {
			$report{missing}++;
		}
	}

	# Discogs albums: add your genre next to the Discogs ones
	foreach (@discogs) {
		my ($albumId, $artist) = @$_;

		if (my $genre = $genreFor->($albumId, $artist)) {
			$assign->execute($genre, $albumId);
			$report{discogsAssigned}++;
		}
		else {
			$report{discogsMissing}++;
		}
	}

	Slim::Schema->forceCommit;

	main::INFOLOG && $log->is_info && $log->info("Your genres: online albums $report{assigned} assigned, $report{missing} missing; Discogs albums $report{discogsAssigned} assigned, $report{discogsMissing} missing");
	Plugins::DiscogsCollection::API->cache->set('onlinegenres_report', \%report, '30 days');
} }

1;
