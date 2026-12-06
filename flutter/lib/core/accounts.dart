// Saved accounts: several sign-ins on one computer, one active at a time.
//
// Each account keeps its own device id (Jellyfin keys a session by it, and a
// second sign-in under the same id can end the first), its own downloads
// folder (another user may not be allowed those songs, and the plays and likes
// made offline must go back to the right person), and its own copy of the
// settings that belong to a person rather than this computer (accountKeys).
// Those are swapped in and out of the usual store keys on a switch, so the rest
// of the app reads them where it always has.
//
// Tokens are not in the settings store: see TokenStore.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/log.dart';

/// The settings that belong to an account. Everything else (theme, sound,
/// the window) stays with the computer.
const accountKeys = [
  'lastQueue',
  'lastQueueSource',
  'libraryIds',
  'movieLibraryIds',
  'showLibraryIds',
  'singleLibraryMode',
  'collapsedLibs',
  'smartPlaylists',
  'recentSearches',
  'albumsPrefs',
  'artistsPrefs',
  'playlistsPrefs',
  'customHeaders',
  'spicyOverrides',
];

/// A fresh id for an account or a device: 32 hex digits, as Jellyfin's own.
String newId() {
  final r = Random.secure();
  return [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
}

class Account {
  Account({
    required this.id,
    required this.server,
    required this.userId,
    required this.userName,
    required this.deviceId,
    required this.downloads,
    Map<String, Object>? saved,
  }) : saved = saved ?? {};

  final String id;
  String server, userId, userName;
  final String deviceId;

  /// Its downloads folder, under the app's support folder. The account that
  /// was there before switching existed keeps 'downloads', so nothing moved.
  final String downloads;

  /// Its accountKeys while another account is the active one.
  Map<String, Object> saved;

  /// Signed out: kept in the list (its downloads and settings too) until removed.
  bool signedOut = false;

  Jellyfin session(String token) => Jellyfin(server, deviceId, token: token, userId: userId, userName: userName);

  Map<String, Object> toJson() => {
    'id': id,
    'server': server,
    'userId': userId,
    'userName': userName,
    'deviceId': deviceId,
    'downloads': downloads,
    'saved': saved,
    if (signedOut) 'signedOut': true,
  };

  static Account? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], server = j['server'], userId = j['userId'], deviceId = j['deviceId'], downloads = j['downloads'];
    if (id is! String || server is! String || userId is! String || deviceId is! String || downloads is! String) return null;
    return Account(
      id: id,
      server: server,
      userId: userId,
      userName: j['userName'] is String ? j['userName'] as String : '',
      deviceId: deviceId,
      downloads: downloads,
      saved: j['saved'] is Map ? Map<String, Object>.from((j['saved'] as Map).cast<String, Object>()) : null,
    )..signedOut = j['signedOut'] == true;
  }
}

/// Where tokens are kept: the system's secret store (Windows Credential
/// Manager, the Secret Service on Linux, the Android Keystore), so they are
/// not in the settings file with everything else.
///
/// On the Mac, a file only this user can read, as the Swift app does
/// (apple/App/Sources/Keychain.swift): the app is ad-hoc signed and its
/// signature changes with every build, so the login keychain would ask for
/// the password after each update, and the data-protection keychain needs a
/// team-signed app. ponytail: the Mac moves to the keychain once the app is
/// signed with a Developer ID.
///
/// The same file is the fallback anywhere the secret store fails (a Linux
/// desktop with no keyring running), so nobody is signed out by it.
///
/// Each token is asked of the secret store once per run and kept in memory
/// after that (the Jellyfin client holds it in memory anyway), and a write
/// that changes nothing is skipped. If the store refuses once (a locked
/// keyring whose unlock prompt was cancelled), the file is used until the
/// next launch, so that is one prompt, not one per read and write.
class TokenStore {
  TokenStore({Directory? dir, @visibleForTesting bool? useSecretStore}) : _dir = dir, _memory = null, _fileOnly = !(useSecretStore ?? !Platform.isMacOS); // ignore: prefer_initializing_formals

