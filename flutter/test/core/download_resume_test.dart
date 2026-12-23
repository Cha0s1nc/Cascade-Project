// A failed download never takes anything off the list: a server that goes
// away stops the queue with the rest still asked for, and it goes on by
// itself, after a relaunch too.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/downloads.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/offline_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('cascade-resume'));
  tearDown(() => dir.deleteSync(recursive: true));

  final songs = [for (var i = 1; i <= 4; i++) {'Id': 's$i', 'Name': 'Song $i', 'Type': 'Audio', 'MediaSources': [{'Container': 'flac'}]}];
  Jellyfin server() => Jellyfin('https://jf.test', 'D', token: 't', userId: 'u', client: MockClient((_) async => http.Response(jsonEncode({'Items': []}), 200)));

  /// [answer] is what a file request gets, by song id.
  Future<Downloads> open(http.Response Function(String id) answer, {bool ask = true}) async {
    final d = Downloads(
      dir: dir,
      client: MockClient((req) async => req.url.path.endsWith('/Download') ? answer(req.url.pathSegments[1]) : http.Response('', 404)),
    );
    addTearDown(d.dispose);
    await d.load();
    if (ask) addCollection(d.index, {'Id': 'album', 'Name': 'Album', 'Type': 'MusicAlbum'}, songs);
    await d.save();
    return d;
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  http.Response file() => http.Response.bytes([1, 2, 3], 200);

  test('a server that goes away keeps the rest, asks once, and goes on by itself', () async {
    var up = true;
    final asked = <String>[];
    final d = await open((id) {
      asked.add(id);
      if (id == 's2') up = asked.where((a) => a == 's2').length > 1;
      return up ? file() : throw const SocketException('down');
    });
    var waits = 0;
    d.retryDelay = (_) {
      waits++;
      return const Duration(milliseconds: 50);
    };
    d.resume(server());
    await until(() => d.current == null && waits == 1);
    expect(d.downloadOf('album'), (done: 1, total: 4), reason: 'nothing dropped');
    expect(asked, ['s1', 's2'], reason: 'the rest would fail the same way');
    expect(d.error, contains('Could not reach the server'));
    await until(() => d.downloadOf('album')!.done == 4);
    expect(d.error, isNull);
  });

  test('a proxy saying the server is down stops the queue too', () async {
    final d = await open((_) => http.Response('', 503));
    d.retryDelay = (_) => const Duration(hours: 1);
    d.resume(server());
    await until(() => d.current == null && d.error != null);
    expect(d.failed, isEmpty);
    expect(d.downloadOf('album'), (done: 0, total: 4));
  });

  test('one the server turns down stays listed, the others land, and it can be tried again', () async {
    var fixed = false;
    final d = await open((id) => id == 's2' && !fixed ? http.Response('', 404) : file());
    d.resume(server());
    await until(() => d.current == null && d.failed.isNotEmpty);
    expect(d.downloadOf('album'), (done: 3, total: 4));
    expect(d.failed.keys, ['s2']);
    fixed = true;
    d.retryFailed();
    await until(() => d.downloadOf('album')!.done == 4);
    expect(d.failed, isEmpty);
  });

  test('what was left goes on after a relaunch', () async {
    await open((_) => file());
    final d = await open((_) => file(), ask: false);
    expect(d.downloadOf('album'), (done: 0, total: 4));
    d.resume(server());
    await until(() => d.downloadOf('album')!.done == 4);
  });

  test('Offline Mode starts nothing and drops nothing', () async {
    final asked = <String>[];
    final d = await open((id) {
      asked.add(id);
      return file();
    });
    final jf = server()..offline = (_, _) => (status: 200, body: const {}, unknownRoute: false);
    d.resume(jf);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(asked, isEmpty);
    expect(d.downloadOf('album'), (done: 0, total: 4));
    jf.offline = null;
    d.resume(jf);
    await until(() => d.downloadOf('album')!.done == 4);
  });

  test('a failure after switching accounts leaves the new account alone', () async {
    final d = await open((_) => throw const SocketException('down'));
    d.retryDelay = (_) => const Duration(hours: 1);
    d.resume(server());
    await d.useFolder('other', null);
    addCollection(d.index, {'Id': 'album', 'Type': 'MusicAlbum'}, songs);
    await until(() => d.current == null);
    expect(d.downloadOf('album'), (done: 0, total: 4));
  });
}
