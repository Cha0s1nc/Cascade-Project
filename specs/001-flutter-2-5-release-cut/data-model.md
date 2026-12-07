# Data model: Flutter 2.5 release cut

What 2.5 stores or derives, where, and the rules on it. Store keys shared with Electron are in [contracts/settings-keys.md](contracts/settings-keys.md); this file says what the values mean.

## Now Playing layout

- **Stored**: `nowPlayingLayout`, one of `under`, `focus` (and `bar`, written by Electron or an older Flutter).
- **Rule**: read `focus` as `focus`, anything else as `under`. Never written back unless the user picks a layout.
- **Test**: `bar`, missing and garbage all read as `under`; `focus` stays.

## SpicyLyrics override (per track)

- **Stored**: a map from Jellyfin item id to `{ spicyId: string?, offsetMs: int }`, per account (joins the personal settings `core/accounts.dart` swaps).
- **Rules**: `spicyId` null means "keep the automatic match, only shift timing". `offsetMs` is clamped to ±5000 and applied to every line and word time before the lyric clock sees them. An entry with `spicyId` that SpicyLyrics no longer returns falls back to the automatic match and keeps the offset. Removing both parts deletes the entry.
- **Transitions**: none → pinned (picked from search) → pinned with offset → cleared.
- **Test**: offset shifts karaoke and synced lines alike; a missing pinned id falls back; clamping.

## SpicyLyrics key

- **Stored**: one string per computer in the secret store (the 0600 file on the Mac), never in shared_preferences.
- **Rules**: trimmed; empty means cleared. Settings shows only whether one is saved, never the key.
- **Used**: only when Cascade Server's SpicyLyrics is unavailable (Local mode later, or a server without the plugin), as in Electron.

## Album colors (derived, not stored)

- **From**: the cover's RGBA bytes at a small decode size.
- **Gives**: the top colors and blob slots (`x`, `y`, `w`, `h`, `alpha`) plus the drift over time, with every number from `shared/tuning-defaults.json`'s `albumColors` section, as `album-colors.ts` does.
- **Rule**: pure functions, tested with the desktop's cases; the painting is UI.

## Named presets

- **Stored**: nothing. Electron keeps no list (corrected 2026-12-06); a preset is text or a `.cascadepreset` file in its format (`cascade-preset`, version 1, at most 64 KB, theme and/or lyrics parts).
- **Rules**: `buildPreset` normalizes before writing, so an export can never write what an import would refuse. Names are trimmed, control characters dropped, at most 60 characters, `Untitled` when empty.

## UI font

- **Stored**: `uiFont`, as in Electron (`font.ts`): one of the bundled families, else the default.

## Server style

- **From**: Cascade Server, when it reports the `server-style` capability.
- **Shape**: `{ mode: 'off' | ..., enforceTheme, enforceLyrics, preset }`, parsed by `parseServerStyle`; unknown input is `SERVER_STYLE_OFF`.
- **Rules**: layered over the user's own look by `layeredLook` and `layeredLyricChanges`; `ownValue` decides what the user's own setting is while a server look shows. Admins set it through the plugin; the change shows only after the server accepts it (Principle II).

## Translation model (Windows, Linux; macOS arm64 if the build works)

- **Stored**: files under `<app data>/translation-models/<key>/`, one folder per language key (`ja`, `ko`, `zh-Hans`, `zh-Hant`, `es`).
- **States**: absent → downloading (progress) → verified (SHA-256 matches the manifest) → loaded. A failed check deletes the files and returns to absent.
- **Rules**: the manifest and pins are Electron's (`translation-models.json`); a model is only ever loaded after its check.

## Translation cache

- **Stored**: entries `[key, text, at]`, at most 5000, each kept 25 days (`translation-cache.ts`), in a file under the app data folder.
- **Rules**: expired entries drop on load; the oldest drop first past the limit.

## Permission flags

- **From**: the signed-in user's policy: `isAdmin` (IsAdministrator) and `canDelete` (IsAdministrator or EnableContentDeletion).
- **Rules**: reset to false before a sign-in, sign-out or account switch completes, then set from the new policy. A UI action that needs one shows disabled with its reason while it is false.

## Playback ownership

- **From**: `core/ownership.dart` (ported, tested): who owns playback among this app, a cast controller and a Waterfall host.
- **Rule**: a remote command runs only when the owner rules allow it; a refused one is logged, not silently half-applied.

## Mac release asset (CI and updater)

- **Shape**: `Cascade-Flutter-macos-arm64.dmg` (fixed name like `Cascade-Flutter-Setup-x64.exe` and `Cascade-Flutter-linux-x64.tar.gz`) holding one `Cascade.app` (bundle id `xyz.chaosinc.cascade`, `CFBundleShortVersionString` equal to versions.json's `flutter` entry, ad-hoc signed) and an Applications link.
- **Rules**: see [contracts/mac-release.md](contracts/mac-release.md).

## Local library (User Story 7)

As Electron keeps it (`desktop/local-library.js`, `src/core/local-scan.ts`), so a switch either way keeps it.

- **Store keys**: `libraryMode` (`local` or absent), `localLibraryRoots` (folder paths, set only from the folder picker), `localLibraryIds` and `localSingleLibraryMode` (the library choices), `localLastQueue` (the saved queue in Local mode, apart from `lastQueue`).
- **Files** under `<app data>/local/` (`appDataDir()`, so profiles keep their own): `index.json` (version 2: per file its mtime, size, first seen and tags, plus sidecars and .m3u playlists; paths relative, each starting with its folder's key from `rootKeys`), `user.json` (favorites, plays, positions and Cascade playlists by item id, apart so a play does not rewrite the scan), `art/<id>` (covers, posters and stills, at most the downloads' art width).
- **Ids**: `fileId`, `albumId`, `artistId`, `genreId`, `seriesId`, `seasonId`, `playlistFileId` hash exactly as Electron's do, so user data and playlists match across apps. Tested against the same cases as `desktop/test/local-scan.test.ts`.
- **Limits**: walk at most 40 folders deep, skip `node_modules`, `$RECYCLE.BIN`, `System Volume Information`, `@eaDir`, `#recycle`, `lost+found`; 4 files read at once; 30 s per file for tags; 10,000 entries per playlist. Every path is resolved under its folder and checked for escape.

