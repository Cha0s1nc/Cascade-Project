# Research: Flutter 2.5 release cut

Decisions behind the plan. The first nine come from the 2026-12-03 interview; the rest were settled from the code at 8c52d58.

## 1. What this plan covers

- **Decision**: 2.5 only. Every to-do item is sorted into "2.5" or "after 2.5" in spec.md; the after-2.5 items get their own specs.
- **Rationale**: one plan for 20 features is a roadmap that goes stale. `docs/flutter-plan.md` already says 2.5 does not wait for strict parity.
- **Alternatives considered**: everything through 3.0 in one plan; a single feature only.

## 2. Platforms and the Swift Mac app

- **Decision**: 2.5 ships Windows, Linux and macOS. The Swift Mac port is scrapped; Flutter is the Mac app. Electron's switch button goes to Flutter on every desktop OS. `apple/App/Mac` is deleted in its own commit after 2.5 ships.
- **Rationale**: the user's words: maintaining another port to look like Flutter was pointless when the source material is already theirs. No GitHub release ever carried the Swift Mac DMG, so no user is on it and no Swift settings import is needed. Mac users are on Electron, and Flutter already imports Electron's `config.json` from `~/Library/Application Support/cascade`.
- **Alternatives considered**: opt-in beside the Swift app (keeps a scrapped app shipping); deleting the Swift code now (the user chose after 2.5).

## 3. Mac bundle id and updater

