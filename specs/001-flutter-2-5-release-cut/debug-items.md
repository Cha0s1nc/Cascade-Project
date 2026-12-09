# Debug items: search, video subtitles, series page, Touch Bar volume, AirPods

Written against dev at 3195636. Line numbers are for that commit. Task IDs are left as T0XX. Items 3 to 5 all touch the same series page, so do them as one change.

## 1. Search: dropdown while typing, full page on Enter

**Now.** The title bar field (`flutter/lib/ui/desktop.dart:494`) calls `onSearch` from both `onChanged` (line 524) and `onSubmitted` (525), and `onSearch` is `() => _go('search')` (line 487), so the first keystroke navigates to the full Search page. `SearchPage` (`flutter/lib/ui/pages/browse.dart:68`) watches the shared `SearchScope` controller, debounces 250 ms, and calls `LibraryScope.search` (`flutter/lib/core/library.dart:898`).

**What Electron does (correction to the premise).** `desktop/renderer.js:15626-15660` shows a dropdown (`#search-results`) while typing, 300 ms debounce, `runSearch` at 15668 (songs 10, albums 8, artists 8, movies 8, shows 8, same queries as the Flutter `search`). It closes on Escape, outside click, or when you act on a result. I found no Enter handler in Electron at all, so Electron has no "full page on Enter" either: its dropdown is the only results surface. Enter-to-full-page is therefore a new behavior, not parity. It is cheap, so I would still do it, but do not describe it as "like Electron".

**Missing piece.** No dropdown widget exists. The Search page is the only results UI.

**Proposed change** (`desktop.dart` only, plus reuse of existing cards):
- Remove the `onChanged` navigation. Keep `onSubmitted` going to `_go('search')`, and close the dropdown on submit.
- Add a dropdown overlay anchored to the field: wrap `SearchField` in a `CompositedTransformTarget` and show an `OverlayEntry` with a `CompositedTransformFollower` while the field has focus and the trimmed text is non-empty and the current view is not `search`. Debounce 250 ms, call `LibraryScope.read(context).search(q)`, show at most 4 songs, 3 albums, 3 artists, 3 movies, 3 shows as compact rows (small art, title, subtitle). Reuse existing item opening: songs play like `TrackRow` does, albums, artists and videos via `openPage`/`openVideo`, as `albumCard`, `artistCard` and `posterCard` do in `browse.dart`. A "See all results" last row goes to the Search page.
- Close on Escape (the existing `CallbackShortcuts` at `desktop.dart:512` already clears and unfocuses), on focus loss (careful: clicking a row unfocuses the field first, so close on a short delay or use a `TapRegion` that covers both field and panel), and after picking a row.
- Leave `SearchPage` as is: once on the page, typing keeps updating it live, which is fine.
- Keep `_searchChanged` (line 149) as is; the field still widens while focused.

**Verify.** Type a word on Home and on an album page: dropdown appears, the page does not change. Enter: Search page with the same query. Click a row: opens it and the dropdown closes. Escape clears. Cmd/Ctrl+K still focuses. Check the dropdown does not cover the tucked pill badly at narrow widths.

**Size.** Medium, a new overlay widget of roughly 150 lines. No new packages.

`- [ ] T0XX [US?] Search: stop navigating on typing; show a dropdown of top matches under the title bar field (overlay in flutter/lib/ui/desktop.dart SearchField, reusing LibraryScope.search from flutter/lib/core/library.dart:898), and open the full Search page (browse.dart SearchPage) only on Enter or "See all results"`

## 2. Video subtitles default to the system language (Arabic by default)

**Now.** The Flutter video player streams the file straight to mpv (`flutter/lib/ui/video_player.dart:200-215`, URL `/Videos/$id/stream?static=true`) and only sets `sub-auto` (line 207). It never sets `slang`, `sid` or `subs-fallback`, so mpv picks tracks by its own defaults: with no `slang`, it selects a track flagged default or forced in the container. The "Arabic by default" report fits a release whose Arabic track carries the default flag (or is the only flagged one). That is a guess: I could not reproduce it or inspect the file, but mpv's default-flag behavior explains it.

