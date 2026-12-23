import 'dart:convert';

import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/video_stream.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _streams = [
  {'Type': 'Video', 'Index': 0},
  {'Type': 'Audio', 'Index': 1, 'Language': 'jpn'},
  {'Type': 'Subtitle', 'Index': 2, 'Language': 'eng', 'IsTextSubtitleStream': true, 'IsForced': true, 'Title': 'Signs'},
  {'Type': 'Subtitle', 'Index': 3, 'Language': 'eng', 'IsTextSubtitleStream': true},
  {'Type': 'Subtitle', 'Index': 4, 'Language': 'fre', 'IsTextSubtitleStream': true, 'IsExternal': true},
  {'Type': 'Subtitle', 'Index': 5, 'Language': 'eng', 'IsTextSubtitleStream': false},
];

(Jellyfin, List<Map>) server(Map<String, Object?> source, {int status = 200}) {
  final asked = <Map>[];
  final jf = Jellyfin(
    'https://jf.test/base',
    'D',
    token: 't',
    userId: 'u',
    client: MockClient((req) async {
      asked.add(jsonDecode(req.body) as Map);
      return http.Response(
        jsonEncode({
          'PlaySessionId': 'ps',
          'MediaSources': [
            {'Id': 'src', 'MediaStreams': _streams, ...source},
          ],
        }),
        status,
      );
    }),
  );
  return (jf, asked);
}

void main() {
  test('the original plays when the server allows it, and never with a subtitle burned in', () async {
    final (jf, asked) = server({});
    final v = await resolveVideo(jf, 'film', 4000000);
    expect(v.direct, isTrue);
    expect(v.url, 'https://jf.test/base/Videos/film/stream?static=true&mediaSourceId=src&PlaySessionId=ps');
    expect(asked.single['MaxStreamingBitrate'], 4000000);
    expect(asked.single['SubtitleStreamIndex'], -1);
    expect(asked.single.containsKey('EnableDirectPlay'), isFalse);
    // Only the file beside the film: mpv finds the rest inside it.
    expect(serverSubtitles(v).map((s) => s.index), [4]);
    expect(pictureSubtitles(v), isEmpty);
  });

  test('over the cap plays the converted version, with every text subtitle beside it', () async {
    final (jf, _) = server({'TranscodingUrl': '/videos/film/master.m3u8?x=1', 'DefaultAudioStreamIndex': 1});
    final v = await resolveVideo(jf, 'film', 4000000);
    expect(v.direct, isFalse);
    expect(v.url, 'https://jf.test/base/videos/film/master.m3u8?x=1');
    expect(v.audioIndex, 1);
    expect(serverSubtitles(v).map((s) => s.index), [2, 3, 4]);
    expect(pictureSubtitles(v).map((s) => s['Index']), [5]);
  });

  test('an address off this server is never used', () async {
    for (final url in ['https://evil.test/a.m3u8', '//evil.test/a.m3u8', r'/\evil.test/a.m3u8']) {
      final (jf, _) = server({'TranscodingUrl': url});
      expect((await resolveVideo(jf, 'film', 4000000)).direct, isTrue);
      expect(resolveVideo(jf, 'film', 4000000, convert: true), throwsStateError);
    }
  });

  test('a track pick names its version and insists on converting', () async {
    final (jf, asked) = server({'TranscodingUrl': '/v'});
    await resolveVideo(jf, 'film', 4000000, mediaSourceId: 'src', audioIndex: 1, burnIn: 5);
    expect(asked.single, containsPair('MediaSourceId', 'src'));
    expect(asked.single, containsPair('AudioStreamIndex', 1));
    expect(asked.single, containsPair('SubtitleStreamIndex', 5));
    expect(asked.single, containsPair('EnableDirectPlay', false));
  });

  test('a server that will not say still gets asked for the original', () async {
    final (jf, _) = server({}, status: 500);
    expect((await resolveVideo(jf, 'film', 4000000)).url, 'https://jf.test/base/Videos/film/stream?static=true');
    expect(resolveVideo(jf, 'film', 4000000, convert: true), throwsA(isA<JellyfinError>()));
  });

  test('subtitles follow the system language, then forced ones for the audio', () async {
    final (jf, _) = server({'TranscodingUrl': '/v'});
    final subs = serverSubtitles(await resolveVideo(jf, 'film', 1));
    expect(subtitleToShow(subs, 'en,eng', 'jpn')?.index, 3);
    expect(subtitleToShow(subs, 'fr,fre,fra', 'jpn')?.index, 4);
    expect(subtitleToShow(subs, 'de,ger,deu', 'eng')?.index, 2);
    expect(subtitleToShow(subs, 'de,ger,deu', 'jpn'), isNull);
    expect(subtitleToShow(subs, '', null), isNull);
  });

  test('thumbnails: the smallest set wide enough, and the right picture in it', () {
    Map set(int w) => {'Width': w, 'Height': w ~/ 2, 'TileWidth': 10, 'TileHeight': 10, 'ThumbnailCount': 250, 'Interval': 10000};
    final trickplay = {
      'src': {'640': set(640), '320': set(320), '160': set(160)},
    };
    final t = thumbnailsOf(trickplay, 'src', 176)!;
    expect(t.width, 320);
    expect(thumbnailsOf(trickplay, 'src', 9999)!.width, 640);
    expect(thumbnailsOf(trickplay, 'another version', 176), isNull);
    expect(thumbnailsOf(null, 'src', 176), isNull);
    expect(
      thumbnailsOf(
        {
          'src': {
            '320': {...set(320), 'Interval': 0},
          },
        },
        'src',
        176,
      ),
      isNull,
    );
    expect(thumbnailAt(t, 0), (tile: 0, col: 0, row: 0));
    expect(thumbnailAt(t, 1239.9), (tile: 1, col: 3, row: 2));
    expect(thumbnailAt(t, 999999), (tile: 2, col: 9, row: 4));
  });
}
