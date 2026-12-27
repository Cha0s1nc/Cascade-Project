// The per-song SpicyLyrics fix (data-model.md SpicyLyrics override): a pinned
// match and a timing shift, kept per account in spicyOverrides.
import 'dart:convert';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/lyrics.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/spicy_lyrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _pin = '1QV6tiMFM6fSOKOGLMHYYg', _other = '4cOdK2wGLETKBW3PvgPWqT';
const _song = Song('Song', 'Artist', 'Album', 2020, 200, inRainbows, id: 's1');

Map _spicy(double start) => {
  'type': 'syllable',
  'spicy': {
    'Type': 'Line',
    'source': 'spotify',
    'Content': [
      {'Type': 'Vocal', 'Text': 'Hello', 'StartTime': start, 'EndTime': start + 1},
    ],
  },
};

void main() {
  test('the shift moves synced lines and karaoke words alike, and leaves untimed lines alone', () {
    final lines = [
      LyricLine(
        10000000,
        20000000,
        'karaoke',
        [LyricWord(10000000, 15000000, 'kar'), LyricWord(15000000, null, 'aoke')],
        background: [LyricWord(12000000, 13000000, 'ooh')],
      ),
      LyricLine(30000000, null, 'synced', null),
      LyricLine(null, null, 'plain', null),
    ];
    final later = shiftLyrics(lines, 250);
    expect(later[0].start, 12500000);
    expect(later[0].end, 22500000);
    expect([for (final w in later[0].words!) (w.start, w.end)], [(12500000, 17500000), (17500000, null)]);
    expect(later[0].background!.single.start, 14500000);
    expect(later[1].start, 32500000);
    expect(later[2].start, isNull);
    expect(lines[0].start, 10000000, reason: 'the cached lines are not changed');
    expect(shiftLyrics(lines, -2000)[0].start, 0, reason: 'never before the start');
    expect(identical(shiftLyrics(lines, 0), lines), isTrue);
  });

  test('a fix is clamped, kept through the store, and clearing both parts removes it', () {
    var m = withSpicyOverride(const {}, 's1', spicyId: _pin, offsetMs: 9000);
    expect(m['s1'], (spicyId: _pin, offsetMs: maxSpicyOffsetMs, pick: null));
    m = withSpicyOverride(m, 's2', offsetMs: -120);
    expect(parseSpicyOverrides(encodeSpicyOverrides(m)), m);
    expect(withSpicyOverride(m, 's1'), isNot(contains('s1')));
    expect(withSpicyOverride(const {}, 's1', spicyId: 'not an id'), isEmpty);
    expect(parseSpicyOverrides('{"s1":{"spicyId":"x","offsetMs":0},"s2":[],"s3":{"offsetMs":"7"}}'), isEmpty);
    expect(parseSpicyOverrides('nope'), isEmpty);
    expect(parseSpicyOverrides(null), isEmpty);
  });

  test('search sends the fields or free text, never both, and checks every id it reads', () {
    final u = spicySearchUrl(title: ' Creep ', artist: 'Radiohead', album: '', seconds: 238.6, q: 'ignored');
    expect(u.queryParameters, {'title': 'Creep', 'artist': 'Radiohead', 'duration': '238.6'});
    expect(spicySearchUrl(q: 'creep radiohead').queryParameters, {'q': 'creep radiohead'});
    final got = parseSpicySearch({
      'Body': {
        'results': [
          {
            'id': _pin,
            'title': 'Creep',
            'artists': ['Radiohead'],
            'album': 'Pablo Honey',
            'duration': 238.6,
            'tier': 'exact',
            'variants': [
              {'id': _other, 'album': null, 'duration': 236.0},
              {'id': '../../etc', 'album': 'x', 'duration': 1},
              {'id': _pin, 'album': 'again', 'duration': 1},
            ],
          },
          {'id': 'bad', 'title': 'x', 'artists': [], 'tier': 'related', 'variants': []},
        ],
      },
    });
    expect(got.map((t) => (t.id, t.album, t.seconds)), [(_pin, 'Pablo Honey', 238.6), (_other, null, 236.0)]);
    expect(got.last.title, 'Creep');
    expect(parseSpicySearch('junk'), isEmpty);
  });

  group('a pinned match', () {
    LyricsFetcher fetcher(List<Uri> asked, {required bool pinGone}) => LyricsFetcher(
      Jellyfin('https://jf.test', 'D', token: 't'),
      client: MockClient((req) async {
        asked.add(req.url);
        if (req.url.path == '/CascadeServer/Info') return http.Response('{"capabilities":["syllable"]}', 200);
        if (req.url.path == '/CascadeServer/Lyrics/s1') {
          final pinned = req.url.queryParameters['spotifyId'] == _pin;
          if (pinned && pinGone) return http.Response('', 404);
          return http.Response(jsonEncode(_spicy(pinned ? 5 : 1)), 200);
        }
        return http.Response('', 404);
      }),
    );

    test('is asked for, and its lyrics come back', () async {
      final asked = <Uri>[];
      final l = await fetcher(asked, pinGone: false).fetch(_song, pin: _pin);
      expect(l?.lines.single.start, 50000000);
      expect(asked.where((u) => u.path.startsWith('/CascadeServer/Lyrics')).single.queryParameters['spotifyId'], _pin);
    });

    test('that SpicyLyrics no longer has falls back to the automatic match', () async {
      final asked = <Uri>[];
      final l = await fetcher(asked, pinGone: true).fetch(_song, pin: _pin);
      expect(l?.lines.single.start, 10000000);
      expect(asked.where((u) => u.path.startsWith('/CascadeServer/Lyrics')).map((u) => u.queryParameters['spotifyId']), [_pin, null]);
    });

    test('is never sent when it is not an id', () async {
      final asked = <Uri>[];
      await fetcher(asked, pinGone: false).fetch(_song, pin: '../x');
      expect(asked.where((u) => u.path.startsWith('/CascadeServer/Lyrics')).single.queryParameters, isNot(contains('spotifyId')));
    });
  });

  test("the server's search sends the song and the words, and reads SpicyLyrics' answer and refusals", () async {
    final asked = <Uri>[];
    final f = LyricsFetcher(
      Jellyfin('https://jf.test', 'D', token: 't'),
      client: MockClient((req) async {
        asked.add(req.url);
        if (req.url.queryParameters['q'] == 'nope') return http.Response('{"Body":{"error":"rate_limited","message":"Try again in a minute."}}', 503);
        return http.Response(
          jsonEncode({
            'Body': {
              'results': [
                {
                  'id': _pin,
                  'title': 'Song',
                  'artists': ['Artist'],
                  'tier': 'exact',
                  'variants': [
                    {'id': _other, 'duration': 201},
                  ],
                },
              ],
            },
          }),
          200,
        );
      }),
    );
    final r = await f.searchSpicyOnServer('s1');
    expect([for (final t in r) t.id], [_pin, _other]);
    expect(asked.single.path, '/CascadeServer/SpicyLyrics/Search');
    expect(asked.single.queryParameters, {'itemId': 's1'}, reason: 'no words: the server searches by the song');
    await f.searchSpicyOnServer('s1', q: '  other words ');
    expect(asked.last.queryParameters, {'itemId': 's1', 'q': 'other words'});
    expect(() => f.searchSpicyOnServer('s1', q: 'nope'), throwsA(isA<StateError>().having((e) => e.message, 'message', 'Try again in a minute.')));
  });
}
