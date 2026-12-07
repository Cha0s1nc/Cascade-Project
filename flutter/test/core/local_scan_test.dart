// Ported from desktop/test/local-scan.test.ts. The ids are pinned to what the
// classic app computes, so favorites and playlists carry over between the two.
// Not ported: playability (mpv plays what Chromium cannot, so nothing is left
// out) and the music-metadata shapes (audio_metadata_reader feeds
// probeFromTags instead).
import 'dart:convert';

import 'package:cascade/core/local_scan.dart';
import 'package:cascade/core/local_user_data.dart';
import 'package:cascade/core/offline_index.dart';
import 'package:cascade/core/offline_query.dart';
import 'package:cascade/core/unicode_nfc.dart';
import 'package:flutter_test/flutter_test.dart';

List<Map<String, dynamic>> _items(OfflineAnswer a) => ((a.body as Map)['Items'] as List).cast<Map<String, dynamic>>();

OfflineIndex _roundTrip(OfflineIndex index) => parseIndex(jsonDecode(jsonEncode(index.toJson())));

const _added = '2026-10-01T00:00:00.000Z';
LocalFile _f(String rel, LocalProbe? probe, [int size = 1000]) => (rel: rel, size: size, added: _added, probe: probe);

// What audio_metadata_reader and mpv report for files ffmpeg made.
final _tags = {
  'mp3': {
    'title': 'First Song',
    'artists': ['Artist A'],
    'albumArtist': 'Artist A',
    'album': 'Album One',
    'track': 1,
    'year': 2019,
    'genres': ['Rock'],
    'durationSec': 8.0457,
    'audioCodec': 'MPEG 1 Layer 3',
    'channels': 1,
    'hasVideo': false,
  },
  'flac': {
    'title': 'Second Song',
    'artists': ['Artist A feat. C'],
    'albumArtist': 'Artist A',
    'album': 'Album One',
    'track': 2,
    'disc': 0,
    'genres': ['Rock; Indie'],
    'trackGainDb': '-6.50 dB',
    'audioCodec': 'FLAC',
    'hasVideo': false,
  },
  'alac': {
    'title': 'Alac Song',
    'artists': ['Artist B'],
    'album': 'Second',
    'track': 2,
    'audioCodec': 'alac',
  },
  'audioMp4': {'audioCodec': 'mp4a', 'hasVideo': false, 'durationSec': 8.02},
  'hevcMkv': {'hasVideo': true, 'videoCodec': 'hevc', 'audioCodec': 'aac', 'width': 320, 'height': 240, 'durationSec': 4.023},
  'h264Mp4': {'hasVideo': true, 'videoCodec': 'h264', 'audioCodec': 'aac', 'width': 320, 'height': 240},
};
LocalProbe _probe(String k) => probeFromTags(_tags[k])!;

