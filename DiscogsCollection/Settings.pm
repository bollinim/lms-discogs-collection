package Plugins::DiscogsCollection::Settings;

# Discogs Collection for Lyrion Music Server
# Copyright (C) 2026 Michele Bollini, Claude
# Licensed under the GNU General Public License v2 - see LICENSE

use strict;

use base qw(Slim::Web::Settings);

use Slim::Utils::DateTime;
use Slim::Utils::Log;
use Slim::Utils::Prefs;

use Plugins::DiscogsCollection::API;

my $prefs = preferences('plugin.discogs');
my $log   = logger('plugin.discogs');

sub name {
	return Slim::Web::HTTP::CSRF->protectName('PLUGIN_DISCOGS');
}

sub page {
	return Slim::Web::HTTP::CSRF->protectURI('plugins/DiscogsCollection/settings/basic.html');
}

sub prefs {
	return ($prefs, qw(username token folderId fetchTracklists genreMode sortArtists separateComposers originalYear positionInTitle titleSuffix importWantlist wantlistSuffix ctiStyleTag ctiUrlTag infoLinks digitalVersions sortOtherArtists artistSortOverrides onlineGenres));
}

sub handler {
	my ($class, $client, $params, @args) = @_;

	my $needsRescan = $params->{rescan} ? 1 : 0;

	# download everything again from Discogs
	if ($params->{refreshData}) {
		Plugins::DiscogsCollection::API->clearCache();
		$params->{rescan} = $needsRescan = 1;
	}

	if ($params->{saveSettings}) {
		$params->{pref_fetchTracklists} ||= 0;
		$params->{pref_sortArtists}     ||= 0;
		$params->{pref_sortOtherArtists} ||= 0;
		$params->{pref_onlineGenres}     ||= 0;
		$params->{pref_separateComposers} ||= 0;
		$params->{pref_infoLinks}       ||= 0;
		$params->{pref_originalYear}    ||= 0;
		$params->{pref_digitalVersions} ||= 0;
		$params->{pref_genreMode} = 'genres' unless ($params->{pref_genreMode} || '') =~ /^(?:genres|styles|both)$/;
		$params->{pref_positionInTitle} ||= 0;
		$params->{pref_importWantlist}  ||= 0;

		for (qw(pref_ctiStyleTag pref_ctiUrlTag)) {
			next unless defined $params->{$_};
			$params->{$_} = uc $params->{$_};
			$params->{$_} =~ s/[^A-Z0-9_ -]//g;
			$params->{$_} =~ s/^\s+|\s+$//g;
		}

		for (qw(pref_username pref_token pref_titleSuffix pref_wantlistSuffix)) {
			next unless defined $params->{$_};
			$params->{$_} =~ s/^\s+|\s+$//g unless $_ =~ /Suffix$/;
		}

		$params->{pref_folderId} = ($params->{pref_folderId} || 0) =~ /^(\d+)$/ ? $1 : 0;

		# any setting affecting the import changed?
		# tag names for Custom Tag Importer: no new import needed, just copy the data again
		foreach my $pref (qw(ctiStyleTag ctiUrlTag)) {
			if (uc($prefs->get($pref) || '') ne uc($params->{"pref_$pref"} || '')) {
				Slim::Utils::Timers::killTimers(undef, \&_syncCustomTags);
				Slim::Utils::Timers::setTimer(undef, time() + 2, \&_syncCustomTags);
			}
		}

		foreach my $pref (qw(username token folderId fetchTracklists genreMode sortArtists sortOtherArtists artistSortOverrides onlineGenres separateComposers originalYear positionInTitle titleSuffix importWantlist wantlistSuffix)) {
			my $old = $prefs->get($pref);
			my $new = $params->{"pref_$pref"};
			$old = '' unless defined $old;
			$new = '' unless defined $new;
			$needsRescan = 1 if $old ne $new;
		}
	}

	if ($needsRescan && $params->{pref_token} || $params->{rescan}) {
		$params->{rescanStarted} = 1;

		# give the settings a moment to be saved before we start the scanner
		Slim::Utils::Timers::killTimers(undef, \&_rescan);
		Slim::Utils::Timers::setTimer(undef, time() + 2, \&_rescan);
	}

	return $class->SUPER::handler($client, $params, @args);
}

sub _syncCustomTags {
	require Plugins::DiscogsCollection::CTI;
	Plugins::DiscogsCollection::CTI->sync() unless Slim::Music::Import->stillScanning();
}

sub _rescan {
	require Plugins::DiscogsCollection::Plugin;
	Plugins::DiscogsCollection::Plugin->rescan();
}

sub beforeRender {
	my ($class, $params, $client) = @_;

	$params->{onlineLibraryEnabled} = Slim::Utils::PluginManager->isEnabled('Slim::Plugin::OnlineLibrary::Plugin') ? 1 : 0;
	$params->{genreMode} = Plugins::DiscogsCollection::API::genreMode();
	$params->{ctiInstalled} = Slim::Utils::PluginManager->isEnabled('Plugins::CustomTagImporter::Plugin') ? 1 : 0;
	$params->{scanning} = Slim::Music::Import->stillScanning() ? 1 : 0;

	if (my $report = Plugins::DiscogsCollection::API->cache->get('onlinegenres_report')) {
		$params->{genreReport} = $report;
		$params->{genreReportTime} = Slim::Utils::DateTime::shortDateF($report->{time}) . ' ' . Slim::Utils::DateTime::timeF($report->{time});
	}

	# what the last scan left unsorted (sorting the artists of other services)
	if (my $report = Plugins::DiscogsCollection::API->cache->get('artistsort_report')) {
		$params->{artistReport} = $report;
		$params->{artistReportTime} = Slim::Utils::DateTime::shortDateF($report->{time}) . ' ' . Slim::Utils::DateTime::timeF($report->{time});
	}

	if (Slim::Utils::PluginManager->isEnabled('Plugins::DiscogsCollection::Plugin')) {
		require Plugins::DiscogsCollection::Importer;
		$params->{stats} = eval { Plugins::DiscogsCollection::Importer->getLibraryStats() };
	}
}

1;
