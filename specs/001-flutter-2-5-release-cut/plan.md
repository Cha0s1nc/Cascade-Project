# Implementation Plan: Flutter 2.5 release cut

**Branch**: `dev` (feature folder `001-flutter-2-5-release-cut`) | **Date**: 2026-12-03 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `specs/001-flutter-2-5-release-cut/spec.md`, written from the 2026-12-03 interview. Describes dev at 8c52d58.

## Summary

Ship Flutter 2.5 on Windows, Linux and macOS. The Mac moves from the scrapped Swift port to the Flutter app, reached from Electron's existing switch button. Around that: Now Playing polish (Electron's album color background, album colors, the switch over its panel, the "Player bar stays" layout removed, a SpicyLyrics override), the Style menu's missing pieces (named presets, server style, fonts), a Settings cleanup with the SpicyLyrics key, on-device lyrics translation (native bergamot on Windows and Linux, Apple Translation on the Mac), and two correctness fixes (shared ownership, permission gating). Almost all of it is a port of desktop code that already exists in `desktop/src/core/`, so the work is porting plus tests, not design.

## Technical Context

**Language/Version**: Dart 3.12 / Flutter 3.44 (`flutter/`); Swift 6 for the Mac service plugin; C++ (bergamot-translator 0.4.9, built from source) behind dart:ffi; TypeScript in `desktop/` for the Electron switch button.

**Primary Dependencies**: Already installed: media_kit, window_manager, desktop_webview_window, flutter_secure_storage, ffi, http, shared_preferences. New: the bergamot-translator native library (approved in the interview); `file_selector` (approved 2026-12-06); `audio_metadata_reader` for Local mode's tags (the user's pick 2026-12-07, research.md decision 16).

**Storage**: shared_preferences under Electron's electron-store key names; the secret store (0600 file on the Mac) for tokens and the SpicyLyrics key; files under the app data folder for translation models and the translation cache.

**Testing**: `flutter analyze` and `flutter test` in `flutter/`; `npm test` at the root; `npm run typecheck` in `desktop/`. Seen running on winvm, mintvm and this Mac against jellyfin12 with reports off.

**Target Platform**: Windows 10+ x64, Linux x64 (glibc 2.39+, tarball), macOS 15+ arm64.

**Project Type**: desktop app (Flutter), plus a small change to the Electron desktop app and CI.

**Performance Goals**: Now Playing on the Mac no heavier than today's BlurredCover (27.4% CPU, 306 MB with plain lyrics). A lyric sheet translates in under 3 s once its model is loaded.

**Constraints**: on-device translation only; no shared keys; Electron's store keys and formats wherever the behavior is shared; Apple builds arm64 only.

**Scale/Scope**: 15 functional requirements; 3 platforms; about 8 desktop core modules to port (album-colors, presets, font, server-style, lyric-translation, translation-cache, translation-models, the Spicy search path).

## Constitution Check

*Checked before research and again after design. Constitution v1.0.0.*

| Principle | Check | Result |
| --- | --- | --- |
| I. One UI per platform family | The Mac moves to Flutter, which is what Principle I already says. Its clause keeping the Swift Mac app on fixes "until parity" no longer holds: amended in this change (see Complexity Tracking). Store keys follow Electron (`presets`, `uiFont`, `nowPlayingLayout`). | Pass with amendment |
| I. Same defaults | Removing `bar` changes the default only in Flutter. Electron is sunsetting and keeps its own; recorded as a deliberate difference. | Justified below |
| II. Server is the truth | Server style writes go through Cascade Server and are read back; the SpicyLyrics search is a read; no new writes to Jellyfin. | Pass |
| III. Say what leaves the machine | New outside contact: Mozilla's model downloads (the same host Electron already uses, already listed). SpicyLyrics search uses the person's own key. Translation runs on the device. The key goes in the secret store. | Pass |
| IV. Tested logic | Album colors, presets, fonts, server style, translation models and cache, the Spicy override, layout migration and the ownership gate all go in `flutter/lib/core/` with tests ported from the desktop's own cases. | Pass |
| V. Simplicity | Ports, not rewrites. One new native dependency, approved. The blob comparison switch is temporary scaffolding, marked `ponytail:` and removed before 2.5. | Justified below |
| VI. Accessible and calm | Disabled actions carry their reason for screen readers; the new background respects Reduce motion; blob text keeps 4.5:1 with the scrims. | Pass, verify in quickstart |

