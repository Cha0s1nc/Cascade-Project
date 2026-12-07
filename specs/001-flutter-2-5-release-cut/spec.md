# Feature Specification: Flutter 2.5 release cut

**Feature Branch**: `dev` (feature folder `001-flutter-2-5-release-cut`)
**Created**: 2026-12-03
**Status**: Draft
**Input**: The Flutter to-do note in the Obsidian vault (`Cascade/To do - Flutter.md`), checked against `flutter/PARITY.md` at 8c52d58 and settled in an interview on 2026-12-03.

## Decisions from the interview (2026-12-03)

- This spec covers what **2.5**, the first Flutter release, must ship. Everything else on the to-do note is sorted into "after 2.5" below and gets its own spec later.
- **2.5 ships on Windows, Linux and macOS.** The Swift Mac app is scrapped: Flutter is the Mac app. No release ever shipped the Swift Mac DMG (checked against GitHub Releases v2.0.0 to v2.5.0-b1), so Mac users today are on Electron.
- Electron's switch button moves people to Flutter on every desktop OS, Mac included. "Try the native Mac app" goes away.
- The Swift Mac code (`apple/App/Mac`, the CascadeMac target) is deleted in its own commit after 2.5 ships. iOS, tvOS and CascadeKit stay.
- Local mode and the Cha0s Stream control server are built before 3.0, not dropped.
- **Changed 2026-12-07**: Local mode moves into 2.5 as User Story 7, music and video, so the redesigned sign-in screen can offer "Or use a folder on this computer". The control server stays after 2.5.
- The "Player bar stays" Now Playing layout is removed. Anyone on it moves to "Controls under the art".

## User Scenarios and Testing

### User Story 1 - Mac users move to Flutter (Priority: P1)

A Mac user on Electron presses the switch button in Settings, About and lands in the Flutter app in place, still signed in, with their settings.

**Why this priority**: without it 2.5 has no Mac release.

**Independent Test**: on the Mac, a packaged Electron build pointed at a fake release list switches to a Flutter Mac DMG, and the Flutter app starts signed in with Electron's settings. Then Flutter updates itself from the same fake list.

**Acceptance Scenarios**:

1. **Given** Electron on arm64 macOS and a release with a Flutter Mac asset, **When** the user presses the switch button, **Then** the Flutter app replaces Electron in /Applications under the same bundle id, imports the token, device id and settings, and checks the sign-in with GET /Users/Me before Electron's files are touched.
2. **Given** the Flutter Mac app, **When** a newer release exists, **Then** it updates itself in place the way Electron's `mac-update.js` does.
3. **Given** the Flutter Mac app before 3.0, **When** the user picks Switch back, **Then** Electron returns with the settings carried back.

### User Story 2 - Now Playing polish (Priority: P1)

**Acceptance Scenarios**:

1. **Given** Now Playing open, **Then** its background is soft color blobs from the cover, as in Electron (vivid in dark mode, pale and multiplied in light mode), with Background dim acting as the scrim. A temporary debug switch shows the blobs over a faint blurred cover instead, so the two can be compared; it is removed before 2.5.
2. **Given** the album colors are extracted, **Then** Now Playing's accent and tint follow them, as the desktop's albumColors tuning does.
3. **Given** a layout with the Lyrics/Queue switch, **Then** the switch sits centered over the panel it changes.
4. **Given** a stored `nowPlayingLayout` of `bar` (or none), **Then** Flutter shows "Controls under the art", and the Style menu and first run no longer offer "Player bar stays".
5. **Given** SpicyLyrics matched the wrong song, **When** the user opens the override, **Then** they can search SpicyLyrics, pick the right result and nudge its timing; the choice is kept per account on this device and used every time that track plays.

### User Story 3 - Style menu and theming (Priority: P2)

**Acceptance Scenarios**:

1. **Given** the Presets tab, **Then** the user can name a look, pick its parts (theme, lyrics) and share it as text or a file in Electron's `cascade-preset` format, and paste or import one, as Electron does (Electron keeps no saved list of presets; corrected 2026-12-06).
2. **Given** a server with Cascade Server's `server-style` capability, **Then** the server owner's look applies as the desktop applies it, and an admin can set it.
3. **Given** the Appearance tab, **Then** the user can pick a font, stored under Electron's `uiFont` key.

### User Story 4 - Settings cleanup (Priority: P2)

**Acceptance Scenarios**:

1. **Given** a setting that lives in both Settings and the Style menu, **Then** it lives in one place only.
2. **Given** each Settings tab, **Then** groups, labels and subtitles read cleanly (regroup and reword).
3. **Given** the gaps PARITY.md lists for Full Settings, **Then** tips (Electron's one-time feature tips, with Show tips and Reset tips) and messages (Electron's Show messages switch for confirmation toasts) are there. Client certificates come after 2.5. (Corrected 2026-12-06: Electron's "Messages" group is its toast switch; the server's own DisplayMessage was already shown.)
4. **Given** Settings, Integrations, **Then** the user can enter, replace and clear their own SpicyLyrics key, kept in the system's secret store (the 0600 file on the Mac), one per computer as in Electron.

### User Story 5 - Lyrics translation (Priority: P2)

**Acceptance Scenarios**:

1. **Given** a lyric sheet in Japanese, Korean, Chinese (either script) or Spanish on Windows or Linux, **When** the user presses Translate, **Then** the line translations come from Mozilla's bergamot engine running on the device, with the model downloaded on first use.
2. **Given** the Mac, **Then** translation uses Apple's Translation framework through the Swift service plugin, which covers all five of those languages and more.
3. **Given** no network, **Then** a downloaded model still translates, and nothing about the lyrics leaves the machine.

