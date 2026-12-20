# Discogs Collection for Lyrion Music Server

Bring your physical record collection into your [Lyrion Music Server](https://lyrion.org) (formerly Logitech Media Server) library.

This plugin imports the releases of your [Discogs](https://www.discogs.com) collection as **virtual albums**: they show up next to your digital music with cover art, artists, year, genres, styles, label, format and the full tracklist. You can browse your vinyl, CDs and cassettes the same way you browse your files, and see at a glance which records you also own in digital form or can stream.

The imported albums are **not playable**, because they are physical media. If you try to play one, Lyrion shows a short message explaining that the album is in your Discogs collection.

---

## Features

- Imports your whole Discogs collection, or a single collection folder.
- Optionally gives **TIDAL and Discogs albums your genre** for the same artist (from your files, or from albums you've already classified); Discogs records keep their Discogs genres too.
- **Search on TIDAL** in the album and track info (with the TIDAL plugin), without the title suffixes - to listen to a record you own or want.
- Optionally imports your **wantlist** too, clearly marked (`[Wantlist]` title suffix, `DISCOGS_WANTLIST` tag), so you can browse the records you're looking for next to the ones you own - or leave them out with a virtual library.
- Full tracklists, with vinyl sides mapped to discs (A/B → disc 1, C/D → disc 2, …) and correct track numbering per disc.
- Cover art, year, label, catalogue number and format (e.g. `2×Vinyl, LP, Album`).
- Discogs **genres** and/or **styles** imported as Lyrion genres (multiple genres per album).
- **Album artist / track artist** handling, including *Various Artists* compilations with per-track artists.
- **Composer**, **conductor** and **orchestra** credits (`COMPOSER`, `CONDUCTOR`, `BAND`), also when Discogs limits a credit to some tracks (e.g. `C1 to D1a`).
- **Classical music**: the composer is not used as album artist, the performers are.
- **Sort names** (`ARTISTSORT`, `ALBUMARTISTSORT`, `CONDUCTORSORT`): people are sorted by last name ("Davis, Miles", "Beethoven, Ludwig van"), groups are left alone ("Pink Floyd").
- Optionally, **sort names for the artists of other services** (TIDAL…) that are neither in your files nor in your Discogs collection: they're looked up on Discogs after each scan. Plus a list of exceptions for the artists Discogs gets wrong.
- Discogs name disambiguation suffixes are removed ("Prince (2)" → "Prince").
- **Your collection data** (rating, folder, media and sleeve condition, notes, any custom field) as custom tags, e.g. for a "Mint records" or "5 stars" virtual library.
- **Custom Tag Importer** integration: the Discogs albums get the custom tags you use for your files (`STYLE`, `WWW`, `LABEL`, `CATALOGNUMBER`, `COUNTRY`, `PRODUCER`…), with the tag names of the Discogs script for Mp3tag.
- **Original year**: albums are listed under the year of their first release, not the year of the reissue you own.
- **Album versions**: the album info lists the other versions of an album - vinyl, files, remasters, TIDAL… - ready to play.
- **Clickable links** in the track and album info (Discogs release page, and any web address stored by Custom Tag Importer, also for your files).
- Optional album title suffix (e.g. `[{format}]` → "The Wall [Vinyl]") to tell physical copies apart from your digital albums.
- **Incremental updates**: Lyrion checks your collection regularly. Only new records are downloaded, and records you removed from Discogs disappear from the library.
- Respects the Discogs API rate limit, and caches release data locally.
- Coexists with other online library integrations such as TIDAL, Qobuz, Deezer or Spotty.
- User interface in English and Italian.

---

## Requirements

- Lyrion Music Server **8.0 or later**. Developed and tested on 9.1 and 9.2.
- The built-in **Online Music Library Integration** plugin must be enabled (Settings → Manage Plugins).
- A Discogs account and a **personal access token**.

---

## Installation

The plugin is not (yet) in the official plugin repository, so it has to be installed manually.

> ⚠️ **Do not put it in `.../cache/InstalledPlugins/Plugins/`.** That folder belongs to the Extensions Manager: plugins found there that weren't installed from the repository are scheduled for removal, and their folder is **deleted** on restart.

1. Download `DiscogsCollection-<version>.zip` from the [Releases](https://github.com/bollinim/lms-discogs-collection/releases) page, or clone this repository.
2. Copy the `DiscogsCollection` folder into Lyrion's folder for manually installed plugins. Look up **Settings → Information → Plugin Folders** in the Lyrion web interface and use the folder that is *not* `InstalledPlugins`. Typical locations:

   | Installation | Folder |
   |---|---|
   | Docker (`lmscommunity/lyrionmusicserver`) | `/config/cache/Plugins/` |
   | Debian / Ubuntu / Raspberry Pi OS package | `/usr/share/squeezeboxserver/Plugins/` |
   | RedHat / Fedora package | `/usr/share/lyrionmusicserver/Plugins/` |

   After copying, `.../Plugins/DiscogsCollection/install.xml` must exist.
3. Make sure the files are readable by the user Lyrion runs as.
4. Restart Lyrion.

### Docker

The folder for manual plugins is `/config/cache/Plugins`.

- If you map the whole `/config` folder to a folder on the host, copy the plugin to `<host config folder>/cache/Plugins/DiscogsCollection`.
- If you only map part of `/config` (e.g. only `/config/prefs`), **mount the plugin folder as its own volume**. Otherwise it is lost when the container is recreated:

  ```yaml
  volumes:
    - ./plugins/DiscogsCollection:/config/cache/Plugins/DiscogsCollection:ro
  ```

  On Synology (Docker / Container Manager), add the same mapping in the container's **Volume** settings and tick *Read-only*.

> **Tip:** also map `/config/cache` to the host if you can. Otherwise the library database and the plugin's cache are rebuilt from scratch every time the container is recreated, and the first import is the slow one (see [Rate limits](#rate-limits-and-caching)).

### Trying it out safely

You can test the plugin on a second Lyrion container without touching your main server. Create it from the same image with:

- an empty settings folder,
- different host ports (e.g. `9001 → 9000`, `9091 → 9090`),
- **no** mapping for port `3483`, so your players stay connected to the main server.

---

## Configuration

### 1. Create a Discogs token

On discogs.com go to **Settings → Developers** and click **Generate new token** in the *Personal access tokens* section.

You do **not** need the *consumer key / consumer secret* of an OAuth application: the personal token is enough. Keep the token private, as it gives access to your Discogs account. You can revoke it on the same page at any time.

### 2. Plugin settings

In Lyrion: **Settings → Plugins → Discogs Collection** (or the plugin's settings link in *Manage Plugins*).

| Setting | Description |
|---|---|
| **Personal access token** | The token created above. Required. |
| **Discogs username** | Optional. Empty = the owner of the token. Enter another user's name to import their *public* collection. |
| **Collection folder** | `0` = all folders. To import a single folder, enter its numeric ID (the number in the folder's URL on discogs.com). |
| **Other services' artists** | Sort names ("Cooder, Ry") also for the artists of other services (TIDAL…) that don't have one yet - also when they appear in your files without sort tags (e.g. only as composer). After each scan they're looked up on Discogs by name (exact match only); people get "Last, First", bands led by someone are sorted by the leader ("The Miles Davis Quintet" -> "Davis, Miles"), groups and unknown artists are left alone. Artists you follow without albums in the library are included. Results are cached for 6 months, so only new artists are looked up. Artists that already have a sort name are never touched. |
| **Sort name exceptions** | One per line, `Name = Sort name` (e.g. `Prince = Prince`), for the artists Discogs gets wrong. Applies to every artist - your files, your Discogs collection and the other services - after each scan, and takes precedence over tags and Discogs. Names are matched ignoring case and accents. |
| **Wantlist** | Also import the records of your wantlist (records you already own are skipped). Their album title gets a suffix (default `[Wantlist]`) and the custom tag `DISCOGS_WANTLIST` is `Yes` for them, `No` for your collection. See [Wantlist](#wantlist). |
| **Tracklists** | Import the full tracklist of each release. If disabled, each album gets a single placeholder track, which makes the import much faster. |
| **Track position** | Optionally keep the Discogs position in the track title (e.g. `B2. Title`). |
| **Genre** | *Discogs genres only*, *Discogs styles only*, or *Genres and styles*. |
| **Year** | Use the year of the first release of the album (Discogs "master release") instead of the pressing year. |
| **Composers and performers** | For classical releases, don't use the composer as album artist (see [How Discogs data is mapped](#how-discogs-data-is-mapped)). |
| **Artist sorting** | Sort people by last name (fills `ARTISTSORT`, `ALBUMARTISTSORT` and `CONDUCTORSORT`). |
| **Album versions** | Show the other versions of an album in the album info (see [Album versions](#album-versions)). |
| **Links** | Show web addresses as clickable links in the track and album info (see [Clickable links](#clickable-links)). |
| **Custom Tag Importer** | Additional tag names for the Discogs styles (default `STYLE`) and the address of the release page (default `WWW`). All other tags follow the list configured in Custom Tag Importer (see below). |
| **Album title suffix** | Optional text appended to every album title. `{format}` is replaced by the main format, e.g. `[{format}]` → `[Vinyl]`. |
| **Import collection now** | Starts an import right away. Progress is shown in **Settings → Information**. |
| **Download all data again** | Clears the cached details of releases, masters and artists and imports everything again, e.g. after corrections on Discogs. As slow as the first import. |

Changing a setting that affects the import triggers a new import.

### 3. Online Music Library Integration

In the settings of the **Online Music Library Integration** plugin, make sure *Discogs Collection* is ticked.

---

## How Discogs data is mapped

| Discogs | Lyrion |
|---|---|
| Release title | `ALBUM` (+ optional suffix) |
| Release artists | `ALBUMARTIST` (+ `ALBUMARTISTSORT`) |
| "Various" release artist | `COMPILATION = 1` |
| Track artists (if any, otherwise release artists) | `ARTIST` / track artist (+ `ARTISTSORT`) |
| Credits with role *Composed By*, *Written-By*, *Music By* | `COMPOSER` (+ `COMPOSERSORT`) |
| Credits with role *Conductor* | `CONDUCTOR` (+ `CONDUCTORSORT`) |
| Credits with role *Orchestra*, *Ensemble*, *Choir*, *Chorus* | `BAND` |
| Year of the first release (master), or of the pressing | `YEAR` (pressing year in the comment when different) |
| Genres / styles | `GENRE` (multiple values, see settings) |
| Format descriptions *Album, EP, Single, Compilation* | `RELEASETYPE` |
| Track position `A1`, `B2`, `C1`, `1-3`, `CD2-4` | `DISC`, `DISCC`, `TRACKNUM` |
| Track duration | `SECS` |
| Primary image | Cover art |
| Date added to the collection | Date added (*New Music*) |
| Format, label, catalogue number, styles, release link | `COMMENT`, e.g. `2×Vinyl, LP, Album · Harvest – SHDW 411 · Style: Prog Rock · discogs.com/release/…` |

Tracks use the content type **`dsc`** and URLs of the form `discogs://release/<release id>/<n>.dsc`.

**About classical releases:** Discogs often lists the composer, the conductor and the orchestra all as main artists of a classical release (e.g. *Beethoven – Karajan, Berliner Philharmoniker*). For releases with the genre *Classical*, artists credited as composers are left out of the album artists: the album artist is the performers (*Karajan, Berliner Philharmoniker*), Beethoven gets the `COMPOSER` role. If Discogs lists only the composer, he stays album artist, so the album doesn't end up under *No Artist*. Outside classical music nobody is removed: a songwriter credited as *Written-By* who is also the main artist stays album artist.

**About sort names:** Discogs has no sort names, so they are derived. An artist is treated as a person when Discogs lists a real name or group memberships and no members. Groups, names with `&`/`and`, and stage names starting with *The*, *DJ*, *MC*, … are never inverted. Suffixes like *Jr.* are kept with the last name ("Davis Jr., Sammy").

---

## Custom Tag Importer

[Custom Tag Importer](https://github.com/AF-1/lms-customtagimporter) (CTI) makes extra tags of your music files available in Lyrion, e.g. `STYLE` or `WWW`, for track info, browse menus, filters and other plugins.

CTI reads tags from files, so it can't see the Discogs albums. This plugin fills them in instead: for **every tag in CTI's list of custom tags** for which Discogs has data, the Discogs albums get a value, just like your files. The names follow the Discogs script for Mp3tag, so files tagged with it and Discogs albums end up under the same tags.

| Tag names | Discogs data |
|---|---|
| `STYLE`, `STYLES` | Discogs styles, one value each |
| `WWW`, `URL_DISCOGS_RELEASE_SITE` | Release page, e.g. `https://www.discogs.com/release/1234` |
| `DISCOGS_RELEASE_ID` | Release ID |
| `LABEL`, `DISCOGS_LABEL`, `PUBLISHER`, `ORGANIZATION` | Label(s) |
| `CATALOGNUMBER`, `CATALOG #`, `CATALOGID`, `DISCOGS_CATALOG` | Catalogue number(s) |
| `DISCOGS_LABEL_LINK` | Label page(s) on Discogs |
| `DISCOGS_ARTIST_NAME` | Release artist(s), without Discogs suffixes |
| `DISCOGS_ARTIST_LINK` | Artist page(s) on Discogs |
| `COUNTRY`, `RELEASECOUNTRY`, `DISCOGS_COUNTRY` | Country of release |
| `DISCOGS_DATE`, `DISCOGS_RELEASED` | Release date, e.g. `1979-11-30` or `1979` |
| `MEDIA`, `MEDIATYPE` | Main format, e.g. `Vinyl` |
| `BARCODE`, `UPC` | Barcode(s) |
| `PRODUCER` | Producer / co-producer credits |
| `ENGINEER` | Engineer and *Recorded By* credits |
| `MIXER` | *Mixed By* credits |
| `LYRICIST` | *Lyrics By* credits |
| `ENSEMBLE` | Orchestra, ensemble, choir |
| `DISCOGS_ORIGINAL_TRACK_NUMBER` | Discogs track position, e.g. `B2` |
| `ORIGINALYEAR`, `ORIGINAL YEAR`, `ORIGINALDATE`, `ORIGDATE` | Year of the first release of the album |
| `DISCOGS_DIGITAL` | Where the album is available digitally ("Library", "TIDAL"…) or "No" |
| `DISCOGS_RATING` | Your rating of the record on Discogs, 1–5 |
| `DISCOGS_FOLDER` | The collection folder(s) the record is in |
| `DISCOGS_DATE_ADDED` | When you added it to the collection, e.g. `2024-05-01` |
| `DISCOGS_WANTLIST` | `Yes` for records of the wantlist, `No` for your collection |
| `DISCOGS_OWNED` | On your **digital** albums (files, TIDAL…) that you also own as a record in your collection: the format of your copy (`Vinyl`, `CD`…) |
| `DISCOGS_<FIELD NAME>` | Any custom field of your collection, named in capitals with `_` for spaces: `DISCOGS_MEDIA_CONDITION`, `DISCOGS_SLEEVE_CONDITION`, `DISCOGS_NOTES`… |

Wantlist records get their rating, date added and notes in `DISCOGS_RATING`, `DISCOGS_DATE_ADDED` and `DISCOGS_NOTES`.

Your collection data (rating, folders, custom fields) is only visible to the owner of the collection: it is imported when the token belongs to the collection's owner.

Credits limited to some tracks on Discogs (e.g. *Producer – A1 to A3*) are applied to those tracks only. In the plugin settings you can add your own names for the styles and the release page address.

How it works: CTI rebuilds its table from scratch on every scan. The plugin keeps the Discogs data in its own table (`discogscollection_tags`) and copies it into CTI's table again after each CTI scan, both after library scans and after manual CTI rescans. When you add or remove tags in CTI's list, a CTI rescan is enough: no new Discogs import is needed.

---

## Album versions

Lyrion has no way to stack the versions of an album, like Roon does: each edition is a separate album. The plugin links them instead. Versions are albums with the **same title and a common artist**, among the Discogs albums, your own files and albums of online services added to the library (TIDAL, Qobuz, Deezer, Spotify favourites). Edition notes like "(2011 Remaster)" or "[Deluxe Edition]" and the plugin's own title suffix are ignored.

The album info of each version lists the others, ready to browse and play:

| Album | Shows |
|---|---|
| Discogs album | *Digital version (Library): The Wall (2011 Remaster)* |
| Digital album | *In your Discogs collection: The Wall* and *Other version (TIDAL): The Wall* |

With Custom Tag Importer, add `DISCOGS_DIGITAL` to its list of custom tags: Discogs albums get "Library", "TIDAL"… or "No". A virtual library on `DISCOGS_DIGITAL` = "No" lists the records you still have to digitise. The tag is updated after every library scan, so it follows the changes in your library.

---

## Clickable links

Custom Tag Importer shows web addresses as plain text. With **Links** enabled (default), the plugin adds them as clickable links to the track and album info:

- every value starting with `http` stored by Custom Tag Importer for the track (or, in the album info, for its tracks): `WWW`, `URL_DISCOGS_RELEASE_SITE`, `DISCOGS_ARTIST_LINK`… This works for your own files too;
- the label is the display name configured in Custom Tag Importer's *Displayed Tag Info*; if the same address is in several tags, the one with a display name wins;
- without Custom Tag Importer, Discogs albums get a "Discogs" link to their release page.

Links open in the browser in Material and in the web interface; some apps (e.g. iPeng) show them as plain text. To avoid seeing an address twice, untick *Display on Song Details page* for these tags in Custom Tag Importer.

---

## Wantlist

With **Wantlist** enabled in the settings, the records of your Discogs wantlist are imported like those of your collection (tracklist, credits, cover, custom tags…), with three differences:

- the album title gets the wantlist suffix, e.g. "Kind Of Blue [Wantlist]" (setting *Album title suffix for the wantlist*; empty = no suffix);
- the custom tag `DISCOGS_WANTLIST` is `Yes` (and `No` for the records you own);
- in the album info, other versions are listed as "In your Discogs wantlist".

Records that are both in your collection and in your wantlist are imported once, as part of the collection. When you buy a record and add it to your collection, the next import turns the wantlist album into a collection album; when you remove it from the wantlist, it disappears from the library. The hourly check reads the wantlist too, so changes are picked up automatically.

To keep the wantlist out of your normal browsing, create a virtual library without it (see below).

With the [Virtual Library Creator](https://github.com/AF-1/lms-virtuallibrarycreator) plugin and `DISCOGS_WANTLIST` in Custom Tag Importer's list of tags, there are two ways:

- **Exclude by value**: in your virtual library, *exclude* custom tag `DISCOGS_WANTLIST` = `Yes`. Simplest if you don't need a separate wantlist library. (Exclude `Yes`, not `No`: excluding `No` would hide your collection.)
- **Exclude a virtual library**: create a virtual library **Wantlist** (custom tag `DISCOGS_WANTLIST` = `Yes`) and exclude it in your other virtual libraries (e.g. *Vinyl only*, *Everything*). You also get the wantlist as a library of its own - handy in a record shop.

## Virtual libraries

The imported tracks are easy to select in virtual libraries or custom searches:

| Goal | Criteria |
|---|---|
| Everything imported from Discogs | content type / file type = `dsc` (or URL starts with `discogs://`) |
| Vinyl only | content type = `dsc` **and** comment contains `Vinyl` |
| 7" singles | content type = `dsc` **and** comment contains `7"` |
| CDs / cassettes in the collection | content type = `dsc` **and** comment contains `CD` / `Cassette` |
| Playable music only | content type ≠ `dsc` |
| My collection, without the wantlist | content type = `dsc` **and** album title doesn't contain `[Wantlist]` |
| Digital albums I also own on vinyl | with Custom Tag Importer: `DISCOGS_OWNED` = `Vinyl` (needs `DISCOGS_OWNED` in its list of tags) |
| Wantlist only | album title contains `[Wantlist]` (or, with Custom Tag Importer, `DISCOGS_WANTLIST` = `Yes`) |
| Everything except the wantlist | album title doesn't contain `[Wantlist]` |

SQL example (vinyl only):

```sql
SELECT tracks.id FROM tracks
WHERE tracks.content_type = 'dsc'
  AND tracks.id IN (SELECT track FROM comments WHERE value LIKE '%Vinyl%')
```

---

## Rate limits and caching

Discogs allows **60 authenticated requests per minute**. The plugin stays below that limit and backs off automatically if Discogs asks it to slow down.

- Reading the collection takes one request per 100 records.
- Tracklists and credits take one request per release.
- Artist sorting takes one request per artist.
- The original year takes one request per album (its "master release").

Release, master and artist data are cached locally (releases for 6 months, masters and artists for 1 year; releases removed from Discogs are remembered for 30 days). **Download all data again** in the settings clears the cache. So:

- **The first import is slow:** roughly 1 second per record, plus 1 second per artist when sorting is enabled. A collection of 1,000 records takes about 20–30 minutes.
- **Later imports are fast:** only new records are fetched.

Lyrion checks for changes in your collection every hour: the plugin reads the collection list (one request per 100 records) and compares records, ratings, folders, notes and plugin settings with the last import. It starts an import only when something changed. If the import fails (network error, invalid token, …), the library is left untouched.

---

## Coexistence with streaming services

The plugin uses its own URLs and IDs. It never touches tracks imported by other services (TIDAL, Qobuz, …), and they don't touch its tracks.

Artists are shared, so an artist's page shows both the albums you stream and the records on your shelf. If the same album exists in both, consider setting an album title suffix (e.g. `[{format}]`) so the two versions stay clearly separate.

---

## Known limitations

- The imported albums are not playable (by design).
- Lyrion has no *style* tag: styles are imported as genres (optional) and listed in the comment.
- Sort names are a heuristic (see above): a few stage names of solo artists may end up inverted. Disable *Artist sorting* if this bothers you.
- Saving the settings should start an import automatically. If it doesn't, use **Import collection now**, or wait for the next periodic check.
- When upgrading from 1.0.x, the first import downloads every release again, to read the credits.

### Upgrading from 1.0 / 1.1 (plugin folder `Discogs`)

Since 1.2.0 the plugin folder is called `DiscogsCollection`. Settings, token, cache and imported albums are kept. Stop Lyrion, **remove the old `Discogs` folder** (or its Docker volume mapping), install the new `DiscogsCollection` folder and start Lyrion again. Don't keep both: two copies would import the same collection twice.

---

## Troubleshooting

- **The plugin doesn't appear in *Manage Plugins*:** check the path (`<plugin folder>/DiscogsCollection/install.xml`, see [Installation](#installation)) and the file permissions, then restart Lyrion.
- **The plugin folder disappeared after a restart:** it was in `InstalledPlugins`, which is managed by Lyrion (see the warning under [Installation](#installation)). Move it to the manual plugin folder.
- **Nothing is imported:** check that *Online Music Library Integration* is enabled, that *Discogs Collection* is ticked there, and that the token is correct.
- **Logs:** in **Settings → Advanced → Logging**, set `plugin.discogs` to *Debug*. Then look at `server.log` and `scanner.log`, or `docker logs <container>`. Lines mentioning *Discogs* show what was requested and imported.

---

## Uninstalling

1. Delete the `DiscogsCollection` plugin folder (or remove the volume mapping) and restart Lyrion.
2. Run **Settings → Basic Settings → Clear library and rescan everything** to remove the imported albums from the library.

---

## Development

Repository layout:

```
lms-discogs-collection/
├── DiscogsCollection/        the plugin (this folder is what goes into the zip)
│   ├── install.xml
│   ├── Plugin.pm             server side: settings, protocol handler, update checks
│   ├── Importer.pm           runs in the scanner, stores albums via Slim::Plugin::OnlineLibraryBase
│   ├── API.pm                Discogs API (sync in the scanner, async in the server) and the Discogs → Lyrion mapping
│   ├── ProtocolHandler.pm    discogs:// URLs (metadata, "not playable" message)
│   ├── CTI.pm                Custom Tag Importer integration
│   ├── Links.pm              clickable links and digital versions in track and album info
│   ├── Match.pm              finds the versions of an album
│   ├── Settings.pm           settings page handler
│   ├── HTML/                 settings page and icon
│   ├── strings.txt           translations (EN, IT)
│   └── custom-types.conf     the "dsc" content type
├── repo.xml                  plugin repository file for Lyrion's plugin catalogue
├── CHANGELOG.md
└── .github/workflows/release.yml
```

For testing against a mock server, the hidden preference `apiUrl` (in `prefs/plugin/discogs.prefs`) overrides the Discogs API base URL.

### Branches and releases

The repository follows **git flow**: development happens on `develop` (feature branches are merged there), `master` only contains released versions.

1. Start a release branch from `develop` (e.g. `release/1.3.0`), update `<version>` in `DiscogsCollection/install.xml` and add a section to `CHANGELOG.md`.
2. Finish the release: merge it into `master` (and back into `develop`) and tag it `v1.3.0` on `master`.
3. Push `master`, `develop` and the tag: `git push origin master develop --tags`.
4. The *Release* workflow then:
   - refuses tags that are not on `master`, or that don't match the version in `install.xml`;
   - builds `DiscogsCollection-<version>.zip` and publishes the GitHub release, with the changelog section as release notes;
   - updates `repo.xml` (version, download URL, SHA1) with a commit on `master`.

Lyrion's plugin catalogue reads `repo.xml` from `master`: `https://raw.githubusercontent.com/bollinim/lms-discogs-collection/master/repo.xml`.

Translations and pull requests are welcome.

---

## Authors

- **Michele Bollini** ([@bollinim](https://github.com/bollinim))
- **Claude** (Anthropic)

## License

Copyright © 2026 Michele Bollini, Claude.

This program is free software; you can redistribute it and/or modify it under the terms of the **GNU General Public License, version 2**, as published by the Free Software Foundation. See [LICENSE](LICENSE).

This program is distributed in the hope that it will be useful, but **without any warranty**; without even the implied warranty of merchantability or fitness for a particular purpose.

---

## Disclaimer

This plugin uses the Discogs API but is not affiliated with, sponsored or endorsed by Discogs. Discogs is a trademark of its respective owner.