Re-check after design: no new violations. The FFI contract keeps the native surface to four functions, and the Mac plugin stays a service with no UI, as Principle I allows.

## Project Structure

### Documentation (this feature)

```text
specs/001-flutter-2-5-release-cut/
├── spec.md
├── plan.md              # this file
├── research.md          # decisions and their reasons
├── data-model.md        # stored values and their keys
├── quickstart.md        # how to see each piece working
└── contracts/
    ├── settings-keys.md     # store keys shared with Electron
    ├── bergamot-ffi.md      # the native translation surface
    └── mac-release.md       # the Mac asset, updater and switch
```

### Source Code (repository root)

```text
flutter/
├── lib/core/
│   ├── album_colors.dart        # new, port of desktop/src/core/album-colors.ts
│   ├── presets.dart             # new, port of presets.ts
│   ├── font.dart                # new, port of font.ts
│   ├── server_style.dart        # new, port of server-style.ts
│   ├── lyric_translation.dart   # new, port of lyric-translation.ts + translation-models.ts
│   ├── translation_cache.dart   # new, port of translation-cache.ts
│   ├── spicy_lyrics.dart        # add search and the per-track override
│   ├── settings.dart            # layout migration, new keys
│   ├── accounts.dart            # override key joins the per-account set
│   ├── ownership.dart           # already ported; now consulted
│   ├── update_release.dart      # Mac asset name
│   └── updater.dart             # Mac in-place swap
├── lib/engine/translator.dart   # new, dart:ffi binding to bergamot
├── lib/platform/remote.dart     # command gate through ownership
├── lib/ui/now_playing.dart      # background, switch position
├── lib/ui/style_menu.dart       # presets, server style, font; bar layout removed
├── lib/ui/first_run.dart        # bar layout removed
├── lib/ui/settings_panel.dart   # cleanup, Spicy key, tips, messages
├── lib/ui/pages/common.dart     # disabled-with-reason gating
├── macos/                       # bundle id xyz.chaosinc.cascade, Translation plugin
├── native/bergamot/             # new, CMake build of bergamot-translator for Windows and Linux
└── test/                        # one test file per new core module

desktop/
├── main.js                      # try-flutter on darwin; try-native-mac removed
├── renderer.js                  # one switch button on every OS
└── src/core/update-release.ts   # flutterAssetName for darwin arm64

.github/workflows/build.yml      # Flutter Mac DMG; build-mac-native removed after 2.5
```

**Structure Decision**: everything lands in the existing Flutter layout (`core` for logic with tests, `engine` for the native binding, `platform` for OS seams, `ui` for screens). The only new top-level folder is `flutter/native/bergamot/` for the C++ build. Swift for Apple Translation lives in the Mac runner, per `docs/apple-flutter-plan.md`.

### Order of work

1. **Mac release path** (riskiest, unblocks everything Mac): bundle id, Mac asset in CI, Flutter's Mac updater, Electron's switch on darwin.
2. **Translation**: bergamot build in CI for Windows and Linux, then the Dart port, then Apple Translation on the Mac.
3. **Correctness**: ownership gate, permission gating, account-switch reset.
4. **Now Playing**: layout migration, switch position, album colors and the background (with the comparison switch), Spicy override.
5. **Style menu and Settings**: presets, server style, fonts, cleanup, Spicy key.
6. **See-it-run pass** on all three platforms: lyrics editor, Discord, shortcuts against Electron's list; PARITY.md updated.

## Complexity Tracking

| Violation | Why Needed | Simpler Alternative Rejected Because |
| --- | --- | --- |
| Constitution Principle I names the Swift Mac app as taking fixes until parity | The Swift Mac port is scrapped (2026-12-03): it never shipped, and keeping it means building a second copy of Flutter's look | Leaving the text as it is would keep a rule nobody follows. Amended to 1.1.0 in this change |
| `nowPlayingLayout` default differs from Electron's | The user removed "Player bar stays"; Electron is sunsetting and takes fixes only | Changing Electron too spends time on an app that is going away, and Electron users who switch get `under` anyway through the read-time migration |
| New native dependency (bergamot-translator C++) | Flutter has no WASM runtime, so Electron's bergamot WASM cannot run, and Windows and Linux have no system translator | A hidden webview cannot run headless with desktop_webview_window; waiting until after 2.5 was offered and declined |
| Temporary switch between two backgrounds | The user wants to compare blobs alone with blobs over a faint blur before picking | Two builds would need side by side launches for every comparison; the switch is removed before 2.5 |
