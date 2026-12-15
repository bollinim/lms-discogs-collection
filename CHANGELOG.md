# Changelog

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
