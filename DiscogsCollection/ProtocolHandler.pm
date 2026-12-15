package Plugins::DiscogsCollection::ProtocolHandler;

# Discogs Collection for Lyrion Music Server
# Copyright (C) 2026 Michele Bollini, Claude
# Licensed under the GNU General Public License v2 - see LICENSE

# discogs://release/<id>/<n>.dsc
#
# The albums of the Discogs collection are physical media - there's nothing to
# stream. This handler provides metadata and a friendly error when played.

use strict;

use base qw(Slim::Player::Protocols::HTTP);

use Scalar::Util qw(blessed);

use Slim::Utils::Log;
use Slim::Utils::Strings qw(cstring);

my $log = logger('plugin.discogs');

sub isRemote { 1 }
sub canSeek { 0 }
sub canDirectStream { 0 }
sub isAudio { 1 }

sub crackUrl {
	my ($class, $url) = @_;
	return ($url || '') =~ m{^discogs://release/(\d+)/(\d+)};
}

sub getNextTrack {
	my ($class, $song, $successCb, $errorCb) = @_;
	$errorCb->('PLUGIN_DISCOGS_NOT_PLAYABLE', $song->track->url);
}

sub getMetadataFor {
	my ($class, $client, $url) = @_;

	my $track = Slim::Schema->objectForUrl({ url => $url });

	if ($track && blessed($track)) {
		my $album = $track->album;
		return {
			title    => $track->title,
			artist   => $track->artistName,
			album    => $album ? $album->title : '',
			duration => $track->secs,
			cover    => $track->cover,
			icon     => $track->cover,
			type     => 'Discogs',
			year     => $track->year,
		};
	}

	return {
		title => $url,
		type  => 'Discogs',
		icon  => 'plugins/DiscogsCollection/html/images/icon.png',
	};
}

sub getIcon { 'plugins/DiscogsCollection/html/images/icon.png' }

1;
