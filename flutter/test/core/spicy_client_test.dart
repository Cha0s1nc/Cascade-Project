// The direct SpicyLyrics client (core/spicy_client.dart), against a fake
// network: ids from ListenBrainz, one answer per id kept on disk, a picked
// match asked as it is, a sync for a longer version passed over, and a rate
// limit leaving SpicyLyrics alone.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/spicy_client.dart';
import 'package:cascade/core/spicy_lyrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const a = '4uLU6hMCjMI75M1A2tKUQC', b = '7GhIk7Il098yCjg4BQjzvb';
Map body(double end) => {
  'Body': {
    'Type': 'Line',
    'StartTime': 1,
    'EndTime': end,
    'Content': [
      {'Type': 'Vocal', 'Text': 'hello', 'StartTime': 1, 'EndTime': end},
    ],
  },
};

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('spicy'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('ListenBrainz ids, the one that fits, kept so playing again asks nothing', () async {
    final asked = <String>[];
    final client = SpicyClient(
      MockClient((req) async {
        asked.add(req.url.host + req.url.path);
        if (req.url.host.contains('listenbrainz')) {
          return http.Response(
            jsonEncode([
              {
                'spotify_track_ids': [a, b],
              },
            ]),
            200,
          );
        }
        expect(req.headers['Authorization'], 'Bearer sl_sk_testtesttest');
        // a is a longer version than the file; b fits.
        return http.Response(jsonEncode(body(req.url.path.endsWith(a) ? 400 : 180)), 200);
      }),
      dir: () async => dir,
    );
    Future<Map?> find({String? pin}) =>
        client.find(key: 'sl_sk_testtesttest', itemId: 'item1', title: 'Song', artist: 'Band', album: 'LP', seconds: 180, pin: pin);
    expect(convertSpicyLyrics(await find())!.lines.first.text, 'hello');
    expect(asked.where((x) => x.contains('listenbrainz')).length, 1);
    final ids = jsonDecode(File('${dir.path}/ids.json').readAsStringSync()) as Map;
    expect((ids['item1'] as Map)['ids'], [b, a], reason: 'the one that worked goes first');
    asked.clear();
    expect(await find(), isNotNull);
    expect(asked, isEmpty, reason: 'answered from disk');
    expect(await find(pin: a), isNotNull, reason: 'a picked match skips the length check');
  });

  test('a rate limit pauses SpicyLyrics instead of marking a miss', () async {
    var spicy = 0;
    final client = SpicyClient(
      MockClient((req) async {
        spicy++;
        return http.Response('', 429, headers: {'retry-after': '120'});
      }),
      dir: () async => dir,
    );
    Future<Map?> find() => client.find(key: 'sl_sk_testtesttest', itemId: 'item1', title: 'Song', artist: 'Band', album: '', seconds: 180, pin: a);
    expect(await find(), isNull);
    expect(await find(), isNull);
    expect(spicy, 1, reason: 'paused for two minutes');
  });

  test('keys: secret only', () {
    expect(spicyKeyProblem('sl_sk_testtesttest'), isNull);
    expect(spicyKeyProblem('sl_pk_testtesttest'), contains('public key'));
    expect(spicyKeyProblem('hello'), contains("doesn't look like"));
    expect(
      listenBrainzUrl('A & B', '', 'Song/Two'),
      'https://labs.api.listenbrainz.org/spotify-id-from-metadata/json?artist_name=A+%26+B&release_name=&track_name=Song%2FTwo',
    );
    expect(
      spotifyIdsFromListenBrainz([
        {
          'spotify_track_ids': [a, 'nope', b, a],
        },
      ]),
      [a, b],
    );
    expect(spotifyIdsFromListenBrainz({'error': 'x'}), isEmpty);
  });
}
