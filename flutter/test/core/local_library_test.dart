// Local mode's library over a real folder, with the tag reader stubbed: the
// walk, the rescan, what stays on disk, and the stream sniff on hand-built
// MP4 and Matroska bytes.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cascade/core/local_library.dart';
import 'package:cascade/core/local_scan.dart';
import 'package:cascade/core/local_writes.dart';
import 'package:flutter_test/flutter_test.dart';

List<Map<String, dynamic>> _items(Object? body) => ((body as Map)['Items'] as List).cast<Map<String, dynamic>>();

Uint8List _box(String type, List<int> body) {
  final b = BytesBuilder()
    ..add((ByteData(4)..setUint32(0, 8 + body.length)).buffer.asUint8List())
    ..add(ascii.encode(type))
    ..add(body);
  return b.toBytes();
}

/// An MP4 with one video track (avc1, 320x240) and one audio track (mp4a).
Uint8List _mp4({bool video = true}) {
  List<int> hdlr(String h) => _box('hdlr', [...List.filled(8, 0), ...ascii.encode(h), ...List.filled(12, 0)]);
  List<int> stsd(String entry, [List<int> rest = const []]) => _box('stsd', [...List.filled(4, 0), 0, 0, 0, 1, ..._box(entry, rest)]);
  final visual = [...List.filled(24, 0), 1, 64, 0, 240, ...List.filled(50, 0)];
  final trak = [
    if (video) ..._box('trak', _box('mdia', [...hdlr('vide'), ..._box('minf', _box('stbl', stsd('avc1', visual)))])),
    ..._box('trak', _box('mdia', [...hdlr('soun'), ..._box('minf', _box('stbl', stsd('mp4a', List.filled(28, 0))))])),
  ];
  return Uint8List.fromList([..._box('ftyp', ascii.encode('isom0000')), ..._box('mdat', List.filled(32, 0)), ..._box('moov', trak)]);
}

Uint8List _mkv(List<String> codecIds) => Uint8List.fromList([
  0x1a, 0x45, 0xdf, 0xa3, 0x80, // EBML header, empty
  for (final id in codecIds) ...[0xae, 0x90, 0x86, 0x80 | id.length, ...ascii.encode(id)],
]);

