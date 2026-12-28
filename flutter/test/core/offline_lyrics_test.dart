import 'dart:io';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/downloads.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/lyrics.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/offline_index.dart';
import 'package:cascade/core/offline_lyrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  late Downloads d;
  final jf = Jellyfin('https://jf.test', 'D', token: 't', userId: 'u', client: MockClient((_) async => http.Response('', 404)));
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('cascade-lyrics');
    d = Downloads(dir: dir, client: MockClient((_) async => http.Response('', 404)));
    await d.load();
    for (final id in ['word', 'plain', 'none', 'spicy', 'waiting']) {
      addCollection(
        d.index,
        {'Id': 'of$id', 'Type': 'MusicAlbum'},
        [
          {'Id': id, 'Name': id, 'Type': 'Audio'},
        ],
      );
      if (id != 'waiting') markReady(d.index, id, 'media/$id.flac', 1, DateTime.now());
    }
  });
  tearDown(() async {
    await d.save();
    dir.deleteSync(recursive: true);
  });

  const credit = (provider: 'Apple Music via Spicy Lyrics', url: null, uploader: null, maker: null);
  Lyrics? answer(String id) => switch (id) {
    'word' => Lyrics([
      LyricLine(10, 20, 'Hey you', [LyricWord(10, 15, 'Hey '), LyricWord(15, 20, 'you')]),
    ], 'Kugou'),
    'plain' => Lyrics([LyricLine(null, null, 'No times', null)], 'LRCLIB (plain)'),
    'spicy' => Lyrics([LyricLine(5, 9, 'Hot', null)], credit.provider, credit: credit),
    _ => null,
  };

  test('downloaded songs get their lyrics once, and Offline Mode shows them', () async {
    final asked = <String>[];
    var now = 0, most = 0;
    Future<Lyrics?> find(Song s) async {
      asked.add(s.id);
      if (++now > most) most = now;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      now--;
      return answer(s.id);
    }

    final fill = OfflineLyricsFill(d);
    await fill.run(find, song: jf.song, offline: () => false);
    await fill.run(find, song: jf.song, offline: () => false);
    expect(asked..sort(), ['none', 'plain', 'spicy', 'word'], reason: 'one that has none is not asked for again, one still coming in not yet');
    expect(most, 2);

    // As a relaunch in Offline Mode reads them.
    final again = Downloads(dir: dir);
    await again.load();
    final off = Jellyfin('https://jf.test', 'D')..offline = (_, _) => throw StateError('nothing is asked of the server');
    final f = LyricsFetcher(off, client: MockClient((_) async => throw StateError('nor of the web')))
      ..saved = (id) => savedLyrics(again.index, id, DateTime.now());
    Future<Lyrics?> get(String id) => f.fetch(jf.song({'Id': id, 'Name': id}));
    final word = (await get('word'))!;
    expect(word.source, 'Kugou');
    expect(word.lines.single.words!.map((w) => w.text), ['Hey ', 'you']);
    final plain = (await get('plain'))!;
    expect(plain.synced, isFalse);
    expect(plain.lines.single.text, 'No times');
    expect((await get('spicy'))!.credit!.provider, credit.provider);
    expect(await get('none'), isNull);
  });

  test('expired SpicyLyrics stop showing, and go when nothing replaces them', () async {
    setLyrics(
      d.index,
      'spicy',
      DateTime.now().subtract(const Duration(days: spicyLyricsDays + 1)),
      source: 'spicy',
      synced: true,
      lines: answer('spicy')!.lines,
      credit: credit,
    );
    expect(savedLyrics(d.index, 'spicy', DateTime.now()), isNull);
    await OfflineLyricsFill(d).run((_) async => null, song: jf.song, offline: () => false);
    expect(d.index.tracks['spicy']!.lyrics, isNull);
  });

  test('a lookup no source answered is asked again next time, not in a week', () async {
    final asked = <String>[];
    Future<void> run(bool down) => OfflineLyricsFill(d).run(
      (s) async {
        asked.add(s.id);
        return null;
      },
      song: jf.song,
      offline: () => false,
      unsure: (_) => down,
    );
    await run(true);
    await run(false);
    expect(asked, hasLength(8));
    await run(false);
    expect(asked, hasLength(8));
  });

  test('going offline partway stops it, with nothing marked as missing', () async {
    var offline = false;
    await OfflineLyricsFill(d).run(
      (_) async {
        offline = true;
        return null;
      },
      song: jf.song,
      offline: () => offline,
    );
    final asked = <String>[];
    await OfflineLyricsFill(d).run(
      (s) async {
        asked.add(s.id);
        return null;
      },
      song: jf.song,
      offline: () => false,
    );
    expect(asked, hasLength(4));
  });
}
