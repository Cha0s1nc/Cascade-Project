// Back online: every play, like and position made offline reaches the server
// once, whatever the connection does, and nothing is held without a say.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/downloads.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/core/offline_catchup.dart';
import 'package:cascade/core/offline_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A server with a play history that behaves like Jellyfin's: a play sets the
/// item's date and counts up.
class Server {
  final data = <String, Map<String, Object?>>{};
  final plays = <String>[];

  /// Answers for the nth play sent, by position: null lets it through,
  /// 'cut' drops the connection before it lands, 'lost' after.
  final trouble = <int, Object>{};
  var _n = 0;
  var refuseUserData = false;

  Jellyfin client() => Jellyfin('https://jf.test', 'D', token: 't', userId: 'u', client: MockClient(_answer));

  Future<http.Response> _answer(http.Request req) async {
    final path = req.url.path, q = req.url.queryParameters;
    final id = req.url.pathSegments.length > 1 ? req.url.pathSegments[1] : '';
    if (req.method == 'POST' && path.startsWith('/UserPlayedItems/')) {
      final t = trouble[_n++];
      if (t == 'cut') throw const SocketException('cut');
      if (t is int) return http.Response('', t);
      plays.add(id);
      final d = data.putIfAbsent(id, () => {});
      d['LastPlayedDate'] = q['datePlayed'];
      d['PlayCount'] = ((d['PlayCount'] as int?) ?? 0) + 1;
      d['Played'] = true;
      if (t == 'lost') throw const SocketException('lost the answer');
      return http.Response('{}', 200);
    }
    if (path.endsWith('/UserData')) {
      if (refuseUserData) return http.Response('', 500);
      data.putIfAbsent(id, () => {}).addAll((jsonDecode(req.body) as Map).cast<String, Object?>());
      return http.Response('', 204);
    }
    if (path.startsWith('/UserFavoriteItems/')) {
      data.putIfAbsent(id, () => {})['IsFavorite'] = req.method == 'POST';
      return http.Response('{}', 200);
    }
    final ids =
        q['Ids']?.split(',') ??
        [
          for (final e in data.entries)
            if (e.value['Played'] == true) e.key,
        ];
    return http.Response(
      jsonEncode({
        'Items': [
          for (final i in ids) {'Id': i, 'UserData': data[i] ?? {}},
        ],
      }),
      200,
    );
  }
}

