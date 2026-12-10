---
description: "Task list for the Flutter 2.5 release cut"
---

# Tasks: Flutter 2.5 release cut

**Input**: Design documents from `specs/001-flutter-2-5-release-cut/` (plan.md, spec.md, research.md, data-model.md, contracts/, quickstart.md). Written against dev at 60e810a; line numbers below are from that commit.

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/

**Tests**: included. The constitution's Principle IV (non-negotiable) requires a test for every piece of logic in `flutter/lib/core/`. Port the desktop's own cases from `desktop/test/<module>.test.ts` wherever one exists, so both apps answer the same inputs the same way.

**Organization**: grouped by user story from spec.md. Priority order: US1, US6, US2 (P1), then US5, US3, US4 (P2). US5 goes first among the P2s because its native build has the longest lead time.

**Ground rules for every task**: run with reports off (`CASCADE_NO_REPORTS=1`, the Mac's `-cascade.noReports`), test against jellyfin12 as chaosinctest, use Electron's exact store key names (contracts/settings-keys.md), add no Dart package without asking, and log what was not seen running under "To Verify" in the Obsidian to-do note instead of stopping to build and check each task.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: can run in parallel (different files, no dependency on an unfinished task)
- **[Story]**: the user story from spec.md (US1 to US6)

---

## Phase 1: Setup

**Purpose**: a known-good starting point and the numbers later tasks are measured against.

- [X] T001 Confirm the baseline passes: `flutter analyze` and `flutter test` in `flutter/`, `npm test` at the repo root, `npm run typecheck` in `desktop/`; note any failure before changing anything
- [X] T002 [P] Back up `~/Library/Application Support/xyz.chaosinc.cascade` and export the `xyz.chaosinc.cascade` defaults domain on this Mac (the Swift debug build lives there; research.md decision 3) to the scratchpad before any Flutter build runs under that bundle id
- [X] T003 [P] Record the Now Playing baseline on the Mac with plain lyrics (ps CPU over 30 s and `footprint`, method in `docs/apple-flutter-plan.md` phase 0) and write the numbers into quickstart.md's Now Playing section next to 27.4% / 306 MB

---

## Phase 2: Foundational

**Purpose**: the Mac app running under its real identity, which every Mac check in every story needs.

**⚠️ CRITICAL**: Mac checks in US2 to US6 wait for this phase. Windows and Linux work does not.

- [X] T004 Change the Mac bundle id to `xyz.chaosinc.cascade` and the product name to `Cascade` in `flutter/macos/Runner/Configs/AppInfo.xcconfig` (data-model.md Mac release asset), then build and launch once with reports off to confirm it starts and keeps its sign-in in `<app support>/tokens/`
- [X] T005 [P] Grep `flutter/lib`, `flutter/macos` and `flutter/test` for `xyz.chaosinc.cascade.flutter` and `Cascade Flutter` and fix every Mac-specific reference (keep Linux's app id `xyz.chaosinc.cascade` untouched; the `.flutter` folder migration in PARITY.md is Linux-only)

**Checkpoint**: the Flutter Mac app runs as Cascade under the real id.

---

## Phase 3: User Story 1 - Mac users move to Flutter (Priority: P1) 🎯 MVP

**Goal**: a Mac Electron user presses one button and lands in Flutter, signed in, with their settings; Flutter then updates itself and can switch back (contracts/mac-release.md).

**Independent Test**: quickstart.md "Mac switch and updater", steps 1 to 5, with a fake release list and a test Electron config.

### Tests for User Story 1

- [X] T006 [P] [US1] Add darwin arm64 cases to `desktop/test/update-release.test.ts`: `flutterAssetName('darwin','arm64')` is `Cascade-Flutter-macos-arm64.dmg`, x64 darwin is undefined, `flutterBuildOf` finds the DMG
- [X] T007 [P] [US1] Mirror those cases in `flutter/test/core/update_release_test.dart` and `flutter/test/core/flutter_release_test.dart`, plus: a release holding only `Cascade-Native-*.dmg` offers nothing, and a stored `macBuild` of `native` is read as Electron
- [X] T008 [P] [US1] Test the Mac swap plan in a new `flutter/test/core/mac_update_test.dart`: given a mounted DMG layout, the staged path, the bundle id and version checks and the generated swap script (restore on failure, relaunch, log to `$TMPDIR/cascade-update.log`), with no real mount; fall back to opening the DMG when running from the DMG, a translocated copy or an unwritable folder

### Implementation for User Story 1

- [X] T009 [P] [US1] `flutterAssetName` returns `Cascade-Flutter-macos-arm64.dmg` for darwin arm64 in `desktop/src/core/update-release.ts` (line 257); same in `flutter/lib/core/update_release.dart`
- [X] T010 [US1] In `desktop/main.js` `try-flutter` (line 2119): on darwin, write the handover marker with `kind: 'mac'` and no uninstaller, then hand the DMG to the existing `installInPlace` / `mac-update.js` path instead of the Windows/Linux installers; update the "for Windows and Linux (x64)" error text
- [X] T011 [US1] Remove "Try the native Mac app" from Electron: `desktop/index.html` (line 1379 row), `desktop/renderer.js` (8513 to the end of its click handler), `desktop/src/preload.ts` (90 and 91), `desktop/main.js` `can-try-native-mac` and `try-native-mac` (1822, 1829) with `abandonNativeSwitch` and the `macBuild = native` branch, and `canTryNativeMac` in `desktop/src/platform/index.ts` (339, 464); keep the "Try the new Cascade" row visible on arm64 macOS; a stored `macBuild = native` reads as Electron
- [X] T012 [US1] Remove the native Mac installer matching (`_nativeMacRe`, `isNativeMacInstaller`, the `macBuild` 'native' branch) from `flutter/lib/core/update_release.dart` (lines 100 to 140) and its counterpart in `desktop/src/core/update-release.ts`
- [X] T013 [US1] Add the Mac path to `flutter/lib/core/updater.dart`: download, SHA-256 check, `hdiutil attach`, stage `Cascade.app` beside the installed bundle, check `codesign --verify`, `CFBundleIdentifier` and `CFBundleShortVersionString`, then start a detached shell script that waits for the quit, swaps, restores on failure and relaunches (port of `desktop/mac-update.js`; keep the swap-script builder pure so T008 tests it)
- [X] T014 [US1] Handle Electron's Mac handover marker in `flutter/lib/core/electron_handover.dart`: import from `~/Library/Application Support/cascade/config.json`, check GET /Users/Me, and remove nothing on the Mac (the bundle was swapped in place); add a case to `flutter/test/core/electron_import_test.dart`
- [X] T015 [US1] Mac Switch back in `flutter/lib/core/switch_back.dart`: install Electron's DMG through the same swap as T013, with settings carried back; add a case to `flutter/test/core/electron_export_test.dart`
- [X] T016 [US1] Add a macOS job to `.github/workflows/flutter.yml` that builds arm64 release, `codesign --force --deep --sign -`, makes `Cascade-Flutter-macos-arm64.dmg` with an Applications link, mounts it and checks bundle id, version (`flutter` entry, betas' `-bN` included) and signature, as `build-mac-native` does in `.github/workflows/build.yml` (line 245); wire it into `build-flutter` (build.yml line 507) and the `Cascade-Flutter-*` asset list in `desktop/src/core/release-plan.ts`
- [X] T017 [US1] Run quickstart.md "Mac switch and updater" end to end on this Mac with a packaged Electron, `CASCADE_RELEASES_URL` and `CASCADE_ELECTRON_CONFIG`; record what was seen in `flutter/PARITY.md` (macOS target line and Phase 7's Updater line)

**Checkpoint**: Mac users can reach Flutter and stay current. This alone makes a Mac 2.5 possible.

---

## Phase 4: User Story 6 - Correctness before release (Priority: P1)

**Goal**: cast and Waterfall stop fighting; permission-gated actions show disabled with their reason; flags follow the account.

**Independent Test**: quickstart.md "Correctness", steps 1 to 3.

### Tests for User Story 6

- [X] T018 [P] [US6] In `flutter/test/core/remote_control_test.dart`, cover the command gate: with a Waterfall guest active, play, pause, seek and queue commands are refused per `acceptsRemoteCommand` and volume per `acceptsRemoteVolumeCommand` (data-model.md Playback ownership); with no Waterfall all pass
- [X] T019 [P] [US6] In `flutter/test/accounts_test.dart`, assert data-model.md Permission flags.isAdmin and Permission flags.canDelete are false during a switch and match the new account's policy after it

### Implementation for User Story 6

- [X] T020 [US6] Consult `flutter/lib/core/ownership.dart` in `flutter/lib/platform/remote.dart`'s command handling (`RemoteSocket`, line 16): build the `OwnershipState` from the Waterfall service, refuse with a log line rather than half-apply (data-model.md Playback ownership)
- [X] T021 [US6] Reset permission flags before a sign-in, sign-out or switch completes, then set them from the new policy, in `flutter/lib/core/library.dart` / `flutter/lib/core/accounts.dart` (data-model.md Permission flags.isAdmin, Permission flags.canDelete; Electron does it at `desktop/renderer.js` 8261)
- [X] T022 [US6] Show gated actions disabled with their reason instead of hiding them in `flutter/lib/ui/pages/common.dart` (lines 880, 936) and wherever `lib.isAdmin` hides a control (`flutter/lib/ui/settings_panel.dart` line 205): "Needs a Jellyfin admin account" for admin, the deletion wording from `desktop/renderer.js` 1682 to 1689 for `canDelete`; the reason goes in the tooltip and the semantics label
- [X] T023 [US6] Update `flutter/PARITY.md`: "Shared ownership with cast and Waterfall" and "Admin gating" to built, with what was seen

**Checkpoint**: no known correctness bug left in the 2.5 cut.

---

## Phase 5: User Story 2 - Now Playing polish (Priority: P1)

**Goal**: Electron's album color background, album colors on the accent, the switch over its panel, two layouts instead of three, and a SpicyLyrics override.

**Independent Test**: quickstart.md "Now Playing", steps 1 to 6.

### Tests for User Story 2

- [X] T024 [P] [US2] New `flutter/test/core/album_colors_test.dart` ported from `desktop/test/album-colors.test.ts`: top colors from RGBA bytes, blob slots and drift from `shared/tuning-defaults.json`'s `albumColors` (data-model.md Album colors)
- [X] T025 [P] [US2] In `flutter/test/style_settings_test.dart`, data-model.md Now Playing layout.nowPlayingLayout: `bar`, missing and garbage read as `under`, `focus` stays, and nothing is written back on read
- [X] T026 [P] [US2] In `flutter/test/core/spicy_override_test.dart` (planned for spicy_lyrics_test.dart), data-model.md SpicyLyrics override.offsetMs and SpicyLyrics override.spicyId: the offset shifts synced and karaoke times alike, a missing pinned result falls back to the automatic match and keeps the offset, clearing both removes the entry

### Implementation for User Story 2

- [X] T027 [P] [US2] Port `desktop/src/core/album-colors.ts` to new `flutter/lib/core/album_colors.dart` (pure functions, numbers from `flutter/lib/core/tuning_defaults.dart`'s albumColors section)
- [X] T028 [P] [US2] Read `nowPlayingLayout` per data-model.md Now Playing layout.nowPlayingLayout in `flutter/lib/core/settings.dart` (line 279); drop the `bar` option from `flutter/lib/ui/style_menu.dart` (line 402) and `flutter/lib/ui/first_run.dart`; remove the `bar` layout's code path from `flutter/lib/ui/now_playing.dart`; add "Player bar stays is gone; stored bar reads as Controls under the art" to PARITY.md's deliberate differences
- [X] T029 [US2] Move the Lyrics/Queue switch (`_TopRight`, `flutter/lib/ui/now_playing.dart` line 630) so it sits centered over the right-hand panel it changes, in every layout that shows it
- [X] T030 [US2] Replace `BlurredCover` in `ArtBackground` (`flutter/lib/ui/now_playing.dart` line 144) with the album color blobs (vivid glow on dark, pale multiplied on light, scrims carrying Background dim); drift stops under Reduce motion
- [X] T031 [US2] Add a temporary debug switch (Settings > About, debug builds only) that draws the blobs over a faint `BlurredCover` instead; mark it `// ponytail: temporary, remove before 2.5 once the user picks` in `flutter/lib/ui/now_playing.dart`
- [X] T032 [US2] Apply album colors to Now Playing's accent and tint as the desktop's albumColors tuning does, in `flutter/lib/ui/now_playing.dart` and `flutter/lib/ui/widgets.dart`; check 4.5:1 text contrast in both modes
- [X] T033 [US2] Add SpicyLyrics search to `flutter/lib/core/spicy_lyrics.dart` (check the endpoint against SpicyLyrics API v1.1.0 docs, Principle II) and the per-track override per data-model.md SpicyLyrics override, applied before the lyric clock sees the times
- [X] T034 [US2] Add `spicyOverrides` to `accountKeys` in `flutter/lib/core/accounts.dart` (line 26) so it swaps with the account
- [X] T035 [US2] Add "Fix the match" to the lyrics source menu (`flutter/lib/ui/now_playing.dart` line 850): search field, results, pin, a timing nudge in 50 ms steps with the live lyrics showing, Clear; keyboard reachable and labeled
- [X] T036 [US2] Measure Now Playing on the Mac against T003's numbers with each background option; write both results into `docs/apple-flutter-plan.md` and ask the user to pick before T072

**Checkpoint**: Now Playing matches the interview's answers, minus the user's background pick.

---

## Phase 6: User Story 5 - Lyrics translation (Priority: P2)

**Goal**: on-device translation, bergamot on Windows and Linux (and Mac arm64 if it builds), Apple Translation on the Mac (contracts/bergamot-ffi.md).

**Independent Test**: quickstart.md "Translation", steps 1 to 4.

### Tests for User Story 5

- [X] T037 [P] [US5] New `flutter/test/core/translation_models_test.dart` ported from `desktop/test/translation-models.test.ts` (language keys, the Chinese script heuristic, which engine takes a sheet)
- [X] T038 [P] [US5] New `flutter/test/core/translation_cache_test.dart` ported from `desktop/test/translation-cache.test.ts` (data-model.md Translation cache: 25 days, 5000 entries, oldest dropped first)
- [X] T039 [P] [US5] New `flutter/test/core/lyric_translation_test.dart` ported from `desktop/test/lyric-translation.test.ts`, with a fake engine; covers data-model.md Translation model states (absent, downloading, verified, loaded) and that a failed SHA-256 deletes the files

### Implementation for User Story 5

- [X] T040 [US5] Create `flutter/native/bergamot/` with a CMake build of bergamot-translator 0.4.9 and the four-function C wrapper from contracts/bergamot-ffi.md (`ct_load`, `ct_translate`, `ct_free_result`, `ct_unload`); build it locally on mintvm first (done 2026-12-05 on this Mac and on rogserver for Linux x64, since mintvm is offline; pinned to commit 9271618, main of May 2024, which carries 0.4.9)
- [X] T041 [US5] Build the library in CI for Windows x64 and Linux x64 in `.github/workflows/flutter.yml` and bundle it: next to the exe in the Inno Setup package (`flutter/packaging/windows/cascade.iss`) and in the tarball's `lib/` (`flutter/packaging/linux/package.sh`)
- [X] T042 [US5] Try a macOS arm64 build (ruy backend) in the same job; if it is clean, bundle `libcascade_translate.dylib` in the app's Frameworks, otherwise record in research.md decision 8 that Macs below 26 have no Translate in 2.5 (clean: the dylib goes in Frameworks, research.md decision 8)
- [X] T043 [P] [US5] Port `desktop/src/core/translation-models.ts` and `lyric-translation.ts` to new `flutter/lib/core/lyric_translation.dart` (language detection through the existing `flutter/lib/core/language.dart`; manifest and SHA-256 pins from Electron's `translation-models.json`; downloads per data-model.md Translation model into `<app data>/translation-models/`)
- [X] T044 [P] [US5] Port `desktop/src/core/translation-cache.ts` to new `flutter/lib/core/translation_cache.dart` (data-model.md Translation cache)
- [X] T045 [US5] New `flutter/lib/engine/translator.dart`: dart:ffi bindings to the four functions, loaded lazily, `ct_translate` on a background isolate; a failed load hides Translate and logs
- [X] T046 [US5] Apple Translation on the Mac: a method channel `translate(lines, from)` in a new `flutter/macos/Runner/Translation.swift` registered from `flutter/macos/Runner/MainFlutterWindow.swift`, ported from `apple/CascadeKit/Sources/CascadeKit/Translation.swift`; macOS 26+ only; preferred over bergamot on the Mac unless `appleTranslationMozillaChosen`
- [X] T047 [US5] Translate bar and translations under each line in `flutter/lib/ui/lyrics_view.dart`, keyed by `lyricsTranslateOn`
- [X] T048 [US5] Settings, Lyrics: `lyricsTranslationEnabled`, the Apple switches on the Mac, and each Mozilla model's status with Download and Remove, in `flutter/lib/ui/settings_panel.dart` (keys per contracts/settings-keys.md)
- [X] T049 [US5] Run quickstart.md "Translation" on winvm, mintvm and this Mac, network off for step 2; update PARITY.md's Translation line

**Checkpoint**: translation works on every 2.5 platform, or the Mac gap below 26 is written down.

---

## Phase 7: User Story 3 - Style menu and theming (Priority: P2)

**Goal**: named presets, server style and a font choice, under Electron's keys.

**Independent Test**: quickstart.md "Style menu and Settings", steps 1 to 3.

### Tests for User Story 3

- [x] T050 [P] [US3] New `flutter/test/core/presets_test.dart` ported from `desktop/test/presets.test.ts` (data-model.md Named presets: format, version, size limit, name rules)
- [x] T051 [P] [US3] New `flutter/test/core/font_test.dart` ported from `desktop/test/font.test.ts` (data-model.md UI font.uiFont)
- [x] T052 [P] [US3] New `flutter/test/core/server_style_test.dart` ported from `desktop/test/server-style.test.ts` (data-model.md Server style: parse, layering, ownValue)

### Implementation for User Story 3

- [x] T053 [P] [US3] Port `desktop/src/core/presets.ts` to new `flutter/lib/core/presets.dart` (nothing stored: Electron keeps no preset list)
- [x] T054 [P] [US3] Port `desktop/src/core/font.ts` to new `flutter/lib/core/font.dart`, stored under `uiFont`
- [x] T055 [P] [US3] Port `desktop/src/core/server-style.ts` to new `flutter/lib/core/server_style.dart`; fetch through Cascade Server when it reports `server-style`, checked against the plugin's controller in `server/`
- [x] T056 [US3] Presets tab in `flutter/lib/ui/style_menu.dart` as Electron's (corrected 2026-12-06, Electron has no saved list): Include toggles, Name, Copy as text and Paste text in `cascade-preset` format (old Flutter `cascadeLook` text still pastes), Export file and Import file (file dialogs through `file_selector`, added 2026-12-06; Export hidden on Android, which has no save dialog there)
- [x] T057 [US3] Font picker in the Style menu's Appearance tab, applied app-wide through the theme in `flutter/lib/ui/widgets.dart`
- [x] T058 [US3] Apply server style over the user's look in the Style menu and Now Playing; admin-only "Set for everyone" disabled with its reason for non-admins (reuses T022), shown only after the server accepts the write (Principle II)
- [x] T059 [US3] Update PARITY.md's "Theme panel, presets, server style, fonts" and "Customization editor and Style Tuning" lines

**Checkpoint**: the Style menu has everything Electron's theme page has.

---

## Phase 8: User Story 4 - Settings cleanup (Priority: P2)

**Goal**: one home per setting, clean tabs, tips and server messages, and the person's own SpicyLyrics key.

**Independent Test**: quickstart.md "Style menu and Settings", steps 4 and 5.

### Tests for User Story 4

- [x] T060 [P] [US4] In `flutter/test/style_settings_test.dart` or a new `flutter/test/settings_panel_test.dart`: no setting label appears in both Settings and the Style menu; data-model.md SpicyLyrics key never lands in shared_preferences

### Implementation for User Story 4

- [x] T061 [US4] List every setting in `flutter/lib/ui/settings_panel.dart` and `flutter/lib/ui/style_menu.dart`; remove each duplicate from the place it fits worse (looks go to the Style menu, behavior to Settings); write the list into this task's commit message
- [x] T062 [US4] Regroup and reword each of the six tabs in `flutter/lib/ui/settings_panel.dart`: group order, shorter titles and subtitles, American English, no em dashes
- [x] T063 [P] [US4] SpicyLyrics key in Settings, Integrations (`flutter/lib/ui/settings_panel.dart` line 336): enter, replace, clear; "A key is saved on this computer." / "No key saved."; stored in the secret store through the same helper `flutter/lib/core/accounts.dart` uses for tokens, one per computer (data-model.md SpicyLyrics key); `flutter/lib/core/lyrics_fetch.dart` uses it only when Cascade Server's SpicyLyrics is unavailable
- [x] T064 [P] [US4] Tips in Settings as Electron shows them (find them in `desktop/renderer.js` and `desktop/index.html`'s settings sections) in `flutter/lib/ui/settings_panel.dart`; the tips themselves in new `flutter/lib/ui/tips.dart` (store key `tips`): song right-click, search key after setup, Style in Now Playing, Translate, Presets
- [x] T065 [P] [US4] Messages in Settings as Electron's (corrected 2026-12-06: Electron's "Messages" group is its Show messages switch for confirmation toasts, store key `toasts`; the server's DisplayMessage already shows through `flutter/lib/core/server_messages.dart`). Advanced messages left out: this app has no background messages for it to switch
- [x] T066 [US4] Update PARITY.md's "Full Settings" line (client certificates still after 2.5)

**Checkpoint**: Settings is clean and the key entry works.

---

## Phase 9: User Story 7 - Local mode (Priority: P2)

**Goal**: folders on this computer as libraries, music and video, as the classic app's Local mode (`docs/local-mode-plan.md`), on Flutter's offline query engine.

**Independent Test**: spec.md User Story 7's; quickstart.md "Local mode" with the test music in `/Users/jonathan/VScode/cascade-local-test-music`.

### Decision

- [X] T086 [US7] The user picks the tag reader (research.md decision 16; picked 2026-12-07: `audio_metadata_reader`, added to `flutter/pubspec.yaml`); `flutter/packaging/flatpak/update-sources.sh` reruns with T077, after a push, since it fetches the app from GitHub

### Tests

- [X] T087 [P] [US7] New `flutter/test/core/local_scan_test.dart` and `local_writes_test.dart` ported from `desktop/test/local-scan.test.ts` and `local-writes.test.ts` (data-model.md Local library.Ids must hash as Electron's; kinds, sidecars, episode, movie and track names, .m3u, `buildCatalog`, playlist ops), leaving out the `playability` cases

### Implementation

- [X] T088 [P] [US7] Port `desktop/src/core/local-scan.ts` to new `flutter/lib/core/local_scan.dart`, pure, without `playability` (research.md decision 4: mpv plays them)
- [X] T089 [P] [US7] Port `desktop/src/core/local-writes.ts` to new `flutter/lib/core/local_writes.dart` (playlist ops and `localQuery` over `flutter/lib/core/offline_query.dart`)
- [X] T090 [US7] New `flutter/lib/core/local_library.dart`, the port of `desktop/local-library.js` (after T086, T088): walk the folders, read tags with `audio_metadata_reader` on a worker isolate (its reads are synchronous) and probe video with mpv, keep `index.json`, `user.json` and `art/` under `appDataDir()/local` (data-model.md Local library: files, limits, store keys); a rescan reads only what changed (mtime and size); progress as it goes; a missing folder hidden, not dropped; folders only from the picker, every path checked for escape; nothing ever written into the folders. Done 2026-12-07 with one change: video streams come from a byte sniff of the MP4 moov box and the Matroska CodecIDs instead of an mpv probe per file (no player spun up per video, and audio-only .webm and .mp4 still land in Music); MP3 length is read from the Xing or Info header, which the reader misses
- [X] T091 [US7] Wire Local mode into `flutter/lib/core/library.dart` through `OfflineState.local` (`flutter/lib/core/offline_mode.dart`): reads answer from `localQuery`; favorites, plays, positions and playlists go to `user.json` through `flutter/lib/core/local_user_data.dart` and T089; web lookups stay on (LRCLIB, Kugou, art, translation models, updates) but nothing goes to a Jellyfin server; the queue saves under `localLastQueue`; server-only controls hidden as the classic app's `local-mode` class hides them (`desktop/styles/`)
- [X] T092 [US7] Playback by file path in `flutter/lib/engine/player.dart` (no stream URL, no transcode; normalization from the tags' ReplayGain); video through the existing video player with embedded subtitle tracks and sidecar .srt, .vtt and .ass from T088
- [X] T093 [P] [US7] Lyrics in Local mode in `flutter/lib/core/lyrics_fetch.dart`: the song's .lrc, else its tagged lyrics, where Jellyfin's lyrics sit in the waterfall (after Kugou and LRCLIB, as in Electron); SpicyLyrics only through the person's own key (the direct client from T063)
- [X] T094 [US7] Local mode screens: the sign-in link from T080 opens the folder picker (`file_selector`'s `getDirectoryPath`), then scan progress, then the library; the first-run wizard's Local path as Electron's; no Home greeting; Settings, Library: the folders with Add folder, Remove and Rescan, each folder its own library under `localLibraryIds` and `localSingleLibraryMode`, and "Use a Jellyfin server instead" / "Use folders on this computer instead", which rebuild the library with nothing of the other mode left (Electron reloads its window). Files: `flutter/lib/ui/sign_in.dart`, `flutter/lib/ui/first_run.dart`, `flutter/lib/ui/settings_panel.dart`, `flutter/lib/ui/pages/home.dart`. Done 2026-12-07 on the current sign-in screen (T080 restyles the link); desktop only, since a phone's folder picker gives a content URI, not a folder; the wizard drops Streaming quality in Local mode; switching to an account from Settings leaves Local mode too
- [X] T095 [P] [US7] Local mode crosses the switch both ways (FR-015): add `libraryMode`, `localLibraryRoots`, `localLibraryIds`, `localSingleLibraryMode` and `localLastQueue` to `flutter/lib/core/electron_import.dart`, and copy the classic app's `local/user.json` in (and back on Switch back); the scan is redone, not copied; cases in `flutter/test/core/electron_import_test.dart` and `electron_export_test.dart`
- [ ] T096 [US7] quickstart.md gains a "Local mode" section (a music folder of FLAC, MP3 and M4A, a video folder with an MKV and an SRT, an .m3u, a file added then Rescan, a folder unplugged, switching modes both ways, SC-005's timing); run it on this Mac, winvm and mintvm; update PARITY.md's Local mode line. 2026-12-07: passed on mintvm (steps 2 to 7, 9: 5,000 songs in 3.8 s first, 2.2 s again) and winvm (steps 2, 3, 5 to 7; a playlist name cannot be typed there by script); left: step 8 and the Mac click-through

**Checkpoint**: Local mode works on its own, and a server sign-in is unchanged.

---

## Phase 10: Polish and cross-cutting

**Purpose**: the see-it-run pass, docs, removing the temporary switch, and the loose ends the stories left (added 2026-12-07: T074 to T085).

- [ ] T067 [P] See the lyrics editor open and save from the Now Playing top bar on Windows, Linux and the Mac; update PARITY.md's Lyrics editor line
- [ ] T068 [P] See Discord Rich Presence show the song on Windows, Linux and the Mac; update PARITY.md's Discord line
- [x] T069 Compare Flutter's shortcuts (`flutter/lib/ui/pages/common.dart` list near line 742) against Electron's full list in `desktop/renderer.js`; add what is missing, Command on the Mac; update PARITY.md's Keyboard shortcuts line
- [ ] T070 [P] Keyboard and screen reader pass over every new control (override dialog, presets, font picker, key entry, translate bar, disabled gated actions) on Windows with Narrator and the Mac with VoiceOver
- [X] T071 [P] README: the Mac section, the outside services list (SpicyLyrics search, ListenBrainz Labs for Spotify ids, and the direct SpicyLyrics client used with the person's own key), and the translation table (Flutter's engines); `CODEMAP.md`: the Flutter Mac updater and the removed native Mac switch Done 2026-12-09: README's Mac install line (the Flutter DMG, Try the new Cascade, Switch back, the Swift Mac app gone), a table of what the Flutter app talks to besides the server (LRCLIB and Kugou, ListenBrainz Labs and Spicy Lyrics only with your own key, Fix the match's search, GitHub releases, Mozilla's model servers, announcements, the Waterfall relay), the translation table's Flutter engines and detection, the building and versions.json lines. CODEMAP already had the Flutter Mac updater and the removed native switch (f0013cb); it gained the changelog's Flutter section and What's New's bundling.
- [X] T072 Remove the losing background option and T031's debug switch once the user picks; keep the `ponytail:` comment out of the final code
- [x] T074 [P] The Electron handover carries 2.5's shared keys both ways: add `lyricStyle` to `_json`, `nowPlayingLayout` to `_strings` (`bar` read as `under`, contracts/settings-keys.md), and `lyricsTranslationEnabled`, `lyricsTranslateOn`, `appleTranslationEnabled`, `appleTranslationMozillaChosen` to `_bools` in `flutter/lib/core/electron_import.dart`; first check that the knob names in Electron's `lyricStyle` are the ones `LyricStyleTuning` reads, and whether `lyricStyleDefaultsSeen` has to come along so the defaults revision does not rewrite it; cases in `flutter/test/core/electron_import_test.dart` and `electron_export_test.dart`
- [x] T075 [P] Switch back writes the SpicyLyrics key into the classic app's `spicyLyricsKey` (data-model.md SpicyLyrics key) when its config.json has none, in `electronExport` (`flutter/lib/core/electron_import.dart`) or `switchBack` (`flutter/lib/core/switch_back.dart`), so a key entered here is not lost; a case in `flutter/test/core/electron_export_test.dart`
- [X] T076 [P] The rest of Electron's tips in `flutter/lib/ui/tips.dart` wherever Flutter has the control, same key and text as `desktop/renderer.js` (card-menu 1108, queue-row 1101, playlist-drag 1105, tour-settings 1118, offline-pill 9440, video-keys 10605, np-more 10611, automix 10613, lyrics-link and lyrics-mark 10760); list the ones with no Flutter control yet on PARITY.md's Tips line Built 2026-12-09: card-menu (MediaCard), queue-row (Up next rows), tour-settings (the Settings row, `chained` so it follows search-key without the 90 s wait), offline-pill (text says the sidebar turns it off, since Flutter has no downloads view behind the pill), video-keys (the full screen button; `?` marks it seen) and playlist-drag (on Edit, where rows move here). The ones with no Flutter control are listed on PARITY.md's Settings line.
- [ ] T077 [P] Run `flutter/packaging/flatpak/update-sources.sh` so the Flatpak's generated sources include `file_selector` (added in T056), and see the `flatpak` job in `.github/workflows/flutter.yml` go green; the Flatpak stays held until 3.0, this only keeps its build from rotting Blocked 2026-12-09 on a push: update-sources.sh and build-local.sh fetch the app from GitHub at a tag or commit, and origin/dev's pubspec.lock does not have file_selector yet (dev was 52 commits ahead). The flatpak job already runs update-sources.sh at $GITHUB_SHA on every run, so its first run after the push is the check; the committed generated/ only matters when copying to Flathub at 3.0. The manifest template now copies CHANGELOG.md for What's New (T079).
- [X] T078 CHANGELOG.md 2.5.0: give the Flutter app a place in the format first (`desktop/src/core/changelog.ts` PLATFORM_TITLES says Mac is the scrapped native app; add a platform or redefine one, then its test `desktop/test/changelog.test.ts`, CHANGELOG.md's format paragraph, and `shared/scripts/site-data.mjs` if the site lists it), then write the 2.5.0 section, one paragraph per line; `node shared/scripts/changelog-section.mjs 2.5.0` must print it, or the release job refuses Decided 2026-12-08: a new `### Flutter` heading beside Desktop (Electron), Apple and Android; `### Mac` leaves the format paragraph and new entries, but the parser keeps reading it so old entries still parse. Jon writes the 2.5.0 prose himself: this task changes the format and leaves a 2.5.0 skeleton under `### Flutter` and `### Desktop` plus a list of what shipped (from the work log) for him to pick from. Built 2026-12-09: `flutter` added to `desktop/src/core/changelog.ts` (printed right after Desktop; Mac still parses), its test, the format paragraph; `shared/scripts/site-data.mjs` passes platforms through untouched, so nothing there. The 2.5.0 skeleton is dated 2026-12-09 as a placeholder, and `changelog-section.mjs` now refuses notes holding `TODO(`, so the release job cannot ship the skeleton. The list to pick from is `specs/001-flutter-2-5-release-cut/changelog-2.5.0-picklist.md`.
- [X] T079 What's New after the Electron handover: the user decides whether 2.5 has it; if yes, build it in a new `flutter/lib/ui/whats_new.dart` from `docs/demos/wizard-tuning.html`'s What's New mode (tuned values as defaults), shown once after the handover's first launch; if no, record that in research.md and drop the mode from the demo Decided 2026-12-08: yes, and wider than the handover: shown once on the first launch of each new version, the handover included. Its text is that version's `### Flutter` section of CHANGELOG.md, bundled into the app at build time (so it waits on T078 and Jon's notes), the hero shows the version, and a link opens the full changelog on the site. Nothing shown when the version has no Flutter section. Built 2026-12-09 in `flutter/lib/ui/whats_new.dart`: CI (and the Flatpak manifest) copies CHANGELOG.md into `flutter/assets/whats-new/` before building, since a pubspec asset outside the package writes outside flutter_assets; the app reads its version's Flutter section (a beta reads its release's), skips it while it holds `TODO(`, and shows nothing in a local build. Shown after the wizard, never in the same launch as a fresh setup, then the update offer. "Full changelog" opens CHANGELOG.md on GitHub's stable branch: the site has no changelog page, only changelog.json. The demo's "Show me around" button was left out (no tour to start); its hand-written icon bullets became the Markdown's items.
- [X] T080 [P] Sign-in screen as Penpot's "Flutter / Desktop / Sign in" (page Flutter, board `2188d090-47ce-803e-8008-e579acf6b2e4`; read its shapes through the Penpot MCP, since exports drop the text) in `flutter/lib/ui/sign_in.dart`: an art side 620 wide (gradient, five 16-radius tiles at 220, 170, 140, 110 and 84) and a form column 520 wide; headline "Login to Jellyfin" (the user's words, 2026-12-07, in place of the concept's "Welcome to your Cascade"), the subtitle, the "Server address" field, then a check and "Found it: <server name>, Jellyfin <version>" in the accent once `/System/Info/Public` answers (the concept's song and film counts need a sign-in, so they are left out); the Quick Connect card (eyebrow, code, explanation) fetches its code by itself once the server is found, its button reads "Waiting for approval" while polling, with "Sign in with a password instead" beside it; "Or use a folder on this computer" opens Local mode's folder picker (T094), hidden until US7 lands. Keep the reverse proxy headers, Add account mode and every error message; one column with no art side below 900 wide and on phones. Golden of both widths in `flutter/test/sign_in_test.dart` Confirmed 2026-12-08: Quick Connect first, straight to the password form when the server has it off; the Local mode link stays hidden for 2.5. Built 2026-12-09: as the board at 1440; between 900 and 1300 wide the art side gives way (scaled to fit) and the padding drops to 40 so the form keeps its 520; tests are structure, not goldens, since CI runs on Linux (wide, narrow, in between). The folder link was already live from T094; the user chose to keep it visible for 2.5 (2026-12-09), replacing the earlier "stays hidden".
- [X] T081 [P] Server discovery in new `flutter/lib/core/server_discovery.dart`: (1) LAN: Jellyfin's UDP broadcast `who is JellyfinServer?` to port 7359 on 255.255.255.255 and each interface's broadcast address, replies (`Address`, `Id`, `Name`) gathered for 2 s; (2) saved: every account's server in `flutter/lib/core/accounts.dart` and the last `server`; (3) VPN peers, desktop only: `tailscale status --json` and `netbird status --json` when either is installed (the Mac's Tailscale CLI lives inside Tailscale.app), each online peer's addresses checked on 8096 (http) and 8920 (https) with `GET /System/Info/Public`, 1.5 s timeout, at most 8 at once. Nothing else is sent anywhere, and processes run with fixed arguments, no shell. Results are deduplicated by server `Id` and carry name, address, version and how they were found (LAN, VPN, Saved). macOS needs `NSLocalNetworkUsageDescription` in `flutter/macos/Runner/Info.plist` for the broadcast. Tests with a fake socket and fake process runner in `flutter/test/core/server_discovery_test.dart`; README notes that a Jellyfin in Docker needs 7359/udp published to be found Confirmed 2026-12-08: all three sources. Built 2026-12-09: a LAN reply whose IP is not the sender's (Docker reports 127.0.0.1) takes the sender's IP, same scheme and port; seen on the Mac finding ChaosStreams at 192.168.1.94 over the LAN and at 10.100.6.53 over NetBird. Version is not carried per row (the LAN reply has none); the Found it line reads it once a server is picked.
- [X] T082 Servers found on the sign-in screen (after T080 and T081): draw the list on the Penpot board beside the Sign in concept first, user approves, then build it in `flutter/lib/ui/sign_in.dart` under the address field: one row per server with its name, address and a LAN, VPN or Saved pill; clicking one fills the address and checks it; Refresh; the search runs when the screen opens; while it runs, "Looking for servers…"; with none, "Nothing found. Type your server's address instead." Shows in Add account too. Keyboard and screen reader labels per T070 Confirmed 2026-12-08: the Penpot mock-up first, approved before building. Drawn and approved 2026-12-09: three boards on the Flutter page right of the Sign in board, "Flutter / Desktop / Sign in, Servers found (T082)" (`00ba55af-0fbf-8090-8009-11bb666eae8e`), "..., Looking for servers (T082)" (`00ba55af-0fbf-8090-8009-11bb6ba42f68`) and "..., Nothing found (T082)" (`00ba55af-0fbf-8090-8009-11bb6de29e26`): a "Servers found" eyebrow with Refresh on the right (dimmed while searching), a 14-radius card of 56-high rows (name 14/600 over address 12, an uppercase LAN, Saved or VPN pill in the accent at 14% behind), 1 px dividers, hover fill #18222E; the Quick Connect card shows only once a server is picked or typed. Built 2026-12-09 in `flutter/lib/ui/sign_in.dart`, tested in `flutter/test/sign_in_test.dart`; the list hides once a server answers and in the password form.
- [x] T083 [P] No demo in release builds: hide "Look around the demo instead" (`flutter/lib/ui/sign_in.dart` line 314) when `kReleaseMode`, through a `showDemo` parameter so widget tests can still reach it; the demo data in `flutter/lib/core/data.dart` and `useDemo` stay for tests and debug runs; a test that the release sign-in has no demo button
- [x] T084 Vinyl crossfade concept: the user tunes `docs/demos/vinyl-crossfade.html` (sleeve slides left without leaving, the next sleeve comes up and its record slides out and spins up, then the old record goes back into its sleeve and the sleeve is tossed) and says yes, no, or what to change; record the tuned values in research.md
- [x] T085 Build the vinyl crossfade if T084 is a yes: a `vinyl` cover animation in `ArtStack` (`flutter/lib/ui/widgets.dart`), driven by the held-crossfade timing already there (`_held`, `_schedule`, `Player.crossfadeLeft`) with T084's values as constants; records drawn by a CustomPainter (grooves, label in the song's album colors from `flutter/lib/core/album_colors.dart`, a fixed sheen), spinning while playing; a skip with no crossfade plays it in `coverAnimSeconds`, a skip back plays it in reverse, Reduce motion crossfades; "Vinyl" in the Transitions tab's Style choices in `flutter/lib/ui/style_menu.dart` (whether it becomes the default is the user's call); goldens at 0, 0.5 and 0.93 of a held crossfade in `flutter/test/`
- [X] T097 Search: stop navigating on typing; show a dropdown of top matches under the title bar field (overlay in flutter/lib/ui/desktop.dart SearchField, reusing LibraryScope.search from flutter/lib/core/library.dart:898), and open the full Search page (browse.dart SearchPage) only on Enter or "See all results" (debug-items.md item 1) Built 2026-12-09: SearchField is now stateful with an OverlayPortal under it (4 songs, 3 artists, 3 albums, 3 movies, 3 shows, then See all results), kept open while the field or a match has focus, arrow keys move through it, picking a row clears the search; tested in `flutter/test/search_dropdown_test.dart`, which also caught the Search page handing setState a Future (an assertion in debug runs), fixed.
- [X] T098 Video: default subtitles to the system language; in flutter/lib/ui/video_player.dart _start set mpv slang from Platform.localeName and subs-fallback=no before _p.open so a foreign default-flagged track (Arabic) no longer shows (debug-items.md item 2) Built 2026-12-09: `mpvLanguages` in `flutter/lib/core/language.dart` gives the 2-letter code plus its ISO 639-2 tags (`en,eng`, `de,ger,deu`), since containers tag 3-letter; forced tracks for the audio's language still show (mpv's subs-fallback-forced); Local mode's picked sidecar file is unchanged.
- [x] T099 Series page: show an episode thumbnail (Primary image, j.image width 400, Cover widget, resume bar) in each episode row in flutter/lib/ui/pages/browse.dart VideoPage (debug-items.md item 3; the user confirmed 2026-12-08 that "cover previews" means these)
- [x] T100 Series page: season picker pill (flutter/lib/ui/pages/browse.dart VideoPage) showing one season's episodes at a time, defaulting to the first season with unwatched episodes (debug-items.md item 4)
- [x] T101 Series page: episode grid mode (CardGrid 16:9, MediaCard with number, title and thumbnail) with a list/grid toggle saved under a new "episodeView" key, in flutter/lib/ui/pages/browse.dart VideoPage (debug-items.md item 5)
- [X] T102 Touch Bar: drive and show the video player's volume while a video is open; add a videoVolume notifier and setter in flutter/lib/ui/video_player.dart and use them in the Touch Bar volume action and state in flutter/lib/ui/desktop.dart (lines ~120 and ~144) (debug-items.md item 6) Built 2026-12-09 on T103's `VideoSession` (`flutter/lib/platform/media_controls.dart`) rather than a new notifier: it carries the video's volume and a setter, and the Touch Bar follows `videoSession` and the open session. The Touch Bar's play, pause, skip and seek still drive the music during a video; not in scope.
- [x] T103 Video in the system's Now Playing, as in Electron (renderer.js 6421: one media session for music and video, the series name as the album): while a video is open it holds the session from flutter/lib/platform/media_controls.dart (audio_service on Linux, macOS and Android, SMTC on Windows) with its title, episode line, poster or thumbnail, length and position, and play, pause, stop, seek and next or previous episode go to the video; the music's session comes back when the video closes. The system's own pause (AirPods out, headphones unplugged, media keys, Control Center) then pauses the video with no special case. Set from flutter/lib/ui/video_player.dart initState, dispose and its position updates; check AirPods on the Mac (debug-items.md item 7)
- [X] T104 No setup wizard after a switch, either way, since the settings came along: (1) Flutter side: `electronSettings` in `flutter/lib/core/electron_import.dart` sets `flutterWizardSeen` to Flutter's current revision when the classic config has `wizardSeenRevision` > 0 or `firstRunWizardSeen` true (Electron's `_wizardSeenRevision`, `desktop/renderer.js` 2337); move `firstRunRevision` from `flutter/lib/ui/first_run.dart` to core so the import can read it. The revisions are each app's own (Electron 5, Flutter 1), so this maps "seen there" to "seen here" rather than copying the number, and a later Flutter revision still shows its new steps. (2) Switch back: `electronExport` writes `firstRunWizardSeen: true` when the classic file has neither key and `flutterWizardSeen` is set, so the classic app treats it as an update (only steps newer than its revision 1, no welcome), not a first run; it never lowers a `wizardSeenRevision` already there. Cases in `flutter/test/core/electron_import_test.dart` (both Electron keys, neither, revision 0) and `electron_export_test.dart` (written only when absent). Check: a fresh Flutter profile with CASCADE_ELECTRON_CONFIG pointing at a config that saw the wizard goes straight to Home after the handover Built 2026-12-09: `firstRunRevision` and `firstRunSeenKey` now live in `flutter/lib/core/electron_import.dart` beside `electronWizardSeen`; both directions tested. The CASCADE_ELECTRON_CONFIG run is under To Verify.
- [x] T105 Cascade Server finds each song's tempo (speed only, no beat positions; good enough is the bar), kept in a new `tempo.json` store like `explicit.json` with its source, in order: (1) the file's own BPM tag through TagLib# (`Tag.BeatsPerMinute`, beside `Explicit/TagReader.cs`'s ISRC); (2) Deezer's `bpm`, taken from the track record the explicit lookup already fetches by ISRC (`AskDeezerAsync` in `Explicit/ExplicitResolver.cs`, `/track/isrc:`), else one `/track/{id}` request under the same `DeezerGate` when the match came from search, whose results carry no BPM; Deezer's 0 means none (2 of 6 popular songs had one, 2026-12-08); (3) an estimate: Jellyfin's ffmpeg (as `AnimatedArt/` finds it) decodes 60 s from 30% in to mono 11025 Hz, energy-flux onsets, autocorrelation over 60 to 200 BPM, no FFT needed. Filled by the Find explicit task's pass (or a sibling task) and on first request; a switch in the plugin's settings for the estimate, since it decodes audio. Served as a `tempo` capability: `GET /CascadeServer/Tempo/{itemId}` answers `{bpm, source}`. Unit tests for the source order and the estimator on generated click tracks at 90, 120 and 174 BPM
- [x] T106 The vinyl record turns at the song's tempo once T085 and T105 are in: one turn per bar (BPM / 4), halved or doubled into 25 to 45 rpm so a tempo read at half or double speed lands the same, and 33⅓ when the server has no tempo, no Cascade Server, or Local mode without a BPM tag (read it there if `audio_metadata_reader` exposes one); the rpm eases over the crossfade rather than jumping; fetched only while the Vinyl transition is chosen. In `flutter/lib/ui/widgets.dart`'s vinyl painter and the player's song change
- [ ] T073 Run all of quickstart.md on Windows, Linux and the Mac, then `flutter analyze`, `flutter test`, `npm test` and `npm run typecheck`; PARITY.md's header date and commit updated

---

## Dependencies and execution order

### Phases

- **Setup (1)**: none.
- **Foundational (2)**: after Setup. Blocks the Mac checks in every story, not the Windows and Linux work.
- **US1 (3)**: after Foundational. T016 (CI) can start right away.
- **US6 (4)**: after Setup only. T022 is reused by T058.
- **US2 (5)**: after Setup only. T036 needs Foundational for the Mac measurement.
- **US5 (6)**: T040 to T042 (native build) can start right after Setup and should, since they are the longest job. T046 needs Foundational.
- **US3 (7)**: after Setup; T058 after T022.
- **US4 (8)**: after Setup; T061 after US3's Style menu changes settle, so duplicates are judged against the final menu.
- **US7 (9)**: after Setup; T086 first (the user's pick), T090 after T086 and T088, T091 to T095 after T090; T094 after T080.
- **Polish (10)**: after every story; T072 waits on the user's pick from T036. T079 and T084 wait on the user's call; T082 after T080 and T081; T085 after T084. T073 runs last, after T067 to T071 and T074 to T085.

### Inside each story

Tests first and failing, then `core/` ports, then UI, then the see-it-run step and PARITY.md.

### Parallel opportunities

- Setup: T002 and T003.
- US1: T006, T007, T008, T009 together; T016 alongside everything.
- US6: T018 and T019.
- US2: T024, T025, T026, T027, T028 together.
- US5: T037, T038, T039, T043, T044 together while T040 to T042 build.
- US3: all three tests and all three ports (T050 to T055).
- US4: T063, T064, T065.
- US7: T087, T088, T089 together; then T093 and T095 beside T091 and T092.
- Across stories: US1 (Electron and CI files), US6 (remote and gating), US5's native build and US3's core ports touch different files and can run side by side. Memory note ration-subagent-usage caps it at two agents at once.

### Parallel example: User Story 2

```text
T024 album_colors_test.dart   T027 album_colors.dart
T025 layout migration test    T028 settings.dart + style_menu.dart + first_run.dart
T026 spicy override test
```

## Implementation strategy

### MVP

Phases 1 and 2, then US1. That gives a Mac 2.5 that people can reach and that updates itself, which is the one thing with no fallback. Stop and run quickstart.md's Mac section before going on.

### Then

1. US6, small and correctness-critical.
2. Start US5's native build (T040 to T042) in the background, since it has the longest lead time.
3. US2, then the user picks a background (T036).
4. Finish US5, then US3, then US4.
5. US7 (Local mode), once the user picks the tag reader (T086).
6. Polish, then the 2.5 beta.

Each story ends with its PARITY.md update, so the parity file always says where 2.5 stands.
