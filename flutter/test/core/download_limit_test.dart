// The storage limit: what does not fit waits, nothing already here goes, and
// more room starts it again.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/disk_space.dart';
import 'package:cascade/core/downloads.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/offline_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('cascade-limit'));
  tearDown(() => dir.deleteSync(recursive: true));

  Item song(String id, int? size) => {
    'Id': id,
    'Name': id,
    'Type': 'Audio',
    'MediaSources': [
      {'Container': 'flac', 'Size': ?size},
    ],
  };
  final jf = Jellyfin('https://jf.test', 'D', token: 't', userId: 'u', client: MockClient((_) async => http.Response(jsonEncode({'Items': []}), 200)));

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  Future<(Downloads, List<String>)> open(List<Item> songs, Map<String, int> sizes, num? Function() limit) async {
    final asked = <String>[];
    final d = Downloads(
      dir: dir,
      client: MockClient.streaming((req, _) async {
        if (!req.url.path.endsWith('/Download')) return http.StreamedResponse(const Stream.empty(), 404);
        final id = req.url.pathSegments[1];
        asked.add(id);
        // No content-length: the size only shows as it comes in.
        return http.StreamedResponse(Stream.fromIterable([for (var i = 0; i < sizes[id]! ~/ 10; i++) List.filled(10, 0)]), 200);
      }),
    )..limitBytes = limit;
    addTearDown(d.dispose);
    await d.load();
    addCollection(d.index, {'Id': 'album', 'Type': 'MusicAlbum'}, songs);
    await d.save();
    return (d, asked);
  }

  test('one that does not fit waits, a smaller one still comes in, and more room starts it', () async {
    num? limit = 100;
    final (d, asked) = await open([song('s1', 60), song('s2', 60), song('s3', 30)], {'s1': 60, 's2': 60, 's3': 30}, () => limit);
    d.resume(jf);
    await until(() => d.current == null && d.overLimit.isNotEmpty);
    expect(asked, ['s1', 's3'], reason: 'the size was known, so s2 was never asked for');
    expect(d.overLimit, {'s2'});
    expect(d.failed, isEmpty);
    expect(d.error, isNull);
    limit = null;
    d.limitChanged();
    await until(() => d.downloadOf('album')!.done == 3);
    expect(d.overLimit, isEmpty);
  });

  test('a size nobody knew stops at the limit and leaves no part behind', () async {
    final (d, _) = await open([song('s1', null)], {'s1': 500}, () => 100);
    d.resume(jf);
    await until(() => d.current == null && d.overLimit.isNotEmpty);
    expect(Directory('${dir.path}/media').listSync(), isEmpty);
  });

  test('a limit under what is here removes nothing, and removing makes room', () async {
    num? limit;
    final (d, _) = await open([song('s1', 60), song('s2', 60)], {'s1': 60, 's2': 60}, () => limit);
    // Only the first lands before the limit is set.
    addCollection(d.index, song('s1', 60), [song('s1', 60)]);
    File('${dir.path}/media/s1.flac').writeAsBytesSync(List.filled(60, 0));
    markReady(d.index, 's1', 'media/s1.flac', 60);
    limit = 50;
    d.resume(jf);
    await until(() => d.overLimit.contains('s2'));
    expect(d.has('s1'), isTrue);
    limit = 100;
    await d.remove(['s1']);
    await until(() => d.has('s2'));
  });

  test('df is read whatever the device is called', () {
    const mac =
        'Filesystem   1024-blocks      Used Available Capacity  Mounted on\n/dev/disk3s5   971350180 700000000 250000000    74%    /System/Volumes/Data\n';
    expect(parseDf(mac), 250000000 * 1024);
    expect(parseDf('Filesystem 1024-blocks Used Available Capacity Mounted on\n//me@nas/My Share 10 4 6 40% /Volumes/My Share\n'), 6 * 1024);
    expect(parseDf('df: nothing here'), isNull);
  });

  test('this machine says how much room it has', () async => expect(await freeSpace(dir.path), greaterThan(0)));
}