void main() {
  late Directory dir;
  late Downloads d;
  late Server server;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('cascade-catchup');
    d = Downloads(dir: dir, client: MockClient((_) async => http.Response('', 404)));
    await d.load();
    for (final id in ['a', 'b', 'c']) {
      addCollection(
        d.index,
        {'Id': id, 'Type': 'Audio'},
        [
          {'Id': id, 'Type': 'Audio'},
        ],
      );
    }
    server = Server();
    await OfflineCatchUp(d).snapshot(server.client());
  });
  tearDown(() async {
    await d.save();
    dir.deleteSync(recursive: true);
  });

  void played(String id, int minute) => addPlay(d.index, {'itemId': id, 'userId': 'u', 'date': '2026-12-21T10:${'$minute'.padLeft(2, '0')}:00.000Z'});

  test('plays go once, oldest first, and the next trip offline starts clean', () async {
    final up = OfflineCatchUp(d), jf = server.client();
    played('b', 5);
    played('a', 1);
    await up.run(jf);
    expect(server.plays, ['a', 'b']);
    expect(d.index.plays, isEmpty);
    // The snapshot holds what was just sent, or this would be held.
    played('c', 30);
    await up.run(jf);
    expect(server.plays, ['a', 'b', 'c']);
    expect(d.index.playsHeld, isFalse);
  });

  test('a song the server no longer has does not hold up the rest', () async {
    played('a', 1);
    played('b', 2);
    server.trouble[0] = 404;
    await OfflineCatchUp(d).run(server.client());
    expect(server.plays, ['b']);
    expect(d.index.plays, isEmpty);
  });

  test('a connection cut twice while sending loses nothing and repeats nothing', () async {
    final up = OfflineCatchUp(d), jf = server.client();
    played('a', 1);
    played('b', 2);
    played('c', 3);
    // b never lands, then b lands without its answer.
    server.trouble.addAll({1: 'cut', 2: 'lost'});
    await up.run(jf);
    expect(d.index.plays.map((p) => p['itemId']), ['b', 'c']);
    expect(jsonDecode(File('${dir.path}/index.json').readAsStringSync())['plays'], hasLength(2), reason: 'on disk too, in case the app is closed now');
    await up.run(jf);
    await up.run(jf);
    expect(server.plays, ['a', 'b', 'c']);
    expect(d.index.plays, isEmpty);
    expect(d.index.playsHeld, isFalse);
  });

  test('two loads at once send each play once', () async {
    final up = OfflineCatchUp(d), jf = server.client();
    played('a', 1);
    await Future.wait([up.run(jf), up.run(jf)]);
    expect(server.plays, ['a']);
  });

  test('something played elsewhere holds the plays until told what to do', () async {
    final up = OfflineCatchUp(d), jf = server.client();
    server.data['c'] = {'Played': true, 'PlayCount': 1, 'LastPlayedDate': '2026-12-21T09:00:00.000Z'};
    played('a', 1);
    await up.run(jf);
    expect(server.plays, isEmpty);
    expect(d.index.playsHeld, isTrue);
    expect(await up.addHeld(jf), isTrue);
    expect(server.plays, ['a']);
    expect(d.index.playsHeld, isFalse);

    server.data['c']!['PlayCount'] = 2;
    played('b', 9);
    await up.run(jf);
    expect(d.index.playsHeld, isTrue);
    await up.discardHeld(jf);
    expect(server.plays, ['a']);
    expect(d.index.plays, isEmpty);
    expect((d.index.tracks['b']!.item['UserData'] as Map?)?['Played'], isNot(true), reason: 'back to what the server says');
  });

  test('a refused play does not keep likes and positions back', () async {
    played('a', 1);
    server.trouble[0] = 500;
    addChange(d.index, {'itemId': 'b', 'kind': 'favorite', 'favorite': true, 'was': false, 'userId': 'u', 'at': '2026-12-21T10:00:00.000Z'});
    addChange(d.index, {'itemId': 'other', 'kind': 'favorite', 'favorite': true, 'was': false, 'userId': 'someone', 'at': '2026-12-21T10:00:00.000Z'});
    await OfflineCatchUp(d).run(server.client());
    expect(d.index.plays, hasLength(1));
    expect(server.data['b']!['IsFavorite'], isTrue);
    expect(d.index.changes.map((c) => c['userId']), ['someone'], reason: 'never sent with this sign-in');
  });

  test('a film stopped offline keeps its place, and finished ones are watched', () async {
    final lib = Library()
      ..downloads = d
      ..jf = server.client();
    addTearDown(lib.dispose);
    lib.offlineVideoStop({'Id': 'a', 'RunTimeTicks': 1000}, 400);
    lib.offlineVideoStop({'Id': 'b', 'RunTimeTicks': 1000}, 990);
    lib.offlineVideoStop({'Id': 'c', 'RunTimeTicks': 1000}, 0);
    expect((d.index.tracks['a']!.item['UserData'] as Map)['PlaybackPositionTicks'], 400);
    expect((d.index.tracks['b']!.item['UserData'] as Map)['Played'], isTrue);
    server.refuseUserData = true;
    await lib.catchUp!.run(lib.jf!);
    expect(d.index.changes, hasLength(2), reason: 'kept while the server cannot take them');
    server.refuseUserData = false;
    await lib.catchUp!.run(lib.jf!);
    expect(server.data['a']!['PlaybackPositionTicks'], 400);
    expect(server.data['b']!['Played'], isTrue);
    expect(server.data.containsKey('c'), isFalse);
    expect(d.index.changes, isEmpty);
  });
}
