package Plugins::DiscogsCollection::Links;

# Discogs Collection for Lyrion Music Server
# Copyright (C) 2026 Michele Bollini, Claude
# Licensed under the GNU General Public License v2 - see LICENSE

# Clickable links in the track and album info menus:
# - web addresses stored by Custom Tag Importer (WWW, URL_DISCOGS_RELEASE_SITE...),
#   for your files and for the Discogs albums
# - the Discogs release page of the Discogs albums, also without Custom Tag Importer
# Clients supporting "weblink" items (Material, the web interface) open them in the browser.

use strict;

use Scalar::Util qw(blessed);

use Slim::Control::XMLBrowser;
use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Unicode;

use Plugins::DiscogsCollection::CTI;
use Plugins::DiscogsCollection::Match;

use constant MATCH_TTL => 300;   # seconds

use constant MAX_ALBUM_LINKS => 5;

my $log   = logger('plugin.discogs');
my $prefs = preferences('plugin.discogs');

sub init {
	Slim::Menu::TrackInfo->registerInfoProvider( discogsCollectionLinks => (
		after => 'comment',
		func  => \&trackLinks,
	) );

	Slim::Menu::AlbumInfo->registerInfoProvider( discogsCollectionLinks => (
		after => 'year',
		func  => \&albumLinks,
	) );

	# the tracks of an album, whatever virtual library the client uses
	Slim::Control::Request::addDispatch(['discogscollection', 'items', '_index', '_quantity'], [0, 1, 1, \&cliAlbumTracks]);
	Slim::Control::Request::addDispatch(['discogscollection', 'playlist', '_method'], [1, 1, 1, \&cliAlbumTracks]);
}

sub _item {
	my ($label, $url) = @_;
	return {
		type    => 'text',
		name    => "$label: $url",
		weblink => $url,
	};
}

# display names configured in Custom Tag Importer's "Displayed Tag Info"
sub _ctiLabel {
	my ($attr) = @_;
	my $matrix = preferences('plugin.customtagimporter')->get('customtagconfigmatrix') || {};
	return ($matrix->{$attr} && $matrix->{$attr}->{songdetailsmenuname}) || $attr;
}

# web addresses stored by Custom Tag Importer for some tracks: [ [ attr, url ], ... ]
sub _ctiLinks {
	my (@trackIds) = @_;

	return [] unless @trackIds && Plugins::DiscogsCollection::CTI->ctiTableExists();

	my $rows = eval {
		Slim::Schema->dbh->selectall_arrayref(
			'SELECT attr, value FROM customtagimporter_track_attributes
			WHERE type = \'customtag\' AND value LIKE \'http%\' AND track IN (' . join(',', map { '?' } @trackIds) . ')
			ORDER BY attr, id',
			undef, @trackIds
		)
	} || [];

	$log->error("Failed to read links: $@") if $@;

	# the same address in several tags (eg. WWW and URL_DISCOGS_RELEASE_SITE): prefer a tag with a display name
	my $matrix = preferences('plugin.customtagimporter')->get('customtagconfigmatrix') || {};
	my $hasName = sub { ($matrix->{$_[0]} && $matrix->{$_[0]}->{songdetailsmenuname}) ? 0 : 1 };

	my %seen;
	return [
		grep { !$seen{ $_->[1] }++ }
		sort { $hasName->($a->[0]) <=> $hasName->($b->[0]) || $a->[0] cmp $b->[0] }
		map { [ $_->[0], Slim::Utils::Unicode::utf8decode($_->[1], 'utf8') ] } @$rows
	];
}