  /// Keeps tokens in memory only: for tests.
  TokenStore.memory() : _dir = null, _memory = {}, _fileOnly = true;

  final Directory? _dir;
  final Map<String, String>? _memory;
  final bool _fileOnly;
  final _cache = <String, String>{};
  static const _secure = FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));

  /// The secret store refused this run; shared, since every TokenStore asks the same one.
  static bool _secureDown = false;
  @visibleForTesting
  static void resetSecretStore() => _secureDown = false;

  bool get _useSecure => !_fileOnly && !_secureDown;

  Future<File> _file(String id) async {
    final dir = Directory('${(_dir ?? await getApplicationSupportDirectory()).path}/tokens');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
      if (!Platform.isWindows) Process.runSync('chmod', ['700', dir.path]);
    }
    return File('${dir.path}/$id.secret');
  }

  Future<String?> read(String id) async {
    if (_memory != null) return _memory[id];
    if (_cache[id] case final v?) return v;
    if (_useSecure) {
      try {
        final v = await _secure.read(key: 'token.$id');
        if (v != null) return _cache[id] = v;
      } catch (e) {
        _secureDown = true;
        log('secret store unavailable, using the token file until the next launch: $e');
      }
    }
    final f = await _file(id);
    final v = f.existsSync() ? f.readAsStringSync() : null;
    if (v != null) _cache[id] = v;
    return v;
  }

  Future<void> write(String id, String token) async {
    if (_memory != null) {
      _memory[id] = token;
      return;
    }
    if (_cache[id] == token) return; // already stored, wherever it came from
    _cache[id] = token;
    final f = await _file(id);
    if (_useSecure) {
      try {
        await _secure.write(key: 'token.$id', value: token);
        if (f.existsSync()) f.deleteSync();
        return;
      } catch (e) {
        _secureDown = true;
        log('secret store unavailable, keeping the token in a private file: $e');
      }
    }
    // Made private before the token goes in, so it is never readable by others.
    f.writeAsStringSync('');
    if (!Platform.isWindows) Process.runSync('chmod', ['600', f.path]);
    f.writeAsStringSync(token, flush: true);
  }

  Future<void> delete(String id) async {
    if (_memory != null) {
      _memory.remove(id);
      return;
    }
    _cache.remove(id);
    if (_useSecure) {
      try {
        await _secure.delete(key: 'token.$id');
      } catch (_) {
        _secureDown = true;
      }
    }
    final f = await _file(id);
    if (f.existsSync()) f.deleteSync();
  }
}

class Accounts extends ChangeNotifier {
  Accounts(this.tokens);
  final TokenStore tokens;

  List<Account> list = [];
  String? activeId;
  Account? get active => list.where((a) => a.id == activeId).firstOrNull;

  static const _listKey = 'accounts', _activeKey = 'activeAccount';

  /// The saved accounts, and the active one's session if it has a token. The
  /// single sign-in from before accounts becomes the first account.
  Future<Jellyfin?> load() async {
    final p = await SharedPreferences.getInstance();
    try {
      final raw = jsonDecode(p.getString(_listKey) ?? '[]');
      list = [if (raw is List) ...raw.map(Account.fromJson).whereType<Account>()];
    } on FormatException {
      list = [];
    }
    activeId = p.getString(_activeKey);
    if (list.isEmpty) await _migrate(p);
    final a = active;
    if (a == null || a.signedOut) return null;
    final token = await tokens.read(a.id);
    return token == null ? null : a.session(token);
  }

  Future<void> _migrate(SharedPreferences p) async {
    final server = p.getString('server'), token = p.getString('token'), userId = p.getString('userId');
    if (server == null || token == null || userId == null) return;
    final a = Account(
      id: newId(),
      server: server,
      userId: userId,
      userName: p.getString('userName') ?? '',
      deviceId: p.getString('deviceId') ?? newId(),
      downloads: 'downloads',
    );
    await tokens.write(a.id, token);
    list = [a];
    activeId = a.id;
    await _save(p);
    // Only once the token store has it.
    await p.remove('token');
    await p.remove('userId');
  }

