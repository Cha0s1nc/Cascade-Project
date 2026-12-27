// A plain log for chasing playback problems: Android's system log (adb
// logcat), and on Windows also %TEMP%\cascade-flutter.log, since a release
// build there has no console.
//
// Every line goes through [redact] before it is kept, printed or written,
// because people paste this log into bug reports and many lines carry a raw
// error whose text includes the address it failed on, which for Jellyfin's
// sockets and streams has the sign-in token in it (?ApiKey=…). Anything new
// that writes a log line elsewhere must redact it first too.
import 'dart:io';

import 'package:flutter/foundation.dart';

final _file = Platform.isWindows ? File('${Directory.systemTemp.path}\\cascade-flutter.log') : null;

/// The last lines logged, for the log viewer in Settings > About.
final recentLog = <String>[];
const _keep = 400;

const _hidden = '<redacted>';

// Query and form parameters that carry a secret, in addresses or bodies.
final _param = RegExp(
  r'([?&;#](?:api_?key|access_?token|refresh_?token|token|auth|password|passwd|pwd|pw|secret|x-emby-token|x-mediabrowser-token)=)[^&\s#"<>]+',
  caseSensitive: false,
);
// Headers, as name: value or name=value: the X-Emby/MediaBrowser token, and
// Authorization with Bearer or Basic.
final _tokenHeader = RegExp(r'''((?:x-emby-token|x-mediabrowser-token)["']?\s*[:=]\s*["']?)[^\s,;"'}]+''', caseSensitive: false);
final _bearer = RegExp(r'''(authorization["']?\s*[:=]\s*["']?(?:bearer|basic)\s+)[^\s,;"'}]+''', caseSensitive: false);
// Jellyfin's own Authorization header: MediaBrowser Client="…", Token="…".
final _quotedToken = RegExp(r'''(\b(?:token|api_?key|access_?token)\s*=\s*")[^"]*"''', caseSensitive: false);
// JSON fields, as in a sign-in response: "AccessToken": "…".
final _jsonField = RegExp(r'''("(?:access_?token|refresh_?token|api_?key|token|password|pw|secret)"\s*:\s*")[^"]*"''', caseSensitive: false);
// A user name and password inside an address: https://user:pass@host.
final _userinfo = RegExp(r'([a-z][a-z0-9+.-]*://)[^/\s@:]+:[^/\s@]*@', caseSensitive: false);

/// [text] with tokens, keys, passwords and sign-ins in addresses hidden.
String redact(String text) => text
    .replaceAllMapped(_param, (m) => '${m[1]}$_hidden')
    .replaceAllMapped(_tokenHeader, (m) => '${m[1]}$_hidden')
    .replaceAllMapped(_bearer, (m) => '${m[1]}$_hidden')
    .replaceAllMapped(_quotedToken, (m) => '${m[1]}$_hidden"')
    .replaceAllMapped(_jsonField, (m) => '${m[1]}$_hidden"')
    .replaceAllMapped(_userinfo, (m) => '${m[1]}$_hidden@');

bool _cleaned = false;

/// Versions before 2.5 wrote unredacted lines to the Windows log file, so
/// the first write of a launch cleans what is already there and keeps only
/// its last 2 MB.
void _cleanOldFile(File f) {
  _cleaned = true;
  try {
    if (!f.existsSync()) return;
    var text = f.readAsStringSync();
    const max = 2 << 20;
    if (text.length > max) text = text.substring(text.length - max);
    f.writeAsStringSync(redact(text), flush: true);
  } catch (_) {}
}

File? _problems;
const _problemBytes = 64 * 1024;

/// Keeps [logProblem]'s lines in [file] over restarts, and puts the ones
/// already there at the top of the log viewer.
void keepProblems(File file) {
  _problems = file;
  try {
    if (file.existsSync()) recentLog.insertAll(0, file.readAsLinesSync().map((l) => '(kept) ${redact(l)}'));
  } catch (_) {}
}

/// [log], for a failure that comes and goes: what it was is still there after a
/// restart, on every system. Never a lyric or a song's name.
void logProblem(String message) {
  log(message);
  final f = _problems;
  if (f == null) return;
  try {
    final old = f.existsSync() ? f.readAsStringSync() : '';
    // At its limit the older half goes, from a line's start.
    final kept = old.length < _problemBytes ? old : old.substring(old.indexOf('\n', old.length ~/ 2) + 1);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync('$kept${redact('${DateTime.now().toIso8601String()} $message')}\n');
  } catch (_) {}
}

void log(String message) {
  final line = redact('${DateTime.now().toIso8601String()} $message');
  recentLog.add(line);
  if (recentLog.length > _keep) recentLog.removeRange(0, recentLog.length - _keep);
  debugPrint(line);
  final f = _file;
  if (f == null) return;
  if (!_cleaned) _cleanOldFile(f);
  try {
    f.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
  } catch (_) {}
}
