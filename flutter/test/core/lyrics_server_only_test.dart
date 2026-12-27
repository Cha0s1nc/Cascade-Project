// Server-only lyrics: only the Cascade Server plugin is asked, never a
// lyrics site, and a forced kind means exactly that kind of file.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _song = Song('Song', 'Artist', 'Album', 2020, 200, inRainbows, id: 's1');

({LyricsFetcher f, List<Uri> asked}) _fetcher({bool plugin = true, String type = 'karaoke'}) {
  final asked = <Uri>[];
  final client = MockClient((req) async {
    asked.add(req.url);
    if (req.url.host != 'jf.test') return http.Response('{}', 200);
    if (req.url.path == '/CascadeServer/Info') return plugin ? http.Response('{"capabilities":[]}', 200) : http.Response('', 404);
    if (req.url.path == '/CascadeLyrics/Info') return http.Response('', 404);
    if (req.url.path == '/CascadeServer/Lyrics/s1') return http.Response(jsonEncode({'type': type, 'lrc': '[00:01.00]Hello\n[00:03.00]World'}), 200);
    return http.Response('', 404);
  });
  return (f: LyricsFetcher(Jellyfin('https://jf.test', 'D', token: 't'), client: client)..serverOnly = true, asked: asked);
}

void main() {
  test("the plugin's Unison answer is used with its credit, and only asked for when it can", () async {
    final unison = (jsonDecode(File('../shared/fixtures/lyric-sources.json').readAsStringSync()) as Map)['unison'] as Map;
    Future<(Lyrics?, Uri)> play(List<String> caps, int seconds) async {
      late Uri last;
      final client = MockClient((req) async {
        if (req.url.path == '/CascadeServer/Info') return http.Response(jsonEncode({'capabilities': caps}), 200);
        last = req.url;
        final body = req.url.query.contains('unison=true') ? {'type': 'unison', 'unison': unison['response']} : {'type': 'synced', 'lrc': '[00:01.00]Hello'};
        return http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
      final f = LyricsFetcher(Jellyfin('https://jf.test', 'D', token: 't'), client: client)..serverOnly = true;
      return (await f.fetch(Song('Paper Lanterns', 'The Example', 'Glow', 2020, seconds, inRainbows, id: 's1')), last);
    }

    final (l, _) = await play(['unison'], 30);
    expect(l?.source, 'Unison');
    expect(l?.credit?.uploader?.name, 'lanternfan');
    expect((await play([], 30)).$1?.source, 'Cascade', reason: 'an older plugin');
    final (short, asked) = await play(['unison'], 6);
    expect(short?.source, 'Cascade', reason: "another version's sync: the plugin's own file instead");
    expect(asked.query, isEmpty);
  });

  test('only the server is asked, and its file is used', () async {
    final t = _fetcher();
    final l = await t.f.fetch(_song);
    expect(l?.lines.map((x) => x.text), ['Hello', 'World']);
    expect(l?.source, 'Cascade');
    expect(t.asked.every((u) => u.host == 'jf.test'), isTrue, reason: '${t.asked}');
  });

  test("the plugin's lrc.red answer is used with its link back", () async {
    final fx = jsonDecode(File('../shared/fixtures/lyric-sources.json').readAsStringSync()) as Map;
    final asked = <Uri>[];
    final client = MockClient((req) async {
      asked.add(req.url);
      if (req.url.path == '/CascadeServer/Info') return http.Response('{"capabilities":["unison","lrc-red"]}', 200);
      final body = {
        'type': 'lrcred',
        'lrcRed': {'isrc': 'AAAAA0000004', 'ttml': (fx['ttml'] as List).first['input']},
      };
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final f = LyricsFetcher(Jellyfin('https://jf.test', 'D', token: 't'), client: client)..serverOnly = true;
    final l = await f.fetch(const Song('Paper Lanterns', 'The Example', 'Glow', 2020, 30, inRainbows, id: 's1'));
    expect((l?.source, l?.held, l?.credit?.url), ('lrc.red', true, 'https://lrc.red/s/AAAAA0000004'));
    expect(asked.last.queryParameters, {'unison': 'true', 'lrcRed': 'true'});
    expect(asked.every((u) => u.host == 'jf.test'), isTrue);
  });

  test("the plugin's AMLL answer is used with its submitter, in either mode", () async {
    final amll = (jsonDecode(File('../shared/fixtures/lyric-sources.json').readAsStringSync()) as Map)['amll'] as Map;
    const song = Song('Paper Moon', 'The Example', 'Glow', 2020, 6, inRainbows, id: 's1');
    for (final only in [true, false]) {
      final asked = <Uri>[];
      final client = MockClient((req) async {
        asked.add(req.url);
        if (req.url.path == '/CascadeServer/Info') return http.Response('{"capabilities":["amll"]}', 200);
        if (only ? req.url.query != 'amll=true' : req.url.path != '/CascadeServer/Lyrics/s1/Amll') return http.Response('', 404);
        final found = {'file': '1000-1-aaaa.ttml', 'by': 'lanternfan', 'ttml': ((amll['lengths'] as List).first as Map)['ttml']};
        return http.Response.bytes(utf8.encode(jsonEncode({'type': 'amll', 'amll': found})), 200);
      });
      final f = LyricsFetcher(Jellyfin('https://jf.test', 'D', token: 't'), client: client)..serverOnly = only;
      final l = await f.fetch(song);
      expect((l?.source, l?.held, l?.lines.first.text), ('AMLL', true, 'paper moon over'));
      expect(l?.credit?.url, 'https://github.com/amll-dev/amll-ttml-db/blob/main/raw-lyrics/1000-1-aaaa.ttml');
      expect(l?.credit?.uploader, (name: 'lanternfan', url: 'https://github.com/lanternfan'));
      if (only) expect(asked.every((u) => u.host == 'jf.test'), isTrue);
    }
  });

  test("the plugin's Karaoke Mugen answer is used with its makers", () async {
    final file = ((jsonDecode(File('../shared/fixtures/lyric-sources.json').readAsStringSync()) as Map)['mugenFile'] as List).first as Map;
    const kid = '00000000-0000-4000-8000-000000000001';
    final client = MockClient((req) async {
      if (req.url.path == '/CascadeServer/Info') return http.Response('{"capabilities":["karaoke-mugen"]}', 200);
      if (req.url.query != 'mugen=true') return http.Response('', 404);
      final found = {
        'kid': kid,
        'file': '$kid.ass',
        'authors': ['lanternfan'],
        'langs': file['langs'],
        'ass': file['ass'],
      };
      return http.Response.bytes(utf8.encode(jsonEncode({'type': 'mugen', 'mugen': found})), 200);
    });
    final f = LyricsFetcher(Jellyfin('https://jf.test', 'D', token: 't'), client: client)..serverOnly = true;
    final l = await f.fetch(const Song('Paper Moon', 'The Example', 'Glow', 2020, 30, inRainbows, id: 's1'));
    expect((l?.source, l?.held, l?.credit?.maker?.name), ('Karaoke Mugen', true, 'lanternfan'));
  });

  test("the plugin's lrcmux answer is used, credited to Deezer", () async {
    final fx = jsonDecode(File('../shared/fixtures/lyric-sources.json').readAsStringSync()) as Map;
    final asked = <Uri>[];
    final client = MockClient((req) async {
      asked.add(req.url);
      if (req.url.path == '/CascadeServer/Info') return http.Response('{"capabilities":["lrcmux"]}', 200);
      return http.Response.bytes(utf8.encode(jsonEncode({'type': 'lrcmux', 'lrcmux': ((fx['lrcmux'] as List).first as Map)['answer']})), 200);
    });
    final f = LyricsFetcher(Jellyfin('https://jf.test', 'D', token: 't'), client: client)..serverOnly = true;
    final l = await f.fetch(const Song('Paper Moon', 'The Example', 'Glow', 2020, 200, inRainbows, id: 's1'));
    expect((l?.source, l?.held, l?.credit?.provider), ('lrcmux', true, 'Lyrics from Deezer, through lrcmux'));
    expect(asked.last.queryParameters, {'lrcmux': 'true'});
    expect(asked.every((u) => u.host == 'jf.test'), isTrue);
  });

  test('a forced kind takes only that kind of file', () async {
    expect(await _fetcher(type: 'synced').f.fetch(_song, forced: 'Karaoke'), isNull);
    expect((await _fetcher(type: 'synced').f.fetch(_song, forced: 'Synced'))?.source, 'Synced');
  });

  test('without the plugin there are no lyrics, and still no lyrics site is asked', () async {
    final t = _fetcher(plugin: false);
    expect(await t.f.fetch(_song), isNull);
    expect(t.asked.every((u) => u.host == 'jf.test'), isTrue, reason: '${t.asked}');
  });
}
