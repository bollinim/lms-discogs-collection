# Changelog

## [1.13.3] - 2026-12-25

- Fixed: since 1.10.5 the Discogs import wrote a diagnostic text ("Discogs artist 12345", "Looks like a group or a single name"…) as the sort name of the artists of your Discogs collection, so they were listed in random order. The sort names are computed correctly again, and the wrong ones are repaired at the next import.

## [1.13.2] - 2026-12-23

- Your genres for TIDAL albums: the TIDAL plugin gives all its tracks the genre "TIDAL", so its albums counted as already classified and got nothing. "TIDAL" (and the names of the other services) no longer counts as a genre: those albums now get yours next to it. It isn't used as anybody's favourite genre either.

## [1.13.1] - 2026-12-21

- Your genres for Discogs records: a record counted as already classified when it had a Discogs genre or style that your files also use (eg. "Jazz", "Rock", "Modal"), so many records got nothing. Now only genres that aren't the record's Discogs genres or styles count as yours.

## [1.13.0] - 2026-12-20

- New Custom Tag Importer tag `DISCOGS_OWNED`: set on your digital albums (files and TIDAL) that you also own as a record in your Discogs collection (not the wantlist), with the format of your copy ("Vinyl", "CD"…). Use it for a virtual library "Records I own" of your digital albums, eg. with Virtual Library Creator: custom tag `DISCOGS_OWNED` = `Vinyl`.

## [1.12.0] - 2026-12-20

- Your genres for TIDAL and Discogs albums (setting *Your genres for TIDAL and Discogs albums*): after each scan, online albums without a genre, and Discogs records without any of your genres, get the genre you use most for the same artist - taken from your music files, from the online albums and from the records you've already classified (only your genres, not the Discogs ones). Classifying one album of an artist by hand is enough for the others. Discogs records keep their Discogs genres. The settings page shows how many albums got a genre and how many are still without.

## [1.11.3] - 2026-12-20

- Names with accents (Capuçon, Grimaud, Strønen…) were searched on Discogs with garbled characters, so they were never found - and showed garbled in the report. Fixed.
- Artists not found on Discogs (often a different spelling: "David Oistrach") are sorted as people when their name looks like a person's.
- More names recognised as groups (Chamber, Solisten, Chorknaben, Kapelle, Radio, Opera…); notes in brackets ("George Caird (oboe)") and "S.J." are handled.
- Bands led by someone: band words at the end are removed one by one ("The Paul Butterfield Blues Band" -> "Butterfield, Paul").
- The report no longer lists artists whose name is already right as it is ("Lang Lang").

## [1.11.2] - 2026-12-20

- Settings page: *Artists left unsorted* lists, after each scan, the artists of other services that were left as they are and why (not found on Discogs, group…), and for your exceptions what the automatic sorting would do. No need to enable the log.

## [1.11.1] - 2026-12-20

- Artists you follow on TIDAL that are also known to Discogs are sorted too (they were skipped since 1.10.5).

## [1.11.0] - 2026-12-20

- "Search on TIDAL" in the album and track info of Discogs albums (when the TIDAL plugin is installed): searches TIDAL with the album artists and the title without the suffixes this plugin adds ("[Vinyl]", "[Wantlist]"). TIDAL's own "On TIDAL" searches with the title as it is.

## [1.10.5] - 2026-12-20

- Bands led by someone are sorted by the leader: "The Miles Davis Quintet" -> "Davis, Miles", "Jack DeJohnette's Special Edition" -> "DeJohnette, Jack", "Bill Evans Trio" -> "Evans, Bill". The leader must be a person on Discogs (real name or member of groups), so "Electric Light Orchestra" stays as it is.
- Artists you follow on TIDAL (or other services) without albums in the library are sorted too.
- With the `plugin.discogs` log at *Info*, the scanner log says why each artist was left alone ("not found on Discogs with this exact name", "group on Discogs", "looks like a group or a single name", "Discogs search failed"…) plus a summary, and what the automatic sorting would do for the artists in your exceptions.
- Artists whose Discogs data could not be read are retried the next day (was 30 days).

