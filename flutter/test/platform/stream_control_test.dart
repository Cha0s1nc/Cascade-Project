// The control server's contract with Cha0s Stream, over a real local port.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/platform/media_controls.dart' show VideoSession, videoSession;
import 'package:cascade/platform/stream_control.dart';
import 'package:cascade/ui/widgets.dart' show localArt;
import 'package:flutter/material.dart' show Colors;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const one = Song(
  'One',
  'Them',
  'Album',
  2000,
  200,
  [Colors.black],
  id: 's1',
  albumId: 'a1',
  image: 'http://server/Items/a1/Images/Primary?tag=abc&maxWidth=300',
);

void main() {
  late Directory dir;
  late Player player;
  late StreamControl c;
  Jellyfin? session;
  File token() => File('${dir.path}/control-token');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('cascade_control');
    player = Player(audio: false, settings: await Settings.load())..song = null;
    session = null;
    c = StreamControl(player, player.settings, session: () => session, dir: dir, port: 0);
  });
  tearDown(() async {
    c.dispose();
    await c.settled;
    dir.deleteSync(recursive: true);
  });

  Future<void> set(bool on) {
    player.settings.setStreamControl(on);
    return c.settled;
  }

  Future<(int, Object?)> ask(String method, String path, {String? key, String? body}) async {
    final client = HttpClient();
    try {
      final q = await client.open(method, '127.0.0.1', c.boundPort, path);
      if ((key ?? token().readAsStringSync()) case final k when k.isNotEmpty) q.headers.set('X-Cascade-Token', k);
      if (body != null) q.write(body);
      final r = await q.close();
      final text = await utf8.decodeStream(r);
      return (r.statusCode, text.isEmpty ? null : jsonDecode(text));
    } finally {
      client.close(force: true);
    }
  }

  test('nothing listens and no token exists until it is turned on, or after it is turned off', () async {
    await c.settled;
    expect(c.state, StreamControlState.off);
    expect(token().existsSync(), isFalse);
    await set(true);
    expect(c.state, StreamControlState.on);
    expect(token().readAsStringSync(), matches(RegExp(r'^[0-9a-f]{64}$')));
    if (!Platform.isWindows) expect(token().statSync().mode & 0x1ff, 0x180); // 0600
    final port = c.boundPort;
    await set(false);
    expect(token().existsSync(), isFalse);
    await expectLater(Socket.connect('127.0.0.1', port), throwsA(isA<SocketException>()));
  });

  test('every route needs the token', () async {
    await set(true);
    for (final (m, p) in [
      ('GET', '/cascade/status'),
      ('GET', '/cascade/now-playing'),
      ('GET', '/cascade/jellyfin'),
      ('POST', '/cascade/control'),
      ('GET', '/cascade/cover'),
      ('GET', '/cascade/events'),
      ('GET', '/other'),
    ]) {
      expect((await ask(m, p, key: '')).$1, 401, reason: p);
      expect((await ask(m, p, key: 'f' * 64)).$1, 401, reason: p);
    }
  });

  test('status, what is playing, and the sign-in', () async {
    await set(true);
    player.settings.setStreamSignIn(true);
    expect((await ask('GET', '/cascade/status')).$2, {'ok': true, 'app': 'Cascade', 'version': appVersion, 'can': streamControlCan});
    expect((await ask('GET', '/cascade/now-playing')).$2, {'title': null, 'artist': null, 'isPlaying': false, 'volume': 70, 'shuffle': false, 'repeat': 'off'});
    expect((await ask('GET', '/cascade/jellyfin')).$1, 404);

    session = Jellyfin('http://server', 'dev', token: 't', userId: 'u');
    expect(await ask('GET', '/cascade/jellyfin').then((r) => r.$2), {'ok': true, 'url': 'http://server', 'token': 't', 'userId': 'u'});
    player.settings.setStreamSignIn(false);
    expect((await ask('GET', '/cascade/jellyfin')).$1, 404, reason: 'its own switch');
    player
      ..song = one
      ..position = 12.5
      ..playing = true;
    final playing = (await ask('GET', '/cascade/now-playing')).$2! as Map;
    expect(playing.remove('cover'), matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(playing, {
      'title': 'One',
      'artist': 'Them',
      'album': 'Album',
      'trackId': 's1',
      'artItemId': 'a1',
      'artImageTag': 'abc',
      'durationMs': 200000,
      'positionMs': 12500,
      'isPlaying': true,
      'liked': false,
      'volume': 70,
      'shuffle': false,
      'repeat': 'off',
    });
  });

  test('controls take the three actions and refuse the rest', () async {
    await set(true);
    final asked = <String>[];
    player.remoteDriver = (a, [_]) {
      asked.add(a);
      return true;
    };
    for (final a in ['playpause', 'next', 'prev']) {
      expect((await ask('POST', '/cascade/control', body: jsonEncode({'action': a}))).$1, 200);
    }
    expect(asked, ['playpause', 'next', 'prev']);
    for (final bad in [
      '',
      'nope',
      '[]',
      '{"action":"stop"}',
      '{"action":1}',
      jsonEncode({'action': 'next', 'x': 'y' * 2000}),
    ]) {
      expect((await ask('POST', '/cascade/control', body: bad)).$1, 400, reason: bad);
    }
    expect((await ask('GET', '/cascade/control')).$1, 404);
    expect(asked, hasLength(3));
  });

  test('volume, seek, like, shuffle and repeat', () async {
    await set(true);
    Future<int> control(Map<String, Object?> body) async => (await ask('POST', '/cascade/control', body: jsonEncode(body))).$1;
    expect(await control({'action': 'like'}), 409, reason: 'no song');
    expect(await control({'action': 'seek', 'to': 5}), 409);
    player
      ..song = one
      ..position = 190;
    expect(await control({'action': 'volume', 'by': -10}), 200);
    expect(player.volume, closeTo(.6, .001));
    expect(await control({'action': 'volume', 'to': 25}), 200);
    expect(player.volume, .25);
    expect(await control({'action': 'seek', 'by': 30}), 200);
    expect(player.position, 200, reason: 'never past the end');
    expect(await control({'action': 'seek', 'to': 42.5}), 200);
    expect(player.position, 42.5);

    // Flipped, or set to a state it may already be in.
    for (final (body, on) in [
      ({'action': 'like'}, true),
      ({'action': 'like', 'to': true}, true),
      ({'action': 'like', 'to': false}, false),
      ({'action': 'like', 'to': false}, false),
    ]) {
      expect(await control(body), 200);
      expect(player.isLiked, on, reason: '$body');
    }
    for (final on in [true, true, false]) {
      expect(await control({'action': 'shuffle', 'to': on}), 200);
      expect(player.shuffle, on);
    }
    for (final to in ['one', 'one', 'off', 'all']) {
      expect(await control({'action': 'repeat', 'to': to}), 200);
      expect(player.repeat.name, to);
    }
    expect(await control({'action': 'repeat'}), 200);
    expect(player.repeat, Repeat.one);

    for (final bad in [
      {'action': 'volume'},
      {'action': 'volume', 'to': 101},
      {'action': 'volume', 'to': '50'},
      {'action': 'volume', 'by': 5, 'to': 5},
      {'action': 'seek', 'to': -1},
      {'action': 'like', 'to': 1},
      {'action': 'shuffle', 'to': 'on'},
      {'action': 'repeat', 'to': 'twice'},
      {'action': 'compact'},
    ]) {
      expect(await control(bad), 400, reason: '$bad');
    }
  });

  test('an open video is what plays', () async {
    await set(true);
    final did = <String>[];
    final v =
        VideoSession(
            play: () async => did.add('play'),
            pause: () async => did.add('pause'),
            seek: (s) async => did.add('seek $s'),
            next: () => did.add('next'),
            prev: () => did.add('prev'),
            setVolume: (x) => did.add('volume $x'),
          )
          ..id = 'v1'
          ..title = 'Film'
          ..length = 60
          ..playing = true;
    player.song = one;
    videoSession.value = v;
    addTearDown(() => videoSession.value = null);
    final report = (await ask('GET', '/cascade/now-playing')).$2! as Map;
    expect((report['title'], report['video'], report['volume'], report['liked']), ('Film', true, 100, null));
    for (final body in [
      {'action': 'playpause'},
      {'action': 'next'},
      {'action': 'seek', 'to': 10},
      {'action': 'volume', 'to': 50},
    ]) {
      await ask('POST', '/cascade/control', body: jsonEncode(body));
    }
    expect(did, ['pause', 'next', 'seek 10.0', 'volume 0.5']);
    expect((await ask('POST', '/cascade/control', body: '{"action":"like"}')).$1, 409);
  });

  test('the cover, only while it is the one that shows', () async {
    await set(true);
    final file = File('${dir.path}/cover')..writeAsBytesSync([0xff, 0xd8, 1, 2]);
    localArt = (_) => file.path;
    addTearDown(() => localArt = null);
    player.song = one;
    final name = ((await ask('GET', '/cascade/now-playing')).$2! as Map)['cover'];
    Future<(int, String?, List<int>)> cover(String of) async {
      final client = HttpClient();
      final q = await client.open('GET', '127.0.0.1', c.boundPort, '/cascade/cover?of=$of');
      q.headers.set('X-Cascade-Token', token().readAsStringSync());
      final r = await q.close();
      final bytes = [for (final part in await r.toList()) ...part];
      client.close();
      return (r.statusCode, r.headers.contentType?.mimeType, bytes);
    }

    final (status, type, bytes) = await cover('$name');
    expect((status, type), (200, 'image/jpeg'));
    expect(bytes, [0xff, 0xd8, 1, 2]);
    expect((await cover('other')).$1, 404);
    file.writeAsStringSync('<html>');
    expect((await cover('$name')).$1, 404, reason: 'not a picture');
  });

  test('changes are sent as they happen, and playing on is not one', () async {
    await set(true);
    final client = HttpClient();
    final q = await client.open('GET', '127.0.0.1', c.boundPort, '/cascade/events');
    q.headers.set('X-Cascade-Token', token().readAsStringSync());
    final lines = StreamIterator((await q.close()).transform(utf8.decoder).transform(const LineSplitter()).where((l) => l.startsWith('data: ')));
    Future<Map> next() async {
      expect(await lines.moveNext().timeout(const Duration(seconds: 5)), isTrue);
      return jsonDecode(lines.current.substring(6)) as Map;
    }

    expect((await next())['title'], isNull);
    player
      ..song = one
      ..position = 0
      ..playing = true
      ..notifyListeners();
    expect((await next())['title'], 'One');
    player
      ..position = .4
      ..notifyListeners();
    await player.seek(90);
    expect((await next())['positionMs'], 90000);
    await player.setVolume(.5);
    expect((await next())['volume'], 50);
    player.toggleLike();
    expect((await next())['liked'], true);

    // Turning it off hangs up.
    unawaited(set(false));
    expect(await lines.moveNext().timeout(const Duration(seconds: 5)).catchError((_) => false), isFalse);
    client.close(force: true);
  });

  test('a taken port is said, and leaves no token behind', () async {
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final d = StreamControl(player, player.settings, session: () => null, dir: dir, port: other.port);
    c.dispose();
    c = d;
    player.settings.setStreamControl(true);
    await d.settled;
    expect(d.state, StreamControlState.failed);
    expect(d.problem, contains('taken'));
    expect(token().existsSync(), isFalse);
    await other.close();
  });
}
