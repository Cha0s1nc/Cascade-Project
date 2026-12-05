# Flutter on Apple platforms

Written 2026-11-29, against dev at 58f91c0 plus the uncommitted 2.4.1 work. Extends `docs/flutter-plan.md` (Flutter replaces Electron at 3.0), which assumed the Swift app stays the Apple app.

**Decided 2026-11-29: option B.** Flutter is the app on Windows, Linux, macOS and Android. Swift stays the app on iOS, iPadOS and tvOS. The user wants real Liquid Glass on iOS and does not care about glass on the Mac.

**Changed 2026-12-03: the Swift Mac app is scrapped, not phased out.** Keeping a second port that only imitates Flutter's look was pointless when Flutter is the source it copies. The Swift Mac app never shipped in a release (no `Cascade-Native-*.dmg` on any GitHub release up to v2.5.0-b1), so nobody needs moving off it: Mac users are on Electron. What changes below:

- Phase 2's opt-in beside the Swift app is gone. The Flutter Mac app ships in 2.5 under the real bundle id `xyz.chaosinc.cascade`, and Electron's switch button moves Mac users to Flutter the same way it moves Windows and Linux users. "Try the native Mac app" and the `Cascade-Native` DMG are removed.
- The settings import from the Swift app is dropped: there is no Swift user to import. Flutter already imports Electron's `config.json` on the Mac.
- The Swift Mac app gets no further work. `apple/App/Mac`, the CascadeMac target and the `build-mac-native` job are deleted in their own commit after 2.5 ships.
- The Mac release, updater and switch are specified in `specs/001-flutter-2-5-release-cut/contracts/mac-release.md`.

## Why

Cascade has three UIs today: Electron, Flutter and Swift (Mac, iOS, tvOS). Electron goes at 3.0, which still leaves two, and every design change is made twice. In the 2.4.1 pass most of the Swift work was porting Flutter's look into SwiftUI (Style menu, pill tabs, glass buttons, Now Playing, motion), and most of the bugs were SwiftUI on macOS fighting back: the grouped Form re-measuring 39 sliders, NSToolbar glass that cannot be turned off, hiding the title bar by hand.

Sizes (lines of Swift or Dart, 2026-11-29):

| Part | Lines |
| --- | --- |
| `apple/App/Mac` (Mac only) | 10,962 |
| `apple/App/Sources` (iOS, tvOS and shared Mac views) | 15,011 |
| `apple/CascadeKit` sources / tests | 18,395 / 8,430 |
| `flutter/lib` (core, engine, platform, ui) | 24,801 |
| `flutter/test` | 6,880 |

Flutter is near Electron parity on Windows, Linux and Android (`flutter/PARITY.md`), and a throwaway macOS build of it already ran on 2026-11-07 (memory note flutter-mac-test-build).

## The two options

**A. Flutter everywhere but tvOS.** Mac and iOS move to Flutter. Swift stays as a plugin for Apple-only services and as the tvOS app. One UI to design for; tvOS is small and rarely changes.

**B. Flutter on desktop and Android, Swift on iOS and tvOS.** The Mac moves to Flutter (Windows, Linux, macOS and Android share one app); iPhone, iPad and Apple TV stay Swift, where native look matters most and Liquid Glass comes for free. Still two UIs, but the Swift one is phone and TV shaped, shares CascadeKit, and loses the 11k lines of Mac code that caused most of the pain.

Not on the table: mixing SwiftUI screens and Flutter screens in one app (two layout systems, two state stores, focus and theme seams everywhere). Swift under Flutter as a service plugin is fine and is part of both options.

**Decision: B.** Liquid Glass on iOS is the whole system (shrinking tab bar, toolbars, sheets, search, context menus, morphing buttons, scroll edge effects), which SwiftUI gets for free and Flutter could only approximate by wrapping a few surfaces in native views; Apple's later changes to it would also need chasing by hand. tvOS needs Swift anyway (Flutter has no tvOS), and iOS and tvOS already share `App/Sources` and CascadeKit, so iOS adds to a codebase that stays regardless. The Mac leaves Swift, which is where SwiftUI hurt most, and loses little: it already overrides most of the system chrome to look like the desktop app. Option A is kept above only as the road not taken.

## Native look in Flutter: what exists (researched 2026-11-29)

With B this is mostly reference: iOS keeps SwiftUI's own Liquid Glass, and glass on the Mac is not wanted. Only item 1 matters, and only as optional polish.

