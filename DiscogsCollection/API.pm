package Plugins::DiscogsCollection::API;

# Discogs Collection for Lyrion Music Server
# Copyright (C) 2026 Michele Bollini, Claude
# Licensed under the GNU General Public License v2 - see LICENSE

# Discogs collection -> Lyrion library
# Shared helpers: Discogs API access (sync for the scanner, async for the server)
# and conversion of Discogs releases into Lyrion track attributes.

use strict;
use utf8;

use Digest::MD5 qw(md5_hex);
use Encode ();
use HTTP::Date ();
use JSON::XS ();
use Time::HiRes ();
use URI::Escape qw(uri_escape_utf8);

use Slim::Utils::Cache;
use Slim::Utils::Log;
use Slim::Utils::Text;
use Slim::Utils::Unicode;
use Slim::Utils::Prefs;

use constant URI_PREFIX    => 'discogs://';
use constant PER_PAGE      => 100;
use constant MIN_INTERVAL  => 1.1;     # Discogs allows 60 authenticated requests/minute
use constant RELEASE_TTL   => '180 days';
use constant NOT_FOUND_TTL => '30 days';
use constant DATA_VERSION  => 5;      # bump to force a new import after an update
use constant USER_AGENT    => 'LyrionDiscogsCollection/1.13 +https://github.com/bollinim/lms-discogs-collection';

my $log = Slim::Utils::Log->addLogCategory({
	category     => 'plugin.discogs',
	defaultLevel => 'WARN',
	description  => 'PLUGIN_DISCOGS',
});

my $prefs = preferences('plugin.discogs');

$prefs->init({
	username        => '',
	token           => '',
	folderId        => 0,
	fetchTracklists => 1,
	useStyles       => 0,     # old setting, replaced by genreMode
	genreMode       => '',    # genres | styles | both
	sortArtists     => 1,
	sortOtherArtists => 0,    # sort names for the artists of other services (TIDAL...)
	onlineGenres    => 0,     # genres for the albums of other services, from your files
	artistSortOverrides => '',
	separateComposers => 1,   # classical: composers are not album artists
	infoLinks       => 1,     # clickable links in track/album info
	originalYear    => 1,     # use the year of the first release (master) as YEAR
	digitalVersions => 1,     # link Discogs albums and their digital versions in album info
	ctiStyleTag     => 'STYLE', # custom tags for the Custom Tag Importer plugin
	ctiUrlTag       => 'WWW',
	positionInTitle => 0,
	titleSuffix     => '',
	importWantlist  => 0,     # import the wantlist too
	wantlistSuffix  => '[Wantlist]',
	apiUrl          => 'https://api.discogs.com',   # hidden, for testing only
});

my $cache;
my $json = JSON::XS->new->utf8;
my $lastCall = 0;
my $lastStatus = 0;   # HTTP status of the last synchronous request

sub cache { $cache ||= Slim::Utils::Cache->new('discogs', 1) }

sub hasCredentials { $prefs->get('token') ? 1 : 0 }

# Settings which change the way albums are imported. When they change, a rescan is needed.
sub prefsSignature {
	return md5_hex(join('|', (map { defined $prefs->get($_) ? $prefs->get($_) : '' }
		qw(username folderId fetchTracklists positionInTitle titleSuffix sortArtists separateComposers originalYear importWantlist wantlistSuffix)), genreMode(), DATA_VERSION));
}

sub genreMode {
	return $prefs->get('genreMode') || ($prefs->get('useStyles') ? 'styles' : 'genres');
}

