package Plugins::DiscogsCollection::ArtistSort;

# Sort names for the artists of other services (eg. TIDAL): "Ry Cooder" -> "Cooder, Ry".
#
# Lyrion shares the artists between local files, Discogs and the online services. An artist
# known only from an online service has no sort name, so it's listed by first name.
# After each scan we look those artists up on Discogs (person or group?) and set their sort name.
# Runs in the scanner, as part of our post-scan importer.
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License, version 2.

use strict;

use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Text;
use Slim::Utils::Unicode;

use Plugins::DiscogsCollection::API;

my $log   = logger('plugin.discogs');
my $prefs = preferences('plugin.discogs');

# "Name = Sort name", one per line
sub overrides {
	my %overrides;

	my $text = Slim::Utils::Unicode::utf8decode($prefs->get('artistSortOverrides') || '');

	foreach my $line (split /\r?\n/, $text) {
		my ($name, $sort) = $line =~ /^\s*(.+?)\s*=\s*(.+?)\s*$/ or next;
		$overrides{_key($name)} = $sort;
	}

	return \%overrides;
}

# case and accent insensitive: "Andre Previn" = "André Previn"
sub _key {
	return Slim::Utils::Text::ignoreCaseArticles(Slim::Utils::Unicode::utf8decode($_[0] || ''), 1);
}

sub override {
	my ($class, $name, $overrides) = @_;
	$overrides ||= $class->overrides;
	return $overrides->{_key($name)};
}

sub _repairBogusSorts {
	my $dbh = Slim::Schema->dbh;
	my $artists = $dbh->selectall_arrayref('SELECT id, name, namesort FROM contributors') || [];
	my $update = $dbh->prepare_cached('UPDATE contributors SET namesort = ? WHERE id = ?');
	my $count = 0;

	foreach (@$artists) {
		my ($id, $name, $namesort) = @$_;
		next unless Plugins::DiscogsCollection::API->isBogusSort($namesort);
		$update->execute(Slim::Utils::Text::ignoreCaseArticles($name), $id);
		$count++;
	}

	Slim::Schema->forceCommit if $count;
	$log->warn("Repaired the sort names of $count artists") if $count;
}

# your exceptions apply to every artist: files, Discogs, other services
sub _applyOverrides {
	my ($overrides) = @_;

	return 0 unless keys %$overrides;

	my $dbh = Slim::Schema->dbh;
	my $artists = $dbh->selectall_arrayref('SELECT id, name, namesort FROM contributors') || [];
	my $update = $dbh->prepare_cached('UPDATE contributors SET namesort = ? WHERE id = ?');
	my $count = 0;

	foreach (@$artists) {
		my ($id, $name, $namesort) = @$_;
		my $sort = $overrides->{_key($name)} || next;

		$sort = Slim::Utils::Text::ignoreCaseArticles($sort);
		next if $sort eq ($namesort || '');

		$update->execute($sort, $id);
		$count++;
	}

	Slim::Schema->forceCommit;
	return $count;
}

# artists with tracks from online services (TIDAL...). They may also be in your files, in other
# roles or without sort tags (eg. "Art Blakey" on TIDAL, "Art Blakey Quartet" in your files):
# only those still sorted by name are processed, so a sort tag of your files always wins.
sub _candidates {
	my $dbh = Slim::Schema->dbh;

	return $dbh->selectall_arrayref(q{
		SELECT contributors.id, contributors.name, contributors.namesort
		FROM contributors
		WHERE EXISTS (
			SELECT 1 FROM contributor_track JOIN tracks ON tracks.id = contributor_track.track
			WHERE contributor_track.contributor = contributors.id
			AND tracks.remote = 1 AND tracks.url NOT LIKE 'discogs://%'
		)
		-- artists you follow on a service, without albums in the library (eg. TIDAL favourite artists)
		-- (extid is a sorted list: "discogs:artist:1,tidal:artist:2")
		OR (contributors.extid != '' AND (contributors.extid NOT LIKE 'discogs:%' OR contributors.extid LIKE '%,%'))
	}) || [];
}

