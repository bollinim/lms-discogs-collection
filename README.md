# Discogs Collection for Lyrion Music Server

Bring your physical record collection into your [Lyrion Music Server](https://lyrion.org) (formerly Logitech Media Server) library.

This plugin imports the releases of your [Discogs](https://www.discogs.com) collection as **virtual albums**: they show up next to your digital music with cover art, artists, year, genres, styles, label, format and the full tracklist. You can browse your vinyl, CDs and cassettes the same way you browse your files, and see at a glance which records you also own in digital form or can stream.

The imported albums are **not playable**, because they are physical media. If you try to play one, Lyrion shows a short message explaining that the album is in your Discogs collection.

---

## Features

- Imports your whole Discogs collection, or a single collection folder.
- Full tracklists, with vinyl sides mapped to discs (A/B → disc 1, C/D → disc 2, …) and correct track numbering per disc.
- Cover art, year, label, catalogue number and format (e.g. `2×Vinyl, LP, Album`).
- Discogs **genres** and/or **styles** imported as Lyrion genres (multiple genres per album).
- **Album artist / track artist** handling, including *Various Artists* compilations with per-track artists.
- **Conductor** credits (`CONDUCTOR`), also when Discogs limits a credit to some tracks (e.g. `C1 to D1a`).
- **Sort names** (`ARTISTSORT`, `ALBUMARTISTSORT`, `CONDUCTORSORT`): people are sorted by last name ("Davis, Miles", "Beethoven, Ludwig van"), groups are left alone ("Pink Floyd").
- Discogs name disambiguation suffixes are removed ("Prince (2)" → "Prince").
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
| **Tracklists** | Import the full tracklist of each release. If disabled, each album gets a single placeholder track, which makes the import much faster. |
| **Track position** | Optionally keep the Discogs position in the track title (e.g. `B2. Title`). |
| **Genre** | *Discogs genres only*, *Discogs styles only*, or *Genres and styles*. |
| **Artist sorting** | Sort people by last name (fills `ARTISTSORT`, `ALBUMARTISTSORT` and `CONDUCTORSORT`). |
| **Album title suffix** | Optional text appended to every album title. `{format}` is replaced by the main format, e.g. `[{format}]` → `[Vinyl]`. |
| **Import collection now** | Starts an import right away. Progress is shown in **Settings → Information**. |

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
| Credits with role *Conductor* | `CONDUCTOR` (+ `CONDUCTORSORT`) |
| Year | `YEAR` |
| Genres / styles | `GENRE` (multiple values, see settings) |
| Format descriptions *Album, EP, Single, Compilation* | `RELEASETYPE` |
| Track position `A1`, `B2`, `C1`, `1-3`, `CD2-4` | `DISC`, `DISCC`, `TRACKNUM` |
| Track duration | `SECS` |
| Primary image | Cover art |
| Date added to the collection | Date added (*New Music*) |
| Format, label, catalogue number, styles, release link | `COMMENT`, e.g. `2×Vinyl, LP, Album · Harvest – SHDW 411 · Style: Prog Rock · discogs.com/release/…` |

Tracks use the content type **`dsc`** and URLs of the form `discogs://release/<release id>/<n>.dsc`.

**About sort names:** Discogs has no sort names, so they are derived. An artist is treated as a person when Discogs lists a real name or group memberships and no members. Groups, names with `&`/`and`, and stage names starting with *The*, *DJ*, *MC*, … are never inverted. Suffixes like *Jr.* are kept with the last name ("Davis Jr., Sammy").

---

## Virtual libraries

The imported tracks are easy to select in virtual libraries or custom searches:

| Goal | Criteria |
|---|---|
| Everything imported from Discogs | content type / file type = `dsc` (or URL starts with `discogs://`) |
| Vinyl only | content type = `dsc` **and** comment contains `Vinyl` |
| 7" singles | content type = `dsc` **and** comment contains `7"` |
| CDs / cassettes in the collection | content type = `dsc` **and** comment contains `CD` / `Cassette` |
| Playable music only | content type ≠ `dsc` |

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

Release and artist data are cached locally (releases for 6 months, artists for 1 year). So:

- **The first import is slow:** roughly 1 second per record, plus 1 second per artist when sorting is enabled. A collection of 1,000 records takes about 20–30 minutes.
- **Later imports are fast:** only new records are fetched.

Lyrion checks for changes in your collection periodically: number of records, latest addition and plugin settings. It starts an import only when something changed. If the import fails (network error, invalid token, …), the library is left untouched.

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
