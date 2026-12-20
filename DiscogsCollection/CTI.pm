package Plugins::DiscogsCollection::CTI;

# Discogs Collection for Lyrion Music Server
# Copyright (C) 2026 Michele Bollini, Claude
# Licensed under the GNU General Public License v2 - see LICENSE

# Integration with the "Custom Tag Importer" plugin (CTI, by AF):
# CTI keeps custom tags (eg. STYLE, WWW, LABEL) in its own table, read from the music files.
# Discogs albums have no files, so we keep their Discogs data in our own table and copy it
# into CTI's table, under the tag names configured in CTI - again after every CTI scan,
# as CTI rebuilds its table from scratch.

use strict;

use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Text;

use Plugins::DiscogsCollection::API;

use constant TABLE     => 'discogscollection_tags';
use constant OLD_TABLE => 'discogscollection_track_tags';   # 1.3.0
use constant CTI_TABLE => 'customtagimporter_track_attributes';

my $log   = logger('plugin.discogs');
my $prefs = preferences('plugin.discogs');

# Tag names -> Discogs data. The names follow the Discogs script for Mp3tag and common conventions.
my %TAGS = (
	'STYLE'                         => 'style',
	'STYLES'                        => 'style',
	'WWW'                           => 'url',
	'URL_DISCOGS_RELEASE_SITE'      => 'url',
	'DISCOGS_RELEASE_ID'            => 'release_id',
	'LABEL'                         => 'label',
	'DISCOGS_LABEL'                 => 'label',
	'PUBLISHER'                     => 'label',
	'ORGANIZATION'                  => 'label',
	'CATALOGNUMBER'                 => 'catno',
	'CATALOG #'                     => 'catno',
	'CATALOGID'                     => 'catno',
	'DISCOGS_CATALOG'               => 'catno',
	'DISCOGS_LABEL_LINK'            => 'label_link',
	'DISCOGS_ARTIST_NAME'           => 'artist_name',
	'DISCOGS_ARTIST_LINK'           => 'artist_link',
	'COUNTRY'                       => 'country',
	'RELEASECOUNTRY'                => 'country',
	'DISCOGS_COUNTRY'               => 'country',
	'DISCOGS_DATE'                  => 'released',
	'DISCOGS_RELEASED'              => 'released',
	'MEDIA'                         => 'media',
	'MEDIATYPE'                     => 'media',
	'BARCODE'                       => 'barcode',
	'UPC'                           => 'barcode',
	'DISCOGS_ORIGINAL_TRACK_NUMBER' => 'position',
	'PRODUCER'                      => 'producer',
	'ENGINEER'                      => 'engineer',
	'MIXER'                         => 'mixer',
	'LYRICIST'                      => 'lyricist',
	'ENSEMBLE'                      => 'ensemble',
	'ORIGINALYEAR'                  => 'original_year',
	'ORIGINAL YEAR'                 => 'original_year',
	'ORIGINALDATE'                  => 'original_year',
	'ORIGINAL DATE'                 => 'original_year',
	'ORIGDATE'                      => 'original_year',
	'DISCOGS_DIGITAL'               => 'digital',    # computed when copying, see Match.pm
	'DISCOGS_OWNED'                 => 'owned',      # on your files and online albums: you own the record (its format)
	'DISCOGS_RATING'                => 'rating',
	'DISCOGS_FOLDER'                => 'folder',
	'DISCOGS_DATE_ADDED'            => 'date_added',
	'DISCOGS_WANTLIST'              => 'wantlist',
	# DISCOGS_<custom field>, e.g. DISCOGS_MEDIA_CONDITION, DISCOGS_NOTES: see wantedTags
);

sub supportedTags { [ sort keys %TAGS ] }

sub styleTag { _tagName('ctiStyleTag') }
sub urlTag   { _tagName('ctiUrlTag') }

sub _tagName {
	my $name = shift;
	$name = $prefs->get($name) || '';
	$name =~ s/^\s+|\s+$//g;
	return uc $name;
}

# tag name -> Discogs field, for the tags configured in Custom Tag Importer
sub wantedTags {
	my %wanted;

	my $ctiTags = preferences('plugin.customtagimporter')->get('customtags') || '';
	foreach my $tag (split /\s*,\s*/, $ctiTags) {
		$tag = uc $tag;
		$tag =~ s/^\s+|\s+$//g;
		if ($TAGS{$tag}) {
			$wanted{$tag} = $TAGS{$tag};
		}
		# the custom fields of your collection: "Media Condition" -> DISCOGS_MEDIA_CONDITION
		elsif ($tag =~ /^DISCOGS_(.+)$/) {
			$wanted{$tag} = 'cf_' . Plugins::DiscogsCollection::API->customFieldKey($1);
		}
	}

	# names chosen in our own settings
	$wanted{ styleTag() } = 'style' if styleTag();
	$wanted{ urlTag() }   = 'url'   if urlTag();

	return \%wanted;
}

