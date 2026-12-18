package Plugins::DiscogsCollection::Plugin;

# Discogs Collection for Lyrion Music Server
# Copyright (C) 2026 Michele Bollini, Claude
# Licensed under the GNU General Public License v2 - see LICENSE

# Discogs collection -> Lyrion library
#
# Imports the releases of a Discogs collection as "virtual" albums into the
# Lyrion Music Server library, using the Online Music Library integration.

use strict;

use base qw(Slim::Plugin::Base);

use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Strings qw(cstring);

use Plugins::DiscogsCollection::API;
use Plugins::DiscogsCollection::CTI;
use Plugins::DiscogsCollection::Links;
use Plugins::DiscogsCollection::ProtocolHandler;

use constant CAN_IMPORTER => (Slim::Utils::Versions->compareVersions($::VERSION, '8.0.0') >= 0);

my $log   = logger('plugin.discogs');
my $prefs = preferences('plugin.discogs');

sub initPlugin {
	my $class = shift;

	if (main::WEBUI) {
		require Plugins::DiscogsCollection::Settings;
		Plugins::DiscogsCollection::Settings->new();
	}

	Slim::Player::ProtocolHandlers->registerHandler(
		discogs => 'Plugins::DiscogsCollection::ProtocolHandler'
	);

	if (CAN_IMPORTER) {
		# tell the server that we need to run the external scanner
		Slim::Music::Import->addImporter('Plugins::DiscogsCollection::Importer', { use => 1 });
	}
	else {
		$log->warn('Importing the Discogs collection requires Lyrion/Logitech Media Server 8 or later.');
	}

	# clickable links in the track and album info menus
	Plugins::DiscogsCollection::Links->init();

	# Custom Tag Importer rebuilds its table after its own scans: add our custom tags again
	# (one function per subscription: Lyrion keeps a single subscription per function)
	Slim::Control::Request::subscribe(\&_onCTIScanDone, [['customtagimporter'], ['changedstatus']]);
	Slim::Control::Request::subscribe(\&_onRescanDone, [['rescan'], ['done']]);

	$class->SUPER::initPlugin(@_);
}

sub _onCTIScanDone { _syncCustomTags() }
sub _onRescanDone  { Plugins::DiscogsCollection::Links->resetMatches(); _syncCustomTags() }

sub _syncCustomTags {
	Slim::Utils::Timers::killTimers(undef, \&_doSyncCustomTags);
	Slim::Utils::Timers::setTimer(undef, time() + 5, \&_doSyncCustomTags);
}

sub _doSyncCustomTags {
	return if Slim::Music::Import->stillScanning();
	Plugins::DiscogsCollection::CTI->sync();
}

sub postinitPlugin {
	my $class = shift;

	if ( Slim::Utils::PluginManager->isEnabled('Slim::Plugin::OnlineLibrary::Plugin') ) {
		Slim::Plugin::OnlineLibrary::Plugin->addLibraryIconProvider('discogs', '/plugins/DiscogsCollection/html/images/icon.png')
			if Slim::Plugin::OnlineLibrary::Plugin->can('addLibraryIconProvider');
	}
}

# called by the Online Music Library integration to find out whether we need to rescan
sub onlineLibraryNeedsUpdate { if (CAN_IMPORTER) {
	my $class = shift;
	require Plugins::DiscogsCollection::Importer;
	return Plugins::DiscogsCollection::Importer->needsUpdate(@_);
} }

sub getLibraryStats { if (CAN_IMPORTER) {
	require Plugins::DiscogsCollection::Importer;
	my $totals = Plugins::DiscogsCollection::Importer->getLibraryStats();
	return wantarray ? ('PLUGIN_DISCOGS', $totals) : $totals;
} }

sub getDisplayName { 'PLUGIN_DISCOGS' }

# no player menu - the albums show up in the library
sub playerMenu {}

sub rescan {
	my ($class, $retries) = @_;

	return unless CAN_IMPORTER && Plugins::DiscogsCollection::API->hasCredentials;

	# the scanner is a separate process: make sure it reads the latest settings
	$prefs->savenow();

	Slim::Utils::Timers::killTimers($class, \&rescan);

	# another scan is running - try again later
	if (Slim::Music::Import->stillScanning()) {
		$retries = 20 unless defined $retries;
		Slim::Utils::Timers::setTimer($class, time() + 30, \&rescan, $retries - 1) if $retries > 0;
		return;
	}

	main::INFOLOG && $log->is_info && $log->info('Starting import of the Discogs collection');
	Slim::Control::Request::executeRequest(undef, ['rescan', 'onlinelibrary']);
}

1;