void main() {
  late Directory tmp, lib, data;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('cascade-local-');
    lib = Directory('${tmp.path}/Aiben')..createSync();
    data = Directory('${tmp.path}/data');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  File put(String rel, [List<int> bytes = const [1, 2, 3]]) => File('${lib.path}/$rel')
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  test('the stream sniff tells a film from a song in an ambiguous container', () {
    final film = put('Film.mp4', _mp4());
    final song = put('Song.mp4', _mp4(video: false));
    expect(readLocalTags(film.path), {'hasVideo': true, 'videoCodec': 'avc1', 'width': 320, 'height': 240, 'audioCodec': 'mp4a'});
    expect(probeFromTags(readLocalTags(film.path))!.videoCodec, 'h264');
    expect(readLocalTags(song.path), {'hasVideo': false, 'audioCodec': 'mp4a'});
    expect(classify('Song.mp4', probeFromTags(readLocalTags(song.path))), 'audio');
    final webm = put('Audio.webm', _mkv(['A_OPUS']));
    expect(readLocalTags(webm.path), {'hasVideo': false, 'audioCodec': 'A_OPUS'});
    final mkv = put('Film.mkv', _mkv(['V_MPEGH/ISO/HEVC', 'A_AAC']));
    expect(probeFromTags(readLocalTags(mkv.path))!.toJson(), {'hasVideo': true, 'videoCodec': 'hevc', 'audioCodec': 'aac'});
    expect(readLocalTags(put('junk.mkv').path), isNull, reason: 'nothing found: left to the container default');
    expect(readLocalTags(put('x.flac').path), {'audioCodec': 'flac'}, reason: 'an unreadable FLAC is still FLAC');
  });

  test('text from hand-made files', () {
    expect(readText(Uint8List.fromList([0xef, 0xbb, 0xbf, ...utf8.encode('Bj\u00f6rk')])), 'Bj\u00f6rk');
    expect(readText(Uint8List.fromList([0xff, 0xfe, 0x42, 0, 0xf6, 0])), 'B\u00f6');
    expect(readText(Uint8List.fromList([0xfe, 0xff, 0, 0x42, 0, 0xf6])), 'B\u00f6');
    expect(readText(Uint8List.fromList([0x42, 0xf6])), 'B\u00f6', reason: 'not UTF-8: Latin-1');
  });

  test('paths and folders are checked', () {
    expect(isSafeRel('key/a/b.mp3'), isTrue);
    for (final bad in ['', '/a', 'a/../b', 'a//b', r'a\b', 'C:/x', './a', 'a\u0000']) {
      expect(isSafeRel(bad), isFalse, reason: bad);
    }
    final sep = Platform.pathSeparator;
    final music = '${tmp.path}${sep}Music';
    expect(addFolderProblem(music, [music]), 'That folder is already in your library.');
    expect(addFolderProblem('$music${sep}Rock', [music]), startsWith('That folder is inside one'));
    expect(addFolderProblem(tmp.path, [music]), startsWith('That folder holds one'));
    expect(addFolderProblem('${tmp.path}${sep}Musicals', [music]), isNull, reason: 'a name that only starts the same');
  });

  test('a folder is scanned, kept on disk, and rescanned for what changed only', () async {
    put('Artist A/Album One/01 First Song.mp3');
    put('Artist A/Album One/02 Second Song.flac');
    put('Artist A/Album One/cover.jpg', [9, 9, 9]);
    put('Artist A/Album One/01 First Song.lrc', utf8.encode('[00:01.00]Hello\r\n[00:02.00]World'));
    put('Road Trip.m3u', utf8.encode('Artist A/Album One/02 Second Song.flac\n../outside.mp3\n'));
    put('.hidden/x.mp3');
    put('@eaDir/x.mp3');
    put('notes.txt');
    put('Film (2020)/Film (2020).mkv');
    put('Film (2020)/Film (2020).en.forced.srt', utf8.encode('1\n00:00:01,000 --> 00:00:02,000\nHi'));
    File('${tmp.path}/outside.mp3').writeAsBytesSync([1]);
    Link('${lib.path}/escape.mp3').createSync('${tmp.path}/outside.mp3');

    final read = <String>[];
    Future<Map<String, Object?>?> tags(String abs) async {
      read.add(abs.substring(lib.path.length + 1));
      if (abs.endsWith('.mkv')) return {'hasVideo': true};
      final second = abs.contains('Second');
      return {
        'title': second ? 'Second Song' : 'First Song',
        'artists': ['Artist A'],
        'album': 'Album One',
        'track': second ? 2 : 1,
        if (second) 'trackGainDb': -3.5,
      };
    }

    final l = LocalLibrary(dir: data, readTags: tags, shrinkArt: (b) async => b);
    await l.start([lib.path]);
    await l.scan();
    expect(read..sort(), ['Artist A/Album One/01 First Song.mp3', 'Artist A/Album One/02 Second Song.flac', 'Film (2020)/Film (2020).mkv'], reason: 'dot-folders, the skip list and links out are left alone');
    expect(l.counts, (songs: 2, movies: 1, episodes: 0));
    final film = fileId('${rootKeys([lib.path]).first}/Film (2020)/Film (2020).mkv');
    expect(l.subtitlesOf(film), [
      (path: File('${lib.path}/Film (2020)/Film (2020).en.forced.srt').resolveSymbolicLinksSync(), title: 'EN Forced', language: 'en', forced: true),
    ]);
    expect(l.roots, [(path: lib.path, name: 'Aiben', missing: false)]);

    final songs = _items(l.answer('/Items', {'IncludeItemTypes': 'Audio', 'SortBy': 'SortName'}).body);
    expect(songs.map((s) => s['Name']), ['First Song', 'Second Song']);
    final first = songs[0]['Id'] as String;
    expect(l.fileOf(first), File('${lib.path}/Artist A/Album One/01 First Song.mp3').resolveSymbolicLinksSync());
    final album = songs[0]['AlbumId'] as String;
    expect(File(l.artOf(album)!).readAsBytesSync(), [9, 9, 9]);
    expect(await l.lyricsFor(first), (text: '[00:01.00]Hello\n[00:02.00]World', synced: true));
    final lists = _items(l.answer('/Items', {'IncludeItemTypes': 'Playlist', 'Recursive': true}).body);
    expect(lists.map((p) => [p['Name'], p['ChildCount']]), [
      ['Road Trip', 1],
    ]);

    // The person's own data.
    expect(l.change(first, {'kind': 'favorite', 'favorite': true})?['IsFavorite'], isTrue);
    final made = await l.playlistOp(CreatePlaylist('Mine', [first]));
    expect(made.ok, isTrue);
    expect(l.ownsPlaylist(made.id!), isTrue);
    expect((await l.playlistOp(AddToPlaylist(lists[0]['Id'] as String, [first]))).ok, isFalse, reason: "an .m3u is the folder's, never written");
    await l.flush();

    // A rescan reads only what changed.
    read.clear();
    put('Artist A/Album One/02 Second Song.flac', [1, 2, 3, 4]);
    await l.scan();
    expect(read, ['Artist A/Album One/02 Second Song.flac']);

    // Opened again from disk: the catalog is there before any scan.
    final again = LocalLibrary(dir: data, readTags: (_) async => null, shrinkArt: (b) async => b);
    lib.renameSync('${tmp.path}/Gone');
    await again.start([lib.path]);
    await again.scan();
    expect(again.roots.single.missing, isTrue);
    expect(again.counts.songs, 2, reason: 'a folder not plugged in keeps what the last scan found');
    expect(_items(again.answer('/Items', {'IncludeItemTypes': 'Audio', 'Filters': 'IsFavorite'}).body).map((s) => s['Id']), [first]);
    expect(_items(again.answer('/Items', {'IncludeItemTypes': 'Playlist', 'Recursive': true, 'SortBy': 'SortName'}).body).map((p) => p['Name']), ['Mine', 'Road Trip']);
    expect(again.fileOf(first), isNull, reason: 'nothing to play while it is gone');
    expect(jsonDecode(File('${data.path}/index.json').readAsStringSync())['version'], 2);
  });
}
