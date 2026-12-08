# Quickstart: seeing 2.5 work

How to check each piece end to end. Always run with reports off (`CASCADE_NO_REPORTS=1`, or the Mac's `-cascade.noReports`) against jellyfin12 as chaosinctest. Contracts and stored values are in [contracts/](contracts/) and [data-model.md](data-model.md).

## Every change

```bash
cd flutter && flutter analyze && flutter test
```

```bash
npm test
```

```bash
cd desktop && npm run typecheck
```

## Mac switch and updater (contracts/mac-release.md)

1. Build the Flutter Mac DMG with the CI recipe; confirm the bundle id is `xyz.chaosinc.cascade` and the version matches the fake versions.json.
2. Serve a fake release list with that DMG (`CASCADE_RELEASES_URL`, as in the 2026-11-26 updater checks) and point a packaged Electron at a test config (`CASCADE_ELECTRON_CONFIG`).
3. Press the switch button in Electron's Settings, About. Expect: Flutter in /Applications, signed in, Electron's settings present, GET /Users/Me checked in the log.
4. Bump the fake version; Flutter offers the update, swaps and relaunches. `$TMPDIR/cascade-update.log` shows each step.
5. Switch back; Electron returns with settings.

Expect no "Try the native Mac app" anywhere.

## Translation (contracts/bergamot-ffi.md)

1. On winvm and mintvm, play a song with Japanese lyrics; press Translate. The model downloads once, its SHA-256 is checked, and English lines appear under each line within about 3 s.
2. Turn the network off and play another Japanese song: it still translates.
3. Delete the library file: Translate is hidden and the app keeps playing.
4. On the Mac (macOS 26+), the same song translates through Apple Translation.

## Now Playing

1. Old `nowPlayingLayout` of `bar` (set it by hand in the prefs): Now Playing opens as Controls under the art; the Style menu and first run offer two layouts.
2. The Lyrics/Queue switch sits centered over the right panel.
3. The background shows color blobs (the blobs-over-blur option was dropped after T036); check light and dark mode, and that text keeps 4.5:1.
4. Measure Now Playing on the Mac with plain lyrics, as in `docs/apple-flutter-plan.md` (ps CPU over 30 s, `footprint`): no worse than the blurred cover's baseline from 2026-12-05, about 25% and 260 to 280 MB on Pompeii (sparse SpicyLyrics), about 46% and 310 to 390 MB on hit the core! (dense TTML). The older 27.4% and 306 MB was plain lyrics on 2026-11-29. Full table in the plan's "Now Playing background, measured".
5. Reduce motion on: the blobs stop drifting.
6. Pick a song SpicyLyrics matches wrongly; open the override, search, pin the right one, nudge timing by +300 ms. Replay: the pinned lyrics and the offset hold. Switch account: the override is not there; switch back: it is.

## Style menu and Settings

1. Save a named preset, apply another, delete one; import a preset exported from Electron.
2. Pick a font; restart; it stays.
3. On a server with Cascade Server's server style set by an admin, the look applies; as a non-admin, the controls to set it show disabled with the reason.
4. Settings, Integrations: save a SpicyLyrics key, see "A key is saved on this computer.", clear it. The key never appears in the prefs file.
5. No setting appears in both Settings and the Style menu.

## Correctness

1. Sign in as a non-admin without deletion rights: Delete and admin actions show disabled with their reason; a screen reader reads it.
2. Switch to an admin account and back: the flags follow the account each time.
3. Cast from the Jellyfin dashboard while hosting Waterfall on another machine: commands follow the ownership rules; they no longer fight.

## Local mode (User Story 7; Mac, Windows, Linux)

A test profile (`CASCADE_PROFILE=local`), with reports left on: Local mode has no server to tell, and "Do not report playback" (or `CASCADE_NO_REPORTS=1`) also keeps its plays and resume points from being kept.

1. A music folder with FLAC, MP3 and M4A (one MP3 with an .lrc beside it, one album with only embedded art) and a video folder with an MKV and an .en.srt; an .m3u listing two of the songs.
2. Sign-in screen, "Or use a folder on this computer": pick the music folder; Home shows the scan counting up, then the albums with their covers and no greeting.
3. Settings, Library, Add a folder: the video folder; Movies appears. Adding a folder inside the music folder is refused with why.
4. Play the FLAC, MP3 and M4A; the MP3's lyrics show as "Your file". The film plays with its SRT showing, listed once in the subtitle menu, and Space pauses the film; stop halfway, relaunch, it resumes.
5. Like a song, make a playlist and add to it; the .m3u's playlist cannot be edited. Quit and relaunch: Local mode opens by itself with the likes, plays and playlist.
6. Add a file to the folder, Rescan: it shows, and only it was read. Unplug a drive folder: it says Not found and its music stays.
7. Use a Jellyfin server instead: the account comes back (or sign-in); Use folders on this computer instead: the folders come back with their likes.
8. Switch both ways with the classic app in Local mode: the folders, likes and playlists come over (the scan is redone).
9. SC-005: 5,000 songs scan in under 2 minutes the first time and under 10 s again with nothing changed.

## See-it-run pass (each of Windows, Linux, Mac)

- Lyrics editor opens from the source menu and saves.
- Discord shows the song.
- Every shortcut in Electron's list works (Command on the Mac).
- Update `flutter/PARITY.md` with what was seen and where (W, L, M).