# Fingerprint of the collection (and wantlist): its records and the data you can change on Discogs
# (rating, folder, notes and custom fields). Any change triggers a new import.
sub collectionState {
	my ($class, $releases, $wants) = @_;

	# built as plain text: the same data must give the same result in the scanner and in the server
	my @lines = map {
		my $notes = join(';', map { ($_->{field_id} || 0) . '=' . ($_->{value} // '') } sort { ($a->{field_id} || 0) <=> ($b->{field_id} || 0) } @{ $_->{notes} || [] });
		join('|', $_->{instance_id} || '', $_->{id} || '', $_->{rating} || 0, $_->{folder_id} || 0, $notes);
	} @{ $releases || [] };

	# wantlist: notes are plain text
	push @lines, map {
		join('|', 'W', $_->{id} || '', $_->{rating} || 0, $_->{notes} // '');
	} @{ $wants || [] };

	return md5_hex(Encode::encode_utf8(join("\n", sort @lines))) . '|' . $class->prefsSignature;
}

# "Media Condition" -> "MEDIA_CONDITION"
sub customFieldKey {
	my ($class, $name) = @_;
	$name = uc($name // '');
	$name =~ s/[^A-Z0-9]+/_/g;
	$name =~ s/^_+|_+$//g;
	return $name;
}

sub _url {
	my ($path, $query) = @_;
	my $base = $prefs->get('apiUrl') || 'https://api.discogs.com';
	$base =~ s{/+$}{};
	my $url = $base . $path;
	if ($query && %$query) {
		$url .= '?' . join('&', map { $_ . '=' . uri_escape_utf8($query->{$_}) } sort keys %$query);
	}
	return $url;
}

sub _headers {
	return (
		'User-Agent'    => USER_AGENT,
		'Accept'        => 'application/vnd.discogs.v2.discogs+json',
		'Authorization' => 'Discogs token=' . ($prefs->get('token') || ''),
	);
}

sub _wantlistPath {
	my ($username) = @_;
	return '/users/' . uri_escape_utf8($username) . '/wants';
}

sub _collectionPath {
	my ($username) = @_;
	my $folder = $prefs->get('folderId') || 0;
	$folder =~ s/\D//g;
	$folder ||= 0;
	return '/users/' . uri_escape_utf8($username) . "/collection/folders/$folder/releases";
}

# ---------------------------------------------------------------------------
# Synchronous API - only to be used in the scanner process
# ---------------------------------------------------------------------------

sub _syncGet { if (main::SCANNER) {
	my ($class, $path, $query) = @_;

	require Slim::Networking::SimpleSyncHTTP;

	my $url = _url($path, $query);

	foreach my $attempt (1..5) {
		# stay below the Discogs rate limit
		my $wait = $lastCall + MIN_INTERVAL - Time::HiRes::time();
		Time::HiRes::sleep($wait) if $wait > 0;
		$lastCall = Time::HiRes::time();

		main::INFOLOG && $log->is_info && $log->info("GET $url");
		my $http = Slim::Networking::SimpleSyncHTTP->new({ timeout => 30 })->get($url, _headers());
		my $code = $http->code || 0;
		$lastStatus = $code;

		if ($code == 200) {
			my $result = eval { $json->decode($http->content) };
			if ($@ || !$result) {
				$log->error("Invalid response from Discogs for $path: $@");
				return;
			}

			# slow down when the remaining quota is low
			my $remaining = $http->headers ? $http->headers->header('X-Discogs-Ratelimit-Remaining') : undef;
			if (defined $remaining && $remaining =~ /^\d+$/ && $remaining < 5) {
				main::INFOLOG && $log->is_info && $log->info("Rate limit almost reached ($remaining left) - pausing");
				sleep(15);
			}

			return $result;
		}
		elsif ($code == 429) {
			$log->warn("Discogs rate limit hit - waiting before retrying ($attempt)");
			sleep(20 * $attempt);
		}
		elsif (!$code || $code >= 500) {
			$log->warn("Discogs request failed ($code " . ($http->error || '') . ") - retrying ($attempt)");
			sleep(5 * $attempt);
		}
		else {
			$log->error("Discogs request failed for $path: $code " . ($http->mess || $http->error || ''));
			return;
		}
	}

	$log->error("Giving up on Discogs request $path");
	return;
} }

sub getUsername { if (main::SCANNER) {
	my ($class) = @_;

	my $username = $prefs->get('username');
	return $username if $username;

	if (my $cached = $class->cache->get('identity_' . md5_hex($prefs->get('token') || ''))) {
		return $cached;
	}

	my $identity = $class->_syncGet('/oauth/identity') || {};
	if ($username = $identity->{username}) {
		$class->cache->set('identity_' . md5_hex($prefs->get('token') || ''), $username, '30 days');
	}

	return $username;
} }

# returns an arrayref of collection items, or undef if anything went wrong
sub getCollection { if (main::SCANNER) {
	my ($class, $username, $progressCb) = @_;

	my $path = _collectionPath($username);
	my @releases;
	my ($page, $pages) = (1, 1);

	do {
		my $result = $class->_syncGet($path, {
			page       => $page,
			per_page   => PER_PAGE,
			sort       => 'added',
			sort_order => 'desc',
		});

		return unless $result && ref $result eq 'HASH' && ref $result->{releases} eq 'ARRAY';

		push @releases, @{ $result->{releases} };
		$pages = ($result->{pagination} && $result->{pagination}->{pages}) || 1;
		$progressCb->($page, $pages) if $progressCb;
		$page++;
	} while ($page <= $pages);

	return \@releases;
} }

# returns an arrayref of wantlist items, or undef if anything went wrong
sub getWantlist { if (main::SCANNER) {
	my ($class, $username) = @_;

	my @wants;
	my ($page, $pages) = (1, 1);

	do {
		my $result = $class->_syncGet(_wantlistPath($username), {
			page     => $page,
			per_page => PER_PAGE,
		});

		return unless $result && ref $result eq 'HASH' && ref $result->{wants} eq 'ARRAY';

		push @wants, @{ $result->{wants} };
		$pages = ($result->{pagination} && $result->{pagination}->{pages}) || 1;
		$page++;
	} while ($page <= $pages);

	return \@wants;
} }

# $needMaster: the caller needs the master_id, refetch cached data which doesn't have it (1.6 and older)
# collection custom fields ("Media Condition", "Sleeve Condition", "Notes"...): { id => name }
sub getCollectionFields { if (main::SCANNER) {
	my ($class, $username) = @_;
	my $result = $class->_syncGet('/users/' . uri_escape_utf8($username) . '/collection/fields') || {};
	return { map { $_->{id} => $_->{name} } grep { $_->{id} && $_->{name} } @{ $result->{fields} || [] } };
} }

# collection folders: { id => name }
sub getCollectionFolders { if (main::SCANNER) {
	my ($class, $username) = @_;
	my $result = $class->_syncGet('/users/' . uri_escape_utf8($username) . '/collection/folders') || {};
	return { map { $_->{id} => $_->{name} } grep { $_->{id} && $_->{name} } @{ $result->{folders} || [] } };
} }

sub getRelease { if (main::SCANNER) {
	my ($class, $id, $needMaster) = @_;

	# v3: includes credits, country, release date, labels and barcodes (+ master_id since 1.7)
	my $cacheKey = 'release3_' . $id;
	if (my $cached = $class->cache->get($cacheKey)) {
		return if $cached->{notFound};
		return $cached unless $needMaster && !exists $cached->{master_id};
	}

	my $release = $class->_syncGet("/releases/$id");

	if (!$release) {
		# gone from Discogs (merged or deleted): don't ask again for a while
		$class->cache->set($cacheKey, { notFound => 1 }, NOT_FOUND_TTL) if $lastStatus == 404;
		return;
	}

	# only keep what we need
	my $slim = {
		id        => $release->{id},
		title     => $release->{title},
		year      => $release->{year},
		artists   => $release->{artists},
		genres    => $release->{genres},
		styles    => $release->{styles},
		tracklist => $release->{tracklist},
		extraartists => $release->{extraartists},
		cover     => scalar _primaryImage($release->{images}),
		country   => $release->{country},
		released  => $release->{released},
		labels    => $release->{labels},
		barcodes  => [ map { $_->{value} } grep { ($_->{type} || '') eq 'Barcode' && $_->{value} } @{ $release->{identifiers} || [] } ],
		master_id => $release->{master_id} || 0,
	};

	$class->cache->set($cacheKey, $slim, RELEASE_TTL);
	return $slim;
} }

# year of the first release of a "master" (all editions of an album)
sub getMasterYear { if (main::SCANNER) {
	my ($class, $masterId) = @_;

	return unless $masterId;

	my $cacheKey = 'master_' . $masterId;
	my $cached = $class->cache->get($cacheKey);
	return $cached->{year} if $cached;

	my $master = $class->_syncGet("/masters/$masterId");

	if ($master || $lastStatus == 404) {
		$class->cache->set($cacheKey, { year => ($master && $master->{year}) || 0 }, $master ? RELEASE_TTL : NOT_FOUND_TTL);
	}

	return $master ? $master->{year} : undef;
} }

# forget everything we know about releases, masters and artists
sub clearCache {
	my ($class) = @_;
	eval { $class->cache->clear() };
	$log->error("Failed to clear the Discogs cache: $@") if $@;
}

# Is this artist a person (as opposed to a group)? Needed to build "Lastname, Firstname" sort names.
# what Discogs knows about an artist: is it a group, does it have a real name, is it member of groups?
sub getArtistInfo { if (main::SCANNER) {
	my ($class, $id) = @_;

	my $cacheKey = 'artist2_' . $id;
	my $cached = $class->cache->get($cacheKey);
	return $cached if $cached;

	my $artist = $class->_syncGet("/artists/$id");

	my $info = {};
	if ($artist) {
		$info->{group}    = ($artist->{members} && ref $artist->{members} eq 'ARRAY' && @{ $artist->{members} }) ? 1 : 0;
		$info->{member}   = ($artist->{groups}  && ref $artist->{groups}  eq 'ARRAY' && @{ $artist->{groups} })  ? 1 : 0;
		$info->{realname} = $artist->{realname} ? 1 : 0;
		$info->{loaded}   = 1;
	}

	# don't hammer the API for artists which failed to load - but try again tomorrow (eg. rate limit)
	$class->cache->set($cacheKey, $info, $artist ? '1y' : '1 day');
	return $info;
} }

my %sortNameCache;

# "Miles Davis" -> "Davis, Miles"; groups and stage names are left alone
sub artistSortName {
	my ($class, $name, $id) = @_;

	return $name unless main::SCANNER && $prefs->get('sortArtists') && $id && $name;

	my $key = "$id|$name";
	return $sortNameCache{$key} if exists $sortNameCache{$key};

	require Plugins::DiscogsCollection::ArtistSort;
	my $override = Plugins::DiscogsCollection::ArtistSort->override($name);

	return $sortNameCache{$key} = $override if $override;

	# the artist already has a sort name (eg. from the ARTISTSORT tag of your files): keep it
	my $existing = eval {
		Slim::Schema->dbh->selectrow_array('SELECT namesort FROM contributors WHERE name = ? LIMIT 1', undef, $name)
	};
	if ($existing && $existing ne Slim::Utils::Text::ignoreCaseArticles($name) && !$class->isBogusSort($existing)) {
		return $sortNameCache{$key} = $existing;
	}

	# list context: _personSortName also returns the reason, which must not end up as the sort name
	my ($sort) = $class->_personSortName($name, $id);
	return $sortNameCache{$key} = $sort;
}

# Sort names written by mistake by versions 1.10.5 - 1.13.2: the reason instead of the name
# ("DISCOGS ARTIST 12345", "LOOKS LIKE A GROUP OR A SINGLE NAME"...)
sub isBogusSort {
	my ($class, $sort) = @_;
	return ($sort || '') =~ /^(?:DISCOGS ARTIST \d+|LOOKS LIKE A GROUP|GROUP ON DISCOGS|COULD NOT READ DISCOGS|NOT FOUND ON DISCOGS|LED BY |LEADER |DISCOGS SEARCH FAILED)/i ? 1 : 0;
}

# could this be "First Last"? Groups ("Simon & Garfunkel", "The Who", "Bill Evans Trio") can't
use constant GROUP_WORDS => qr/\b(?:band|trio|quartet|quintet|sextet|septet|octet|nonet|orchestra|orchestre|orchester|orquesta|orkest|ensemble|choir|chorus|chor|coro|koor|consort|players|singers|brothers|sisters|boys|girls|ramblers|friends|group|project|experience|collective|quartett|quintett|philharmoni\w*|filharmoni\w*|symphon\w*|sinfoni\w*|camerata|academy|akademie|accademia|soloists|solisten|solisti|string|strings|big|jazz|all[- ]stars|chamber|kammer\w*|chorknaben|knaben|kapelle|staatskapelle|concert|concerto|musici|musiciens|bande|cathedral|college|radio|festival|opera|oper)\b/i;

sub _maybePerson {
	my ($name) = @_;
	my @words = split /\s+/, _cleanName($name);
	return @words > 1
		&& $name !~ /[&+\/,]|\band\b|\bwith\b|^(?:the|dj|mc|lil|el|la|los|les|i|il|le)\s/i
		&& $name !~ /^various/i
		&& $name !~ GROUP_WORDS;
}

# "George Caird (oboe)" -> "George Caird"
sub _cleanName {
	my $name = shift // '';
	$name =~ s/\s*\([^)]*\)\s*$//;
	$name =~ s/^\s+|\s+$//g;
	return $name;
}

# "Miles Davis" -> "Davis, Miles"; "Sammy Davis Jr." -> "Davis Jr., Sammy"
sub _lastFirst {
	my @words = split /\s+/, _cleanName(shift);
	my $last = pop @words;

	if (@words > 1 && $last =~ /^(?:Jr\.?|Sr\.?|II|III|IV|S\.J\.?)$/i) {
		$last = pop(@words) . " $last";
	}

	return "$last, " . join(' ', @words);
}

# in list context also returns why the name was left alone (for the log)
sub _personSortName { if (main::SCANNER) {
	my ($class, $name, $id) = @_;

	return ($name, 'looks like a group or a single name') unless _maybePerson($name);

	# people: Discogs knows their real name or the groups they're in, and they have no members.
	# Many musicians have neither on Discogs (eg. classical soloists): unless it's a group, the name decides.
	my $info = $class->getArtistInfo($id) || {};
	return ($name, "could not read Discogs artist $id") if !$info->{loaded};
	return ($name, "group on Discogs (artist $id has members)") if $info->{group};

	return (_lastFirst($name), "Discogs artist $id");
} }

sub _nameKey {
	return Slim::Utils::Text::ignoreCaseArticles(Slim::Utils::Unicode::utf8decode($_[0] || ''), 1);
}

# sort name for an artist known only by name (eg. from TIDAL): find it on Discogs first.
# Returns undef when Discogs doesn't know the artist; in list context also the reason (for the log).
sub sortNameByName { if (main::SCANNER) {
	my ($class, $name) = @_;

	return unless $name;

	# a band led by someone: "The Miles Davis Quintet", "Jack DeJohnette's Special Edition" -> sorted by the leader
	if (my $leader = _leaderOf($name)) {
		my $id = $class->_searchArtistId($leader);
		return (undef, "leader \"$leader\": Discogs search failed") unless defined $id;
		return (undef, "leader \"$leader\" not found on Discogs") unless $id;

		# stricter than for single artists: Discogs must know it's a person
		my $info = $class->getArtistInfo($id) || {};
		return (undef, "leader \"$leader\" (Discogs artist $id) not known as a person")
			unless $info->{loaded} && !$info->{group} && ($info->{realname} || $info->{member});

		my ($sort) = $class->_personSortName($leader, $id);
		return ($sort, "led by \"$leader\" (Discogs artist $id)");
	}

	return ($name, 'looks like a group or a single name') unless _maybePerson($name);

	my $id = $class->_searchArtistId(_cleanName($name));
	return (undef, 'Discogs search failed (' . ($lastStatus || 'no answer') . ')') unless defined $id;

	# Discogs doesn't know this exact name (often another spelling: "David Oistrach"):
	# the name looks like a person's, so sort it as such
	return (_lastFirst($name), 'not found on Discogs: sorted as a person') unless $id;

	return $class->_personSortName($name, $id);
} }

# "The Miles Davis Quintet" -> "Miles Davis"; "Jack DeJohnette's Special Edition" -> "Jack DeJohnette"
sub _leaderOf {
	my ($name) = @_;

	(my $n = $name) =~ s/^the\s+//i;

	my $leader;
	if ($n =~ /^(.+?)['\x{2019}]s\s+\S/) {
		$leader = $1;
	}
	else {
		# "Paul Butterfield Blues Band" -> "Paul Butterfield": drop the band words at the end
		my $words = qr/(?:trio|quartet|quintet|sextet|septet|octet|nonet|tentet|band|orchestra|ensemble|group|combo|all[- ]stars|stars|special|edition|new|big|blues|jazz|jug|string|brass|rhythm|swing|dixieland|rock|soul|funk|revue)/i;
		my $stripped = $n;
		1 while $stripped =~ s/\s+$words$//;
		$leader = $stripped if $stripped ne $n;
	}

	return unless $leader && _maybePerson($leader);
	return $leader;
}

# Discogs id of the artist with exactly this name: 0 if there's none, undef if the search failed
sub _searchArtistId { if (main::SCANNER) {
	my ($class, $name) = @_;

	my $cacheKey = 'artistsearch2_' . _nameKey($name);
	my $id = $class->cache->get($cacheKey);

	if (!defined $id) {
		my $result = $class->_syncGet('/database/search', { type => 'artist', q => $name, per_page => 10 });

		# don't cache failures (eg. network): try again next time
		return undef unless $result && ref $result->{results} eq 'ARRAY';

		# exact name only (case and accents don't matter) - Discogs adds a number to tell artists
		# of the same name apart: "John Smith (3)"
		my $wanted = _nameKey($name);
		my ($match) = grep {
			my $title = $_->{title} || '';
			$title =~ s/\s+\(\d+\)$//;
			_nameKey($title) eq $wanted;
		} @{ $result->{results} };

		$id = $match ? $match->{id} : 0;
		$class->cache->set($cacheKey, $id, RELEASE_TTL);
	}

	return $id;
} }

sub _primaryImage {
	my ($images) = @_;
	return unless $images && ref $images eq 'ARRAY' && @$images;
	my ($primary) = grep { ($_->{type} || '') eq 'primary' } @$images;
	$primary ||= $images->[0];
	return $primary->{uri};
}

# ---------------------------------------------------------------------------
# Asynchronous API - for use in the server
# ---------------------------------------------------------------------------

sub _asyncGet {
	my ($class, $path, $query, $cb) = @_;

	require Slim::Networking::SimpleAsyncHTTP;

	Slim::Networking::SimpleAsyncHTTP->new(
		sub {
			my $http = shift;
			my $result = eval { $json->decode($http->content) };
			$log->error("Invalid response from Discogs: $@") if $@;
			$cb->($result);
		},
		sub {
			my ($http, $error) = @_;
			$log->warn("Discogs request failed: " . ($error || ''));
			$cb->();
		},
		{ timeout => 30 },
	)->get(_url($path, $query), _headers());
}

sub getUsernameAsync {
	my ($class, $cb) = @_;

	if (my $username = $prefs->get('username')) {
		return $cb->($username);
	}

	$class->_asyncGet('/oauth/identity', undef, sub {
		my $identity = shift || {};
		$cb->($identity->{username});
	});
}

# read all pages of a list (one request per 100 items): $cb->(\@items), or $cb->() on failure
sub _getAllPagesAsync {
	my ($class, $path, $query, $key, $cb) = @_;

	my @items;
	my $getPage;

	$getPage = sub {
		my $page = shift;

		$class->_asyncGet($path, { %$query, page => $page, per_page => PER_PAGE }, sub {
			my $result = shift;

			if (!$result || ref $result ne 'HASH' || ref $result->{$key} ne 'ARRAY') {
				undef $getPage;
				return $cb->();
			}

			push @items, @{ $result->{$key} };
			my $pages = ($result->{pagination} && $result->{pagination}->{pages}) || 1;

			if ($page < $pages) {
				# stay below the Discogs rate limit
				Slim::Utils::Timers::setTimer(undef, time() + MIN_INTERVAL, sub { $getPage->($page + 1) });
				return;
			}

			undef $getPage;
			$cb->(\@items);
		});
	};

	$getPage->(1);
}

# read the whole collection (and wantlist) and return its fingerprint,
# to find out whether something changed since the last import
sub getCollectionStateAsync {
	my ($class, $cb) = @_;

	$class->getUsernameAsync(sub {
		my $username = shift || return $cb->();

		$class->_getAllPagesAsync(_collectionPath($username), { sort => 'added', sort_order => 'desc' }, 'releases', sub {
			my $releases = shift || return $cb->();

			return $cb->($class->collectionState($releases), $username) unless $prefs->get('importWantlist');

			Slim::Utils::Timers::setTimer(undef, time() + MIN_INTERVAL, sub {
				$class->_getAllPagesAsync(_wantlistPath($username), {}, 'wants', sub {
					my $wants = shift || return $cb->();
					$cb->($class->collectionState($releases, $wants), $username);
				});
			});
		});
	});
}

# ---------------------------------------------------------------------------
# Conversion of Discogs data into Lyrion track attributes
# ---------------------------------------------------------------------------

# "Prince (2)" -> "Prince", use "Artist Name Variation" if requested
sub cleanArtistName {
	my ($class, $name) = @_;
	return '' unless defined $name;
	$name =~ s/\s+\(\d+\)$//;
	$name =~ s/^\s+|\s+$//g;
	return $name;
}

sub _artistList {
	my ($class, $artists) = @_;
	return ([], [], []) unless $artists && ref $artists eq 'ARRAY';

	my (@names, @ids, @sorts, %seen);
	foreach (@$artists) {
		my $name = $class->cleanArtistName($_->{name});
		next if !$name || $seen{lc $name}++;
		push @names, $name;
		push @ids, $_->{id} ? 'discogs:artist:' . $_->{id} : undef;
		push @sorts, $class->artistSortName($name, $_->{id});
	}
	return (\@names, \@ids, \@sorts);
}

sub _isVarious {
	my ($names) = @_;
	return scalar(@$names) == 1 && $names->[0] =~ /^various( artists)?$/i;
}

# "4:35" / "1:02:03" -> seconds
sub parseDuration {
	my ($class, $duration) = @_;
	return unless $duration && $duration =~ /^[\d:]+$/;
	my $secs = 0;
	$secs = $secs * 60 + $_ for split /:/, $duration;
	return $secs || undef;
}

# work out the medium (disc/record) from a Discogs track position
#   A1, B2       -> record 1 (sides A/B), C1, D2 -> record 2, ...
#   1-3, CD2-4   -> disc 1 / disc 2
sub mediumFromPosition {
	my ($class, $position) = @_;
	return 1 unless defined $position && length $position;

	if ($position =~ /^(?:[A-Z]{2,3})?(\d+)[-.](\d+)/i) {
		return $1 || 1;
	}
	elsif ($position =~ /^([A-Z])\1?(?:\d|$|\.)/i) {
		# double letters like "AA" are usually the flip side of a single
		my $side = ord(uc $1) - ord('A');
		$side = 1 if $position =~ /^AA/i;
		return int($side / 2) + 1;
	}

	return 1;
}

sub _flattenTracklist {
	my ($tracklist) = @_;
	my @tracks;

	foreach my $track (@{ $tracklist || [] }) {
		my $type = $track->{type_} || 'track';

		if ($type eq 'track') {
			push @tracks, $track;
		}
		elsif ($type eq 'index') {
			if (defined $track->{position} && length $track->{position}) {
				push @tracks, $track;
			}
			else {
				push @tracks, map { { %$_, title => ($track->{title} ? "$track->{title}: " : '') . ($_->{title} || '') } } @{ $track->{sub_tracks} || [] };
			}
		}
		# "heading" entries are just section titles - skip them
	}

	return @tracks;
}

sub _formatInfo {
	my ($basic) = @_;

	my @formats = @{ $basic->{formats} || [] };
	my $main = @formats ? $formats[0]->{name} : '';

	my %descriptions = map { lc($_) => $_ } map { @{ $_->{descriptions} || [] } } @formats;

	my $releaseType;
	foreach (qw(Album EP Single Compilation Mini-Album Maxi-Single)) {
		if ($descriptions{lc $_}) {
			$releaseType = $_;
			last;
		}
	}
	$releaseType = 'EP' if $releaseType && $releaseType eq 'Mini-Album';
	$releaseType = 'Single' if $releaseType && $releaseType eq 'Maxi-Single';

	my $formatText = join(' + ', map {
		my $f = $_;
		join(', ', grep { $_ } ($f->{qty} && $f->{qty} > 1 ? "$f->{qty}×$f->{name}" : $f->{name}), @{ $f->{descriptions} || [] });
	} @formats);

	return ($main, $releaseType, $formatText, \%descriptions);
}

# Credit roles (Discogs "role" field: "Composed By, Lyrics By [Additional]"...)
use constant CONDUCTOR_ROLES => qr/^Conductor$/i;
use constant COMPOSER_ROLES  => qr/^(?:Composed By|Written-By|Music By|Composer)$/i;
use constant BAND_ROLES      => qr/^(?:Orchestra|Ensemble|Choir|Chorus)$/i;

sub _roles {
	my ($credit) = @_;
	return map { s/\s*\[.*?\]//gr =~ s/^\s+|\s+$//gr } split /,/, ($credit->{role} || '');
}

sub _hasRole {
	my ($credit, $regex) = @_;
	return scalar grep { $_ =~ $regex } _roles($credit);
}

sub _creditKey {
	my ($credit) = @_;
	return $credit->{id} ? "id:$credit->{id}" : 'name:' . lc(Plugins::DiscogsCollection::API->cleanArtistName($credit->{name}));
}

# Discogs data for custom tags, by field (see Plugins::DiscogsCollection::CTI for the tag names)
my %creditFields = (
	producer => qr/^(?:Co-)?Producer$/i,
	engineer => qr/Engineer$|^Recorded By$/i,
	mixer    => qr/^Mixed By$/i,
	lyricist => qr/^Lyrics By$/i,
	ensemble => qr/^(?:Orchestra|Ensemble|Choir|Chorus)$/i,
);

sub _customTagValues {
	my ($class, $releaseId, $basic, $details, $track, $i, $positions, $mainFormat, $item) = @_;

	my %values;
	my $add = sub {
		my ($field, @v) = @_;
		my %seen = map { lc($_) => 1 } @{ $values{$field} || [] };
		push @{ $values{$field} }, grep { defined $_ && $_ ne '' && $_ ne 'none' && !$seen{lc $_}++ } @v;
	};

	$add->(style      => @{ ($details && $details->{styles}) || $basic->{styles} || [] });
	$add->(url        => "https://www.discogs.com/release/$releaseId");
	$add->(release_id => $releaseId);

	my @labels = @{ ($details && $details->{labels}) || $basic->{labels} || [] };
	$add->(label      => map { $class->cleanArtistName($_->{name}) } @labels);
	$add->(catno      => map { $_->{catno} } @labels);
	$add->(label_link => map { "https://www.discogs.com/label/$_->{id}" } grep { $_->{id} } @labels);

	my @artists = grep { ($_->{name} || '') !~ /^various$/i } @{ ($details && $details->{artists}) || $basic->{artists} || [] };
	$add->(artist_name => map { $class->cleanArtistName($_->{name}) } @artists);
	$add->(artist_link => map { "https://www.discogs.com/artist/$_->{id}" } grep { $_->{id} } @artists);

	$add->(media => $mainFormat);
	$add->(wantlist => $item && $item->{_wantlist} ? 'Yes' : 'No');

	$add->(original_year => $item->{_originalYear}) if $item && $item->{_originalYear};

	# your data about this record in the collection: rating, folder, date added, custom fields
	if (my $collection = $item && $item->{_collection}) {
		$add->(rating     => $collection->{rating}) if $collection->{rating};
		$add->(folder     => @{ $collection->{folders} || [] });
		$add->(date_added => $collection->{date_added}) if $collection->{date_added};

		while (my ($key, $values) = each %{ $collection->{fields} || {} }) {
			$add->("cf_$key" => @$values);
		}
	}

	if ($details) {
		$add->(country => $details->{country});
		$add->(barcode => @{ $details->{barcodes} || [] });

		# "1979-11-30", "1979-00-00" -> "1979"
		if (my $released = $details->{released}) {
			$released =~ s/(?:-00)+$//;
			$add->(released => $released);
		}

		# credits for the whole release (possibly limited to some tracks) and for this track
		my @credits = (
			(grep { _appliesTo($_->{tracks}, $i, $positions) } @{ $details->{extraartists} || [] }),
			@{ $track->{extraartists} || [] },
		);

		foreach my $credit (@credits) {
			my @roles = _roles($credit);
			foreach my $field (keys %creditFields) {
				if (grep { $_ =~ $creditFields{$field} } @roles) {
					$add->($field => $class->cleanArtistName($credit->{name}));
				}
			}
		}
	}

	$add->(position => $track->{position}) if $track->{position};

	return \%values;
}

sub _differs {
	my ($names, $sorts) = @_;
	return grep { ($names->[$_] || '') ne ($sorts->[$_] || '') } 0..$#$names;
}

# Does a release credit apply to the track at index $i?
# $spec is Discogs' "tracks" field, eg. "A1 to A3, B2" - empty means all tracks
sub _appliesTo {
	my ($spec, $i, $positions) = @_;

	return 1 unless defined $spec && $spec =~ /\S/;

	my $position = lc($positions->[$i] || '');
	my %index;
	for (my $j = $#$positions; $j >= 0; $j--) {
		$index{ lc $positions->[$j] } = $j if length $positions->[$j];
	}

	foreach my $part (split /\s*,\s*/, $spec) {
		$part =~ s/^\s+|\s+$//g;

		if ($part =~ /^(.+?)\s+to\s+(.+)$/i) {
			my ($from, $to) = ($index{lc $1}, $index{lc $2});
			return 1 if defined $from && defined $to && $i >= $from && $i <= $to;
		}
		elsif (length $position && lc($part) eq $position) {
			return 1;
		}
	}

	return 0;
}

# Build the track attributes for one collection item
sub buildTracks {
	my ($class, $item, $details) = @_;

	my $basic = $item->{basic_information} || {};
	my $releaseId = $basic->{id} || $item->{id} || return [];

	my ($mainFormat, $releaseType, $formatText, $descriptions) = _formatInfo($basic);

	my $albumTitle = ($details && $details->{title}) || $basic->{title} || "Discogs #$releaseId";
	if (my $suffix = $prefs->get('titleSuffix')) {
		$suffix =~ s/\{format\}/$mainFormat/gi;
		$albumTitle .= $suffix =~ /^\s/ ? $suffix : " $suffix";
	}

	# a record you'd like to have, not one you own
	my $wanted = $item->{_wantlist} ? 1 : 0;
	if ($wanted && (my $suffix = $prefs->get('wantlistSuffix'))) {
		$albumTitle .= $suffix =~ /^\s/ ? $suffix : " $suffix";
	}

	my $releaseArtists = ($details && $details->{artists}) || $basic->{artists} || [];
	my @discogsGenres = @{ ($details && $details->{genres}) || $basic->{genres} || [] };

	# Classical music: Discogs often lists the composer among the release artists.
	# Keep the performers as album artists - the composer gets the COMPOSER role from the credits.
	if ($details && $prefs->get('separateComposers') && grep { /^Classical$/i } @discogsGenres) {
		my %composers = map { _creditKey($_) => 1 }
			grep { _hasRole($_, COMPOSER_ROLES) }
			(@{ $details->{extraartists} || [] }, map { @{ $_->{extraartists} || [] } } _flattenTracklist($details->{tracklist}));

		my @performers = grep { !$composers{ _creditKey($_) } } @$releaseArtists;
		$releaseArtists = \@performers if @performers;
	}

	my ($albumArtists, $albumArtistIds, $albumArtistSorts) = $class->_artistList($releaseArtists);
	my $isCompilation = _isVarious($albumArtists) ? 1 : 0;

	# Lyrion has no "style" tag: styles can be used as genres, and are always listed in the comment
	my @discogsStyles = @{ ($details && $details->{styles}) || $basic->{styles} || [] };

	my $genreMode = genreMode();
	my @genres = $genreMode eq 'styles' ? @discogsStyles
	           : $genreMode eq 'both'   ? (@discogsGenres, @discogsStyles)
	           : @discogsGenres;
	@genres = @discogsGenres unless @genres;

	my %seenGenre;
	@genres = grep { $_ && !$seenGenre{lc $_}++ } @genres;

	# year of this edition, and of the first release of the album (from its "master")
	my $pressingYear = ($details && $details->{year}) || $basic->{year};
	my $originalYear = $item->{_originalYear};
	my $year = ($prefs->get('originalYear') && $originalYear) ? $originalYear : $pressingYear;
	my $cover = ($details && $details->{cover}) || $basic->{cover_image} || $basic->{thumb};
	$cover = undef if $cover && $cover =~ /spacer\.gif/;

	my $timestamp = $item->{date_added} ? HTTP::Date::str2time($item->{date_added}) : undef;

	my $label = $basic->{labels} && $basic->{labels}->[0];
	my $comment = join(' · ', grep { $_ } $formatText,
		$label ? join(' – ', grep { $_ && $_ ne 'none' } $label->{name}, $label->{catno}) : '',
		@discogsStyles ? Slim::Utils::Strings::string('PLUGIN_DISCOGS_STYLE_LABEL') . ': ' . join(', ', @discogsStyles) : '',
		($pressingYear && $year && $pressingYear != $year) ? Slim::Utils::Strings::string('PLUGIN_DISCOGS_PRESSING_LABEL') . ": $pressingYear" : '',
		"discogs.com/release/$releaseId");

	my %album = (
		ALBUM        => $albumTitle,
		ALBUM_EXTID  => ($wanted ? 'discogs:want:' : 'discogs:album:') . $releaseId,
		YEAR         => $year || undef,
		GENRE        => @genres ? [ @genres ] : undef,
		COVER        => $cover,
		AUDIO        => 1,
		CONTENT_TYPE => 'dsc',
		TIMESTAMP    => $timestamp,
		COMMENT      => $comment,
		RELEASETYPE  => $releaseType,
	);

	if ($isCompilation) {
		$album{COMPILATION} = 1;
	}
	elsif (@$albumArtists) {
		$album{ALBUMARTIST} = [ @$albumArtists ];
		$album{ALBUMARTISTSORT} = [ @$albumArtistSorts ] if _differs($albumArtists, $albumArtistSorts);
	}

	my @discogsTracks = $details ? _flattenTracklist($details->{tracklist}) : ();

	# no tracklist available: one placeholder track for the whole album
	if (!@discogsTracks) {
		@discogsTracks = ({ position => '', title => $albumTitle });
	}

	# number the tracks per medium
	my %counter;
	my @mediums = map { $class->mediumFromPosition($_->{position}) } @discogsTracks;
	my %distinct = map { $_ => 1 } @mediums;
	my $mediumCount = scalar keys %distinct;

	# renumber mediums to be consecutive (eg. a release with only C/D sides)
	my %mediumMap;
	my $n = 0;
	$mediumMap{$_} = ++$n for sort { $a <=> $b } keys %distinct;

	# credits for the whole release (eg. the conductor), possibly limited to some tracks
	my @positions = map { $_->{position} || '' } @discogsTracks;
	my @releaseCredits = @{ ($details && $details->{extraartists}) || [] };

	my @tracks;
	for (my $i = 0; $i < @discogsTracks; $i++) {
		my $t = $discogsTracks[$i];
		my $disc = $mediumMap{ $mediums[$i] };
		my $trackNum = ++$counter{$disc};

		my $title = defined $t->{title} && length $t->{title} ? $t->{title} : 'Track ' . ($i + 1);
		if ($prefs->get('positionInTitle') && $t->{position}) {
			$title = "$t->{position}. $title";
		}

		my ($trackArtists, $trackArtistIds, $trackArtistSorts) = $class->_artistList($t->{artists});
		if (!@$trackArtists) {
			($trackArtists, $trackArtistIds, $trackArtistSorts) = ($albumArtists, $albumArtistIds, $albumArtistSorts);
		}

		# credits for this track: for the whole release (unless limited to other tracks) and for the track
		my @credits = (
			(grep { _appliesTo($_->{tracks}, $i, \@positions) } @releaseCredits),
			@{ $t->{extraartists} || [] },
		);

		my $url = URI_PREFIX . "release/$releaseId/" . ($i + 1) . '.dsc';

		my $attributes = {
			%album,
			url      => $url,
			EXTID    => $url,
			TITLE    => $title,
			TRACKNUM => $trackNum,
			SECS     => $class->parseDuration($t->{duration}),
		};

		if (@$trackArtists && !_isVarious($trackArtists)) {
			$attributes->{ARTIST} = [ @$trackArtists ];
			$attributes->{ARTISTSORT} = [ @$trackArtistSorts ] if _differs($trackArtists, $trackArtistSorts);
			$attributes->{ARTIST_EXTID} = [ @$trackArtistIds ] unless grep { !defined $_ } @$trackArtistIds;
		}
		elsif (@$albumArtists) {
			$attributes->{ARTIST} = [ @$albumArtists ];
			$attributes->{ARTISTSORT} = [ @$albumArtistSorts ] if _differs($albumArtists, $albumArtistSorts);
		}

		# roles from the credits
		foreach my $role (
			[ CONDUCTOR => CONDUCTOR_ROLES ],
			[ COMPOSER  => COMPOSER_ROLES ],
			[ BAND      => BAND_ROLES ],
		) {
			my ($tag, $regex) = @$role;
			my ($names, undef, $sorts) = $class->_artistList([ grep { _hasRole($_, $regex) } @credits ]);
			next unless @$names;

			$attributes->{$tag} = [ @$names ];
			$attributes->{$tag . 'SORT'} = [ @$sorts ] if $tag ne 'BAND' && _differs($names, $sorts);
		}

		if ($mediumCount > 1) {
			$attributes->{DISC}  = $disc;
			$attributes->{DISCC} = $mediumCount;
		}

		# don't pass undefined values
		delete $attributes->{$_} for grep { !defined $attributes->{$_} } keys %$attributes;

		# extra data for the Custom Tag Importer integration - removed before the track is stored
		$attributes->{_customTags} = $class->_customTagValues($releaseId, $basic, $details, $t, $i, \@positions, $mainFormat, $item);

		push @tracks, $attributes;
	}

	return \@tracks;
}

1;
