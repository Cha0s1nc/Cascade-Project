// Unison, LRCLIB's word timing and the Kugou search, against the answers in
// shared/fixtures/lyric-sources.json (desktop/test/lyric-sources.test.ts reads
// the same file). The words in it are made up.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/karaoke_mugen.dart';
import 'package:cascade/core/lrcmux.dart';
import 'package:cascade/core/lyric_formats.dart';
import 'package:cascade/core/lyric_sources.dart';
import 'package:cascade/core/lyrics.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

List<Object?>? _words(List<LyricWord>? w) => w?.map((x) => [x.start, x.end, x.text]).toList();
Object? _shape(List<LyricLine>? lines) => lines
    ?.map((l) => {'start': l.start, 'end': l.end, 'text': l.text, 'words': _words(l.words), 'background': _words(l.background), 'opposite': l.opposite})
    .toList();

/// A Kugou download of [krc], encrypted as Kugou does.
String _krc(String krc) {
  const key = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105];
  final z = zlib.encode(utf8.encode(krc));
  return base64Encode([...utf8.encode('krc1'), for (final (i, b) in z.indexed) b ^ key[i % 16]]);
}

void main() {
  final fx = jsonDecode(File('../shared/fixtures/lyric-sources.json').readAsStringSync()) as Map<String, dynamic>;
  List<Map> cases(String k) => (fx[k] as List).cast<Map>();

  for (final c in cases('ttml')) {
    test('TTML: ${c['name']}', () {
      final lines = parseTtmlLyrics(c['input'] as String);
      expect(_shape(lines), c['lines']);
      if (lines != null) expect(hasRealWordEnds(lines), c['held']);
    });
  }

  test('TTML times', () {
    expect(ttmlTicks('1:02.5'), 625000000);
    expect(ttmlTicks('01:00:01'), 36010000000);
    expect(ttmlTicks('250ms'), 2500000);
    for (final bad in ['', null, 'abc', '-1', '1:2:3:4', '10f']) {
      expect(ttmlTicks(bad), isNull);
    }
  });

  for (final c in cases('lyricsfile')) {
    test('Lyricsfile: ${c['name']}', () {
      final lines = parseLyricsfile(c['input'] as String, parseLRC(c['synced'] as String));
      expect(_shape(lines), c['lines']);
      if (lines != null) expect(hasRealWordEnds(lines), c['held']);
    });
  }

  test('search titles, artists, Kugou searches and matches', () {
    for (final [title, want] in (fx['searchTitle'] as List).cast<List>()) {
      expect(searchTitle(title as String), want);
    }
    expect(lookupArtist('Various Artists', 'The Example'), 'The Example');
    expect(lookupArtist('The Example', 'The Example, Someone'), 'The Example');
    expect(lookupArtist('', 'The Example'), 'The Example');
    expect(lookupArtist('Various Artists', ''), 'Various Artists');
    for (final c in cases('kugouSearches')) {
      expect(kugouSearches(c['title'] as String, c['artist'] as String), c['searches']);
    }
    for (final c in cases('kugouMatches')) {
      expect(
        kugouMatches(c['candidates'], c['title'] as String, c['artist'] as String, c['durationMs'] as int).map((m) => m.id),
        c['ids'],
        reason: c['why'] as String,
      );
    }
    expect(kugouMatches(null, 'a', 'b', 1), isEmpty);
  });

  final unison = fx['unison'] as Map<String, dynamic>;
  test('Unison: the lines, whether notes may be held, and the credit it asks for', () {
    final res = unison['response'] as Map<String, dynamic>, seconds = unison['seconds'] as int, want = unison['credit'] as Map;
    final got = parseUnison(res, seconds)!;
    expect(got.held, isTrue);
    expect(got.lines, hasLength(3));
    expect(got.credit, (
      provider: want['provider'] as String,
      url: want['url'] as String?,
      uploader: (name: (want['uploader'] as Map)['name'] as String, url: (want['uploader'] as Map)['url'] as String?),
      maker: null,
    ));
    expect(isUnisonCredit(got.credit), isTrue);
    expect(parseUnison(res, 6), isNull, reason: 'runs past this song: another version');
    Object? but(Map data) => parseUnison({
      'data': {...res['data'] as Map, ...data},
    }, seconds);
    expect(but({'syncType': 'linesync'}), isNull);
    expect(but({'submitter': null}), isNull, reason: 'no one to credit');
    expect(but({'videoId': '../evil'}), isNull);
    expect(but({'matchedBy': 'linked_video'}), isNull, reason: 'timed to a video, maybe of another release');
    expect(parseUnison({'success': false}, seconds), isNull);
    expect(unisonUrl('Paper Moon - 2011 Remaster', 'Salt & Smoke', 'Glow', 200).queryParameters, {
      'song': 'Paper Moon',
      'artist': 'Salt & Smoke',
      'album': 'Glow',
      'duration': '200',
    });
  });

  test('lrc.red: which hit is the song', () {
    for (final c in cases('lrcRedPick')) {
      expect(lrcRedPick({'hits': c['hits']}, c['title'] as String, c['artist'] as String, c['seconds'] as int), c['isrc'], reason: c['why'] as String);
    }
    expect(lrcRedPick(null, 'a', 'b', 1), isNull);
  });

  test('lrc.red: nothing is sent while its switch is off, and on it says who is asking and links back', () async {
    const song = Song('Paper Lanterns', 'The Example', 'Glow', 2020, 30, inRainbows, id: 's1');
    final red = <http.BaseRequest>[];
    var unisonAnswers = false;
    final client = MockClient((req) async {
      if (req.url.host == 'lrc.red') red.add(req);
      final body = switch (req.url.host) {
        'unison.betterlyrics.org' when unisonAnswers => jsonEncode(unison['response']),
        'lrc.red' when req.url.path == '/search.json' => jsonEncode({
          'hits': [
            {'isrc': 'AAAAA0000004', 'title': 'Paper Lanterns', 'artist': 'The Example', 'duration': 30.2},
          ],
        }),
        'lrc.red' => cases('ttml').first['input'] as String,
        _ => null,
      };
      return body == null ? http.Response('', 404) : http.Response.bytes(utf8.encode(body), 200);
    });
    final f = LyricsFetcher(
      Jellyfin('local://library', 'local', token: 'local'),
      client: client,
      local: (_) async => null,
    );
    expect(await f.fetch(song), isNull);
    expect(await f.fetch(song, forced: 'lrc.red'), isNull);
    expect(red, isEmpty);

    f.lrcRed = true;
    final l = await f.fetch(song);
    expect(l?.source, 'lrc.red', reason: 'the answer from before the switch is forgotten');
    expect(l?.held, isTrue);
    expect(l?.credit?.url, 'https://lrc.red/s/AAAAA0000004');
    expect(red.map((r) => r.url.path), ['/search.json', '/s/AAAAA0000004.ttml']);
    expect(red.every((r) => r.headers['User-Agent'] == 'Cascade Flutter (https://cascade.chaosinc.xyz; contact@chaosinc.xyz)'), isTrue);

    red.clear();
    unisonAnswers = true;
    f.clear();
    expect((await f.fetch(song))?.source, 'Unison');
    expect(red, isEmpty, reason: 'Unison had it');
  });

  test('Karaoke Mugen: which karaoke is the song', () {
    for (final c in cases('mugenPick')) {
      expect(mugenPick(c['answer'], c['title'] as String, c['artist'] as String, c['seconds'] as int)?.kid, c['kid'], reason: c['why'] as String);
    }
    expect(mugenPick(null, 'a', 'b', 1), isNull);
    expect(mugenSearchUrl('"Uh-oh" - Paper Moon', '-The Example').queryParameters['filter'], 'Uh oh Paper Moon The Example', reason: 'no search signs');
  });

  test('Karaoke Mugen: its files, whether they are romanized, and the credit its licence asks for', () {
    const kid = '00000000-0000-4000-8000-000000000001';
    for (final c in cases('mugenFile')) {
      final hit = (kid: kid, file: '$kid.ass', authors: ['lanternfan', 'moth'], langs: (c['langs'] as List).cast<String>());
      final got = parseMugen(c['ass'] as String, hit, c['seconds'] as int), why = c['why'] as String;
      expect(got?.lines.map((l) => {'start': l.start, 'end': l.end, 'text': l.text, 'words': _words(l.words)}), c['lines'], reason: why);
      if (got == null) continue;
      expect((got.held, got.romanized), (c['held'], c['romanized']), reason: why);
      expect(got.credit, (
        provider: 'Lyrics from Karaoke Mugen',
        url: 'https://kara.moe/kara/$kid',
        uploader: null,
        maker: (name: 'lanternfan, moth', url: null),
      ));
      expect(isMugenCredit(got.credit), isTrue);
    }
    final lines = [LyricLine(20000000, null, 'a', null)];
    expect(mugenStartsWith(lines, null), isTrue);
    expect(mugenStartsWith(lines, [LyricLine(0, null, 'title', null), LyricLine(25000000, null, 'a', null)]), isTrue);
    expect(mugenStartsWith(lines, [LyricLine(80000000, null, 'a', null)]), isFalse, reason: 'the video opens on a scene');
  });

  test("lrcmux: Deezer's word times for this song only, and short words are no pauses", () {
    for (final c in cases('lrcmux')) {
      final got = parseLrcmux(c['answer'], c['title'] as String, c['artist'] as String, c['seconds'] as int);
      expect(got != null, c['fits'], reason: c['why'] as String);
      if (got == null) continue;
      expect(got.lines.map((l) => {'start': l.start, 'end': l.end, 'text': l.text, 'words': _words(l.words)}), c['lines'], reason: c['why'] as String);
      expect(got.held, c['held'], reason: c['why'] as String);
    }
    expect(parseLrcmux(null, 'a', 'b', 1), isNull);
    expect(parseLrcmux({'error': 'not found'}, 'a', 'b', 1), isNull);
  });

  test('lrcmux: nothing is sent while its switch is off, and on it asks for Deezer and waits when told to', () async {
    const song = Song('Paper Moon', 'The Example', 'Glow', 2020, 200, inRainbows, id: 's1');
    final asked = <http.BaseRequest>[];
    var busy = false;
    final client = MockClient((req) async {
      if (req.url.host != 'api.lrcmux.dev') return http.Response('', 404);
      asked.add(req);
      return busy
          ? http.Response('', 429, headers: {'retry-after': '120'})
          : http.Response.bytes(utf8.encode(jsonEncode(cases('lrcmux').first['answer'])), 200);
    });
    final f = LyricsFetcher(
      Jellyfin('local://library', 'local', token: 'local'),
      client: client,
      local: (_) async => null,
    );
    expect(await f.fetch(song), isNull);
    expect(await f.fetch(song, forced: 'lrcmux'), isNull);
    expect(asked, isEmpty);

    f.lrcmux = true;
    final l = await f.fetch(song);
    expect((l?.source, l?.held, l?.credit?.provider), ('lrcmux', true, 'Lyrics from Deezer, through lrcmux'));
    expect(asked.single.headers['User-Agent'], 'Cascade Flutter (https://cascade.chaosinc.xyz; contact@chaosinc.xyz)');
    expect(asked.single.url.queryParameters, {
      'title': 'Paper Moon',
      'artist': 'The Example',
      'album': 'Glow',
      'duration': '200',
      'sources': 'deezer',
      'level': 'word',
      'strict': 'true',
      'format': 'json',
    });

    busy = true;
    expect(await f.fetch(song, forced: 'lrcmux'), isNull);
    expect(await f.fetch(song, forced: 'lrcmux'), isNull);
    expect(asked, hasLength(2), reason: 'not asked again until the wait it gave is over');
  });

  group('the order', () {
    const song = Song('Paper Lanterns', 'The Example', 'Glow', 2020, 30, inRainbows, id: 's1', albumArtist: 'Various Artists');
    const lrc = "[00:01.00]It's a paper moon\n[00:05.00](ah, ah, ah)\n[00:08.00]Two words";
    http.Response json(Object? body) => http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    ({LyricsFetcher f, List<Uri> asked}) fetcher({bool hasUnison = true, Object? lrclib, String mugen = '', List<int> emptyKugou = const [], String krc = ''}) {
      final asked = <Uri>[];
      var searches = 0;
      final client = MockClient((req) async {
        asked.add(req.url);
        switch (req.url.host) {
          case 'unison.betterlyrics.org' when hasUnison:
            return json(unison['response']);
          case 'lrclib.net' when lrclib != null:
            return json(lrclib);
          case 'kara.moe' when mugen.isNotEmpty:
            if (req.url.path != '/api/karas/search') return http.Response.bytes(utf8.encode(mugen), 200);
            final found = (cases('mugenPick').first['answer'] as Map)['content'] as List;
            return json({
              'content': [
                {
                  ...found.last as Map,
                  'titles': {'eng': 'Paper Lanterns'},
                  'duration': 30,
                  'langs': [
                    {'name': 'jpn'},
                  ],
                },
              ],
            });
          case 'lyrics.kugou.com' when krc.isNotEmpty:
            if (req.url.path == '/download') return json({'content': _krc(krc)});
            return json({
              'candidates': emptyKugou.contains(searches++)
                  ? []
                  : [
                      {'id': '1', 'accesskey': 'A', 'singer': 'The Example', 'song': 'Paper Lanterns', 'duration': 30000},
                    ],
            });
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

    const krc = '[1000,3000]<0,2000,0>Kugou <2000,1000,0>words';

    test("Unison's own word ends lead, over Kugou, and may swell", () async {
      final l = await fetcher(krc: krc).f.fetch(song);
      expect(l?.source, 'Unison');
      expect(l?.held, isTrue);
      expect(l?.credit?.uploader?.name, 'lanternfan');
    });

    test('Kugou is asked again when it answers nothing, and never swells', () async {
      final t = fetcher(hasUnison: false, krc: krc, emptyKugou: [0]);
      final l = await t.f.fetch(song);
      expect(l?.source, 'Kugou');
      expect(l?.held, isFalse);
      final searches = t.asked.where((u) => u.path == '/search').map((u) => u.queryParameters['keyword']);
      expect(searches, ['The Example - Paper Lanterns', 'The Example - Paper Lanterns'], reason: "the song's own artist, not Various Artists");
    });

    test('LRCLIB gives its word times, highlight only', () async {
      final l = await fetcher(hasUnison: false, lrclib: {'syncedLyrics': lrc, 'lyricsfile': cases('lyricsfile').first['input']}).f.fetch(song);
      expect(l?.source, 'LRCLIB');
      expect(l?.karaoke, isTrue);
      expect(l?.held, isFalse);
    });

    test('a lyricsfile it cannot read leaves the line times', () async {
      final l = await fetcher(hasUnison: false, lrclib: {'syncedLyrics': lrc, 'lyricsfile': 'nonsense'}).f.fetch(song);
      expect(l?.karaoke, isFalse);
      expect(l?.lines, hasLength(3));
    });

    test("another song's words from Kugou lose to LRCLIB's exact match", () async {
      const other = '[1000,3000]<0,500,0>completely <500,500,0>different <1000,500,0>thing <1500,500,0>nobody <2000,500,0>wanted <2500,500,0>here';
      final l = await fetcher(
        hasUnison: false,
        krc: other,
        lrclib: {'syncedLyrics': '[00:01.00]paper lanterns floating over quiet water tonight'},
      ).f.fetch(song);
      expect(l?.source, 'LRCLIB');
    });

    test('Karaoke Mugen: romaji loses to word times in the song\'s own script and beats line times', () async {
      final ass = cases('mugenFile').first['ass'] as String;
      final l = await fetcher(hasUnison: false, mugen: ass, lrclib: {'syncedLyrics': lrc}).f.fetch(song);
      expect((l?.source, l?.held), ('Karaoke Mugen', true));
      expect((await fetcher(hasUnison: false, mugen: ass, krc: krc).f.fetch(song))?.source, 'Kugou');
      expect((await fetcher(mugen: ass).f.fetch(song))?.source, 'Unison');
      expect(
        (await fetcher(hasUnison: false, mugen: cases('mugenFile')[1]['ass'] as String, krc: krc).f.fetch(song))?.source,
        'Karaoke Mugen',
        reason: 'not romaji',
      );
      final late = {'syncedLyrics': '[00:09.00]paper lanterns\n[00:12.00]over water'};
      expect(
        (await fetcher(hasUnison: false, mugen: ass, lrclib: late).f.fetch(song))?.source,
        'LRCLIB',
        reason: 'timed to a video that starts elsewhere',
      );
    });

    test('Karaoke Mugen: nothing is sent while it is off', () async {
      final t = fetcher(hasUnison: false, mugen: cases('mugenFile').first['ass'] as String);
      t.f.mugen = false;
      expect(await t.f.fetch(song), isNull);
      expect(t.asked.where((u) => u.host == 'kara.moe'), isEmpty);
    });

    test('a forced source is asked alone', () async {
      final t = fetcher(krc: krc);
      expect((await t.f.fetch(song, forced: 'Unison'))?.source, 'Unison');
      expect(t.asked.map((u) => u.host).toSet(), {'unison.betterlyrics.org'});
    });
  });
}