sub ctiTableExists {
	my $dbh = Slim::Schema->dbh || return;
	my ($exists) = eval {
		$dbh->selectrow_array("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", undef, CTI_TABLE)
	};
	return $exists ? 1 : 0;
}

sub _ensureTable {
	my $dbh = Slim::Schema->dbh;
	$dbh->do('DROP TABLE IF EXISTS ' . OLD_TABLE);
	$dbh->do('CREATE TABLE IF NOT EXISTS ' . TABLE . ' (
		url text NOT NULL,
		field varchar(64) NOT NULL,
		value varchar(255),
		valuesort varchar(255)
	)');
	$dbh->do('CREATE INDEX IF NOT EXISTS discogscollection_tags_url ON ' . TABLE . ' (url)');
	$dbh->do('CREATE INDEX IF NOT EXISTS discogscollection_tags_field ON ' . TABLE . ' (field)');
}

# scanner: store the Discogs data of some tracks in our own table
# $tracks = [ [ url, { field => [ values ] } ], ... ]
sub storeTags {
	my ($class, $tracks) = @_;

	return unless $tracks && @$tracks;

	my $dbh = Slim::Schema->dbh;

	eval {
		_ensureTable();

		my $delete = $dbh->prepare('DELETE FROM ' . TABLE . ' WHERE url = ?');
		my $insert = $dbh->prepare('INSERT INTO ' . TABLE . ' (url, field, value, valuesort) VALUES (?, ?, ?, ?)');

		foreach (@$tracks) {
			my ($url, $values) = @$_;
			next unless $url;

			$delete->execute($url);

			while (my ($field, $list) = each %{ $values || {} }) {
				foreach my $value (@{ $list || [] }) {
					$insert->execute($url, $field, $value, Slim::Utils::Text::ignoreCaseArticles($value));
				}
			}
		}
	};

	$log->error("Failed to store custom tags: $@") if $@;
}

# scanner: drop data of tracks which are no longer in the library
sub cleanup {
	my $dbh = Slim::Schema->dbh;
	eval {
		_ensureTable();
		$dbh->do('DELETE FROM ' . TABLE . ' WHERE url NOT IN (SELECT url FROM tracks WHERE url LIKE \'discogs://%\')');
	};
	$log->error("Failed to clean up custom tags: $@") if $@;
}

