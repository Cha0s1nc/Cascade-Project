// Nothing found while a source did not answer is asked for again later, at a
// growing distance; a real "no lyrics" is kept.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/spicy_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _song = Song('Song', 'Artist', 'Album', 2020, 200, inRainbows, id: 's1');

void main() {
  var clock = DateTime(2026, 12, 28);
  var asked = 0;
  late http.Response Function(Uri url) answer;
  http.Response none(Uri _) => http.Response('', 404);
  http.Response found(Uri url) => url.host == 'lrclib.net' ? http.Response(jsonEncode({'syncedLyrics': '[00:01.00]Hello'}), 200) : none(url);
  http.Response timesOut(Uri url) => url.host == 'lrclib.net' ? throw TimeoutException('slow') : none(url);

  LyricsFetcher fetcher({bool local = true, String? key, SpicyClient? direct}) {
    final client = MockClient((req) async {
      if (req.url.host == 'lrclib.net') asked++;
      return answer(req.url);
    });
    return LyricsFetcher(
      Jellyfin('https://jf.test', 'D', token: 't', client: client),
      client: client,
      now: () => clock,
      direct: direct,
      spicyKey: () async => key,
      local: local ? (_) async => null : null,
    );
  }

  setUp(() => asked = 0);

  test('a real "no lyrics" is kept', () async {
    answer = none;
    for (final f in [fetcher(), fetcher(local: false)]) {
      asked = 0;
      expect(await f.fetch(_song), isNull);
      expect(f.retryIn('s1'), isNull);
      clock = clock.add(const Duration(days: 1));
      expect(f.has('s1'), isTrue);
      expect(await f.fetch(_song), isNull);
      expect(asked, 1);
    }
  });

  test('a timeout is asked again after a minute, then less and less often', () async {
    answer = timesOut;
    final f = fetcher();
    for (final (i, minutes) in [1, 2, 4, 8, 16, 30, 30].indexed) {
      expect(await f.fetch(_song), isNull);
      expect(asked, i + 1);
      expect(f.retryIn('s1'), Duration(minutes: minutes));
      clock = clock.add(Duration(minutes: minutes, seconds: -1));
      expect(f.has('s1'), isTrue);
      expect(await f.fetch(_song), isNull);
      expect(asked, i + 1, reason: 'left alone until then');
      clock = clock.add(const Duration(seconds: 1));
      expect(f.has('s1'), isFalse, reason: 'due on the dot');
    }
    answer = found;
    expect((await f.fetch(_song))?.source, 'LRCLIB');
    expect(f.retryIn('s1'), isNull);
    expect(await f.fetch(_song), isNotNull);
    expect(asked, 8);
  });

  test('so are a dead connection, a busy source and a rate limit', () async {
    for (final bad in [
      (Uri _) => throw const SocketException('down'),
      (Uri u) => http.Response('', u.host == 'lrclib.net' ? 503 : 404),
      (Uri u) => http.Response('', u.host == 'lrclib.net' ? 429 : 404),
    ]) {
      answer = bad;
      final f = fetcher();
      expect(await f.fetch(_song), isNull);
      expect(f.retryIn('s1'), const Duration(minutes: 1));
    }
  });

  test('only the server asked: its failure is not an answer, and the plugin is looked for again', () async {
    answer = (u) => throw TimeoutException('slow');
    final f = fetcher(local: false)..serverOnly = true;
    expect(await f.fetch(_song), isNull);
    expect(f.retryIn('s1'), const Duration(minutes: 1));
    clock = clock.add(const Duration(minutes: 2));
    answer = (u) => switch (u.path) {
      '/CascadeServer/Info' => http.Response('{"capabilities":["syllable"]}', 200),
      '/CascadeServer/Lyrics/s1' => http.Response(jsonEncode({'type': 'synced', 'lrc': '[00:01.00]Hello'}), 200),
      _ => none(u),
    };
    expect((await f.fetch(_song))?.source, 'Cascade');
    expect((await f.plugin()).caps, {'syllable'});
  });

  test('with the own Spicy Lyrics key, a failure there counts and a miss does not', () async {
    final dir = Directory.systemTemp.createTempSync('spicy');
    addTearDown(() => dir.deleteSync(recursive: true));
    const pin = '4uLU6hMCjMI75M1A2tKUQC';
    answer = none;
    for (final (status, wait) in [(503, const Duration(minutes: 1)), (429, const Duration(minutes: 1)), (404, null)]) {
      final f = fetcher(
        local: false,
        key: 'sl_sk_testtesttest',
        direct: SpicyClient(MockClient((_) async => http.Response('', status)), dir: () async => dir),
      );
      expect(await f.fetch(_song, pin: pin), isNull);
      expect(f.retryIn('s1'), wait, reason: '$status');
    }
  });
}
