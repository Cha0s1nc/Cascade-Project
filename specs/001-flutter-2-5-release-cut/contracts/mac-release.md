# Contract: the Flutter Mac release and the switch from Electron

## The asset

- `Cascade-Flutter-macos-arm64.dmg`, built by the Flutter job in `.github/workflows/build.yml`, one `Cascade.app` and an Applications link.
- The app: bundle id `xyz.chaosinc.cascade`, product name `Cascade`, `CFBundleShortVersionString` equal to versions.json's `flutter` entry (a beta's `-bN` included), ad-hoc signed with `codesign --force --deep --sign -`, arm64 only, macOS 15+.
- CI mounts the DMG after building and checks what the updaters check (bundle id, version, signature), as `build-mac-native` does today.

## Electron's switch button

- `flutterAssetName('darwin', 'arm64')` returns `Cascade-Flutter-macos-arm64.dmg` (and the Dart copy in `flutter/lib/core/update_release.dart` matches).
- On darwin, `try-flutter` swaps the bundle through the existing `installInPlace` / `mac-update.js` path, which already requires an identical bundle id. Electron writes the handover marker first, as on Windows and Linux.
- The "Try the native Mac app" button, `canTryNativeMac`, `try-native-mac`, `macBuild = native` and the `Cascade-Native-*.dmg` matching are removed from Electron and from Flutter's `update_release.dart`. A Mac left on `macBuild = native` by an old build is read as Electron.

## Flutter on first launch after the switch

- Acts only on Electron's handover marker; imports token, device id, server, user id, user name and settings from `~/Library/Application Support/cascade/config.json`; checks GET /Users/Me; only then leaves Electron's data alone for Switch back (nothing to uninstall on the Mac: the bundle was swapped in place).

## Flutter's own Mac updater

- `core/updater.dart` gains the Mac path: download the DMG, check its SHA-256 against the release, mount it, stage `Cascade.app` beside the installed one, verify signature, bundle id and version, then a detached shell script waits for Flutter to quit, swaps (restoring the old bundle if the swap fails) and relaunches. Same steps as `mac-update.js`, logged to `$TMPDIR/cascade-update.log`.
- Falls back to opening the DMG when running from the DMG, an App Translocation copy or an unwritable folder.

## Switch back

- `core/switch_back.dart` on the Mac installs Electron's DMG the same way, with settings carried back, until 3.0.

## After 2.5 ships

- Remove `mac` from `release-plan.ts` platforms and `EXPLICIT_ONLY`, delete the `build-mac-native` job, `apple/App/Mac` and the CascadeMac target, in one commit of their own.