## [1.10.4] - 2026-12-19

- Sort names: many musicians have neither a real name nor groups on Discogs (eg. classical soloists), so they were taken for groups and left unsorted. Now an artist is sorted as a person unless Discogs lists members or the name looks like a group ("Trio", "Quartet", "Orchestra", "Ensemble"…). Discogs data is read again once (new cache).
- Matching artists on Discogs ignores case and accents ("Bjorn Meyer" = "Björn Meyer").
- The Discogs import no longer replaces a sort name an artist already has (eg. from the ARTISTSORT tag of your files).

## [1.10.3] - 2026-12-19

- Artists of other services: also artists that appear in your files, as long as they have no sort name yet (e.g. "Art Blakey" on TIDAL, while your files only have him as composer or as "Art Blakey Quartet"). A sort tag in your files always wins.

## [1.10.2] - 2026-12-19

- Sort name exceptions now apply to every artist - also those of your music files, and also with *Also the artists of other services* off. They're applied after each scan, so they survive full rescans. Names are matched ignoring case and accents ("andre previn" = "André Previn").

## [1.10.1] - 2026-12-19

- Sorting the artists of other services: the progress is now shown while the artists are looked up on Discogs, and the scanner no longer keeps the database locked meanwhile (it commits every few seconds and writes the sort names at the end).

## [1.10.0] - 2026-12-19

- Sort names for the artists of other services (setting *Also the artists of other services*): artists known only from TIDAL or other online services (not in your files nor in your Discogs collection) are looked up on Discogs after each scan and get "Last, First" if they're people. Lookups are cached for 6 months; artists that already have a sort name are left alone.
- Sort name exceptions: a list of `Name = Sort name` lines for the artists Discogs gets wrong, applied to your Discogs artists and to those of the other services.

## [1.9.4] - 2026-12-19

- The other versions of the album (e.g. the digital copy of a record) are also listed in the track info, not only in the album info.

## [1.9.3] - 2026-12-18

- Album versions with virtual libraries: the entries were inactive in Material (1.9.2). They now use their own command (`discogscollection items`), which opens the list of tracks and plays them whatever virtual library is in use.

## [1.9.2] - 2026-12-18

- Album versions with virtual libraries: Material doesn't tell the server which virtual library it uses for the album info, so 1.9.1 couldn't detect it. When virtual libraries exist, the other versions now always open as a list of their tracks, ready to play, whatever library is in use. Without virtual libraries they open in the usual album view.

## [1.9.1] - 2026-12-18

- Album versions: a version outside the virtual library in use (e.g. the digital album while browsing a "vinyl only" library) now opens with its tracks, ready to play. Before, clients opened it filtered by that library, i.e. empty.

## [1.9.0] - 2026-12-18

- Wantlist: optionally import the records of your Discogs wantlist too (setting *Wantlist*). They get a title suffix (default `[Wantlist]`) and the custom tag `DISCOGS_WANTLIST` = `Yes` (`No` for your collection), to include or exclude them in virtual libraries. Records you already own are skipped; a record you buy becomes a collection album at the next import. Wantlist rating, date added and notes go into `DISCOGS_RATING`, `DISCOGS_DATE_ADDED` and `DISCOGS_NOTES`. The hourly check also reads the wantlist.
- Album info: other versions in the wantlist are listed as "In your Discogs wantlist".
- Copying the tags into Custom Tag Importer's table runs in a single database transaction in the server (faster with large collections).

## [1.8.0] - 2026-12-18

- Your collection data as Custom Tag Importer tags: `DISCOGS_RATING` (your rating, 1–5), `DISCOGS_FOLDER` (collection folder), `DISCOGS_DATE_ADDED`, and every custom field of your collection as `DISCOGS_<FIELD NAME>`: `DISCOGS_MEDIA_CONDITION`, `DISCOGS_SLEEVE_CONDITION`, `DISCOGS_NOTES`…
- Changes to ratings, folders, notes and custom fields on Discogs are now detected: the hourly check reads the whole collection (one request per 100 records) and starts an import when anything changed.