({
  List<LocalFile> files,
  List<String> sidecars,
  List<({String rel, List<String> entries})> m3u,
}) _library() => (
  files: [
    _f('Music/Artist A/Album One (2019)/01 First Song.mp3', _probe('mp3')),
    _f('Music/Artist A/Album One (2019)/02 Second Song.flac', _probe('flac')),
    _f(
      'Music/Artist B/Second/01 Aac Song.m4a',
      parseProbe({
        'title': 'Aac Song',
        'artists': ['Artist B'],
        'album': 'Second',
        'track': 1,
        'audioCodec': 'aac',
        'hasVideo': false,
        'genres': ['Jazz'],
      }),
    ),
    _f('Music/Artist B/Second/02 Alac Song.m4a', _probe('alac')),
    _f('Music/Artist B/Second/03 Audio Only.mp4', _probe('audioMp4')),
    _f(
      'Music/Compilation/01 One.mp3',
      parseProbe({
        'title': 'One',
        'artists': ['X'],
        'album': 'Hits',
        'audioCodec': 'mp3',
        'embeddedArt': true,
      }),
    ),
    _f(
      'Music/Compilation/02 Two.mp3',
      parseProbe({
        'title': 'Two',
        'artists': ['Y'],
        'album': 'Hits',
        'audioCodec': 'mp3',
      }),
    ),
    _f('Music/Untagged Artist/Untagged Album/03 Loose.mp3', null),
    _f('Movies/Test Movie (2010)/Test Movie (2010).mkv', parseProbe({'hasVideo': true, 'videoCodec': 'h264', 'audioCodec': 'aac', 'durationSec': 6})),
    _f('Movies/Wide Film (2021)/Wide Film (2021).mkv', _probe('hevcMkv')),
    _f('Shows/Test Show/Season 01/Test Show S01E01.mp4', _probe('h264Mp4')),
    _f('Shows/Test Show/Season 01/Test Show S01E02 The Second.webm', parseProbe({'hasVideo': true, 'videoCodec': 'vp9', 'audioCodec': 'opus'})),
  ],
  sidecars: [
    'Music/Artist A/Album One (2019)/cover.jpg',
    'Music/Artist A/Album One (2019)/01 First Song.lrc',
    'Movies/Test Movie (2010)/Test Movie (2010).en.srt',
    'Movies/Test Movie (2010)/poster.jpg',
    'Shows/Test Show/folder.jpg',
    'Road Trip.m3u8',
  ],
  m3u: [
    (rel: 'Road Trip.m3u8', entries: ['Music/Artist A/Album One (2019)/01 First Song.mp3', 'music/artist b/second/01 aac song.m4a', 'missing.mp3']),
  ],
);

LocalCatalog _build({Set<String> art = const {}, Map<String, LocalUserData> userData = const {}, List<LocalPlaylist> playlists = const [], bool reversed = false}) {
  final l = _library();
  return buildCatalog(
    files: reversed ? l.files.reversed.toList() : l.files,
    sidecars: reversed ? l.sidecars.reversed.toList() : l.sidecars,
    m3u: l.m3u,
    playlists: playlists,
    userData: userData,
    art: art,
  );
}