### User Story 6 - Correctness before release (Priority: P1)

**Acceptance Scenarios**:

1. **Given** a cast controller or a Waterfall host, **Then** the remote command gate consults `core/ownership.dart` and the two no longer fight over playback.
2. **Given** a user without the right, **Then** admin-only and delete actions show disabled with "Needs a Jellyfin admin account" (or the deletion equivalent), as Electron does, readable by screen readers.
3. **Given** an account switch, **Then** isAdmin and canDelete come from the new account and never carry over.

### User Story 7 - Local mode (Priority: P2)

Someone with no Jellyfin server, or who wants a folder of their own files, points Cascade at folders on their computer and uses them as the library: music and video, with Cascade's lyrics, crossfade, EQ, theming and translation. It is a separate mode from a Jellyfin server, picked on the sign-in screen and switchable in Settings, as in the classic app (`docs/local-mode-plan.md`).

**Why this priority**: the classic app has it, 3.0 needs parity, and the new sign-in screen offers it.

**Independent Test**: with no server, choose a folder of FLAC, MP3 and M4A files plus a video folder with an MKV and an SRT; browse albums, artists, genres and shows; play with crossfade; see lyrics from an .lrc; favorite a song, quit, and see it still favorited.

**Acceptance Scenarios**:

1. **Given** the sign-in screen, **When** the user picks "Or use a folder on this computer" and chooses a folder, **Then** Cascade scans it with visible progress and opens to a library built from its tags, with no request sent to any Jellyfin server.
2. **Given** several folders, **Then** each is its own library, and the library choices (merged or one at a time) work as they do with a server.
3. **Given** a video file in a format Chromium cannot play (MKV, HEVC, AC3), **Then** it plays, since playback is mpv's, with its embedded and sidecar subtitles.
4. **Given** a song with an .lrc file or tagged lyrics, **Then** they show where Jellyfin's lyrics would; SpicyLyrics works with the person's own key.
5. **Given** favorites, plays, positions and playlists made in Cascade, **Then** they survive a rescan and a restart, and the folders themselves are never written to.
6. **Given** a classic app user in Local mode, **When** they switch to the new app, **Then** they land in Local mode with the same folders, favorites and playlists.

### Edge Cases

- A Mac that still has a Swift debug build installed (only the maintainer's) shares the `xyz.chaosinc.cascade` defaults domain; Flutter's keys carry the `flutter.` prefix, so nothing collides, and no Swift import is written.
- A SpicyLyrics override pointing at a result that no longer exists falls back to the automatic match.
- The bergamot library failing to load (missing CPU feature, broken download) hides Translate instead of crashing.
- A translation model download that stops halfway is discarded, not used.
- A Local folder that is gone (unplugged drive, unmounted share) shows as missing with Locate and Remove, and its items are hidden, not deleted, until it is back.
- A file that cannot be read for tags in 30 s is listed under its file name, not left out.
- A symlink or a path in an .m3u that leads outside the chosen folders is ignored.

## Requirements

### Functional Requirements

- **FR-001**: Flutter MUST build, package and update itself on arm64 macOS under the bundle id `xyz.chaosinc.cascade`.
- **FR-002**: Electron's switch button MUST move to Flutter on Windows, Linux and macOS; the Swift Mac switch and the `build-mac-native` job MUST be removed.
- **FR-003**: Now Playing MUST draw Electron's album color background and apply album colors to its accent.
- **FR-004**: The `bar` Now Playing layout MUST be removed in Flutter, read as `under`.
- **FR-005**: The Lyrics/Queue switch MUST sit over the panel it controls.
- **FR-006**: SpicyLyrics MUST accept a per-track pinned match and timing offset, stored per account on the device.
- **FR-007**: The Style menu MUST offer named presets, server style and a font choice under Electron's store keys.
- **FR-008**: Settings MUST have no duplicate settings, MUST be regrouped and reworded, and MUST gain Electron's Tips and Messages groups.
- **FR-009**: The user's SpicyLyrics key MUST be entered in Settings and kept in the secret store.
- **FR-010**: Lyrics translation MUST run on the device: bergamot on Windows and Linux, Apple Translation on the Mac.
- **FR-011**: Shared ownership MUST gate remote commands.
- **FR-012**: Permission-gated actions MUST show disabled with the reason, as Electron does.
- **FR-013**: The lyrics editor, Discord and keyboard shortcuts MUST be seen running on each 2.5 platform, and shortcuts MUST be checked against Electron's full list.
- **FR-014**: Local mode MUST use folders on the computer as libraries for music and video, under Electron's store keys and ids, and MUST NOT send anything to a Jellyfin server or write to the folders.
- **FR-015**: Local mode MUST carry over from the classic app on the switch, and back on Switch back.

### After 2.5 (out of scope here, before 3.0)

Metadata editor; video downloads; the rest of Video (transcode fallback, external subtitles, trickplay); the rest of Offline Mode (lyrics, video, resume, held plays, storage limit); the Cha0s Stream control server; Miniplayer as a second window; client certificates (a .p12 file); Discord cover art; the Android APK; Android translation.

## Success Criteria

- **SC-001**: A Mac Electron user reaches Flutter with one button and is still signed in.
- **SC-002**: Every "2.5" line above reads "built" in PARITY.md with what was seen running and where.
- **SC-003**: Now Playing with the new background uses no more CPU than the current BlurredCover on the Mac (27.4% with plain lyrics, measured 2026-11-29).
- **SC-004**: A Japanese lyric sheet translates on Windows, Linux and Mac with the network off after the model is present.
- **SC-005**: A 5,000-song folder scans in under 2 minutes on the first run and under 10 s on a rescan with nothing changed, on this Mac.
