// The control server Cha0s Stream and Cha0s Control talk to, on this computer
// only. The desktop's main.js has the first half of it: what is playing, play
// and skip, and the Jellyfin sign-in for song requests. Here it also takes the
// volume, likes and the rest, hands out the cover, and says when something
// changes. The routes are in specs/006-stream-control-server.
//
// Off unless turned on in Settings, and the sign-in has a switch of its own,
// since it goes to any program that can read the token file. A web page can
// reach a local port too, but not the file, so every request needs it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/log.dart';
import 'package:cascade/core/profile.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/url_actions.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/platform/media_controls.dart' show VideoSession, videoSession;
import 'package:cascade/platform/url_actions.dart' show runPlayback;
import 'package:cascade/ui/widgets.dart' show localArt;

const streamControlPort = 47847;

/// What this version does beyond the first contract, so an app can tell
/// without comparing version numbers.
const streamControlCan = ['seek', 'volume', 'like', 'shuffle', 'repeat', 'cover', 'events'];

/// Set by the app; null in tests and on phones.
StreamControl? streamControl;

enum StreamControlState { off, on, failed }

class StreamControl extends ChangeNotifier {
  StreamControl(this.player, this.settings, {required this.session, this.likes, Directory? dir, this.port = streamControlPort}) : _given = dir {
    settings.addListener(_follow);
    _follow();
  }
  final Player player;
  final Settings settings;

  /// The signed-in server, or null when there is none to hand over.
  final Jellyfin? Function() session;