# copy our data into CTI's table, under the tag names configured in CTI
sub sync {
	my ($class) = @_;

	return unless ctiTableExists();

	# CTI is scanning in the server: it will tell us when it's done
	if (!main::SCANNER && preferences('plugin.customtagimporter')->get('scanningInProgress')) {
		main::INFOLOG && $log->is_info && $log->info('Custom Tag Importer is scanning - syncing later');
		return;
	}

	my $dbh = Slim::Schema->dbh;
	my $wanted = $class->wantedTags;
	my $count = 0;

	# in the server every statement is committed on its own: write everything in one transaction
	my $transaction = $dbh->{AutoCommit};

	eval {
		$dbh->begin_work if $transaction;

		_ensureTable();

		$dbh->do('DELETE FROM ' . CTI_TABLE . " WHERE url LIKE 'discogs://%'");

		my $insert = $dbh->prepare('INSERT INTO ' . CTI_TABLE . ' (track, url, urlmd5, type, attr, value, valuesort)
			SELECT tracks.id, tracks.url, tracks.urlmd5, \'customtag\', ?, d.value, d.valuesort
			FROM ' . TABLE . ' d JOIN tracks ON tracks.url = d.url
			WHERE d.field = ?');

		while (my ($tag, $field) = each %$wanted) {
			next if $field eq 'digital' || $field eq 'owned';
			$insert->execute($tag, $field);
			$count += $insert->rows;
		}

		# digital versions of the Discogs albums: computed now, as the library may have changed
		my @digitalTags = grep { $wanted->{$_} eq 'digital' } keys %$wanted;
		my @ownedTags   = grep { $wanted->{$_} eq 'owned' } keys %$wanted;

		# DISCOGS_OWNED is on your files and online albums: remove what we wrote last time
		my $deleteOwned = $dbh->prepare('DELETE FROM ' . CTI_TABLE . ' WHERE attr = ? AND url NOT LIKE \'discogs://%\'');
		$deleteOwned->execute($_) foreach keys %{ { map { $_ => 1 } (@ownedTags, 'DISCOGS_OWNED') } };

		if (@digitalTags || @ownedTags) {
			require Plugins::DiscogsCollection::Match;
			my $versions = Plugins::DiscogsCollection::Match->digitalVersions();
			$count += $class->_syncDigital(\@digitalTags, $versions) if @digitalTags;
			$count += $class->_syncOwned(\@ownedTags, $versions) if @ownedTags;
		}

		$dbh->commit if $transaction;
		Slim::Schema->forceCommit if main::SCANNER;
	};

	if ($@) {
		$log->error("Failed to copy custom tags into Custom Tag Importer's table: $@");
		eval { $dbh->rollback } if $transaction;
	}
	else {
		main::INFOLOG && $log->is_info && $log->info("Copied $count custom tags into Custom Tag Importer's table: " . join(', ', sort keys %$wanted));
	}
}


# DISCOGS_DIGITAL: where the album is available digitally ("Library", "TIDAL"...), or "No"
sub _syncDigital {
	my ($class, $tags, $versions) = @_;

	my $dbh = Slim::Schema->dbh;
	my $tracks = $dbh->selectall_arrayref("SELECT id, url, urlmd5, album FROM tracks WHERE url LIKE 'discogs://%'");

	my $insert = $dbh->prepare('INSERT INTO ' . CTI_TABLE . ' (track, url, urlmd5, type, attr, value, valuesort) VALUES (?, ?, ?, \'customtag\', ?, ?, ?)');

	my $local = Slim::Utils::Strings::string('PLUGIN_DISCOGS_DIGITAL_LIBRARY');
	my $none  = Slim::Utils::Strings::string('PLUGIN_DISCOGS_DIGITAL_NONE');

	my %values;
	my $count = 0;

	foreach my $track (@$tracks) {
		my ($id, $url, $urlmd5, $album) = @$track;

		my $list = $values{$album} ||= do {
			my %seen;
			my @sources = grep { !$seen{$_}++ } map { $_->{source} || $local } @{ $versions->{$album} || [] };
			@sources ? \@sources : [ $none ];
		};

		foreach my $tag (@$tags) {
			foreach my $value (@$list) {
				$insert->execute($id, $url, $urlmd5, $tag, $value, Slim::Utils::Text::ignoreCaseArticles($value));
				$count++;
			}
		}
	}

	return $count;
}


# DISCOGS_OWNED on the digital versions (your files, TIDAL...) of the records in your Discogs collection
# (not the wantlist): the format of your copy ("Vinyl", "CD"...)
sub _syncOwned {
	my ($class, $tags, $versions) = @_;

	my $dbh = Slim::Schema->dbh;

	# format of each record of the collection
	my %formats;
	my $rows = $dbh->selectall_arrayref('SELECT DISTINCT albums.id, d.value FROM albums
		JOIN tracks ON tracks.album = albums.id
		JOIN ' . TABLE . ' d ON d.url = tracks.url AND d.field = \'media\'
		WHERE albums.extid LIKE \'discogs:album:%\'') || [];
	push @{ $formats{$_->[0]} }, $_->[1] foreach @$rows;

	# digital album -> formats of the records you own
	my %owned;
	while (my ($discogsAlbum, $list) = each %$versions) {
		my $f = $formats{$discogsAlbum} || next;    # wantlist: not owned
		foreach my $version (@$list) {
			$owned{ $version->{id} }->{$_} = 1 foreach @$f;
		}
	}

	return 0 unless %owned;

	my $tracks = $dbh->prepare('SELECT id, url, urlmd5 FROM tracks WHERE album = ?');
	my $insert = $dbh->prepare('INSERT INTO ' . CTI_TABLE . ' (track, url, urlmd5, type, attr, value, valuesort) VALUES (?, ?, ?, \'customtag\', ?, ?, ?)');
	my $count = 0;

	while (my ($album, $f) = each %owned) {
		$tracks->execute($album);
		while (my ($id, $url, $urlmd5) = $tracks->fetchrow_array) {
			foreach my $tag (@$tags) {
				foreach my $value (sort keys %$f) {
					$insert->execute($id, $url, $urlmd5, $tag, $value, Slim::Utils::Text::ignoreCaseArticles($value));
					$count++;
				}
			}
		}
	}

	return $count;
}

# Post-scan importer: runs after CTI's own importer (weight 999), which rebuilds its table
package Plugins::DiscogsCollection::CTI::PostScan;

use strict;

sub startScan {
	my $class = shift;
	Plugins::DiscogsCollection::CTI->sync();

	# sort names for the artists of other services (TIDAL...)
	require Plugins::DiscogsCollection::ArtistSort;
	eval { Plugins::DiscogsCollection::ArtistSort->run() };
	Slim::Utils::Log::logger('plugin.discogs')->error("Sorting the artists failed: $@") if $@;

	# genres for the albums of other services (TIDAL...)
	require Plugins::DiscogsCollection::OnlineGenres;
	eval { Plugins::DiscogsCollection::OnlineGenres->run() };
	Slim::Utils::Log::logger('plugin.discogs')->error("Setting the genres of online albums failed: $@") if $@;

	Slim::Music::Import->endImporter($class);
}

1;
