package Plugins::DiscogsCollection::Match;

# Discogs Collection for Lyrion Music Server
# Copyright (C) 2026 Michele Bollini, Claude
# Licensed under the GNU General Public License v2 - see LICENSE

# Finds the digital versions of the Discogs albums: albums in the library with the same
# title and a common artist - your own files, or albums of online services (TIDAL, Qobuz...)
# added to the library.

use strict;

use Unicode::Normalize ();

use Slim::Utils::Log;
use Slim::Utils::Prefs;

my $log   = logger('plugin.discogs');
my $prefs = preferences('plugin.discogs');

# words marking an edition rather than a different album: "(2011 Remaster)", "[Deluxe Edition]"
my $EDITION = qr/\b(?:remaster(?:ed)?|deluxe|edition|expanded|anniversary|mono|stereo|version|bonus|reissue|legacy|collector'?s|special|super|edizione|rimasterizzato)\b/i;

# album extid prefix -> name of the service
my %SERVICES = (
	tidal   => 'TIDAL',
	wimp    => 'TIDAL',
	qobuz   => 'Qobuz',
	spotify => 'Spotify',
	deezer  => 'Deezer',
);

sub _plain {
	my ($text) = @_;
	$text = Unicode::Normalize::NFKD(lc($text // ''));
	$text =~ s/\p{Mn}//g;          # accents
	$text =~ s/&/and/g;
	$text =~ s/[^\p{L}\p{N}]+//g;  # spaces and punctuation
	return $text;
}

# the title suffixes added by this plugin, e.g. "[Vinyl]", "[Wantlist]"
sub stripSuffixes {
	my ($class, $title) = @_;

	$title //= '';

	foreach my $suffix (grep { $_ } map { $prefs->get($_) } qw(wantlistSuffix titleSuffix)) {
		my $re = quotemeta($suffix);
		$re =~ s/\\\{format\\\}/.*?/gi;
		$title =~ s/\s*$re\s*$//i;
	}

	return $title;
}

sub normalizeTitle {
	my ($class, $title, $isDiscogs) = @_;

	$title //= '';

	$title = $class->stripSuffixes($title) if $isDiscogs;

	$title =~ s/\s*[\(\[][^\)\]]*$EDITION[^\)\]]*[\)\]]//g;   # "(2011 Remaster)"
	$title =~ s/\s+[-–]\s+[^-–]*$EDITION.*$//;               # "Title - 2011 Remaster"

	my $plain = _plain($title);
	$plain =~ s/^the(?=.)//;
	return $plain;
}

sub normalizeArtist {
	my ($class, $name) = @_;
	my $plain = _plain($name);
	$plain =~ s/^the(?=.)//;
	return $plain;
}

sub sourceName {
	my ($class, $extid) = @_;
	return '' unless $extid;
	my ($prefix) = $extid =~ /^([a-z]+)/i;
	return $SERVICES{lc($prefix || '')} || ucfirst(lc($prefix || ''));
}

# All the versions of each album, for the whole library:
# { album id => [ { id, title, source, discogs }, ... ] } - the album itself is not listed
# Versions = same title (ignoring edition notes) and a common artist, or compilations.
sub allVersions {
	my ($class) = @_;

	my $dbh = Slim::Schema->dbh;
	my %versions;

	eval {
		my $albums = $dbh->selectall_arrayref('SELECT id, title, extid, compilation FROM albums');

		my %artists;
		my $contributors = $dbh->selectall_arrayref(
			'SELECT contributor_album.album, contributors.name FROM contributor_album
			JOIN contributors ON contributors.id = contributor_album.contributor
			WHERE contributor_album.role IN (1, 2, 4, 5, 6)'
		);
		$artists{ $_->[0] }->{ $class->normalizeArtist($_->[1]) } = 1 for @$contributors;

		# albums by title
		my %byTitle;
		foreach (@$albums) {
			my ($id, $title, $extid, $compilation) = @$_;
			my $isDiscogs = ($extid || '') =~ /^discogs:(?:album|want):/ ? 1 : 0;
			my $wanted = ($extid || '') =~ /^discogs:want:/ ? 1 : 0;

			my $key = $class->normalizeTitle($title, $isDiscogs);
			next unless length $key;

			push @{ $byTitle{$key} }, {
				id          => $id,
				title       => $title,
				source      => $isDiscogs ? '' : $class->sourceName($extid),
				discogs     => $isDiscogs,
				wanted      => $wanted,
				compilation => $compilation,
			};
		}

		foreach my $group (values %byTitle) {
			next if @$group < 2;

			foreach my $album (@$group) {
				my $mine = $artists{ $album->{id} } || {};

				foreach my $other (@$group) {
					next if $other->{id} == $album->{id};

					my $theirs = $artists{ $other->{id} } || {};
					next unless $album->{compilation} || $other->{compilation} || grep { $theirs->{$_} } keys %$mine;

					push @{ $versions{ $album->{id} } }, { map { $_ => $other->{$_} } qw(id title source discogs wanted) };
				}
			}
		}
	};

	$log->error("Failed to look for album versions: $@") if $@;

	return \%versions;
}

# { discogs album id => [ { id, title, source }, ... ] }: the digital versions of the Discogs albums
sub digitalVersions {
	my ($class) = @_;

	my $all = $class->allVersions();
	my $dbh = Slim::Schema->dbh;
	my %digital;

	my $discogsIds = eval { $dbh->selectcol_arrayref("SELECT id FROM albums WHERE extid LIKE 'discogs:album:%' OR extid LIKE 'discogs:want:%'") } || [];

	foreach my $id (@$discogsIds) {
		my @list = grep { !$_->{discogs} } @{ $all->{$id} || [] };
		$digital{$id} = \@list if @list;
	}

	return \%digital;
}

1;
