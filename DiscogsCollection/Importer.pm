package Plugins::DiscogsCollection::Importer;

# Discogs Collection for Lyrion Music Server
# Copyright (C) 2026 Michele Bollini, Claude
# Licensed under the GNU General Public License v2 - see LICENSE

# Runs in the scanner: reads the Discogs collection (and optionally the wantlist)
# and stores every release as a "virtual" album (non playable tracks) in the Lyrion library.

use strict;

# can't "use base ()", as this would fail if the online library base class is missing
BEGIN {
	eval {
		require Slim::Plugin::OnlineLibraryBase;
		our @ISA = qw(Slim::Plugin::OnlineLibraryBase);
	};
}

use Slim::Music::Import;
use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Progress;
use Slim::Utils::Strings qw(string);

use Plugins::DiscogsCollection::API;
use Plugins::DiscogsCollection::CTI;

use constant CAN_IMPORTER => (Slim::Utils::Versions->compareVersions($::VERSION, '8.0.0') >= 0);

my $log   = logger('plugin.discogs');
my $prefs = preferences('plugin.discogs');

sub initPlugin {
	my $class = shift;

	if (!CAN_IMPORTER || !$class->can('storeTracks')) {
		$log->warn('Importing the Discogs collection requires Lyrion/Logitech Media Server 8 or later.');
		return;
	}

	$class->SUPER::initPlugin(@_);

	# copy custom tags into Custom Tag Importer's table, after CTI's own post-scan importer (weight 999)
	Slim::Music::Import->addImporter('Plugins::DiscogsCollection::CTI::PostScan', {
		type   => 'post',
		weight => 1001,
		use    => 1,
	});
}

sub trackUriPrefix { Plugins::DiscogsCollection::API::URI_PREFIX }

sub startScan { if (main::SCANNER) {
	my $class = shift;

	if (Plugins::DiscogsCollection::API->hasCredentials && !Slim::Music::Import->scanPlaylistsOnly()) {
		$class->initOnlineTracksTable();

		if ($class->scanCollection()) {
			$class->deleteRemovedTracks();
		}
		else {
			$log->error('Reading the Discogs collection failed - library left unchanged.');
		}
	}

	Slim::Music::Import->endImporter($class);
} }

sub scanCollection { if (main::SCANNER) {
	my $class = shift;

	my $progress = Slim::Utils::Progress->new({
		'type'  => 'importer',
		'name'  => 'plugin_discogs_releases',
		'total' => 1,
		'every' => 1,
	});

	$progress->update(string('PLUGIN_DISCOGS_PROGRESS_READ_COLLECTION'));

	my $username = Plugins::DiscogsCollection::API->getUsername();
	if (!$username) {
		$log->error('Could not find the Discogs username - please check the token in the plugin settings.');
		$progress->final();
		return;
	}

	main::INFOLOG && $log->is_info && $log->info("Reading Discogs collection of $username");

	my $releases = Plugins::DiscogsCollection::API->getCollection($username, sub {
		my ($page, $pages) = @_;
		$progress->update(string('PLUGIN_DISCOGS_PROGRESS_READ_COLLECTION') . " ($page/$pages)");
	});

	if (!$releases) {
		$progress->final();
		return;
	}

	# your data about the records: custom fields and folders
	my $fields  = Plugins::DiscogsCollection::API->getCollectionFields($username)  || {};
	my $folders = Plugins::DiscogsCollection::API->getCollectionFolders($username) || {};

	# the same release can be in the collection more than once: collect the data of all copies
	my %copies;
	push @{ $copies{ _releaseId($_) } }, $_ foreach @$releases;

	# the records you'd like to have - unless you already own them
	my ($wants, @wanted);
	if ($prefs->get('importWantlist')) {
		$progress->update(string('PLUGIN_DISCOGS_PROGRESS_READ_WANTLIST'));

		# without the wantlist we'd delete its albums from the library: give up
		$wants = Plugins::DiscogsCollection::API->getWantlist($username);
		if (!$wants) {
			$log->error('Could not read the Discogs wantlist.');
			$progress->final();
			return;
		}

		my %seenWant;
		@wanted = grep { my $id = _releaseId($_); $id && !$copies{$id} && !$seenWant{$id}++ } @$wants;
		$_->{_wantlist} = 1 foreach @wanted;
	}

	$progress->total((scalar @$releases + scalar @wanted) || 1);

	my $fetchTracklists = $prefs->get('fetchTracklists');
	my (%seen, $count);

	foreach my $item (@$releases, @wanted) {
		my $basic = $item->{basic_information} || next;
		my $id = $basic->{id} || $item->{id} || next;

		# the same release can be in the collection more than once
		next if $seen{$id}++;

		$progress->update(($basic->{title} || $id));

		$item->{_collection} = $item->{_wantlist}
			? _wantlistData($item)
			: _collectionData($copies{$id}, $fields, $folders);

		my $wantOriginalYear = $prefs->get('originalYear');

		# the master's id is in the collection list - or in the release's details
		my $masterId = $basic->{master_id};
		my $needMaster = $wantOriginalYear && !defined $masterId;

		my $details = ($fetchTracklists || $needMaster)
			? Plugins::DiscogsCollection::API->getRelease($id, $needMaster)
			: undef;

		$masterId = $details->{master_id} if !defined $masterId && $details;

		# year of the first release of the album
		if ($wantOriginalYear && $masterId) {
			$item->{_originalYear} = Plugins::DiscogsCollection::API->getMasterYear($masterId);
		}

		# release details were only needed for the master: no tracklist wanted
		$details = undef unless $fetchTracklists;

		my $tracks = Plugins::DiscogsCollection::API->buildTracks($item, $details);

		# Discogs data for the Custom Tag Importer plugin (STYLE, WWW, LABEL...)
		my @customTags = map { [ $_->{url}, delete $_->{_customTags} ] } @$tracks;

		$class->storeTracks($tracks);
		Plugins::DiscogsCollection::CTI->storeTags(\@customTags);
		$count++;

		Slim::Schema->forceCommit;
	}

	$progress->final();
	Slim::Schema->forceCommit;

	Plugins::DiscogsCollection::CTI->cleanup();
	Plugins::DiscogsCollection::CTI->sync();

	# remember what we've imported, so the server can find out whether a rescan is needed
	Plugins::DiscogsCollection::API->cache->set('collection_state',
		Plugins::DiscogsCollection::API->collectionState($releases, $wants),
		'1y'
	);

	main::INFOLOG && $log->is_info && $log->info("Imported $count Discogs releases (" . scalar(@wanted) . " from the wantlist)");

	return 1;
} }

