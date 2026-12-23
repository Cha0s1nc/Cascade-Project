// The control server's contract with Cha0s Stream, over a real local port.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/platform/stream_control.dart';
import 'package:flutter/material.dart' show Colors;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
      ('GET', '/other'),
    ]) {
      expect((await ask(m, p, key: '')).$1, 401, reason: p);
      expect((await ask(m, p, key: 'f' * 64)).$1, 401, reason: p);
    }
  });

  test('status, what is playing, and the sign-in', () async {
    await set(true);
    expect((await ask('GET', '/cascade/status')).$2, {'ok': true, 'app': 'Cascade', 'version': appVersion});
    expect((await ask('GET', '/cascade/now-playing')).$2, {'title': null, 'artist': null, 'isPlaying': false});
    expect((await ask('GET', '/cascade/jellyfin')).$1, 404);

    session = Jellyfin('http://server', 'dev', token: 't', userId: 'u');
    expect(await ask('GET', '/cascade/jellyfin').then((r) => r.$2), {'ok': true, 'url': 'http://server', 'token': 't', 'userId': 'u'});
    player
      ..song = const Song(
        'One',
        'Them',
        'Album',
        2000,
        200,
        [Colors.black],
        id: 's1',
        albumId: 'a1',
        image: 'http://server/Items/a1/Images/Primary?tag=abc&maxWidth=300',
      )
      ..position = 12.5
      ..playing = true;
    expect((await ask('GET', '/cascade/now-playing')).$2, {
      'title': 'One',
      'artist': 'Them',
      'album': 'Album',
      'trackId': 's1',
      'artItemId': 'a1',
      'artImageTag': 'abc',
      'durationMs': 200000,
      'positionMs': 12500,
      'isPlaying': true,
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