## [1.7.0] - 2026-12-17

- Original year: albums are listed under the year of their first release (from the Discogs "master release"), not the year of the pressing; the pressing year goes into the comment. Custom tag `ORIGINALYEAR` (also `ORIGINAL YEAR`, `ORIGINALDATE`, `ORIGDATE`).
- Album versions: the album info of every album lists its other versions - same title (ignoring edition notes like "(Remaster)") and a common artist: the digital versions of a Discogs album (your files, TIDAL, Qobuz… albums added to the library), the copy in the Discogs collection of a digital album, the remaster of an original. Lyrion has no way to stack album versions: this is the closest thing. Custom tag `DISCOGS_DIGITAL`: where the album is available ("Library", "TIDAL"…) or "No".
- "Download all data again" button: clears the cached Discogs data and imports the collection again.
- Releases removed from Discogs (404) are no longer requested on every scan.

## [1.6.0] - 2026-12-15

- Clickable links in the track and album info: web addresses stored by Custom Tag Importer (`WWW`, `URL_DISCOGS_RELEASE_SITE`, `DISCOGS_ARTIST_LINK`…), for your files and for the Discogs albums, with the display names configured in Custom Tag Importer. Without Custom Tag Importer, Discogs albums get a link to their release page. Links open in the browser in Material and in the web interface.

## [1.5.0] - 2026-12-15

- Composers: credits "Composed By", "Written-By" and "Music By" fill the `COMPOSER` role (with sort names), per track.
- Orchestras, ensembles and choirs (credits "Orchestra", "Ensemble", "Choir", "Chorus") fill the `BAND` role.
- Classical releases (genre *Classical*): the composer is no longer used as album artist, the performers are (unless Discogs lists only the composer). Can be disabled in the settings.

## [1.4.0] - 2026-12-15

- Custom Tag Importer: the Discogs albums now get every custom tag listed in Custom Tag Importer for which Discogs has data, using the tag names of the Discogs script for Mp3tag: `STYLE`, `WWW`, `URL_DISCOGS_RELEASE_SITE`, `DISCOGS_RELEASE_ID`, `LABEL`, `CATALOGNUMBER`, `COUNTRY`, `DISCOGS_DATE`, `BARCODE`, `MEDIA`, `PRODUCER`, `ENGINEER`, `MIXER`, `LYRICIST`, `ENSEMBLE`, `DISCOGS_ORIGINAL_TRACK_NUMBER`, `DISCOGS_ARTIST_LINK`, `DISCOGS_LABEL_LINK` and more.
- Changing the list of tags in Custom Tag Importer no longer needs a new Discogs import: a Custom Tag Importer rescan is enough.
- Fixed: releases without images lost their other details (country, release date, barcodes).
- After the update, the first import downloads every release again (to read country, date and barcodes).

## [1.3.0] - 2026-12-15

- Custom Tag Importer integration: Discogs styles and the release page address are available as custom tags (default `STYLE` and `WWW`, configurable), for track info, browsing menus and filters. The tags are restored automatically after every Custom Tag Importer scan.

## [1.2.0] - 2026-12-15

- Plugin renamed from `Discogs` to `DiscogsCollection`, to avoid clashes with other Discogs plugins in the Lyrion plugin catalogue. Settings, cache and imported albums are kept; remove the old `Discogs` folder when upgrading.
- First public release on GitHub, under the GPL-2.0 license.

## [1.1.0] - 2026-12-15

- Conductor credits (`CONDUCTOR`), including credits limited to some tracks.
- Sort names for people ("Davis, Miles"): `ARTISTSORT`, `ALBUMARTISTSORT`, `CONDUCTORSORT`.
- Discogs styles: import as genres (genres only, styles only, or both); styles are always listed in the comment.
- Multiple genres per album.
- Fixed the encoding of special characters in the comment.

## [1.0.0] - 2026-12-14

- First version: imports the Discogs collection as virtual albums in the Lyrion library, with tracklists, cover art, artists, year, genre, label and format.