  /// Told of a like made anywhere in the app, or put back by the server.
  final Listenable? likes;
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
    _listening.clear();
    _watch(false);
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
        return send(200, {'ok': true, 'app': 'Cascade', 'version': appVersion, 'can': streamControlCan});
      case ('GET', '/cascade/now-playing'):
        return send(200, nowPlayingReport(player));
      case ('GET', '/cascade/jellyfin'):
        final j = settings.streamSignIn ? session() : null;
        return j?.token == null || j?.userId == null
            ? send(404, {'ok': false, 'error': 'Not connected to Jellyfin'})
            : send(200, {'ok': true, 'url': j!.server, 'token': j.token, 'userId': j.userId});
      case ('POST', '/cascade/control'):
        final problem = _control(await _body(q));
        return send(problem == null ? 200 : problem.$1, {'ok': problem == null, 'error': ?problem?.$2});
      case ('GET', '/cascade/cover'):
        final image = await _cover(q.uri.queryParameters['of']);
        if (image == null) return send(404, {'ok': false, 'error': 'No cover'});
        q.response.headers.contentType = image.$1;
        q.response.add(image.$2);
        await q.response.close();
      case ('GET', '/cascade/events'):
        if (_listening.length >= 8) return send(503, {'ok': false, 'error': 'Too many apps are listening'});
        return _listen(q.response);
      default:
        return send(404);
    }
  }

  static const _actions = {
    'playpause': UrlActionKind.playPause,
    'play': UrlActionKind.play,
    'pause': UrlActionKind.pause,
    'next': UrlActionKind.next,
    'prev': UrlActionKind.previous,
    'seek': UrlActionKind.seek,
    'volume': UrlActionKind.volume,
    'like': UrlActionKind.like,
    'shuffle': UrlActionKind.shuffle,
    'repeat': UrlActionKind.repeat,
  };

  /// Does what [ask] says, or answers why not. Like, shuffle and repeat flip
  /// unless `to` names the state to end up in, so asking twice is harmless.
  (int, String)? _control(Map<String, dynamic>? ask) {
    const bad = (400, 'Bad request');
    final kind = _actions[ask?['action']];
    if (ask == null || kind == null) return bad;
    final by = ask['by'], to = ask['to'];
    if (by is! num? || (to is! num? && to is! bool && to is! String)) return bad;
    final action = checkedAction(kind, by: by?.toDouble(), to: to is num ? to.toDouble() : null);
    if (action == null) return bad;
    final idle = videoSession.value == null && player.song == null;
    switch (kind) {
      case UrlActionKind.seek when idle:
        return (409, 'Nothing is playing');
      case UrlActionKind.like:
        if (videoSession.value != null || player.song == null) return (409, 'No song is playing');
        if (to is! bool?) return bad;
        if (to == player.isLiked) return null;
      case UrlActionKind.shuffle:
        if (to is! bool?) return bad;
        if (to == player.shuffle) return null;
      case UrlActionKind.repeat when to != null:
        final want = Repeat.values.where((r) => r.name == to).firstOrNull;
        if (want == null) return bad;
        while (player.repeat != want) {
          player.toggleRepeat();
        }
        return null;
      default:
    }
    runPlayback(player, action)?.catchError((Object e) => log('stream control: $e'));
    return null;
  }

  /// The picture for what is playing, if [of] still names it. Cascade fetches
  /// it, so nobody else needs the server's address or the sign-in for one.
  Future<(ContentType, List<int>)?> _cover(String? of) async {
    final url = _image(player);
    if (url == null || of != _coverName(url)) return null;
    try {
      if (localArt?.call(url) case final file?) {
        return _picture(await File(file).readAsBytes());
      }
      if (!url.startsWith('http')) return null;
      final res = await http.get(Uri.parse(url.replaceFirst('maxWidth=300', 'maxWidth=600')), headers: player.jf?.headers).timeout(const Duration(seconds: 10));
      return res.statusCode == 200 ? _picture(res.bodyBytes) : null;
    } catch (e) {
      log('stream control: no cover (${e.runtimeType})');
      return null;
    }
  }

  // Changes as they happen ------------------------------------------------------

  /// The apps waiting to hear, each on a request that stays open.
  final _listening = <HttpResponse>{};
  VideoSession? _video;
  Timer? _beat;
  Map<String, Object?> _said = const {};
  final _since = Stopwatch();

  /// Server-sent events: the whole now-playing report, at once and again on
  /// every change. The position is only news after a jump, since it runs on by
  /// itself.
  Future<void> _listen(HttpResponse r) async {
    r
      ..bufferOutput = false
      ..headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8')
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    r.done.then((_) {}, onError: (_) {}).whenComplete(() {
      if (_listening.remove(r) && _listening.isEmpty) _watch(false);
    });
    if (_listening.isEmpty) _watch(true);
    _listening.add(r);
    _said = nowPlayingReport(player);
    _since
      ..reset()
      ..start();
    r.write('data: ${jsonEncode(_said)}\n\n');
  }

  void _watch(bool on) {
    if (on == (_beat != null)) return;
    void follow(Listenable? l) => on ? l?.addListener(_changed) : l?.removeListener(_changed);
    follow(player);
    follow(likes);
    if (on) {
      videoSession.addListener(_videoChanged);
      _video = videoSession.value;
    } else {
      videoSession.removeListener(_videoChanged);
    }
    follow(_video);
    if (!on) _video = null;
    // So both ends notice when the other is gone without a word.
    _beat?.cancel();
    _beat = on ? Timer.periodic(const Duration(seconds: 10), (_) => _tell(':\n\n')) : null;
  }

  void _videoChanged() {
    _video?.removeListener(_changed);
    _video = videoSession.value?..addListener(_changed);
    _changed();
  }

  void _changed() {
    final now = nowPlayingReport(player);
    final was = _said, at = was['positionMs'] as int? ?? 0;
    final due = at + (was['isPlaying'] == true ? _since.elapsedMilliseconds : 0);
    final same = mapEquals({...now, 'positionMs': 0}, {...was, 'positionMs': 0});
    if (same && ((now['positionMs'] as int? ?? 0) - due).abs() < 1500) return;
    _said = now;
    _since.reset();
    _tell('data: ${jsonEncode(now)}\n\n');
  }

  void _tell(String text) {
    for (final r in _listening) {
      r.write(text);
    }
  }

  /// What was asked for, or null for anything that is not a small, prompt
  /// JSON object.
  static Future<Map<String, dynamic>?> _body(HttpRequest q) async {
    try {
      final bytes = <int>[];
      await for (final part in q.timeout(const Duration(seconds: 5))) {
        bytes.addAll(part);
        if (bytes.length > 1024) return null;
      }
      final body = jsonDecode(utf8.decode(bytes));
      return body is Map<String, dynamic> ? body : null;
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

/// What plays, as Cha0s Stream reads it: the open video, else the song. Ids
/// and not a picture address, which Stream makes itself from its own session.
/// Volume and on are for Cha0s Control, and Stream skips them.
Map<String, Object?> nowPlayingReport(Player p) {
  final v = videoSession.value, s = p.song;
  final image = _image(p), art = Uri.tryParse(image ?? '');
  final rest = {
    'volume': ((v?.volume ?? p.volume) * 100).round(),
    'shuffle': p.shuffle,
    'repeat': p.repeat.name,
    if (image != null) 'cover': _coverName(image),
  };
  if (v != null) {
    return {
      'title': v.title,
      'artist': v.subtitle,
      'album': v.album,
      'trackId': v.id,
      'artItemId': RegExp(r'/Items/([A-Za-z0-9-]+)/Images/Primary').firstMatch(art?.path ?? '')?.group(1) ?? v.id,
      'artImageTag': art?.path.endsWith('/Images/Primary') ?? false ? art!.queryParameters['tag'] ?? '' : '',
      'durationMs': v.length > 0 ? (v.length * 1000).round() : null,
      'positionMs': (v.position * 1000).round(),
      'isPlaying': v.playing,
      'video': true,
      ...rest,
    };
  }
  if (s == null) return {'title': null, 'artist': null, 'isPlaying': false, ...rest};
  return {
    'title': s.title,
    'artist': s.artist,
    'album': s.album,
    'trackId': s.id,
    'artItemId': s.albumId ?? s.id,
    'artImageTag': art?.queryParameters['tag'] ?? '',
    'durationMs': s.seconds > 0 ? s.seconds * 1000 : null,
    'positionMs': (p.position * 1000).round(),
    'isPlaying': p.playing,
    'liked': p.isLiked,
    ...rest,
  };
}

String? _image(Player p) => videoSession.value != null ? videoSession.value!.image : p.song?.image;

/// A name for a cover that changes with it and gives nothing away: the address
/// itself has the server's in it.
String _coverName(String image) => sha256.convert(utf8.encode(image)).toString().substring(0, 16);

/// [b] with the kind of picture it really is, or null for anything else, like a
/// proxy's sign-in page.
(ContentType, List<int>)? _picture(List<int> b) {
  final kind = switch (b) {
    [0xff, 0xd8, ...] => 'jpeg',
    [0x89, 0x50, 0x4e, 0x47, ...] => 'png',
    [0x52, 0x49, 0x46, 0x46, ...] => 'webp',
    [0x47, 0x49, 0x46, ...] => 'gif',
    _ => null,
  };
  return kind == null ? null : (ContentType('image', kind), b);
}