**Electron.** Does not use the system language either. `desktop/src/core/playback.ts:396` (`subtitleTrackToShow`) shows the forced track for the audio's language, else the first default-flagged one, else none, called from `desktop/renderer.js:5998`. So the same file would show its default-flagged track in Electron too. Following Electron exactly would not fix this.

**Proposed change.** In `_start` (video_player.dart, next to the `sub-auto` call at line 207) set mpv properties before `_p.open`: `slang` to the system language, and `subs-fallback` to `no`. Get the language from `Platform.localeName` (for example `en_US`, take the part before `_`). mpv should match a 2-letter code against 3-letter track tags (`en` vs `eng`), but I am not certain; to be safe pass both, for example `en,eng`, using a small 2-to-3 map for the common languages, or just the 2-letter code and verify with a file that tags `eng`. Effects: a track in the system language shows if present; otherwise no subtitles, instead of whatever is flagged default. That hides a foreign default track, which is the stated goal, but it also hides forced signs and songs tracks in a foreign-language film. If that matters, use `subs-fallback=default` only when the audio language differs from the system language (needs the audio track's language, available from `full['MediaStreams']`, which the item already carries). Start with the simple version and say so in the task.
- Local mode already picks its own subtitle (lines 217-228); leave it, but the `slang` property also applies there only for embedded tracks.
- The manual picker (line 722) and the `C` key (line 425) are unaffected.

**Verify.** Needs a file with an English track and an Arabic default-flagged track: English should show, not Arabic. A file with only Arabic: nothing shows by default, still pickable. Check the mpv log (`CASCADE_MPV_LOG=v`) for the selected sid.

`- [ ] T0XX [US?] Video: default subtitles to the system language; in flutter/lib/ui/video_player.dart _start set mpv slang from Platform.localeName and subs-fallback=no before _p.open so a foreign default-flagged track (Arabic) no longer shows`

## 3. Cover previews for TV series

Confirmed 2026-12-08: episode thumbnails on the series page.

**Now.** Series posters already exist: grid and search use `posterCard` (`flutter/lib/ui/pages/browse.dart:270`) with the Primary image built by `poster()` (line 386), and the series page header shows the cover (`DetailHeader` image, line ~508). So "cover previews for TV series" is ambiguous and I cannot tell what is missing from the code. Two readings:
- (a) Episodes have no thumbnails. True: the series page's episode rows (`browse.dart:524-562`) show only the number, title and overview. Electron shows a thumbnail per episode (`desktop/renderer.js:5622`, `artUrl(ep.Id, ep.ImageTags?.Primary)`). This is the likely meaning, and it is covered by item 5 (grid) and by adding the thumbnail to list rows.
- (b) A series whose poster fails to load. `Jellyfin.image` (`flutter/lib/core/jellyfin.dart:240`) returns null when there is no Primary tag, so the card falls back to the gradient art. That is the same as Electron's placeholder. Nothing to fix unless the user names a specific series.

**Proposed.** Treat as reading (a): add a 16:9 thumbnail to each episode list row, with a played tick and a thin resume bar. Episode `ImageTags` and `UserData` already come back from `/Shows/{id}/Episodes` (line 487 asks for `Overview,UserData`; `ImageTags` and `RunTimeTicks` are default fields, `PlaybackPositionTicks` is in `UserData`). Use `j.image(e['Id'], (e['ImageTags'] as Map?)?['Primary'] as String?, width: 400)` and the existing `Cover` widget. Ask the user to confirm which reading they meant before building.

**Verify.** Open a series: every episode row shows its still, or the gradient when the server has none.

`- [ ] T0XX [US?] Series page: show an episode thumbnail (Primary image, j.image width 400, Cover widget, resume bar) in each episode row in flutter/lib/ui/pages/browse.dart VideoPage; confirm with the user whether "cover previews" meant this`

## 4. Season pill instead of one long list

**Now.** `VideoPage` loads every episode in one call (`browse.dart:487`), groups them by `ParentIndexNumber` into `seasons` (line ~509), and renders a `SectionTitle` plus a full list for every season (lines 525-562).

**What Electron does.** A row of season tabs (`desktop/renderer.js:5563-5566`) with the active one chosen by the continue-watching episode (`startSeason`, line 5539), and `loadEpisodes` fetches only that season (5619).

**Proposed change** (`browse.dart` `_VideoPageState`): add `int _season` state. Show a pill (the existing `Pill` widget, `flutter/lib/ui/widgets.dart:540`, or `_trackMenu`-style popup from the video player) labeled with the current season name, opening a menu of seasons; when there is one season, no pill. Render only `seasons[_season]`'s episodes. No extra fetch needed since all episodes are already loaded: smallest fix. Default season: the one containing the next-up episode if easy (NextUp call as in `playVideoButton`, line ~600), else the first season; the cheap version is the first season with unwatched episodes (`UserData.Played != true`), computed locally from the loaded list. Season names: the loop uses the number only (`Season $n`, `Specials` for 0); that is fine, Electron uses the server's season `Name`, which would need `/Shows/{id}/Seasons`, not worth it.

**Verify.** A multi-season show shows one season at a time, the pill switches it, and it opens on the right season. A one-season show shows no pill. Check Specials (season 0) is listed.

`- [ ] T0XX [US?] Series page: season picker pill (flutter/lib/ui/pages/browse.dart VideoPage) showing one season's episodes at a time, defaulting to the first season with unwatched episodes`

## 5. Grid mode for a series' episodes

**Now.** Episodes only render as the list described above. Electron has no episode grid either, so this is new, not parity. The movie and series grids are `CardGrid` with `MediaCard` (`flutter/lib/ui/pages/common.dart:183, 210`).

**Proposed change** (same file as 3 and 4): a list/grid toggle beside the season pill. In grid mode render `CardGrid(aspect: 16 / 9, minWidth: 220, ...)` with `MediaCard(title: '${e['IndexNumber']}. ${e['Name']}', subtitle: runtime, aspect: 16/9, image: <episode thumbnail>, onTap: playVideo)`; check `MediaCard`'s params for a progress or played badge before inventing one. Persist the choice in SharedPreferences under a new Flutter-only key `episodeView` (`list` or `grid`), the way `collapsedLibs` is saved at `browse.dart:~170`. There is no Electron store key to reuse because Electron has no such setting; if the user wants one for parity later, that is a separate item. Do items 3, 4 and 5 together: the thumbnail data and season filter are shared.

**Verify.** Toggle switches layout, choice survives a restart, grid thumbnails and titles match the movie grid's look, the season pill still filters, and a click plays the episode.

`- [ ] T0XX [US?] Series page: episode grid mode (CardGrid 16:9, MediaCard with number, title and thumbnail) with a list/grid toggle saved under a new "episodeView" key, in flutter/lib/ui/pages/browse.dart VideoPage`

## 6. Touch Bar volume not synced with the video player

**Now.** The Touch Bar is wired to the music player only. In `desktop.dart:100-123` the volume action is `p.setVolume` (line 120) and the state sends `p.volume` (line 144) where `p` is `PlayerScope`'s music `Player` (0 to 1, cubic gain). The video player owns a separate `mk.Player` (`video_player.dart:93`) with its own linear 0 to 100 volume (`_volume`, line 111; arrow keys at 389-390; slider at 703), starting at 100 every time. So the Touch Bar slider moves the (paused) music volume and never the video's, and shows the music's value during video. Confirmed from code, not tested on hardware.

The same wiring means the Touch Bar's play, pause, prev and next buttons also drive the music player during a video. Not asked for, but worth knowing: it is the same fix pattern.

**Proposed change.** Smallest version: a `ValueNotifier<double?> videoVolume` (0 to 1, null when no video is open) next to `videoFull` in `video_player.dart:31`. `VideoScreen` sets it from its `_p.stream.volume` listener (line 155) as `v / 100` and clears it in `dispose`, and registers a setter `videoSetVolume` (a top-level `void Function(double)?`, same pattern as `_shrink`, line 32) that calls `_p.setVolume(v * 100)`. In `desktop.dart`: the Touch Bar `volume` action calls `videoSetVolume` when non-null else `p.setVolume`; `_touchBarState` sends `videoVolume.value ?? p.volume`; add `videoVolume` to the `Listenable.merge` list at line 125 so it updates. No cubic mapping: the Touch Bar slider and the video slider are both linear on mpv's value. Also decide whether the video should start at the saved music volume; I would not, out of scope.

**Verify** (needs the user's Mac, the Touch Bar is hardware or the Xcode Touch Bar simulator): play a video in Now Playing-less state, drag the Touch Bar slider, the video's volume bar and sound follow; use arrow keys in the video, the Touch Bar slider follows. After closing the video it goes back to the music volume.

`- [ ] T0XX [US?] Touch Bar: drive and show the video player's volume while a video is open; add a videoVolume notifier and setter in flutter/lib/ui/video_player.dart and use them in the Touch Bar volume action and state in flutter/lib/ui/desktop.dart (lines ~120 and ~144)`

## 7. Taking out AirPods does not pause videos

Decided 2026-12-08: the video joins the system's Now Playing like the music does (as Electron already does), and the AirPods pause follows from that; T103 has the full scope.

**Now.** Nothing in the Flutter code reacts to an output device change. mpv's CoreAudio output keeps playing on the new default device (the speakers). Electron has no handling either (no hits in `desktop/renderer.js` or `desktop/main.js`); its video is an HTML5 element in Chromium, which registers with the system media session and gets the pause command natively, so it is likely the pause comes from there. I could not confirm how macOS delivers the ear-detection pause.

**Root cause (best reading, a guess).** On macOS, taking AirPods out sends a pause command to the app registered as Now Playing. Flutter registers only the music player through `audio_service` (`flutter/lib/platform/media_controls.dart:38-43`, `_ServiceHandler`, whose `pause` calls `p.setPlaying(false)` on the music player, line 119). The video player's `mk.Player` is never registered, and while a video plays the music is paused (`openVideoPlayer`, `video_player.dart:51`), so Now Playing shows music that is not playing, or nothing, and the pause lands on the wrong player or no one.

**Proposed change.** Let the video take over the media session while it is open:
- In `media_controls.dart` add a top-level `ValueNotifier<({bool playing, void Function(bool) set})?> videoSession`. `_ServiceHandler.play/pause/stop` check it first and call its `set` instead of the music player when a video is open.
- `VideoScreen` sets it in `initState` and clears it in `dispose`, with `set: (on) => on ? _p.play() : _p.pause()`.
- While a video is open, `_ServiceHandler` also publishes `playbackState` with `playing` from the video's `_playing` (the existing `_sync` returns early when there is no song; give it a video branch, plus a `mediaItem` with the video's title) so macOS regards the app as playing and sends the pause to it. This is the part I am least sure about and the bulk of the work.
- Cheaper fallback if the above does not trigger: pause on a mpv `audio-device-list` shrink using `_p.stream.audioDevices` (media_kit-1.2.6 `real.dart:1401`). I expect this not to fire for AirPods, which usually stay in the list while connected to the Mac, and it would also fire when an unrelated device is unplugged. I would not ship it alone.

This is bigger than it sounds: it touches the media session for every platform that uses `audio_service` (macOS, Linux, Android), not only the Mac, and it cannot be verified without AirPods and a Mac. Also check Windows' SMTC path (`_windows`, line ~51) for the same gap: media keys go to the music player there too.

**Verify.** Mac with AirPods: play a video, take one AirPod out, the video pauses; put it back, it does not auto-resume (macOS may send play; decide if that is wanted). Media keys and Control Center Play/Pause now control the video while it is open, and the music again after it closes.

`- [ ] T0XX [US?] Video: take over the media session while a video is open so the system pause (AirPods removed, media keys) pauses the video; add a videoSession notifier in flutter/lib/platform/media_controls.dart used by _ServiceHandler play/pause/stop and _sync, set from flutter/lib/ui/video_player.dart VideoScreen initState and dispose (needs hardware verification)`
