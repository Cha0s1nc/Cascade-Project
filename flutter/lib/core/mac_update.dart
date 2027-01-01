// The Mac's in-place update, a port of desktop/mac-update.js, which Electron
// also uses to swap this app in place of itself ("Try the new Cascade"). The
// app is ad-hoc signed, so Apple's own updater will not touch it; instead:
//
//   1. Mount the DMG out of sight and copy the new .app into a staging bundle
//      beside the installed one (same folder, so the swap is a rename).
//   2. Check the staged copy: its signature verifies, its bundle id is the
//      installed app's or nextBundleId, its version is the one being installed.
//   3. Start a small shell script and quit. It waits for this process to go,
//      moves the old app aside and the new one in, puts the old one back if
//      that fails, and relaunches.
//
// Anything unsafe throws before step 3, and the caller opens the DMG instead:
// running from the DMG or a translocated copy, an unwritable folder, a staged
// copy that fails its checks. Trust rests on the HTTPS download and the
// release's sha256, checked before this runs (updater.dart).
import 'dart:io';

/// The ID this app moves to in the release after 2.5, which 2.5 has to be able
/// to install. mac-update.js has the same in NEXT_ID.
const nextBundleId = 'dev.fallwater.cascade';

/// Whether an update with the ID [got] may replace an app with the ID [running]:
/// the same one, or the next one from the one before it. Never anything else.
bool macAcceptsId(String running, String got) => got == running || (running == 'xyz.chaosinc.cascade' && got == nextBundleId);

/// desktop/mac-update.js's SWAP_SCRIPT, unchanged: POSIX sh and stock macOS
/// tools, giving up after a minute if the app never quits. Once the app has
/// quit it deletes the DMG and itself, so updates leave nothing in TMPDIR.
const macSwapScript = r'''#!/bin/sh
PID="$1"; TARGET="$2"; STAGED="$3"; BACKUP="$4"; LOG="$5"; DMG="$6"; NEW="${7:-$TARGET}"
exec >>"$LOG" 2>&1
echo "$(date) waiting for pid $PID to quit"
tries=0
while kill -0 "$PID" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -gt 300 ]; then
    echo "gave up waiting; update not applied"
    rm -rf "$STAGED" "$0"
    exit 1
  fi
  sleep 0.2
done
rm -rf "$BACKUP"
if mv "$TARGET" "$BACKUP"; then
  if mv "$STAGED" "$NEW"; then
    rm -rf "$BACKUP"
    TARGET="$NEW"
    echo "installed $TARGET"
  else
    echo "could not move the new app into place; restoring the old one"
    mv "$BACKUP" "$TARGET"
    rm -rf "$STAGED"
  fi
else
  echo "could not move the old app aside; update not applied"
  rm -rf "$STAGED"
fi
# The app has quit, so nothing will open the DMG now; this script goes too.
rm -f ${DMG:+"$DMG"} "$0"
open "$TARGET"
''';

/// The running app's bundle: /Applications/Cascade.app from .../Contents/MacOS/Cascade.
String get runningMacBundle => File(Platform.resolvedExecutable).parent.parent.parent.path;

/// Why [bundle] cannot be swapped in place, or null when it can. [writable]
/// says whether this account can write to a folder.
String? macInPlaceBlocker(String bundle, bool Function(String dir) writable) {
  if (!bundle.endsWith('.app')) return 'not running from an app bundle ($bundle)';
  if (bundle.contains('/AppTranslocation/')) return 'Cascade is running from a temporary copy macOS made; move it to Applications first';
  if (bundle.startsWith('/Volumes/')) return 'Cascade is running from a mounted disk image';
  final parent = File(bundle).parent.path;
  if (!writable(parent)) return 'this account cannot write to $parent';
  return null;
}

/// Where the new app is staged and the old one set aside, beside [bundle].
({String staged, String backup}) macSwapPaths(String bundle, String version) {
  final parent = File(bundle).parent.path, name = bundle.split('/').last.replaceFirst(RegExp(r'\.app$'), '');
  return (staged: '$parent/.$name-update-$version.app', backup: '$parent/.$name-previous.app');
}

/// The swap log, the same file Electron's swap writes.
String get macUpdateLog => '${Directory.systemTemp.path}/cascade-update.log';

/// Stages the app in [dmgPath] beside [bundle], checks it, and starts the swap
/// script, which waits for this process to quit. Throws when an in-place swap
/// is not safe; the caller then opens the DMG.
Future<void> installMacInPlace({required String dmgPath, required String bundle, required String expectedVersion, void Function(String)? log}) async {
  final blocked = macInPlaceBlocker(bundle, _writable);
  if (blocked != null) throw StateError(blocked);
  final bundleId = await _run('/usr/bin/plutil', ['-extract', 'CFBundleIdentifier', 'raw', '-o', '-', '$bundle/Contents/Info.plist']);
  final paths = macSwapPaths(bundle, expectedVersion);
  final staged = Directory(paths.staged);
  if (staged.existsSync()) staged.deleteSync(recursive: true);
  final mount = await Directory.systemTemp.createTemp('cascade-update-mount-');
  try {
    log?.call('Opening the downloaded update…');
    await _run('/usr/bin/hdiutil', ['attach', dmgPath, '-nobrowse', '-readonly', '-noautoopen', '-mountpoint', mount.path]);
    try {
      final apps = mount.listSync().where((e) => e.path.endsWith('.app')).toList();
      if (apps.length != 1) throw StateError('expected one app in the update, found ${apps.length}');
      log?.call('Copying the new version…');
      // ditto keeps the permissions, symlinks and attributes a signed bundle needs.
      await _run('/usr/bin/ditto', [apps.single.path, staged.path]);
    } finally {
      await _run('/usr/bin/hdiutil', ['detach', mount.path, '-force']).catchError((_) => '');
      if (mount.existsSync()) mount.deleteSync(recursive: true);
    }
    log?.call('Checking the new version…');
    await _run('/usr/bin/codesign', ['--verify', '--strict', staged.path]);
    final plist = '${staged.path}/Contents/Info.plist';
    final gotId = await _run('/usr/bin/plutil', ['-extract', 'CFBundleIdentifier', 'raw', '-o', '-', plist]);
    final gotVersion = await _run('/usr/bin/plutil', ['-extract', 'CFBundleShortVersionString', 'raw', '-o', '-', plist]);
    if (!macAcceptsId(bundleId, gotId)) throw StateError('the update has bundle id $gotId, expected $bundleId');
    if (gotVersion != expectedVersion) throw StateError('the update contains version $gotVersion, expected $expectedVersion');
  } catch (_) {
    if (staged.existsSync()) staged.deleteSync(recursive: true);
    rethrow;
  }
  final script = File('${Directory.systemTemp.path}/cascade-update-$pid.sh');
  await script.writeAsString(macSwapScript);
  await Process.start('/bin/sh', [script.path, '$pid', bundle, staged.path, paths.backup, macUpdateLog, dmgPath], mode: ProcessStartMode.detached);
  log?.call('Installing $expectedVersion and restarting…');
}

Future<String> _run(String cmd, List<String> args) async {
  final r = await Process.run(cmd, args);
  if (r.exitCode != 0) throw ProcessException(cmd, args, '${cmd.split('/').last} failed: ${'${r.stderr}'.trim()}', r.exitCode);
  return '${r.stdout}'.trim();
}

bool _writable(String dir) {
  try {
    final probe = Directory('$dir/.cascade-write-test-$pid')..createSync();
    probe.deleteSync();
    return true;
  } catch (_) {
    return false;
  }
}
