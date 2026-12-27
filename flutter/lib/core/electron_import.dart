// Bring settings over from the Cascade desktop app's config.json
// (electron-store, in the Electron app's data folder). The Flutter app
// stores them under the same names, so this is mostly a copy; the work is
// the types, since the desktop kept a few switches as the strings 'true' and
// 'false' and some lists and objects as JSON. The sign-in is not copied:
// the server's tokens belong to the desktop's device.
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// The setup wizard's revision here, and the key that keeps the one last seen
/// (ui/first_run.dart). Each app counts its own (the desktop's is at 5).
/// 2 added the lyrics step.
const firstRunRevision = 2;
const firstRunSeenKey = 'flutterWizardSeen';

/// Whether the desktop app's config says its setup wizard was done, either
/// way it has stored that (renderer.js _wizardSeenRevision).
bool electronWizardSeen(Map config) {
  final n = num.tryParse('${config['wizardSeenRevision']}');
  return (n != null && n > 0) || config['firstRunWizardSeen'] == true || config['firstRunWizardSeen'] == 'true';
}

const _bools = ['crossfadeEnabled', 'normalizationEnabled', 'eqEnabled', 'shuffle', 'autoMixEnabled', 'radioEnabled', 'discordRpcEnabled', 'autoSkipSegments', 'localSingleLibraryMode', 'lyricsTranslationEnabled', 'lyricsTranslateOn', 'appleTranslationEnabled', 'removeWatchedEpisodes'];
const _ints = ['crossfadeSeconds', 'maxStreamingBitrate', 'downloadLimitGB'];
const _doubles = ['volume'];
const _strings = ['normalizationSource', 'outputDeviceId', 'repeatMode', 'browseMode', 'lyricsForcedSource', 'songsSortField', 'songsSortDir', 'libraryMode', 'videoDownloadQuality'];
const _lists = ['libraryIds', 'movieLibraryIds', 'showLibraryIds', 'announcementsDismissed', 'announcementsSeen', 'localLibraryRoots', 'localLibraryIds', 'appleTranslationMozillaChosen'];

/// Kept as JSON text on both sides.
const _json = ['eqMusic', 'eqVideo', 'lastQueue', 'smartPlaylists', 'albumsPrefs', 'artistsPrefs', 'playlistsPrefs', 'uiFont', 'tips', 'toasts', 'localLastQueue', 'lyricStyle'];

/// Local mode's keys go back even when the desktop file never had them: Local
/// mode may have started here, and the desktop reads them all the same.
const _local = {'libraryMode', 'localLibraryRoots', 'localLibraryIds', 'localSingleLibraryMode', 'localLastQueue'};

/// So do 2.5's lyric look and translation switches: the desktop only stores
/// them once changed there, and its defaults are the same as this app's.
const _always = {..._local, 'lyricStyle', 'lyricsTranslationEnabled', 'lyricsTranslateOn', 'appleTranslationEnabled', 'appleTranslationMozillaChosen'};

/// The settings in [config] as typed values, under their keys.
Map<String, Object> electronSettings(Map config) {
  final out = <String, Object>{};
  bool? asBool(Object? v) => v is bool ? v : (v == 'true' ? true : (v == 'false' ? false : null));
  for (final k in _bools) {
    final b = asBool(config[k]);
    if (b != null) out[k] = b;
  }
  for (final k in _ints) {
    final v = config[k] is String ? num.tryParse(config[k] as String) : config[k];
    if (v is num && v.isFinite) out[k] = v.round();
  }
  for (final k in _doubles) {
    final v = config[k] is String ? num.tryParse(config[k] as String) : config[k];
    if (v is num && v.isFinite) out[k] = v.toDouble();
  }
  for (final k in _strings) {
    if (config[k] is String && (config[k] as String).isNotEmpty) out[k] = config[k] as String;
  }
  for (final k in _lists) {
    var v = config[k];
    if (v is String) {
      try {
        v = jsonDecode(v);
      } catch (_) {}
    }
    if (v is List) out[k] = v.whereType<String>().toList();
  }
  for (final k in _json) {
    final v = config[k];
    if (v is String && v.isNotEmpty) {
      out[k] = v;
    } else if (v is Map || v is List) {
      out[k] = jsonEncode(v);
    }
  }
  // Its setup was done there and the settings came with it: no wizard here.
  if (electronWizardSeen(config)) out[firstRunSeenKey] = firstRunRevision;
  return out;
}