void main() {
  test('ids match the classic app exactly, and are kept apart by kind', () {
    expect(fileId('Music/Artist/Album/01 Song.mp3'), '3d779cdd9c8e06fed522280841271e00');
    expect(fileId('Bj\u00f6rk/Song.mp3'), 'fd1dc9ef9cca7744deed705f4edeb9ba');
    expect(fileId('Bjo\u0308rk/Song.mp3'), 'fd1dc9ef9cca7744deed705f4edeb9ba', reason: 'macOS decomposed names match composed ones');
    expect(fileId('\u1112\u1161\u11ab/Song.mp3'), 'd1ba689405062150251389025e15a3c6', reason: 'decomposed Hangul too');
    expect(albumId('Artist A', 'Album One'), 'd2c15604d5d6ba583473bb7927cfd3a4');
    expect(albumId('Artist A', 'Album One', 'abc123abc123'), '400dbb6517375ad768b238e661300c89');
    expect(artistId('Daft Punk'), '53cbba1e46a1113d22d846e51230a991');
    expect(genreId('Rock'), 'eaefed086ee0705661d833af2edef6d9');
    expect(seriesId('Test Show'), '081b9786e7000567b103d2fee374dfd3');
    expect(seasonId('Test Show', 1), '75ea495750a049353cc2f2965fda5c52');
    expect(playlistFileId('Road Trip.m3u8'), '40cf54cd127f3680b60622e8276e5613');
    expect(rootKeys(['/Users/me/Music/Aiben', '/a/Music', '/b/Music']), ['b8d871ef50df', '2ab24a2fce04', '43f0d71b6cd2']);

    final a = fileId('Music/Artist/Album/01 Song.mp3');
    expect(fileId('Music\\Artist\\Album\\01 Song.mp3'), a, reason: 'Windows separators read the same');
    expect(fileId('/Music/Artist/Album/01 Song.mp3'), a);
    expect(fileId('Music/Artist/Album/02 Song.mp3'), isNot(a));
    for (final id in [a, albumId('A', 'B'), artistId('A'), genreId('Rock'), seriesId('Show'), seasonId('Show', 1), playlistFileId('x.m3u')]) {
      expect(id, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(isSafeId(id), isTrue);
    }
    expect(artistId('Daft  Punk '), artistId('daft punk'), reason: 'names compare without case or doubled spaces');
    expect(artistId('Rock'), isNot(genreId('Rock')), reason: 'an artist and a genre of one name are not one item');
    expect(albumId('Artist A', 'Album One'), albumId('artist a', 'ALBUM ONE'));
    expect(albumId('Artist A', 'Greatest Hits'), isNot(albumId('Artist B', 'Greatest Hits')));
    expect(seasonId('Show', 1), isNot(seasonId('Show', 2)));
    expect(normRel('\\a\\b.mp3'), 'a/b.mp3');
  });

  test('nfc composes what a file system decomposes and leaves the rest', () {
    expect(nfc('Cafe\u0301'), 'Caf\u00e9');
    expect(nfc('e\u0323\u0302'), '\u1ec7', reason: 'two marks in canonical order');
    expect(nfc('\u304b\u3099'), '\u304c', reason: 'Japanese dakuten');
    expect(nfc('plain'), 'plain');
    expect(nfc('\u00e9'), '\u00e9');
  });

  test('the extension decides, and the streams decide an ambiguous container', () {
    expect(kindByExtension('a/b.MP3'), 'audio');
    expect(kindByExtension('a/b.flac'), 'audio');
    expect(kindByExtension('a/b.avi'), 'video');
    expect(kindByExtension('a/b.mp4'), 'ambiguous');
    expect(kindByExtension('a/b.mkv'), 'ambiguous');
    expect(kindByExtension('a/b.txt'), isNull);
    expect(kindByExtension('a/.mp3'), isNull, reason: 'a dot-file has no extension');
    expect(classify('x/Audio Only.mp4', parseProbe({'hasVideo': false})), 'audio');
    expect(classify('x/Film.mp4', parseProbe({'hasVideo': true})), 'video');
    expect(classify('x/Film.mp4', null), 'video', reason: 'unreadable: taken as what the container usually is');
    expect(classify('x/Album.mka', null), 'audio');
    expect(classify('x/notes.txt', null), isNull);
    expect(isSidecar('a/01 Song.lrc'), isTrue);
    expect(isSidecar('a/Film.en.srt'), isTrue);
    expect(isSidecar('a/Film.en.ass'), isTrue, reason: 'mpv reads ASS');
    expect(isSidecar('a/cover.JPG'), isTrue);
    expect(isSidecar('a/list.m3u8'), isTrue);
    expect(isSidecar('a/readme.md'), isFalse);
    expect(containerOf('a.M4V'), 'mp4');
    expect(containerOf('a.oga'), 'ogg');
  });

  test('codecs are named as Jellyfin names them', () {
    const cases = [
      ('V_MPEG4/ISO/AVC', 'h264'), ('<avc1>', 'h264'), ('MPEG4/ISO/AVC', 'h264'), ('h264', 'h264'),
      ('V_MPEGH/ISO/HEVC', 'hevc'), ('hvc1', 'hevc'), ('hev1', 'hevc'), ('MPEGH/ISO/HEVC', 'hevc'), ('hevc', 'hevc'),
      ('VP9', 'vp9'), ('V_VP8', 'vp8'), ('av01', 'av1'), ('V_MPEG2', 'mpeg2video'),
      ('MPEG-4/AAC', 'aac'), ('A_AAC/MPEG4/LC', 'aac'), ('mp4a', 'aac'),
      ('MPEG 1 Layer 3', 'mp3'), ('MPEG 2.5 Layer 3', 'mp3'), ('A_MPEG/L3', 'mp3'),
      ('FLAC', 'flac'), ('OPUS', 'opus'), ('Vorbis I', 'vorbis'), ('A_EAC3', 'eac3'), ('ec-3', 'eac3'),
      ('A_AC3', 'ac3'), ('ac-3', 'ac3'), ('A_DTS', 'dts'), ('A_TRUEHD', 'truehd'), ('ALAC', 'alac'),
      ('PCM', 'pcm'), ('A_PCM/INT/LIT', 'pcm'), ('', null), ('S_TEXT/UTF8', null),
    ];
    for (final (raw, want) in cases) {
      expect(codecName(raw), want, reason: raw);
    }
    expect(codecName(null), isNull);
  });

  test('tags become one probe, values checked', () {
    expect(_probe('mp3').toJson(), {
      'title': 'First Song',
      'artists': ['Artist A'],
      'albumArtist': 'Artist A',
      'album': 'Album One',
      'track': 1,
      'year': 2019,
      'genres': ['Rock'],
      'durationSec': 8.0457,
      'hasVideo': false,
      'audioCodec': 'mp3',
      'channels': 1,
    });
    final flac = _probe('flac');
    expect(flac.trackGainDb, -6.5, reason: 'ReplayGain as tags write it becomes the normalization gain');
    expect(flac.genres, ['Rock', 'Indie'], reason: 'a joined genre tag is split as Jellyfin splits it');
    expect(flac.disc, isNull, reason: 'a disc number of 0 is no disc number');
    final joined = probeFromTags({
      'artists': ['All Time Low; Demi Lovato; blackbear', 'AC/DC'],
    })!;
    expect(joined.artists, ['All Time Low', 'Demi Lovato', 'blackbear', 'AC/DC'], reason: 'a joined artist tag is split on ";" only');
    expect(_probe('alac').audioCodec, 'alac');
    expect(_probe('audioMp4').hasVideo, isFalse);
    final hevc = _probe('hevcMkv');
    expect((hevc.videoCodec, hevc.audioCodec, hevc.width), ('hevc', 'aac', 320));
    expect(probeFromTags(null), isNull);
    expect(replayGainDb('+1.2 dB'), 1.2);
    expect(replayGainDb('loud'), isNull);
    expect(
      parseProbe({
        'title': '  T\u0000 ',
        'track': 'x',
        'year': double.nan,
        'artists': ['A', 'a', 3],
        'embeddedArt': 'yes',
      })!.toJson(),
      {
        'title': 'T',
        'artists': ['A'],
      },
    );
  });

  test('names and years come out of folder and file names', () {
    expect(parseNameYear('Test Movie (2010)'), (name: 'Test Movie', year: 2010));
    expect(parseNameYear('Blade Runner 2049 (2017)'), (name: 'Blade Runner 2049', year: 2017));
    expect(parseNameYear('The.Matrix.1999.1080p.BluRay.x264'), (name: 'The Matrix', year: 1999));
    expect(parseNameYear('1917 (2019)'), (name: '1917', year: 2019));
    expect(parseNameYear('Inception [2010]'), (name: 'Inception', year: 2010));
    expect(parseNameYear('Some.Film.720p.WEB-DL'), (name: 'Some Film', year: null));
    expect(parseNameYear('Mr. Robot'), (name: 'Mr. Robot', year: null));
    expect(parseNameYear('2001'), (name: '2001', year: null), reason: 'a year on its own is the name');
    expect(parseNameYear('Extended'), (name: 'Extended', year: null), reason: 'a name that is only a release tag keeps it');
    expect(parseMovie('Movies/Test Movie (2010)/Test Movie (2010).mkv'), (name: 'Test Movie', year: 2010));
    expect(parseMovie('Movies/Test Movie (2010)/movie.mkv'), (name: 'Test Movie', year: 2010), reason: 'the folder names the film');
    expect(parseMovie('Movies/The.Matrix.1999.1080p.mkv'), (name: 'The Matrix', year: 1999));
    expect(parseMovie('Loose Film.mp4'), (name: 'Loose Film', year: null));
    expect(parseTrackFileName('01 First Song'), (disc: null, track: 1, title: 'First Song'));
    expect(parseTrackFileName('1-03 Third'), (disc: 1, track: 3, title: 'Third'));
    expect(parseTrackFileName('07. Seventh'), (disc: null, track: 7, title: 'Seventh'));
    expect(parseTrackFileName('Just A Title'), (disc: null, track: null, title: 'Just A Title'));
    expect(parseTrackFileName('1999'), (disc: null, track: null, title: '1999'), reason: 'a number alone is a title, not a track');
  });

  test('episodes follow Jellyfin naming', () {
    expect(parseEpisode('Shows/Show/Season 01/Show S01E01.mkv'), (series: 'Show', season: 1, episode: 1, title: 'Episode 1'));
    expect(parseEpisode('Shows/Test Show/Season 01/Test Show S01E02 The Second.webm'), (series: 'Test Show', season: 1, episode: 2, title: 'The Second'));
    expect(parseEpisode('TV/Show (2019)/Season 2/E05 - Name.mp4'), (series: 'Show', season: 2, episode: 5, title: 'Name'));
    expect(parseEpisode('TV/Show/Season 03/04 - Name.mp4'), (series: 'Show', season: 3, episode: 4, title: 'Name'));
    expect(parseEpisode('TV/Show/Specials/Show S00E01.mkv')?.season, 0);
    expect(parseEpisode('TV/Show/Show 1x02.mkv'), (series: 'Show', season: 1, episode: 2, title: 'Episode 2'));
    expect(
      parseEpisode('TV/Great.Show.S02E03.720p.WEB.mkv'),
      (series: 'Great Show', season: 2, episode: 3, title: 'Episode 3'),
      reason: 'a category folder the file name does not start with is not the show',
    );
    expect(parseEpisode('TV/Great Show/Great.Show.S02E03.Pilot.mkv'), (series: 'Great Show', season: 2, episode: 3, title: 'Pilot'));
    expect(parseEpisode('Season 01/x.mkv')?.series, 'Unknown Show', reason: 'a season folder at the root names no show');
    expect(parseEpisode('Movies/Movie (2010)/Movie (2010).mkv'), isNull);
    expect(parseEpisode('Movies/1920x1080 Demo.mkv'), isNull, reason: 'a resolution is not 1x02');
  });

  test('lyrics and subtitles are found beside their file', () {
    const sidecars = ['M/A/01 Song.LRC', 'M/A/02 Other.lrc', 'M/B/01 Song.lrc', 'V/Film.srt', 'V/Film.en.srt', 'V/Film.pt-br.forced.vtt', 'V/Film 2.srt', 'V/cover.jpg'];
    expect(lyricsSidecar('M/A/01 Song.mp3', sidecars), 'M/A/01 Song.LRC');
    expect(lyricsSidecar('M/A/03 None.mp3', sidecars), isNull);
    expect(subtitleSidecars('V/Film.mkv', sidecars), [
      (rel: 'V/Film.en.srt', language: 'en', forced: false, isDefault: false),
      (rel: 'V/Film.pt-br.forced.vtt', language: 'pt-br', forced: true, isDefault: false),
      (rel: 'V/Film.srt', language: null, forced: false, isDefault: false),
    ]);
  });

  test('an m3u lists library files, relative or absolute, never outside the root', () {
    final text = [
      '#EXTM3U',
      '#EXTINF:8,Artist A - First Song',
      'Music/Artist A/01 First Song.mp3',
      '../Music/B.flac',
      '/home/me/Library/Music/C.mp3',
      '/home/me/Other/D.mp3',
      'file:///home/me/Library/Music/E%20F.mp3',
      'https://example.com/stream.mp3',
      '../../escape.mp3',
      '',
    ].join('\r\n');
    expect(parseM3u(text, 'Lists/Road Trip.m3u8', '/home/me/Library'), [
      'Lists/Music/Artist A/01 First Song.mp3',
      'Music/B.flac',
      'Music/C.mp3',
      'Music/E F.mp3',
    ]);
    expect(parseM3u('Music\\x.mp3\r\nC:\\Users\\Me\\Lib\\y.mp3\r\nc:/users/me/lib/z.mp3', 'p.m3u', 'C:\\Users\\Me\\Lib'), ['Music/x.mp3', 'y.mp3', 'z.mp3']);
  });

  test('stored playlists are checked', () {
    final id = fileId('a.mp3');
    final list = parseLocalPlaylists([
      {
        'Id': id,
        'Name': ' Mix ',
        'trackIds': [id, '../bad'],
        'createdAt': '2026-01-01',
      },
      {'Id': id, 'Name': 'dupe'},
      {'Id': 'x/y', 'Name': 'bad'},
    ]);
    expect(list.map((p) => p.toJson()), [
      {
        'Id': id,
        'Name': 'Mix',
        'trackIds': [id],
        'createdAt': '2026-01-01T00:00:00.000Z',
      },
    ]);
  });

  test('folder keys: from the name, so a moved folder keeps its ids; two of one name stay two', () {
    final a = rootKeys(['/Users/me/Music/Aiben']).first;
    expect(rootKeys(['/Volumes/Drive/Aiben/']).first, a);
    expect(a, matches(RegExp(r'^[0-9a-f]{12}$')));
    final xy = rootKeys(['/a/Music', '/b/Music']);
    expect(xy[0], isNot(xy[1]));
    expect(folderName('C:\\Users\\me\\Music\\'), 'Music');
  });

  test('several folders: each is its own library, named after it, kept apart', () {
    final [ka, kb] = rootKeys(['/Users/me/Aiben', '/Users/me/WhiteGirl']);
    final song = parseProbe({
      'title': 'Song',
      'artists': ['Shared Artist'],
      'album': 'Same Album',
      'audioCodec': 'mp3',
    });
    final cat = buildCatalog(
      files: [
        _f('$ka/Shared Artist/Same Album/01 Song.mp3', song),
        _f('$kb/Shared Artist/Same Album/01 Song.mp3', song),
        _f('$kb/Loose.mp3', null),
        _f('$kb/Film (2020)/Film (2020).mkv', _probe('hevcMkv')),
      ],
      sidecars: [],
      m3u: [],
      playlists: [],
      userData: {},
      art: {},
      roots: [(key: ka, name: 'Aiben'), (key: kb, name: 'WhiteGirl')],
    );
    final q = OfflineQuery(_roundTrip(cat.index));
    final views = _items(q.answer('/UserViews'));
    expect(views.map((v) => [v['Name'], v['CollectionType']]), [
      ['Aiben', 'music'],
      ['WhiteGirl', 'music'],
      ['WhiteGirl', 'movies'],
    ], reason: 'the HEVC film plays here, so its folder gets a movies library');
    final la = views[0]['Id'] as String, lb = views[1]['Id'] as String;
    List<String> songsIn(String lib) =>
        _items(q.answer('/Items', {'ParentId': lib, 'IncludeItemTypes': 'Audio', 'Recursive': true})).map((s) => s['Name'] as String).toList()..sort();
    expect(songsIn(la), ['Song']);
    expect(songsIn(lb), ['Loose', 'Song']);
    final albums = _items(q.answer('/Items', {'IncludeItemTypes': 'MusicAlbum', 'Recursive': true}));
    expect(albums.where((a) => a['Name'] == 'Same Album').length, 2, reason: 'one album in two folders is two, as in two Jellyfin libraries');
    expect(_items(q.answer('/Artists', {'ParentId': la})).map((a) => a['Name']), ['Shared Artist']);
    final loose = _items(q.answer('/Items', {'IncludeItemTypes': 'Audio', 'SearchTerm': 'loose'})).first;
    expect(loose['Album'], 'Unknown Album', reason: "a file at a folder's top is not named after its key");

    final one = buildCatalog(
      files: [_f('$ka/A/B/01 Song.mp3', song)],
      sidecars: [],
      m3u: [],
      playlists: [],
      userData: {},
      art: {},
      roots: [(key: ka, name: 'Aiben')],
    );
    expect(one.index.libraries.map((l) => l['Name']), ['Music'], reason: 'one folder keeps the plain name');
  });

  test('a folder becomes the catalog Offline Mode answers from', () {
    final cat = _build();
    final ids = cat.paths.keys.toList();
    expect(ids.length, 12, reason: 'everything plays here, HEVC and ALAC included');
    final index = _roundTrip(cat.index);
    expect(index.tracks.keys.toList()..sort(), ids..sort(), reason: 'nothing is dropped by the index validation');
    for (final t in index.tracks.values) {
      expect(t.file, matches(RegExp(r'^media/[0-9a-f]{32}\.\w+$')), reason: 'the real path stays out of the catalog');
    }
    final q = OfflineQuery(index);

    expect(_items(q.answer('/Items', {'IncludeItemTypes': 'Audio', 'Recursive': true, 'SortBy': 'SortName'})).map((s) => s['Name']), [
      'Aac Song',
      'Alac Song',
      'Audio Only',
      'First Song',
      'Loose',
      'One',
      'Second Song',
      'Two',
    ]);
    final albums = _items(q.answer('/Items', {'IncludeItemTypes': 'MusicAlbum', 'Recursive': true}));
    expect(albums.map((a) => [a['Name'], a['AlbumArtist'], a['ChildCount']]), [
      ['Album One', 'Artist A', 2],
      ['Hits', 'Various Artists', 2],
      ['Second', 'Artist B', 3],
      ['Untagged Album', 'Untagged Artist', 1],
    ], reason: 'a compilation is one album; untagged files take their folders');
    expect(albums.first['ProductionYear'], 2019);

    expect(_items(q.answer('/Artists')).map((a) => a['Name']).toList()..sort(), [
      'Artist A',
      'Artist A feat. C',
      'Artist B',
      'Untagged Artist',
      'Various Artists',
      'X',
      'Y',
    ]);
    expect(_items(q.answer('/MusicGenres')).map((g) => g['Name']), ['Indie', 'Jazz', 'Rock']);

    final albumOne = albumId('Artist A', 'Album One');
    final tracks = _items(q.answer('/Items', {'ParentId': albumOne}));
    expect(tracks.map((t) => [t['IndexNumber'], t['Name']]), [
      [1, 'First Song'],
      [2, 'Second Song'],
    ]);
    expect(tracks[1]['NormalizationGain'], -6.5);
    final loose = _items(q.answer('/Items', {'IncludeItemTypes': 'Audio', 'SearchTerm': 'loose'})).first;
    expect(loose['IndexNumber'], 3, reason: 'the file name numbers an untagged track');
    expect(loose['Artists'], ['Untagged Artist']);

    expect(_items(q.answer('/UserViews')).map((v) => v['Id']), ['cascade-local-music', 'cascade-local-movies', 'cascade-local-shows']);
    final movies = _items(q.answer('/Items', {'ParentId': 'cascade-local-movies', 'IncludeItemTypes': 'Movie', 'Recursive': true, 'SortBy': 'SortName'}));
    expect(movies.map((m) => [m['Name'], m['ProductionYear']]), [
      ['Test Movie', 2010],
      ['Wide Film', 2021],
    ]);
    expect((movies[0]['MediaStreams'] as List).map((s) => s['Type']), ['Video', 'Audio', 'Subtitle']);

    final show = seriesId('Test Show');
    final eps = _items(q.answer('/Shows/$show/Episodes'));
    expect(eps.map((e) => [e['ParentIndexNumber'], e['IndexNumber'], e['Name']]), [
      [1, 1, 'Episode 1'],
      [1, 2, 'The Second'],
    ]);
    expect(eps.first['SeasonId'], seasonId('Test Show', 1));
    expect(_items(q.answer('/Shows/$show/Seasons')).map((s) => s['Name']), ['Season 1']);
    expect((q.answer('/Users/$localUserId').body as Map)['Id'], localUserId);

    final playlists = _items(q.answer('/Items', {'IncludeItemTypes': 'Playlist', 'Recursive': true}));
    expect(playlists.map((p) => [p['Name'], p['ChildCount']]), [
      ['Road Trip', 2],
    ], reason: 'an m3u entry is matched without case; a missing file is skipped');
    expect(_items(q.answer('/Playlists/${playlists.first['Id']}/Items')).map((t) => t['Name']), ['First Song', 'Aac Song'], reason: "in the playlist's order");

    final firstSong = fileId('Music/Artist A/Album One (2019)/01 First Song.mp3');
    expect(cat.lyrics[firstSong], 'Music/Artist A/Album One (2019)/01 First Song.lrc');
    final film = fileId('Movies/Test Movie (2010)/Test Movie (2010).mkv');
    expect(cat.subs[film], [(index: 2, rel: 'Movies/Test Movie (2010)/Test Movie (2010).en.srt')]);
    expect(index.tracks[film]!.subs!.map((s) => s.toJson()), [
      {'index': 2, 'file': 'subs/$film.2.vtt', 'language': 'en', 'title': 'EN', 'isDefault': false, 'isForced': false},
    ]);
    expect(cat.artSources[albumOne], (rel: 'Music/Artist A/Album One (2019)/cover.jpg', embedded: false));
    expect(cat.artSources[albumId('Various Artists', 'Hits')], (rel: 'Music/Compilation/01 One.mp3', embedded: true));
    expect(cat.artSources[film], (rel: 'Movies/Test Movie (2010)/poster.jpg', embedded: false));
    expect(cat.artSources[show], (rel: 'Shows/Test Show/folder.jpg', embedded: false));
  });

  test('art shows once it is on disk, and user data survives a rescan', () {
    final albumOne = albumId('Artist A', 'Album One');
    final song = fileId('Music/Artist A/Album One (2019)/01 First Song.mp3');
    final now = DateTime.utc(2026, 10, 19, 12);
    final userData = {
      song: applyLocalChange(applyLocalChange(null, {'kind': 'play'}, now), {'kind': 'favorite', 'favorite': true}, now),
      albumOne: <String, Object?>{'IsFavorite': true},
    };
    final index = _roundTrip(_build(art: {albumOne}, userData: userData).index);
    final q = OfflineQuery(index);
    final album = q.answer('/Items/$albumOne').body as Map;
    expect((album['ImageTags'] as Map)['Primary'], 'local');
    expect((album['UserData'] as Map)['IsFavorite'], isTrue);
    final favs = _items(q.answer('/Items', {'IncludeItemTypes': 'Audio', 'Filters': 'IsFavorite'}));
    expect(favs.map((i) => i['Id']), [song]);
    expect(favs.first['AlbumPrimaryImageTag'], 'local');
    final history = _items(q.answer('/Items', {'IncludeItemTypes': 'Audio', 'SortBy': 'DatePlayed', 'SortOrder': 'Descending', 'Filters': 'IsPlayed'}));
    expect(history.map((i) => i['Id']), [song]);

    // The library patches its copy rather than rebuild the whole catalog.
    setLocalUserData(index, albumOne, {'IsFavorite': false});
    setLocalUserData(index, song, applyLocalChange(index.tracks[song]!.item['UserData'] as LocalUserData?, {'kind': 'favorite', 'favorite': false}, now));
    final after = OfflineQuery(index);
    expect(((after.answer('/Items/$albumOne').body as Map)['UserData'] as Map)['IsFavorite'], isFalse);
    expect(_items(after.answer('/Items', {'IncludeItemTypes': 'Audio', 'Filters': 'IsFavorite'})), isEmpty);
    expect((index.tracks[song]!.item['UserData'] as Map)['PlayCount'], 1, reason: 'the rest of its user data stays');
  });

  test('a playlist made in Cascade lists what is still there, in its order', () {
    final a = fileId('Music/Compilation/02 Two.mp3');
    final b = fileId('Music/Compilation/01 One.mp3');
    final gone = fileId('Music/Deleted.mp3');
    const pid = 'c0ffee00c0ffee00c0ffee00c0ffee00';
    final index = _roundTrip(
      _build(
        playlists: [
          LocalPlaylist(id: pid, name: 'Mine', trackIds: [a, gone, b, a], createdAt: _added),
        ],
      ).index,
    );
    expect(_items(OfflineQuery(index).answer('/Playlists/$pid/Items')).map((i) => i['Id']), [a, b, a], reason: 'a track twice stays twice; a missing one drops out');
  });

  test('the same files give the same catalog in any order', () {
    expect(_build(reversed: true).index.json, _build().index.json);
  });
}
