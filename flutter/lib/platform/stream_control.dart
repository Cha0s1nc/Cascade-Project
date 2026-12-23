// The control server Cha0s Stream talks to, on this computer only (the
// desktop's main.js has the same one): what is playing, play and skip, and the
// Jellyfin sign-in for song requests. Off unless turned on in Settings, since
// that sign-in goes to any program that can read the token file. A web page
// can reach a local port too, but not the file, so every request needs it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/log.dart';
import 'package:cascade/core/profile.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';

const streamControlPort = 47847;

/// Set by the app; null in tests and on phones.
StreamControl? streamControl;

enum StreamControlState { off, on, failed }

class StreamControl extends ChangeNotifier {
  StreamControl(this.player, this.settings, {required this.session, Directory? dir, this.port = streamControlPort}) : _given = dir {
    settings.addListener(_follow);
    _follow();
  }
  final Player player;
  final Settings settings;

  /// The signed-in server, or null when there is none to hand over.
  final Jellyfin? Function() session;
  final Directory? _given;
  final int port;

  StreamControlState state = StreamControlState.off;

  /// Why it is not running.
  String? problem;
  HttpServer? _server;
  String? _token;
  bool _want = false;
  Future<void> _work = Future.value();

  /// Done once every change so far has taken effect.
  Future<void> get settled => _work;
  int get boundPort => _server?.port ?? port;

  Future<File> _file() async => File('${(_given ?? await appDataDir()).path}${Platform.pathSeparator}control-token');

  void _follow() {
    if (settings.streamControl == _want) return;
    _want = settings.streamControl;
    // One at a time, so a quick off and on cannot end the wrong way around.
    _work = _work.then((_) => _want ? _start() : _stop());
  }

  Future<void> _start() async {
    if (_server != null) return;
    try {
      // The port first: the token file is only replaced by the app that has it.
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      _server = server;
      final r = Random.secure();
      _token = [for (var i = 0; i < 32; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
      final f = await _file();
      // Made private before the token goes in, so it is never readable by others.
      f.writeAsStringSync('');
      if (!Platform.isWindows && Process.runSync('chmod', ['600', f.path]).exitCode != 0) {
        throw const FileSystemException('could not make the token file private');
      }
      f.writeAsStringSync(_token!, flush: true);
      server
        ..idleTimeout = const Duration(seconds: 10)
        ..listen((q) => _answer(q).catchError((Object e) => log('stream control: request failed (${e.runtimeType})')));
      _set(StreamControlState.on);
    } catch (e) {
      log('stream control: $e');
      final busy = e is SocketException;
      await _stop();
      _set(
        StreamControlState.failed,
        busy ? 'Port $port is taken, usually by the older Cascade app. Close it, then turn this off and on.' : 'The token file could not be written.',
      );
    }
  }

  Future<void> _stop() async {
    final had = _server;
    _server = null;
    _token = null;
    await had?.close(force: true);
    // Only the app that wrote the file takes it away.
    if (had != null) {
      try {
        await (await _file()).delete();
      } on PathNotFoundException {
        // Already gone.
      } catch (e) {
        log('stream control: token file not removed: $e');
      }
    }
    _set(StreamControlState.off);
  }

  bool _gone = false;
  void _set(StreamControlState s, [String? why]) {
    if (_gone) return;
    state = s;
    problem = why;
    notifyListeners();
  }

  Future<void> _answer(HttpRequest q) async {
    Future<void> send(int status, [Map<String, Object?>? body]) async {
      q.response.statusCode = status;
      if (body != null) {
        q.response.headers.contentType = ContentType.json;
        q.response.write(jsonEncode(body));
      }
      await q.response.close();
    }

    final sent = q.headers['x-cascade-token'];
    if (_token == null || sent == null || sent.length != 1 || sent.single != _token) return send(401, {'ok': false, 'error': 'Unauthorized'});
    switch ((q.method, q.uri.path)) {
      case ('GET', '/cascade/status'):
        return send(200, {'ok': true, 'app': 'Cascade', 'version': appVersion});
      case ('GET', '/cascade/now-playing'):
        return send(200, nowPlayingReport(player));
      case ('GET', '/cascade/jellyfin'):
        final j = session();
        return j?.token == null || j?.userId == null
            ? send(404, {'ok': false, 'error': 'Not connected to Jellyfin'})
            : send(200, {'ok': true, 'url': j!.server, 'token': j.token, 'userId': j.userId});
      case ('POST', '/cascade/control'):
        final act = switch (await _action(q)) {
          'playpause' => player.toggle,
          'next' => player.next,
          'prev' => player.prev,
          _ => null,
        };
        if (act == null) return send(400, {'ok': false, 'error': 'Bad request'});
        unawaited(act().catchError((Object e) => log('stream control: $e')));
        return send(200, {'ok': true});
      default:
        return send(404);
    }
  }

  /// The action asked for, or null for anything that is not a small, prompt
  /// `{action}`.
  static Future<String?> _action(HttpRequest q) async {
    try {
      final bytes = <int>[];
      await for (final part in q.timeout(const Duration(seconds: 5))) {
        bytes.addAll(part);
        if (bytes.length > 1024) return null;
      }
      final body = jsonDecode(utf8.decode(bytes));
      return body is Map && body['action'] is String ? body['action'] as String : null;
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    settings.removeListener(_follow);
    _gone = true;
    _work = _work.then((_) => _stop());
    super.dispose();
  }
}

/// What plays, as Cha0s Stream reads it. Ids and not a picture address, which
/// Stream makes itself from its own session.
Map<String, Object?> nowPlayingReport(Player p) {
  final s = p.song;
  if (s == null) return {'title': null, 'artist': null, 'isPlaying': false};
  return {
    'title': s.title,
    'artist': s.artist,
    'album': s.album,
    'trackId': s.id,
    'artItemId': s.albumId ?? s.id,
    'artImageTag': Uri.tryParse(s.image ?? '')?.queryParameters['tag'] ?? '',
    'durationMs': s.seconds > 0 ? s.seconds * 1000 : null,
    'positionMs': (p.position * 1000).round(),
    'isPlaying': p.playing,
  };
}