  Future<void> _save(SharedPreferences p) async {
    await p.setString(_listKey, jsonEncode([for (final a in list) a.toJson()]));
    if (activeId == null) {
      await p.remove(_activeKey);
    } else {
      await p.setString(_activeKey, activeId!);
    }
  }

  /// A sign-in that just worked: the account it belongs to (an existing one
  /// signed in again, or a new one), made active.
  Future<Account> add(Jellyfin jf) async {
    final server = jf.server, userId = jf.userId!;
    var a = list.where((a) => a.server == server && a.userId == userId).firstOrNull;
    if (a == null) {
      a = Account(
        id: newId(),
        server: server,
        userId: userId,
        userName: jf.userName ?? '',
        deviceId: jf.deviceId,
        // The very first account takes the folder downloads always lived in.
        downloads: list.isEmpty ? 'downloads' : 'downloads-${newId().substring(0, 12)}',
      );
      list.add(a);
    }
    a
      ..userName = jf.userName ?? a.userName
      ..signedOut = false;
    await tokens.write(a.id, jf.token!);
    await _activate(a);
    return a;
  }

  /// [to] made active, its settings swapped in; its session, or null when it
  /// has none (signed out), for the sign-in screen.
  Future<Jellyfin?> activate(Account to) async {
    await _activate(to);
    if (to.signedOut) return null;
    final token = await tokens.read(to.id);
    return token == null ? null : to.session(token);
  }

  Future<void> _activate(Account to) async {
    final p = await SharedPreferences.getInstance();
    final from = active;
    if (from != to) {
      if (from != null) from.saved = await takeAccountSettings(p);
      await putAccountSettings(p, to.saved);
      to.saved = {};
    }
    activeId = to.id;
    // What the sign-in screen fills in.
    await p.setString('server', to.server);
    await p.setString('userName', to.userName);
    await _save(p);
    notifyListeners();
  }

  /// [a] signed out: its token gone, the account kept with its downloads and
  /// settings, to sign in again from the list.
  Future<void> signOut(Account a) async {
    await tokens.delete(a.id);
    a.signedOut = true;
    await _save(await SharedPreferences.getInstance());
    notifyListeners();
  }

  /// [a] gone from this computer: its token, its settings and its downloads
  /// folder. Not the active one (sign it out and switch first).
  Future<void> remove(Account a, {Directory? support}) async {
    if (a.id == activeId) return;
    // Its session ended on the server too, while the token is still here.
    if (await tokens.read(a.id) case final token?) await a.session(token).signOut();
    await tokens.delete(a.id);
    list.remove(a);
    await _save(await SharedPreferences.getInstance());
    final dir = Directory('${(support ?? await getApplicationSupportDirectory()).path}/${a.downloads}');
    if (dir.existsSync()) await dir.delete(recursive: true);
    notifyListeners();
  }

  /// The next account to land on when [a] goes: signed in, not [a].
  Account? nextAfter(Account a) => list.where((x) => x != a && !x.signedOut).firstOrNull;
}

/// The accountKeys in the store, taken out of it.
Future<Map<String, Object>> takeAccountSettings(SharedPreferences p) async {
  final out = <String, Object>{};
  for (final k in accountKeys) {
    final v = p.get(k);
    if (v != null) out[k] = v;
    await p.remove(k);
  }
  return out;
}

/// [saved] written into the store under the accountKeys (missing ones cleared).
Future<void> putAccountSettings(SharedPreferences p, Map<String, Object> saved) async {
  for (final k in accountKeys) {
    switch (saved[k]) {
      case final String v:
        await p.setString(k, v);
      case final bool v:
        await p.setBool(k, v);
      case final int v:
        await p.setInt(k, v);
      case final double v:
        await p.setDouble(k, v);
      case final List v:
        await p.setStringList(k, v.whereType<String>().toList());
      default:
        await p.remove(k);
    }
  }
}
