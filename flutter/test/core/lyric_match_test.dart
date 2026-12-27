// Fix the match: every source searched at once, its results in order by
// Cascade's own checks, and a pick kept and played. The songs and words are
// made up.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/lyric_match.dart';
import 'package:cascade/core/lyrics.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/spicy_lyrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _words = 'paper lanterns floating over quiet water';
const _other = 'engines roaring down some dusty highway';
List<LyricLine> _sheet(String text, {bool words = false}) => [
  LyricLine(10000000, null, text, words ? [LyricWord(10000000, 20000000, text)] : null),
];

LyricMatch _m(
  String source, {
  String title = 'Paper Moon',
  String artist = 'The Example',
  double? seconds = 200,
  String? text,
  bool words = false,
  bool held = false,
}) {
  final m = LyricMatch(pick: (source: source, id: '1'), title: title, artist: artist, seconds: seconds);
  return text == null ? m : m.withSheet(_sheet(text, words: words), held: held);
}

void main() {
  final fx = jsonDecode(File('../shared/fixtures/lyric-sources.json').readAsStringSync()) as Map<String, dynamic>;
  final want = LyricWanted(title: 'Paper Moon (Remastered)', artist: 'The Example', seconds: 200);

  test('the right song leads, then agreeing words, then finer timing and real pauses', () {
    final got = rankMatches([
      _m('LRCLIB', text: _words),
      _m('Kugou', text: _other, words: true),
      _m('Unison', text: _words, words: true, held: true),
      _m('Karaoke Mugen', seconds: 90, text: _words, words: true, held: true),
      _m('lrc.red', artist: 'Someone Else', text: _words, words: true, held: true),
      _m('lrcmux', text: _words, words: true),
    ], want);
    expect(got.map((r) => r.match.pick.source), ['Unison', 'lrcmux', 'LRCLIB', 'Kugou', 'Karaoke Mugen', 'lrc.red']);
    expect(got.map((r) => r.best), [true, false, false, false, false, false]);
    expect(got[0].why, 'Same song and length, words check out, real pauses');
    expect(got[3].why, 'Same song and length, words differ from the other sources');
    expect(got[4].why, '1:50 shorter, likely another version, words check out, real pauses');
    expect(got[5].why, startsWith('Different artist'));
  });

  test('no best match when none is surely this song', () {
    expect(rankMatches([_m('Unison', seconds: 260)], want).single.best, isFalse);
    expect(rankMatches([_m('Unison', title: 'Other Song')], want).single.best, isFalse);
    expect(rankMatches(const [], want), isEmpty);
  });

  test('typed words are judged by what was typed, not by the tags', () {
    final typed = LyricWanted(title: 'Track 01', artist: 'Unknown', seconds: 200, typed: 'the example paper moon');
    final got = rankMatches([_m('Kugou', title: 'Other Song'), _m('Unison')], typed);
    expect(got.first.match.pick.source, 'Unison');
    expect(got.first.best, isTrue);
  });

  test('a pick is kept with its source, beside the SpicyLyrics ones from before', () {
    const old = '{"a":{"spicyId":"6b2oQwSGFkzsMtQruIWm2p","offsetMs":50},"b":{"offsetMs":-100}}';
    var m = parseSpicyOverrides(old);
    expect(m['a'], (spicyId: '6b2oQwSGFkzsMtQruIWm2p', offsetMs: 50, pick: null));
    m = withSpicyOverride(m, 'c', pick: (source: 'Unison', id: '7'), offsetMs: 20);
    expect(parseSpicyOverrides(encodeSpicyOverrides(m)), m);
    expect(jsonDecode(encodeSpicyOverrides(m)), {
      ...jsonDecode(old) as Map,
      'c': {
        'offsetMs': 20,
        'pick': {'source': 'Unison', 'id': '7'},
      },
    });
    expect(parseSpicyOverrides('{"a":{"pick":{"source":"","id":"7"}},"b":{"pick":"x"}}'), isEmpty);
  });

  group('asking', () {
    const song = Song('Paper Lanterns', 'The Example', 'Glow', 2020, 30, inRainbows, id: 's1');
    final unisonSheet = (fx['unison'] as Map)['response'];
    ({LyricsFetcher f, List<Uri> asked}) fetcher({Completer<void>? slow}) {
      final asked = <Uri>[];
      http.Response json(Object? body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
      final client = MockClient((req) async {
        asked.add(req.url);
        final u = req.url;
        switch (u.host) {
          case 'unison.betterlyrics.org' when u.path == '/lyrics/search':
            Map row(int id, num seconds, {String sync = 'richsync'}) => {
              'id': id,
              'song': 'Paper Lanterns',
              'artist': 'The Example',
              'duration': seconds,
              'format': 'ttml',
              'syncType': sync,
            };
            return json({
              'success': true,
              'data': [row(1, 60), row(2, 30), row(3, 30, sync: 'linesync')],
            });
          case 'unison.betterlyrics.org' when u.path == '/lyrics/2':
            return json(unisonSheet);
          case 'lrclib.net' when u.path == '/api/search':
            return json([
              {'id': 9, 'trackName': 'Paper Lanterns', 'artistName': 'The Example', 'duration': 30, 'syncedLyrics': "[00:01.00]It's a paper moon"},
            ]);
          case 'lyrics.kugou.com':
            throw const SocketException('down');
          case 'kara.moe':
            await slow?.future;
            return json({'content': []});
        }
        return http.Response('', 404);
      });
      return (
        f: LyricsFetcher(
          Jellyfin('local://library', 'local', token: 'local'),
          client: client,
          local: (_) async => null,
        ),
        asked: asked,
      );
    }

    test('each source answers on its own, and a dead or slow one holds up nothing', () async {
      final slow = Completer<void>(), t = fetcher(slow: slow);
      final got = <String, SourceFound>{};
      final done = Completer<void>();
      t.f.findMatches(song).listen((r) => got[r.source] = r, onDone: done.complete);
      for (var i = 0; i < 50 && got.length < 4; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(got.keys, containsAll(['Unison', 'LRCLIB', 'Kugou', 'Jellyfin']));
      expect(got['Kugou']!.failed, isTrue);
      expect(done.isCompleted, isFalse, reason: 'Karaoke Mugen is still out');
      slow.complete();
      await done.future;

      final unison = got['Unison']!.found;
      expect(unison.map((m) => m.pick.id), ['1', '2'], reason: 'only word-timed sheets');
      expect(unison.map((m) => m.lines != null), [false, true], reason: 'one download, for the one that fits');
      expect(t.asked.where((u) => u.path.startsWith('/lyrics/') && u.host.startsWith('unison')).map((u) => u.path), ['/lyrics/search', '/lyrics/2']);
      expect(got.keys, isNot(anyElement(isIn(['lrc.red', 'lrcmux', 'AMLL', 'SpicyLyrics']))));
      expect(t.asked.map((u) => u.host), isNot(anyElement(isIn(['lrc.red', 'api.lrcmux.dev']))), reason: 'off');
    });

    test('a pick plays with its credit, before any other source, and falls back when it is gone', () async {
      final t = fetcher();
      final l = await t.f.fetch(song, pick: (source: 'Unison', id: '2'));
      expect((l?.source, l?.credit?.uploader?.name), ('Unison', 'lanternfan'));
      expect(t.asked.map((u) => u.path), ['/lyrics/2']);

      t.f.clear();
      t.asked.clear();
      await t.f.fetch(song, pick: (source: 'Unison', id: '99'));
      expect(t.asked.map((u) => u.host).toSet(), containsAll(['lrclib.net', 'kara.moe']), reason: 'the automatic choice');

      t.asked.clear();
      t.f.clear();
      await t.f.fetch(song, pick: (source: 'lrc.red', id: 'AAAAA0000004'));
      expect(t.asked.map((u) => u.host), isNot(contains('lrc.red')), reason: 'its switch is off');
    });
  });

  test('with only the server asked, nothing else is searched, and AMLL is by its files', () async {
    final asked = <Uri>[];
    final client = MockClient((req) async {
      asked.add(req.url);
      http.Response json(Object? body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
      return switch (req.url.path) {
        '/CascadeServer/Info' => json({
          'capabilities': ['amll'],
        }),
        '/CascadeServer/Lyrics/s1/Amll/Search' => json({
          'results': [
            {'file': '1000-1-aaaa.ttml', 'title': 'Paper Moon', 'artist': 'The Example', 'album': 'Glow', 'titles': [], 'artists': []},
          ],
        }),
        '/CascadeServer/Lyrics/s1/Amll' => json({
          'amll': {'file': '1000-1-aaaa.ttml', 'by': 'lanternfan', 'ttml': (((fx['amll'] as Map)['lengths'] as List).first as Map)['ttml']},
        }),
        '/CascadeServer/Lyrics/s1' => json({'type': 'synced', 'lrc': '[00:01.00]paper moon over'}),
        _ => http.Response('', 404),
      };
    });
    final f = LyricsFetcher(Jellyfin('https://jf.test', 'D', token: 't'), client: client)..serverOnly = true;
    const song = Song('Paper Moon', 'The Example', 'Glow', 2020, 6, inRainbows, id: 's1');
    final got = {await for (final r in f.findMatches(song)) r.source: r.found};
    expect(got.keys.toSet(), {'AMLL', 'Cascade'});
    expect(got['AMLL']!.single.timing, SheetTiming.words);
    expect(got['Cascade']!.map((m) => m.pick.id), ['Synced']);
    expect(asked.every((u) => u.host == 'jf.test'), isTrue);
    expect(asked.where((u) => u.path.endsWith('/Amll')).single.queryParameters, {'file': '1000-1-aaaa.ttml'});
  });
}
