// Movies and episodes download as the desktop's offline.js does: the server
// is asked how, the original lands with its text subtitles and segments, and
// a transcode that stops short is thrown away and its encode stopped.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/downloads.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/offline_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const film = '0123456789abcdef0123456789abcdef';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('cascade-vdl'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> settle(Downloads d) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    for (var i = 0; i < 200 && d.current != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// A server whose PlaybackInfo answers [source]; [posted] gets each JSON
  /// request the client sent, [deleted] each DELETE.
  Jellyfin server(Map<String, Object?> source, {List<String>? deleted}) => Jellyfin(
    'https://jf.test',
    'D',
    token: 't',
    userId: 'u',
    client: MockClient((req) async {
      final p = req.url.path;
      if (req.method == 'DELETE') {
        deleted?.add(req.url.toString());
        return http.Response('', 204);
      }
      if (p == '/Items/$film') return http.Response(jsonEncode({'Id': film, 'Name': 'Film', 'Type': 'Movie', 'RunTimeTicks': 60 * 1e7}), 200);
      if (p == '/Items/$film/PlaybackInfo') return http.Response(jsonEncode({'MediaSources': [source], 'PlaySessionId': 'ps1'}), 200);
      if (p == '/MediaSegments/$film') {
        return http.Response(jsonEncode({'Items': [{'Type': 'Intro', 'StartTicks': 0, 'EndTicks': 300000000}]}), 200);
      }
      return http.Response('{"Items":[]}', 200);
    }),
  );

  test('a movie that plays here lands as the original, with its subtitles and segments', () async {
    final d = Downloads(
      dir: dir,
      client: MockClient((req) async {
        if (req.url.path == '/Items/$film/Download') {
          return http.Response.bytes(List.filled(20, 7), 200, headers: {'content-length': '20', 'content-disposition': 'attachment; filename="Film.mkv"'});
        }
        if (req.url.path.endsWith('/Subtitles/2/0/Stream.vtt')) return http.Response('WEBVTT\n', 200);
        return http.Response('', 404);
      }),
    );
    await d.load();
    final jf = server({
      'Id': 'src1',
      'Container': 'mkv',
      'MediaStreams': [
        {'Type': 'Video', 'Index': 0, 'Codec': 'hevc'},
        {'Type': 'Subtitle', 'Index': 2, 'IsTextSubtitleStream': true, 'Language': 'eng', 'DisplayTitle': 'English'},
        {'Type': 'Subtitle', 'Index': 3, 'IsTextSubtitleStream': false},
      ],
    });
    await d.addVideo(jf, {'Id': film, 'Name': 'Film', 'Type': 'Movie'});
    await settle(d);
    expect(d.error, isNull);
    expect(d.fileOf(film), endsWith('media/$film.mkv'));
    expect(d.index.tracks[film]!.outcome, 'direct');
    expect(d.subtitlesOf(film).map((s) => (s.language, s.title)), [('eng', 'English')], reason: 'text subtitles only');
    expect(d.index.tracks[film]!.segments, hasLength(1));
    expect(d.items, isEmpty, reason: 'a film is not a song on the Downloads page');
    expect(d.videoDownloads.map((c) => c.item['Id']), [film]);
  });

  test('a transcode that stops short is thrown away and its encode stopped', () async {
    final deleted = <String>[];
    final d = Downloads(
      dir: dir,
      client: MockClient((req) async {
        // No fragment at all: what a server gives when its encode dies.
        if (req.url.path == '/videos/$film/stream.mp4') return http.Response.bytes(List.filled(64, 0), 200, headers: {'content-type': 'video/mp4'});
        return http.Response('', 404);
      }),
    );
    await d.load();
    final jf = server({
      'Id': 'src1',
      'TranscodingUrl': '/videos/$film/stream.mp4?VideoCodec=h264&MaxHeight=720',
      'MediaStreams': [
        {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'Height': 1080},
      ],
    }, deleted: deleted);
    await d.addVideo(jf, {'Id': film, 'Name': 'Film', 'Type': 'Movie'});
    await settle(d);
    expect(d.error, contains('stopped converting partway'));
    expect(d.has(film), isFalse);
    expect(Directory('${dir.path}/media').listSync(), isEmpty, reason: 'no part file left');
    expect(deleted.single, allOf(contains('ActiveEncodings'), contains('playSessionId=ps1'), contains('deviceId=D')));
  });

  test('a transcode URL that points off the server is refused', () async {
    final d = Downloads(dir: dir, client: MockClient((req) async => http.Response('', 404)));
    await d.load();
    final jf = server({
      'Id': 'src1',
      'TranscodingUrl': '//evil.test/steal',
      'MediaStreams': [
        {'Type': 'Video', 'Codec': 'av1'},
      ],
    });
    await d.addVideo(jf, {'Id': film, 'Name': 'Film', 'Type': 'Movie'});
    await settle(d);
    expect(d.error, contains('no way to download'));
  });

  test('watched episodes go a day later, only with the setting on', () async {
    final d = Downloads(dir: dir, client: MockClient((req) async => http.Response('', 404)));
    await d.load();
    addCollection(d.index, {'Id': film, 'Type': 'Episode', 'RunTimeTicks': 100}, [
      {'Id': film, 'Type': 'Episode', 'RunTimeTicks': 100},
    ]);
    File('${dir.path}/media/$film.mkv').writeAsBytesSync([1]);
    markReady(d.index, film, 'media/$film.mkv', 1, DateTime.now());
    await d.noteWatched(film, 95);
    expect(d.has(film), isTrue, reason: 'the setting is off');
    d.removeWatched = () => true;
    markWatched(d.index, film, DateTime.now().subtract(const Duration(days: 2)));
    expect(await d.sweepWatched(), 1);
    expect(d.has(film), isFalse);
  });
}