/// This app's settings written back over [config] (the desktop's config.json),
/// for switching back: only keys the desktop file already has, in the type it
/// keeps them in (some switches are the strings 'true' and 'false' there),
/// plus the sign-in. Every other key stays as it was. [spicyKey] (from the
/// secret store) goes in only when the desktop has none, so a key entered here
/// is not lost. [lyricRevision] is the tuning defaults revision this app shows:
/// the lyric knobs were set against it, so the desktop is not to ask about them.
Map<String, Object?> electronExport(SharedPreferences p, Map config, {String? spicyKey, int? lyricRevision}) {
  final out = <String, Object?>{for (final e in config.entries) '${e.key}': e.value};
  for (final k in [..._bools, ..._ints, ..._doubles, ..._strings, ..._json]) {
    final v = p.get(k), was = config[k];
    if (v == null || !(config.containsKey(k) || _always.contains(k))) continue;
    out[k] = was is String && v is! String ? '$v' : v;
  }
  for (final k in _lists) {
    final v = p.getStringList(k);
    if (v != null && (config.containsKey(k) || _always.contains(k))) out[k] = config[k] is String ? jsonEncode(v) : v;
  }
  if (lyricRevision != null && p.getString('lyricStyle') != null) out['lyricStyleDefaultsSeen'] = lyricRevision;
  // Setup done here counts as done there: the desktop then shows only steps
  // newer than its first revision, as an update, never the welcome. A
  // revision it already keeps is left alone.
  if ((p.getInt(firstRunSeenKey) ?? 0) > 0 && !config.containsKey('wizardSeenRevision') && !config.containsKey('firstRunWizardSeen')) {
    out['firstRunWizardSeen'] = true;
  }
  if (spicyKey != null && spicyKey.trim().isNotEmpty && !(config['spicyLyricsKey'] is String && (config['spicyLyricsKey'] as String).trim().isNotEmpty)) {
    out['spicyLyricsKey'] = spicyKey.trim();
  }
  for (final (mine, theirs) in [('server', 'serverUrl'), ('token', 'token'), ('userId', 'userId'), ('userName', 'username'), ('deviceId', 'deviceId')]) {
    final v = p.getString(mine);
    if (v != null) out[theirs] = v;
  }
  return out;
}

/// Local mode's favorites, plays, positions and playlists (local/user.json,
/// the same file in both apps) from one app's data folder to the other's.
/// The scan and its art are not copied: the other app redoes them.
Future<void> copyLocalUserData(Directory from, Directory to, {bool replace = false}) async {
  final src = File('${from.path}${Platform.pathSeparator}local${Platform.pathSeparator}user.json');
  final dst = File('${to.path}${Platform.pathSeparator}local${Platform.pathSeparator}user.json');
  if (!src.existsSync() || (dst.existsSync() && !replace)) return;
  await dst.parent.create(recursive: true);
  await src.copy(dst.path);
}

/// Where the desktop app's config.json goes when it has none yet.
File electronConfigTarget() {
  final env = Platform.environment;
  final base = Platform.isWindows
      ? env['APPDATA']!
      : Platform.isMacOS
      ? '${env['HOME']}/Library/Application Support'
      : (env['XDG_CONFIG_HOME'] ?? '${env['HOME']}/.config');
  if (env['CASCADE_ELECTRON_CONFIG'] case final path? when path.isNotEmpty) return File(path);
  return electronConfigFile() ?? File('$base${Platform.pathSeparator}cascade${Platform.pathSeparator}config.json'); // the desktop app's own folder name
}

/// Where the desktop app keeps config.json, if it is on this computer.
/// CASCADE_ELECTRON_CONFIG names another file, for testing the switch either
/// way against a test profile instead of the real one (like the Swift app's).
File? electronConfigFile() {
  final env = Platform.environment;
  if (env['CASCADE_ELECTRON_CONFIG'] case final path? when path.isNotEmpty) return File(path).existsSync() ? File(path) : null;
  final bases = Platform.isWindows
      ? [env['APPDATA']]
      : Platform.isLinux
      ? [env['XDG_CONFIG_HOME'] ?? '${env['HOME']}/.config']
      : Platform.isMacOS
      ? ['${env['HOME']}/Library/Application Support']
      : const <String?>[];
  for (final base in bases.whereType<String>()) {
    for (final name in ['Cascade', 'cascade']) {
      final f = File('$base${Platform.pathSeparator}$name${Platform.pathSeparator}config.json');
      if (f.existsSync()) return f;
    }
  }
  return null;
}

/// Copy the desktop app's settings in; how many came over.
Future<int> importElectronSettings(File f) async {
  final config = jsonDecode(await f.readAsString());
  if (config is! Map) return 0;
  final p = await SharedPreferences.getInstance();
  final s = electronSettings(config);
  for (final MapEntry(:key, :value) in s.entries) {
    switch (value) {
      case bool b:
        await p.setBool(key, b);
      case int i:
        await p.setInt(key, i);
      case double d:
        await p.setDouble(key, d);
      case List<String> l:
        await p.setStringList(key, l);
      case String t:
        await p.setString(key, t);
    }
  }
  return s.length;
}