sub trackLinks {
	my ($client, $url, $track, undef, undef, $filter) = @_;

	return unless blessed($track) && $track->can('id') && $track->id;

	# the other versions of the album (eg. the digital copy of a record): also in the track info,
	# where you land from a track of the album
	my $album = eval { $track->album };
	my @items = blessed($album) ? versionItems($client, $album, $filter) : ();

	if (!$prefs->get('infoLinks')) {
		push @items, _tidalSearchItem($client, $album) if blessed($album);
		return @items ? \@items : undef;
	}

	my @links = map { _item(_ctiLabel($_->[0]), $_->[1]) } @{ _ctiLinks($track->id) };

	# Discogs albums, without Custom Tag Importer
	if (!@links && ($track->url || '') =~ m{^discogs://release/(\d+)/}) {
		push @links, _item('Discogs', "https://www.discogs.com/release/$1");
	}

	push @items, @links;

	push @items, _tidalSearchItem($client, $album) if blessed($album);

	return @items ? \@items : undef;
}

# Search a Discogs album on TIDAL, without the suffixes this plugin adds to the title.
# (TIDAL's own "On TIDAL" searches with the title as it is: "Kind Of Blue [Wantlist]")
sub _tidalSearchItem {
	my ($client, $album) = @_;

	return unless (eval { $album->extid } || '') =~ /^discogs:(?:album|want):/;
	return unless Plugins::TIDAL::Plugin->can('searchEverything');

	my $title = Plugins::DiscogsCollection::Match->stripSuffixes($album->title);
	return unless $title;

	# the album artists, in the order of the release ("Prince The Revolution")
	my $artist = eval {
		my @contributors = $album->artistsForRoles('ALBUMARTIST');
		@contributors = $album->artistsForRoles('ARTIST') unless @contributors;
		my $main = $album->contributor;
		@contributors = sort { ($main && $b->id == $main->id) <=> ($main && $a->id == $main->id) || $a->id <=> $b->id } @contributors;
		join(' ', grep { $_ !~ /^various/i } map { $_->name } @contributors[0 .. ($#contributors < 1 ? $#contributors : 1)]);
	} || '';

	return {
		name => Slim::Utils::Strings::cstring($client, 'PLUGIN_DISCOGS_SEARCH_TIDAL') . ": $title",
		type => 'link',
		url  => \&Plugins::TIDAL::Plugin::searchEverything,
		passthrough => [{ query => join(' ', grep { $_ } $artist, $title) }],
	};
}

# --- digital versions of the Discogs albums, and the other way round ---

my ($matchCache, $matchTime) = (undef, 0);

sub resetMatches { ($matchCache, $matchTime) = (undef, 0) }

sub _matches {
	if (!$matchCache || time() - $matchTime > MATCH_TTL) {
		$matchCache = Plugins::DiscogsCollection::Match->allVersions();
		$matchTime = time();
	}

	return $matchCache;
}

# Can a client open this album with the usual album view?
# Clients open albums filtered by the virtual library they use: an album outside it (eg. the digital
# version, while browsing "vinyl only") would be empty. Some clients (Material) don't tell the server
# which library they use for the album info, so with virtual libraries we can't know: list the tracks.
sub _canOpenAlbum {
	my ($client, $albumId, $filter) = @_;

	my $libraries = Slim::Music::VirtualLibraries->getLibraries() || {};
	return 1 unless keys %$libraries;

	my $libraryId = Slim::Music::VirtualLibraries->getRealId($filter && $filter->{library_id});
	return 0 unless $libraryId;

	return eval {
		Slim::Schema->dbh->selectrow_array(
			'SELECT 1 FROM library_track JOIN tracks ON tracks.id = library_track.track
			WHERE library_track.library = ? AND tracks.album = ? LIMIT 1',
			undef, $libraryId, $albumId
		)
	} ? 1 : 0;
}

# The tracks of an album, ready to play, whatever virtual library the client uses.
# Our own command: clients add the virtual library to the standard browse commands.
sub _albumTracksItem {
	my ($albumId, $label, $title) = @_;

	my %actions = (
		allAvailableActionsDefined => 1,
		items  => { command => ['discogscollection', 'items'], fixedParams => { album_id => $albumId } },
		play   => { command => ['discogscollection', 'playlist', 'play'],   fixedParams => { album_id => $albumId } },
		add    => { command => ['discogscollection', 'playlist', 'add'],    fixedParams => { album_id => $albumId } },
		insert => { command => ['discogscollection', 'playlist', 'insert'], fixedParams => { album_id => $albumId } },
	);
	$actions{playall} = $actions{play};
	$actions{addall}  = $actions{add};

	return {
		type        => 'playlist',
		url         => 'blabla',
		name        => "$label: $title",
		itemActions => \%actions,
	};
}

sub cliAlbumTracks {
	my $request = shift;

	my $albumId = $request->getParam('album_id');

	# playing a track: the request only has the browse session's item_id - use the cached list
	if (!$albumId) {
		my $sid = Slim::Control::XMLBrowser::getSID($request->getParam('item_id') || '');
		my $cached = $sid && Slim::Utils::Cache->new->get("xmlbrowser_$sid");

		if ($cached) {
			Slim::Control::XMLBrowser::cliQuery('discogscollection', $cached, $request);
			return;
		}
	}

	my $album = $albumId && $albumId =~ /^\d+$/ ? Slim::Schema->find('Album', $albumId) : undef;

	if (!$album) {
		$request->setStatusBadParams();
		return;
	}

	my @tracks = eval {
		Slim::Schema->search('Track', { album => $albumId }, { order_by => 'me.disc, me.tracknum, me.titlesort' })->all
	};

	my $image = $album->artwork ? 'music/' . $album->artwork . '/cover' : undef;

	my @items = map {
		{
			type  => 'audio',
			name  => ($_->tracknum ? $_->tracknum . '. ' : '') . $_->title,
			url   => $_->url,
			play  => $_->url,
			($image ? (image => $image) : ()),
		}
	} grep { $_->url } @tracks;

	Slim::Control::XMLBrowser::cliQuery('discogscollection', {
		type  => 'opml',
		title => $album->title,
		items => \@items,
	}, $request);
}

sub _albumItem {
	my ($client, $albumId, $label, $title, $filter) = @_;

	return _albumTracksItem($albumId, $label, $title) unless _canOpenAlbum($client, $albumId, $filter);

	my %actions = (
		allAvailableActionsDefined => 1,
		items  => { command => ['browselibrary', 'items'], fixedParams => { mode => 'tracks', album_id => $albumId } },
		play   => { command => ['playlistcontrol'], fixedParams => { cmd => 'load',   album_id => $albumId } },
		add    => { command => ['playlistcontrol'], fixedParams => { cmd => 'add',    album_id => $albumId } },
		insert => { command => ['playlistcontrol'], fixedParams => { cmd => 'insert', album_id => $albumId } },
		info   => { command => ['albuminfo', 'items'], fixedParams => { album_id => $albumId } },
	);
	$actions{playall} = $actions{play};
	$actions{addall}  = $actions{add};

	return {
		type        => 'playlist',
		url         => 'blabla',
		name        => "$label: $title",
		itemActions => \%actions,
	};
}

# the other versions of an album: its copies in the Discogs collection, its digital versions
sub versionItems {
	my ($client, $album, $filter) = @_;

	return () unless $prefs->get('digitalVersions');

	my $isDiscogs = (eval { $album->extid } || '') =~ /^discogs:(?:album|want):/;
	my $library = Slim::Utils::Strings::cstring($client, 'PLUGIN_DISCOGS_DIGITAL_LIBRARY');
	my @items;

	# copies in the collection first, then the wantlist, then the digital versions
	foreach my $version (sort { $b->{discogs} <=> $a->{discogs} || ($a->{wanted} || 0) <=> ($b->{wanted} || 0) || lc($a->{title}) cmp lc($b->{title}) } @{ _matches()->{ $album->id } || [] }) {
		my $label;

		if ($version->{discogs}) {
			$label = Slim::Utils::Strings::cstring($client, $version->{wanted} ? 'PLUGIN_DISCOGS_IN_WANTLIST' : 'PLUGIN_DISCOGS_IN_COLLECTION');
		}
		else {
			$label = Slim::Utils::Strings::cstring($client, $isDiscogs ? 'PLUGIN_DISCOGS_DIGITAL_VERSION' : 'PLUGIN_DISCOGS_OTHER_VERSION')
				. ' (' . ($version->{source} || $library) . ')';
		}

		push @items, _albumItem($client, $version->{id}, $label, $version->{title}, $filter);
	}

	return @items;
}

sub albumLinks {
	my ($client, $url, $album, undef, undef, $filter) = @_;

	return unless blessed($album) && $album->can('id');

	my @versionItems = versionItems($client, $album, $filter);

	if (!$prefs->get('infoLinks')) {
		push @versionItems, _tidalSearchItem($client, $album);
		return @versionItems ? \@versionItems : undef;
	}

	my @trackIds = eval { map { $_->id } $album->tracks->all };
	my @links = @{ _ctiLinks(@trackIds) };

	# per-track links (eg. artist pages) would be too many: keep the first few
	splice(@links, MAX_ALBUM_LINKS) if @links > MAX_ALBUM_LINKS;

	my @items = map { _item(_ctiLabel($_->[0]), $_->[1]) } @links;

	if (!@items) {
		my $extid = eval { $album->extid } || '';
		if ($extid =~ /^discogs:(?:album|want):(\d+)$/) {
			push @items, _item('Discogs', "https://www.discogs.com/release/$1");
		}
	}

	unshift @items, @versionItems;
	push @items, _tidalSearchItem($client, $album);

	return @items ? \@items : undef;
}

1;