sub _releaseId {
	my $item = shift;
	return ($item->{basic_information} && $item->{basic_information}->{id}) || $item->{id} || 0;
}

# rating, date added and notes of a wantlist record
sub _wantlistData {
	my ($want) = @_;

	my %data;
	$data{rating} = $want->{rating} if $want->{rating};

	if (my ($date) = ($want->{date_added} || '') =~ /^(\d{4}-\d{2}-\d{2})/) {
		$data{date_added} = $date;
	}

	# same tag as the "Notes" field of the collection: DISCOGS_NOTES
	if (defined $want->{notes} && $want->{notes} =~ /\S/) {
		$data{fields}->{NOTES} = [ $want->{notes} ];
	}

	return \%data;
}

# rating, folders, date added and custom fields of all copies of a release
sub _collectionData {
	my ($copies, $fields, $folders) = @_;

	my (%data, %seenFolder, %seenValue);

	foreach my $copy (@{ $copies || [] }) {
		$data{rating} = $copy->{rating} if ($copy->{rating} || 0) > ($data{rating} || 0);

		if (my $folder = $folders->{ $copy->{folder_id} || 0 }) {
			push @{ $data{folders} }, $folder unless $seenFolder{$folder}++;
		}

		if (my ($date) = ($copy->{date_added} || '') =~ /^(\d{4}-\d{2}-\d{2})/) {
			$data{date_added} = $date if !$data{date_added} || $date lt $data{date_added};
		}

		foreach my $note (@{ $copy->{notes} || [] }) {
			my $name = $fields->{ $note->{field_id} || 0 } || next;
			my $value = $note->{value};
			next unless defined $value && $value =~ /\S/;

			my $key = Plugins::DiscogsCollection::API->customFieldKey($name);
			push @{ $data{fields}->{$key} }, $value unless $seenValue{"$key|$value"}++;
		}
	}

	return \%data;
}

# This code runs in the server, not the scanner
sub needsUpdate { if (!main::SCANNER) {
	my ($class, $cb) = @_;

	return $cb->(0) unless Plugins::DiscogsCollection::API->hasCredentials;

	Plugins::DiscogsCollection::API->getCollectionStateAsync(sub {
		my ($state) = @_;

		# don't trigger a scan if we can't talk to Discogs
		return $cb->(0) unless $state;

		my $previous = Plugins::DiscogsCollection::API->cache->get('collection_state') || '';
		main::INFOLOG && $log->is_info && $log->info("Discogs collection state: '$state' (last import: '$previous')");

		$cb->($state ne $previous ? 1 : 0);
	});
} }

1;
