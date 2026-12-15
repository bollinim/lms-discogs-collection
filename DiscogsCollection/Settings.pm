package Plugins::DiscogsCollection::Settings;

# Discogs Collection for Lyrion Music Server
# Copyright (C) 2026 Michele Bollini, Claude
# Licensed under the GNU General Public License v2 - see LICENSE

use strict;

use base qw(Slim::Web::Settings);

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
	return ($prefs, qw(username token folderId fetchTracklists genreMode sortArtists positionInTitle titleSuffix));
}

sub handler {
	my ($class, $client, $params, @args) = @_;

	my $needsRescan = $params->{rescan} ? 1 : 0;

	if ($params->{saveSettings}) {
		$params->{pref_fetchTracklists} ||= 0;
		$params->{pref_sortArtists}     ||= 0;
		$params->{pref_genreMode} = 'genres' unless ($params->{pref_genreMode} || '') =~ /^(?:genres|styles|both)$/;
		$params->{pref_positionInTitle} ||= 0;

		for (qw(pref_username pref_token pref_titleSuffix)) {
			next unless defined $params->{$_};
			$params->{$_} =~ s/^\s+|\s+$//g unless $_ eq 'pref_titleSuffix';
		}

		$params->{pref_folderId} = ($params->{pref_folderId} || 0) =~ /^(\d+)$/ ? $1 : 0;

		# any setting affecting the import changed?
		foreach my $pref (qw(username token folderId fetchTracklists genreMode sortArtists positionInTitle titleSuffix)) {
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

sub _rescan {
	require Plugins::DiscogsCollection::Plugin;
	Plugins::DiscogsCollection::Plugin->rescan();
}

sub beforeRender {
	my ($class, $params, $client) = @_;

	$params->{onlineLibraryEnabled} = Slim::Utils::PluginManager->isEnabled('Slim::Plugin::OnlineLibrary::Plugin') ? 1 : 0;
	$params->{genreMode} = Plugins::DiscogsCollection::API::genreMode();
	$params->{scanning} = Slim::Music::Import->stillScanning() ? 1 : 0;

	if (Slim::Utils::PluginManager->isEnabled('Plugins::DiscogsCollection::Plugin')) {
		require Plugins::DiscogsCollection::Importer;
		$params->{stats} = eval { Plugins::DiscogsCollection::Importer->getLibraryStats() };
	}
}

1;