- **Decision**: the Flutter Mac app takes `xyz.chaosinc.cascade` (Electron's appId) and the product name "Cascade". Its updater is a Dart port of Electron's `mac-update.js` flow: mount the DMG, stage the new `.app` beside the old, check signature, bundle id and version, then a detached script waits for the quit, swaps and relaunches.
- **Rationale**: `mac-update.js` refuses a swap whose bundle id differs from the installed one, so Electron can only swap in a bundle with its own id. Reusing the same steps keeps one proven method (verified end to end on 2026-09-30).
- **Alternatives considered**: keeping `xyz.chaosinc.cascade.flutter` (breaks the in-place swap); a zip instead of a DMG (Electron's path expects a DMG).
- **Watch for**: the maintainer's own Mac has a Swift debug build in the `xyz.chaosinc.cascade` defaults domain and a token at `~/Library/Application Support/xyz.chaosinc.cascade/token.secret`. Flutter's prefs use a `flutter.` prefix and its tokens live in that folder's `tokens/` subfolder (`core/accounts.dart`), so neither collides. Still, back that folder up before the first real switch on that Mac.

## 4. Local mode and the Cha0s Stream control server

- **Decision**: both built before 3.0, not in 2.5. The control server is a dart:io `HttpServer` on 127.0.0.1:47847 with Electron's routes.
- **Changed 2026-12-07**: Local mode is in 2.5 (User Story 7), music and video. Flutter already has its base: the offline query engine (`core/offline_query.dart`, `offline_index.dart`), the `local` offline state (`offline_mode.dart`) and Local user data (`local_user_data.dart`). mpv plays nearly every file, so the classic app's tier 2 (ffmpeg for formats Chromium cannot play) is not needed here; `playability()` is left out of the port. Media files are played by path, with no local HTTP server.
- **Rationale**: 3.0 needs parity; both exist in Electron and people (the maintainer included) use them.

## 5. Removing "Player bar stays"

- **Decision**: Flutter reads a stored `bar` (or nothing) as `under` and no longer offers `bar` in the Style menu or first run. Nothing is written back, so switching back to Electron finds the old value.
- **Rationale**: the user finds it doesn't work well. A read-time mapping needs no migration step and is safe to repeat.
- **Alternatives considered**: Focus as the new default; keeping and fixing it.

## 6. Now Playing background

- **Decision**: port `desktop/src/core/album-colors.ts` to `flutter/lib/core/album_colors.dart` and draw Electron's blobs (vivid glow on dark, pale and multiplied on light, scrims behind text). Build a temporary debug switch that puts the blobs over a faint blurred cover (the existing `BlurredCover`) so the user can compare; remove the losing option before 2.5.
- **Rationale**: the user said the current blurred cover doesn't fit. The blobs are gradients, which should cost less than an image, but measure on the Mac against the 27.4% baseline (Principle IV).
- **Alternatives considered**: blobs over blur permanently; something else.

## 7. SpicyLyrics override

- **Decision**: a per-track override with two parts, a pinned SpicyLyrics result (from its search endpoint) and a timing offset in milliseconds, stored per account on the device and swapped with the account.
- **Rationale**: the source pill can already force SpicyLyrics on or off; what is missing is fixing a wrong match and a bad sync. SpicyLyrics API v1.1.0 has a search endpoint. Device-only needs no plugin work.
- **Alternatives considered**: Cascade Server per user or for everyone (plugin work, later if wanted).

## 8. Translation engine

- **Decision**: Windows and Linux use bergamot-translator 0.4.9 (the version Electron vendors as WASM) built natively from source in CI and loaded through dart:ffi, with the same Firefox Translations models, manifest and SHA-256 pins as Electron. The Mac uses Apple's Translation framework through Swift in the Mac runner, on macOS 26 and newer. CI also tries bergamot for macOS arm64; if that build is clean, Macs on 15 to 25 get it too, otherwise they show no Translate button in 2.5 and PARITY.md says so.
- **Rationale**: Flutter has no WASM runtime. Windows and Linux have no built-in on-device translator. Apple Translation covers all five bergamot languages and 14 more on the Mac, already verified offline (memory note apple-translation-multilingual-model). The FFI surface stays small (contracts/bergamot-ffi.md).
- **Alternatives considered**: moving translation after 2.5 (offered, declined); a hidden webview (desktop_webview_window has no headless mode); ML Kit (Android only, Android isn't in 2.5).
- **Risks**: bergamot's CMake build pulls marian and intgemm (x86 SIMD). Windows needs MSVC and the Linux tarball needs the library beside the binary. ARM needs the ruy backend. Start here, since it is the item most likely to slip.
- **Outcome, 2026-12-05**: the macOS arm64 build is clean (9.5 MB, system libraries only, Accelerate for the float math), and translated the Japanese model on this Mac, so every Mac gets Cascade's models; on 26 and newer Apple Translation is still preferred unless the person picks Cascade's model. The pinned tree (no tag past v0.4.5, so commit 9271618, main of May 2024, which carries 0.4.9) needed two one-line fixes for current compilers, applied by the CMakeLists. On x86 the build uses ruy instead of a BLAS, so no MKL, and targets x86-64-v2. Linux x64 was built on rogserver; Windows is first built by CI.

## 9. Client certificates

- **Decision**: after 2.5, as a .p12/.pfx file picked in Settings with its password in the secret store.
- **Rationale**: Dart cannot use the OS certificate store; few people put a client certificate in front of Jellyfin; the reverse proxy headers already work.

## 10. Permission gating

- **Decision**: match Electron. Actions a user lacks the right for show disabled, with "Needs a Jellyfin admin account" (admin) or the deletion equivalent (`canDelete`, which a non-admin can be granted). Both flags reset on account switch, as Electron does at `renderer.js` 8261.
- **Rationale**: the constitution's shared meaning; people learn the feature exists and why it is off. Flutter today hides them (`pages/common.dart` 880, 936).

## 11. Shared ownership

- **Decision**: wire `core/ownership.dart` (already ported and tested) into the remote command gate in `platform/remote.dart`, as the desktop does with `ownership.ts`.
- **Rationale**: PARITY.md says the gate is always open, so a cast controller and a Waterfall host can fight. This is a correctness bug, so it is in 2.5.

## 12. Style menu pieces

- **Decision**: port `presets.ts` (store key `presets`), `font.ts` (`uiFont`) and `server-style.ts` (Cascade Server's `server-style` capability) into `flutter/lib/core/` with their tests.
- **Rationale**: same keys and formats, so a person moving between apps keeps their presets and font (Principle I).

## 13. SpicyLyrics key

- **Decision**: Settings, Integrations gets entry, replace and clear for the key, one per computer as in Electron ("A key is saved on this computer."), kept in the secret store (the 0600 file on the Mac).
- **Rationale**: Principle III forbids shared keys and plain settings files for secrets. Electron already keeps one key per computer.

## 14. Settings cleanup

- **Decision**: remove duplicates (each setting lives in Settings or the Style menu, not both), regroup and reword each tab, and add tips and server messages. Client certificates are deferred (decision 9).
- **Rationale**: the user picked these three; a visual spacing pass was not picked.

## 16. Local mode tag reader

- **Decision (2026-12-07, the user's pick)**: `audio_metadata_reader` 1.8.1, MIT, pure Dart (its own dependencies: intl, mime, charset). Reads ID3v1/v2 (MP3), iTunes ilst (MP4, M4A), Vorbis comments (FLAC, Ogg, Opus), Matroska tags, RIFF (WAV), AIFF and APEv2: title, artists, album artist, album, year, track and disc numbers, genres, duration, lyrics, pictures. ReplayGain comes through `readAllMetadata` (Vorbis fields, ID3 TXXX frames, APE items), not for MP4. Its source makes no network or process calls. Reads are synchronous, so the scanner runs them on a worker isolate. It can also write tags: Cascade never calls its writers (FR-014).
- **Was pending**: the user picks before T090 (no new Dart package without asking). Candidates: a pure-Dart tag reader (nothing to build, works in the Flatpak and CI as is); a Rust-backed reader (lofty through flutter_rust_bridge, already pinned for smtc_windows, but every build would need a Rust toolchain); or no package, reading only durations and codecs by probing with mpv and naming everything from folders and file names.
- **Recommendation**: the pure-Dart reader, after checking its license and that it covers ID3v2, Vorbis comments (FLAC, Ogg, Opus), MP4 atoms, embedded art and lyrics, and ReplayGain. The mpv probe stays for video files (tracks and codecs), which tag readers do not cover.
- **Why it matters**: without tags, albums and artists come only from folder names, which the classic app shows is a much worse library.

## 17. Vinyl crossfade tuning (T084)

Tuned by the user in `docs/demos/vinyl-crossfade.html` on 2026-12-08; the demo's defaults now match. These are T085's constants. Changed from the concept's first values: easing snappy (was smooth), sheen 0.23 (0.1), toss tilt 31° (12°), toss travel 0.7× (1.5×). The full set:

`{"size": 260, "crossfade": 6, "rest": 2.5, "enter": 0.28, "out": 0.3, "end": 1.5, "easing": "snappy", "shift": 0.6, "land": 0.72, "from": "behind", "peek": 0.16, "outAmt": 0.42, "rpm": 33, "spinDown": true, "spinUp": true, "sheen": 0.23, "tilt": 31, "travel": 0.7, "shadow": 0.5, "labels": true, "meter": true}`

`size`, `crossfade`, `rest`, `labels` and `meter` are the demo's stage, not the animation: in the app the size is the cover's and the length is the crossfade's own.

Spin tied to BPM, decided 2026-12-08: speed only, inexact is fine, as T105 (Cascade Server: tag, then Deezer, which the explicit lookup already asks, then an estimate) and T106 (the record's rpm). Beat-synced spin stays out. The first look, kept for why: Neither Jellyfin's API nor Cascade has a BPM today; the sources would be the file's own tag (ID3 TBPM, Vorbis BPM, MP4 tmpo, so Local mode and well-tagged libraries only, through Cascade Server for a server) or analyzing the audio. One turn per bar (rpm = BPM / 4) lands near 33 at 120 to 135 BPM, but with the tempo alone and no beat position the label cannot turn on the beat, so it reads only as a slightly different speed.

