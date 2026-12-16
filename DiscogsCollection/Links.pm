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

use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Unicode;

use Plugins::DiscogsCollection::CTI;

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
	my ($client, $url, $track) = @_;

	return unless $prefs->get('infoLinks') && blessed($track) && $track->can('id') && $track->id;

	my @items = map { _item(_ctiLabel($_->[0]), $_->[1]) } @{ _ctiLinks($track->id) };

	# Discogs albums, without Custom Tag Importer
	if (!@items && ($track->url || '') =~ m{^discogs://release/(\d+)/}) {
		push @items, _item('Discogs', "https://www.discogs.com/release/$1");
	}

	return @items ? \@items : undef;
}

sub albumLinks {
	my ($client, $url, $album) = @_;

	return unless $prefs->get('infoLinks') && blessed($album) && $album->can('id');

	my @trackIds = eval { map { $_->id } $album->tracks->all };
	my @links = @{ _ctiLinks(@trackIds) };

	# per-track links (eg. artist pages) would be too many: keep the first few
	splice(@links, MAX_ALBUM_LINKS) if @links > MAX_ALBUM_LINKS;

	my @items = map { _item(_ctiLabel($_->[0]), $_->[1]) } @links;

	if (!@items) {
		my $extid = eval { $album->extid } || '';
		if ($extid =~ /^discogs:album:(\d+)$/) {
			push @items, _item('Discogs', "https://www.discogs.com/release/$1");
		}
	}

	return @items ? \@items : undef;
}

1;