Flutter itself has no Liquid Glass. The Cupertino request (flutter/flutter#170310, opened June 2025) is still open. Material and Cupertino now ship as separate packages (`material_ui`, `cupertino_ui`, 1.0 with Flutter 3.47), which lets them update faster, but nothing is promised for glass.

What there is, best first for us:

1. **Real window chrome on macOS: `macos_window_utils`.** Full-size content, transparent title bar, unified toolbar style, and NSVisualEffectView materials (sidebar vibrancy, window blur) from Dart. Real AppKit, cheap, mature. This alone gets the Mac window looking like a Mac app.
2. **Real Liquid Glass as a native view: our own small Swift plugin.** NSGlassEffectView (macOS 26) and UIGlassEffect (iOS 26) wrapped as platform views (`AppKitView`, `UiKitView`), used for a few surfaces only: player bar, tab bar, sidebar, sheet backgrounds. Flutter draws the controls on top. Writing our own (a few hundred lines) avoids depending on the fork churn below. Caveats: platform views are expensive, so keep them to a handful of large surfaces; on macOS they are still marked not fully functional, with no gesture support (flutter/flutter#128519), so glass there should be a background the pointer passes through, not a control; native glass cannot contain Flutter content. Phase 0 checks that glass behind Flutter content blurs it on both platforms.
3. **Ready-made native glass controls.** `cupertino_native` and its forks (`cupertino_native_plus`, `cupertino_native_better`), `real_liquid_glass` (UIGlassEffect / NSGlassEffectView), `native_liquid_glass` (iOS only), `adaptive_platform_ui` (native iOS 26 UITabBar, UIToolbar, UIButton). Useful for a real iOS 26 tab bar on iPhone. Mostly young single-maintainer packages with forks arguing about bugs, so treat them as a reference for our plugin rather than a dependency, unless one proves solid.
4. **Shader imitations.** `liquid_glass_renderer` and `liquid_glass_widgets` draw glass with Flutter shaders, so they run on Windows, Linux and Android too and can hold Flutter content. Not Apple's material, self-described experimental and GPU-heavy. A candidate for the glass buttons on non-Apple platforms, not for faking Liquid Glass on a Mac.

Also native and built in: `PlatformMenuBar` for the Mac's real menu bar. Context menus, text fields and accessibility need deliberate work on macOS (the VoiceOver crash fixed by `safeSlider` came from exactly this).

## Phases

### Phase 0: macOS target and numbers (a few days)

- macOS target in `flutter/` for real (from the flutter-mac-test-build recipe): bundle id `xyz.chaosinc.cascade.flutter` while testing, arm64, macOS 15+, sandbox off, in the Flutter CI build.
- Run the existing desktop layout on the Mac against jellyfin12 and list what breaks (fonts, scrolling feel, keyboard shortcuts with Command, window sizing, the title bar area under the traffic lights).
- Playback on the Mac through media_kit: the two-deck crossfade, gapless handover, skip fade and progressive MP3 transcodes.
- Measure CPU and memory during playback and with lyrics showing against the Swift Mac app, as the 2026-11-26 Flutter vs Electron benchmark did. Record the numbers here.
- Optional: `macos_window_utils` for a transparent title bar with the traffic lights in the app's own top bar. No glass plugin.

#### Phase 0 results (2026-11-29)

Done: `flutter/macos/` (flutter create, then macOS 15, arm64 only, bundle id `xyz.chaosinc.cascade.flutter`, product name "Cascade Flutter", sandbox off with network client and server, pods forced to 15.0 in the Podfile since Xcode 27 refuses 10.15). The window hides the system title bar and keeps the real traffic lights in Cascade's 48 pt bar (`setUpWindow` and `windowButtonsLeading` in title_bar.dart, 78 pt of room on the left), centered by an empty unified toolbar in MainFlutterWindow.swift (the macos_ui setup). `flutter build macos --release` builds: 49 MB, against 26 MB for the Swift app.

Measured on this MacBook (2560x1600), both apps muted, reports off, signed into the main server, direct FLAC, CPU as % of one core over 30 s from `ps`, memory as `footprint` (Activity Monitor's number). Swift is the debug-id build with full optimization (-O, whole module). Different songs and window sizes (Flutter 1400x849, Swift 1680x1019), so read them as rough:

| State | Flutter CPU / memory | Swift CPU / memory |
| --- | --- | --- |
| Playing, on Home | 5.1% / 305 MB | 5.1% / 99 MB |
| Now Playing, no lyrics | 44.5% / 700 MB (twice, steady) | 22.9% / 240 MB |
| Now Playing, no lyrics, background blur switched off | 18.7% / 318 MB | |
| Now Playing, live lyrics | not measured (no lyrics found) | 54.3% / 259 MB |

So the Flutter app matches Swift on CPU except for one thing: Now Playing's background, the cover under a 70 sigma `ImageFilter.blur` (ArtBackground in now_playing.dart). Impeller, the renderer on macOS, keeps no raster cache, so that blur is redone every frame while anything moves; it alone is about 26 points of CPU and 380 MB. It costs the same on Windows, Linux and Android wherever Impeller runs. Memory is higher overall (about 200 MB more at rest).

What broke or is missing on the Mac, all for phase 1:

- Now Playing's background blur, as above: blur the cover once into an image (or draw a tiny copy scaled up) instead of filtering every frame.
- Shortcuts are Ctrl everywhere (the search field says "Ctrl K", skip and volume are Ctrl+arrows, the shortcuts sheet says Ctrl); the Mac wants Command.
- No Now Playing, Control Center or media keys: `media_controls.dart` starts audio_service only on Android and Linux; audio_service supports macOS (shared Darwin source), so add it there.
- Discord starts only on Windows and Linux (main.dart); the Mac's socket is `$TMPDIR/discord-ipc-0`.
- The server sees the device as "macos" (jellyfin.dart `_device` falls to `Platform.operatingSystem`); the Swift app says "macOS".
- Importing the desktop app's settings finds no config.json on the Mac (electron_import.dart knows only Windows and Linux paths; it is at `~/Library/Application Support/cascade/config.json`). The Swift app's settings import is still to write.
- The built-in benchmark reads no CPU on the Mac (benchmark.dart `cpuSeconds` knows Linux and Windows).
- No updater path for the Mac (updater.dart), no menu bar (PlatformMenuBar) and no Dock menu.
- Miniplayer: the shrunk window would have the traffic lights over its cover.
- Lyrics: two songs said "none found"; the Flutter app takes lyrics from the server only, so check a song the server has lyrics for before calling it a bug.
- Not checked: clicks in the top bar with a real pointer under the unified toolbar (only accessibility presses were tried), Settings, video, offline, VoiceOver.

### Phase 1: Mac app parity

#### Done so far (2026-11-29, uncommitted)

- Now Playing's background (all platforms): `BlurredCover` in widgets.dart decodes the cover at 96 px, blurs it once into an image (4% of its width, edges clamped) and only scales that, in place of the per-frame 70 sigma blur. On the Mac, Now Playing with plain lyrics showing measured 27.4% CPU and 306 MB, against 44.5% and 700 MB before (without lyrics). It looks the same: a soft wash of the cover's colors under the 1.3x framing.
- Command on the Mac for search (Command-K, Command-F), skip (Command-Left/Right) and volume (Command-Up/Down), as in Apple Music; the search pill reads the Command symbol and the shortcuts sheet says Cmd (`cmd()` in desktop.dart). Ctrl everywhere else, unchanged.
- The server sees the device as "macOS"; Discord Rich Presence and media controls (audio_service: Now Playing, Control Center, media keys) start on the Mac; the desktop app's config.json is found in `~/Library/Application Support/cascade`; the benchmark reads CPU on the Mac (getrusage).
- The app icon is Cascade's (from shared/assets/source.png, as the Swift app's icon.icns).
- `flutter analyze` clean, `flutter test` passes (the shell test now expects the platform's search label).
- Not seen working yet: media keys and Control Center, Discord on the Mac, the settings import on the Mac, a real pointer click in the top bar.

#### Now Playing background, measured 2026-12-05 (2.5 cut, T003 and T036)

Release builds on this MacBook, window 800x632, muted, playback reports off, Now Playing open with lyrics showing. CPU is the `ps` cputime delta over 30 s as a percent of one core, memory is `footprint`. Two runs each. Base is the blurred cover (0413d2d), blobs is 7fb614d, blobs over blur is 7fb614d with the debug switch on.

| Song (lyrics) | Base (blur) | Blobs | Blobs over blur |
| --- | --- | --- | --- |
| Pompeii (sparse SpicyLyrics, word by word) | 24.8%, 26.5% / 282, 256 MB | 22.3%, 25.0% / 297, 298 MB | 43.3%, 51.6% / 377, 402 MB |
| hit the core! (dense Cascade TTML, word by word) | 45.7%, 46.7% / 310, 387 MB | 40.3%, 48.8% / 341, 367 MB | 40.8%, 49.3% / 351, 364 MB |

- Blobs cost about what the blur costs in CPU and 30 to 40 MB more memory. Blobs over blur roughly doubles CPU on a calm sheet; on a dense sheet the lyrics dominate and the gap sinks into the run-to-run noise (about 8 points).
- The lyrics sheet matters more than the background: the same build goes from about 25% to about 46% between those two songs.
- Looks: at Flutter's default Background dim of 0.62 (tuned for the blur) the blobs read almost like the blur, a dim wash. At Electron's desktop default of 0.16 they look like Electron's blobs. Screenshots in `flutter/build/share/np-*.png` (not committed).
- The art accent works: a colorful cover tints the play button, switch and sliders; a black-and-white cover keeps the blue.
- Picked 2026-12-05: blobs alone. Blobs over blur and its debug switch were removed (T072).


Everything the Swift Mac app does (`apple/App/Mac`), in Flutter, most of it already built for Windows and Linux:

- Already in Flutter, needs a macOS check: library, search, Now Playing and lyrics, Style menu, EQ, Waterfall, offline downloads, video (media_kit), announcements, first run, lyrics editor (webview), Discord (the Linux socket code; macOS uses `$TMPDIR/discord-ipc-0`), control server, updater.
- Mac-specific, through Dart or a small Swift plugin started here (`flutter/packages/cascade_apple`, services only, no glass): Now Playing and media keys (check `audio_service` on macOS; otherwise MPNowPlayingInfoCenter and MPRemoteCommandCenter in the plugin), Apple Translation (port CascadeKit's Translation and TranslationCache into the plugin; Flutter's Translation is "not built" in PARITY.md anyway), output devices (media_kit's list), menu bar and Dock menu, miniplayer as a real second window (currently a shrinking main window).
- Settings import from the Swift app: `shared_preferences` on macOS stores keys with a `flutter.` prefix in the app's own defaults, while Swift uses `cascade.*` in `xyz.chaosinc.cascade`. Read the Swift app's defaults and keychain or token file once, the way Flutter imports Electron's settings today.
- Transcodes are progressive MP3, as on other platforms (mpv rejected Jellyfin 12's HLS), so check quality and seeking on the Mac.
- Dropped: Touch Bar (memory note touchbar-waits-for-swift-mac-port; only if someone asks), the Mac debug panel (Flutter has its own).

### Phase 2: Mac release and cutover

- Ship the Flutter Mac build as opt-in first, the same way Electron users get Flutter (memory note electron-to-flutter-upgrade): Try button, switch back until parity.
- At parity it takes the real bundle id `xyz.chaosinc.cascade` and the in-place updater path (the Swift app took Electron's id so the swap installer accepts any of them).
- Then delete `apple/App/Mac` and the CascadeMac target. CascadeKit stays for iOS and tvOS (and anything the Mac plugin borrows, like Translation).

### Phase 3, option A: iOS in Flutter (not taken)

- Phone layout (already built for Android) on iPhone and iPad, iOS 26+ native glass on the tab bar and mini player through `cascade_apple`, classic look below 26.
- Background audio (UIBackgroundModes audio, AVAudioSession playback from the plugin), Now Playing, remote commands, AirPlay route picker (native view), Apple Translation.
- Retire the iOS target in `apple/`; tvOS keeps `App/Sources`' tvOS views and CascadeKit.
- CarPlay later and only with a paid account (memory note carplay-needs-paid-account).

### Phase 3: iOS and tvOS stay Swift (the plan)

- `apple/` becomes iOS and tvOS only, built on CascadeKit, with the iOS look kept native (Liquid Glass, system tab bar, sheets).
- Design changes are ported from Flutter to iOS by hand, phone layout only, and skipped where the native iOS control is the better answer.
- iOS polish goes to the system: Liquid Glass tab bar and toolbars, sheets, search, Now Playing, CarPlay once there is a paid account.

## Risks

- mpv on the Mac: gapless, the two-deck crossfade and battery. Phase 0 measures them.
- Mac feel: text fields, context menus, keyboard navigation and VoiceOver get their own checklist in phase 1.
- Losing the Swift Mac app's newest work (2.4.1): it stays the shipping Mac app until phase 2, and its behavior is the parity reference.

## Verification

- Phase 0 ends with its numbers (CPU and memory against the Swift Mac app) and the list of what broke, in this file.
- Phase 1 tracks a Mac column in `flutter/PARITY.md`.
- Phase 2 reruns the updater checks (memory note updater-verification) for the Flutter Mac build, including switching back.