sub run { if (main::SCANNER) {
	my $class = shift;

	my $overrides = overrides();

	# repair the sort names a bug of 1.10.5 - 1.13.2 wrote: back to the name, then sorted again below
	eval { _repairBogusSorts() };
	$log->error("Could not repair the sort names: $@") if $@;

	my $overridden = eval { _applyOverrides($overrides) };
	$log->error("Could not apply the sort name exceptions: $@") if $@;
	main::INFOLOG && $log->is_info && $overridden && $log->info("Sort name exceptions applied to $overridden artists");

	return unless $prefs->get('sortOtherArtists') && Plugins::DiscogsCollection::API->hasCredentials;

	my $artists = eval { _candidates() };
	if ($@) {
		$log->error("Could not read the artists: $@");
		return;
	}

	# only artists still sorted by their name: leave alone what's been set already (by us or by you)
	my @todo = grep {
		my ($id, $name, $namesort) = @$_;
		!$overrides->{_key($name)} && ($namesort || '') eq Slim::Utils::Text::ignoreCaseArticles($name);
	} @$artists;

	# report for the settings page: what's left unsorted, and why
	my %report = (time => time(), candidates => scalar @$artists, sorted => 0, notSorted => [], exceptions => []);

	# what would the automatic sorting have done for your exceptions?
	foreach (grep { $overrides->{_key($_->[1])} } @$artists) {
		my $name = Slim::Utils::Unicode::utf8decode($_->[1]);
		my ($sort, $reason) = Plugins::DiscogsCollection::API->sortNameByName($name);
		push @{ $report{exceptions} }, [ $name, $overrides->{_key($name)}, $sort || '', _reasonCode($reason) ];
		main::INFOLOG && $log->is_info && $log->info("Exception used: $name = " . $overrides->{_key($name)} . ' (automatic: ' . ($sort || '-') . ', ' . ($reason || '') . ')');
	}

	if (!@todo) {
		_saveReport(\%report);
		return;
	}

	main::INFOLOG && $log->is_info && $log->info('Sorting ' . scalar(@todo) . ' artists of other services');

	my $progress = Slim::Utils::Progress->new({
		type  => 'importer',
		name  => 'plugin_discogs_artists',
		total => scalar @todo,
		every => 1,
	});

	# The scanner writes in a transaction: commit now and then, so that the progress is visible
	# and the server isn't locked out of the database while we wait for Discogs.
	Slim::Schema->forceCommit;

	# first ask Discogs (slow: about one artist per second)...
	my (@sorts, %notSorted);
	my $lastCommit = time();

	foreach my $artist (@todo) {
		my ($id, $rawName, $namesort) = @$artist;

		# the database gives us bytes: decode for Discogs and for the report
		my $name = Slim::Utils::Unicode::utf8decode($rawName);

		$progress->update($name);

		if (time() - $lastCommit >= 5) {
			Slim::Schema->forceCommit;
			$lastCommit = time();
		}

		my ($sort, $reason) = Plugins::DiscogsCollection::API->sortNameByName($name);
		$sort = Slim::Utils::Text::ignoreCaseArticles($sort) if $sort;

		# already right ("Lang Lang" -> "Lang, Lang")
		next if $sort && ($reason || '') =~ /^(?:Discogs artist|not found on Discogs: sorted|led by)/
			&& $sort eq Slim::Utils::Text::ignoreCaseArticles($name);

		if (!$sort || $sort eq ($namesort || '')) {
			$reason ||= 'unknown';
			$notSorted{$reason =~ /^(not found|Discogs search failed|could not read|group on|looks like|leader)/ ? $1 : $reason}++;
			push @{ $report{notSorted} }, [ $name, _reasonCode($reason), $reason ];
			main::INFOLOG && $log->is_info && $log->info("Not sorted: $name - $reason");
			next;
		}

		main::DEBUGLOG && $log->is_debug && $log->debug("Sorted: $name -> $sort ($reason)");
		push @sorts, [ $sort, $id ];
	}

	# ...then write everything at once
	my $update = Slim::Schema->dbh->prepare_cached('UPDATE contributors SET namesort = ? WHERE id = ?');
	$update->execute(@$_) foreach @sorts;
	my $count = scalar @sorts;

	$progress->final();
	Slim::Schema->forceCommit;

	main::INFOLOG && $log->is_info && $log->info("Sort names set for $count artists"
		. (keys %notSorted ? '; not sorted: ' . join(', ', map { "$_ $notSorted{$_}" } sort keys %notSorted) : ''));

	$report{sorted} = $count;
	_saveReport(\%report);
} }

sub _reasonCode {
	my $reason = shift || '';
	return 'LEADER'    if $reason =~ /^leader/ || $reason =~ /^led by/;
	return 'NOTFOUND'  if $reason =~ /^not found/;
	return 'FAILED'    if $reason =~ /^(?:Discogs search failed|could not read)/;
	return 'GROUP'     if $reason =~ /^group on/;
	return 'GROUPNAME' if $reason =~ /^looks like/;
	return 'PERSON'    if $reason =~ /^Discogs artist/;
	return 'OTHER';
}

sub _saveReport {
	my $report = shift;

	$report->{notSorted} = [ sort { lc($a->[0]) cmp lc($b->[0]) } @{ $report->{notSorted} } ];
	splice(@{ $report->{notSorted} }, 2000) if @{ $report->{notSorted} } > 2000;
	$report->{exceptions} = [ sort { lc($a->[0]) cmp lc($b->[0]) } @{ $report->{exceptions} } ];

	Plugins::DiscogsCollection::API->cache->set('artistsort_report', $report, '30 days');
}

1;
