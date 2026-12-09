// Local mode (User Story 7): folders on this computer used as the library,
// with no server. Each folder is its own library. This walks them, reads tags,
// keeps the scan and the person's own favorites, plays and playlists, and
// answers what the screens ask, as the downloads catalog does offline. What
// decides an id and what a file is lives in local_scan.dart, pure. A port of
// desktop/local-library.js.
//
// Layout under appDataDir()/local, as the classic app's:
//   index.json   the last scan (per file: mtime, size, first seen, tags), the
//                sidecars and .m3u playlists found; paths are relative, each
//                starting with its folder's key (rootKeys), checked when read
//   user.json    favorites, plays and positions by item id, and playlists made
//                in Cascade: apart, so a play does not rewrite the whole scan
//   art/<id>.jpg covers, posters and stills, from a picture file or the art
//                embedded in a song, made once and redone when the source changes
//
// The folders are only ever read. Every path handed out is resolved under its
// folder and checked for escape after links are followed.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart';

import 'jellyfin.dart' show JellyfinError;
import 'local_scan.dart';
import 'local_user_data.dart';
import 'local_writes.dart';
import 'log.dart';
import 'offline_index.dart';
import 'offline_query.dart';
import 'offline_video.dart' show isWatchedPosition;
import 'profile.dart';

/// 2: paths start with their folder's key, for several folders.
const _indexVersion = 2;

/// Files read for tags at once. Disks prefer few; network shares like more.
const _parallelReads = 4;

/// A file that takes longer than this to read tags from is listed as unreadable.
const _readTimeout = Duration(seconds: 30);

/// Folders never worth walking into.
const _skipDirs = {'node_modules', r'$RECYCLE.BIN', 'System Volume Information', '@eaDir', '#recycle', 'lost+found'};

/// Deeper than any real library; stops a loop of hard-linked folders.
const _maxDepth = 40;

/// Art is drawn at most this wide, as the downloads' art is fetched.
const _artWidth = 600;

class _Root {
  _Root(this.path, this.key, this.name);
  final String path, key, name;

  /// Resolved with links followed, what every path is checked against; null
  /// while it cannot be opened (a drive not plugged in).
  String? real;
}

class _ScannedFile {
  _ScannedFile(this.mtimeMs, this.size, this.added, this.probe);
  final int mtimeMs, size;
  final String added;
  LocalProbe? probe;

  Map<String, Object?> toJson() => {'mtimeMs': mtimeMs, 'size': size, 'added': added, 'probe': probe?.toJson()};
}

/// A relative path with forward slashes that cannot climb out.
bool isSafeRel(Object? rel) =>
    rel is String &&
    rel.isNotEmpty &&
    rel.length < 4096 &&
    !rel.startsWith('/') &&
    !RegExp(r'^[A-Za-z]:').hasMatch(rel) &&
    !rel.split('/').any((s) => s.isEmpty || s == '.' || s == '..') &&
    !rel.contains(r'\') &&
    !rel.contains('\u0000');

bool _within(String dir, String p) => p == dir || p.startsWith(dir.endsWith(Platform.pathSeparator) ? dir : '$dir${Platform.pathSeparator}');

/// Why a folder cannot be added beside [current], or null when it can: one
/// inside a folder already listed, or holding one, would list files twice.
String? addFolderProblem(String picked, List<String> current) {
  String norm(String p) => File(p).absolute.path.replaceFirst(RegExp(r'[\\/]+$'), '');
  final next = norm(picked);
  for (final p in current.map(norm)) {
    if (p == next) return 'That folder is already in your library.';
    if (_within(p, next)) return 'That folder is inside one already in your library:\n\n$p';
    if (_within(next, p)) return 'That folder holds one already in your library:\n\n$p\n\nRemove that one first to use this instead.';
  }
  return null;
}

/// Text from a file someone made by hand: UTF-8 (with or without BOM, or
/// UTF-16 with one), else Latin-1, close to the Windows-1252 an old .srt or
/// .m3u usually is.
String readText(Uint8List b) {
  if (b.length >= 2 && b[0] == 0xff && b[1] == 0xfe) return String.fromCharCodes(Uint16List.sublistView(Uint8List.fromList(b.sublist(2, 2 + (b.length - 2) ~/ 2 * 2))));
  if (b.length >= 2 && b[0] == 0xfe && b[1] == 0xff) {
    return String.fromCharCodes([for (var i = 2; i + 1 < b.length; i += 2) b[i] << 8 | b[i + 1]]);
  }
  try {
    return utf8.decode(b).replaceFirst('﻿', '');
  } catch (_) {
    // ponytail: Latin-1, not Windows-1252; the two differ only in 0x80 to 0x9F (curly quotes, the euro sign).
    return latin1.decode(b);
  }
}

// Tags --------------------------------------------------------------------------

String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v : null;
double? _sec(Duration? d) => d == null ? null : d.inMilliseconds / 1000;
num? _db(Object? v) => v is List ? replayGainDb(v.firstOrNull) : replayGainDb(v);

/// One file's tags and streams, for probeFromTags; null when nothing could be
/// read. Synchronous file reads, so it runs on a worker isolate.
Map<String, Object?>? readLocalTags(String abs) {
  final out = <String, Object?>{};
  try {
    final m = readAllMetadata(File(abs), getImage: true);
    Map<String, String>? custom;
    switch (m) {
      case Mp3Metadata():
        out
          ..['title'] = m.songName
          ..['artists'] = [?_str(m.leadPerformer) ?? _str(m.bandOrOrchestra) ?? _str(m.originalArtist)]
          ..['albumArtist'] = m.bandOrOrchestra
          ..['album'] = m.album
          ..['track'] = m.trackNumber
          ..['disc'] = m.discNumber
          ..['year'] = m.originalReleaseYear ?? m.year
          ..['genres'] = m.genres
          ..['durationSec'] = _sec(m.duration)
          ..['embeddedArt'] = m.pictures.isNotEmpty
          ..['audioCodec'] = 'mp3';
        custom = m.customMetadata;
        if (_mp3Seconds(abs, m.samplerate) case final sec?) out['durationSec'] = sec;
      case VorbisMetadata():
        out
          ..['title'] = m.title.firstOrNull
          ..['artists'] = m.artist
          ..['albumArtist'] = m.albumArtist.firstOrNull
          ..['album'] = m.album.firstOrNull
          ..['track'] = m.trackNumber.firstOrNull
          ..['disc'] = m.discNumber
          ..['year'] = m.date.firstOrNull?.year
          ..['genres'] = m.genres
          ..['durationSec'] = _sec(m.duration)
          ..['trackGainDb'] = _db(m.replayGainTrackGain)
          ..['albumGainDb'] = _db(m.replayGainAlbumGain)
          ..['embeddedArt'] = m.pictures.isNotEmpty;
      case Mp4Metadata():
        // ponytail: the reader keeps no album artist (aART) for MP4, so an
        // M4A compilation groups by each song's artist.
        out
          ..['title'] = m.title
          ..['artists'] = [?_str(m.artist)]
          ..['album'] = m.album
          ..['track'] = m.trackNumber
          ..['disc'] = m.discNumber
          ..['year'] = m.year?.year
          ..['genres'] = [?_str(m.genre)]
          ..['durationSec'] = _sec(m.duration)
          ..['embeddedArt'] = m.picture != null;
      case ApeMetadata():
        out
          ..['title'] = m.title
          ..['artists'] = [?_str(m.artist)]
          ..['albumArtist'] = m.albumArtist
          ..['album'] = m.album
          ..['track'] = m.trackNumber
          ..['disc'] = m.discNumber
          ..['year'] = m.date?.year
          ..['genres'] = m.genres
          ..['durationSec'] = _sec(m.duration)
          ..['embeddedArt'] = m.pictures.isNotEmpty;
        custom = m.unknowns;
      case RiffMetadata():
        out
          ..['title'] = m.title
          ..['artists'] = [?_str(m.artist)]
          ..['album'] = m.album
          ..['track'] = m.trackNumber
          ..['year'] = m.year?.year
          ..['genres'] = [?_str(m.genre)]
          ..['durationSec'] = _sec(m.duration)
          ..['embeddedArt'] = m.pictures.isNotEmpty
          ..['audioCodec'] = 'pcm';
    }
    if (custom != null) {
      // TXXX values can end in the frame's NUL.
      String? tag(String k) => custom!.entries.where((e) => e.key.toUpperCase() == k).firstOrNull?.value.replaceAll('\u0000', '');
      out['trackGainDb'] = replayGainDb(tag('REPLAYGAIN_TRACK_GAIN'));
      out['albumGainDb'] = replayGainDb(tag('REPLAYGAIN_ALBUM_GAIN'));
    }
  } catch (_) {}
  final ext = extOf(abs);
  if (const {'flac': 'flac', 'opus': 'opus', 'ogg': 'vorbis', 'oga': 'vorbis', 'wv': 'wavpack', 'ape': 'ape', 'aif': 'pcm', 'aiff': 'pcm'}[ext] case final c?) {
    out['audioCodec'] ??= c;
  }
  final streams = const {'mp4', 'm4a', 'm4b', 'm4v', 'mov'}.contains(ext)
      ? _sniffMp4(abs)
      : (const {'mkv', 'mka', 'webm'}.contains(ext) ? _sniffMatroska(abs) : null);
  if (streams != null) out.addAll(streams);
  out.removeWhere((k, v) => v == null || (v is List && v.isEmpty) || (k == 'embeddedArt' && v == false));
  return out.isEmpty ? null : out;
}

/// An MP3's length from its Xing or Info header (LAME writes Info on CBR
/// files, which the tag reader misses and then guesses from a misread
/// bitrate). Null without one.
double? _mp3Seconds(String abs, int? sampleRate) {
  if (sampleRate == null || sampleRate <= 0) return null;
  final f = File(abs).openSync();
  try {
    final head = f.readSync(10);
    var start = 0;
    if (head.length == 10 && String.fromCharCodes(head.sublist(0, 3)) == 'ID3') {
      start = 10 + (head[6] << 21 | head[7] << 14 | head[8] << 7 | head[9]) + ((head[5] & 0x10) != 0 ? 10 : 0);
    }
    f.setPositionSync(start);
    final b = f.readSync(4096);
    // The first frame's header, then its Xing or Info tag a little after it.
    final frame = Iterable<int>.generate(max(0, b.length - 1)).where((i) => b[i] == 0xff && b[i + 1] & 0xe0 == 0xe0).firstOrNull;
    if (frame == null) return null;
    for (var i = frame + 4; i + 12 <= min(b.length, frame + 200); i++) {
      final t = String.fromCharCodes(b.sublist(i, i + 4));
      if ((t != 'Xing' && t != 'Info') || b[i + 7] & 1 == 0) continue;
      final frames = ByteData.sublistView(b).getUint32(i + 8);
      // MPEG-1 has 1152 samples a frame; MPEG-2 and 2.5 (below 32 kHz) 576.
      return frames * (sampleRate >= 32000 ? 1152 : 576) / sampleRate;
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    f.closeSync();
  }
}

/// The first track of each kind in an MP4's moov box: its handler (vide or
/// soun) and sample entry, plus a picture's size. Null when there is no moov.
Map<String, Object?>? _sniffMp4(String abs) {
  final f = File(abs).openSync();
  try {
    final len = f.lengthSync();
    var pos = 0;
    Uint8List? moov;
    while (pos + 8 <= len) {
      f.setPositionSync(pos);
      final h = f.readSync(16);
      if (h.length < 8) break;
      final bd = ByteData.sublistView(h);
      var size = bd.getUint32(0);
      var header = 8;
      if (size == 1 && h.length >= 16) {
        size = bd.getUint64(8);
        header = 16;
      } else if (size == 0) {
        size = len - pos;
      }
      if (size < header) break;
      if (String.fromCharCodes(h.sublist(4, 8)) == 'moov') {
        if (size > 64 << 20) return null;
        f.setPositionSync(pos + header);
        moov = f.readSync(size - header);
        break;
      }
      pos += size;
    }
    if (moov == null) return null;
    final out = <String, Object?>{'hasVideo': false};
    String? handler;
    String at(int i) => i + 4 <= moov!.length ? String.fromCharCodes(moov.sublist(i, i + 4)) : '';
    for (var i = 0; i + 4 <= moov.length; i++) {
      final t = at(i);
      if (t == 'hdlr') {
        handler = at(i + 12);
      } else if (t == 'stsd') {
        final entry = at(i + 16);
        if (handler == 'vide' && out['videoCodec'] == null) {
          out['hasVideo'] = true;
          out['videoCodec'] = entry;
          if (i + 48 <= moov.length) {
            final bd = ByteData.sublistView(moov);
            out['width'] = bd.getUint16(i + 44);
            out['height'] = bd.getUint16(i + 46);
          }
        } else if (handler == 'soun' && out['audioCodec'] == null) {
          out['audioCodec'] = entry;
        }
      }
    }
    return out;
  } catch (_) {
    return null;
  } finally {
    f.closeSync();
  }
}

/// The first video and audio CodecID in a Matroska or WebM file's first
/// megabyte, where the Tracks element sits in what muxers write. Null when
/// neither is found.
Map<String, Object?>? _sniffMatroska(String abs) {
  final f = File(abs).openSync();
  try {
    final b = f.readSync(1 << 20);
    String? video, audio;
    for (var i = 0; i + 4 < b.length && (video == null || audio == null); i++) {
      // CodecID (0x86), a one-byte size, then "V_..." or "A_...".
      if (b[i] != 0x86 || b[i + 1] < 0x81 || b[i + 1] > 0xa0 || b[i + 3] != 0x5f) continue;
      final n = b[i + 1] & 0x7f;
      if (i + 2 + n > b.length) break;
      final id = String.fromCharCodes(b.sublist(i + 2, i + 2 + n));
      if (!RegExp(r'^[VA]_[A-Z0-9/_.-]+$').hasMatch(id)) continue;
      if (id.startsWith('V_')) video ??= id;
      if (id.startsWith('A_')) audio ??= id;
    }
    if (video == null && audio == null) return null;
    return {'hasVideo': video != null, 'videoCodec': video, 'audioCodec': audio};
  } catch (_) {
    return null;
  } finally {
    f.closeSync();
  }
}

/// The front cover embedded in a song, else its first picture.
Uint8List? _embeddedPicture(String abs) {
  try {
    final pics = readMetadata(File(abs), getImage: true).pictures;
    return (pics.where((p) => p.pictureType == PictureType.coverFront).firstOrNull ?? pics.firstOrNull)?.bytes;
  } catch (_) {
    return null;
  }
}

/// A song's tempo tag. ponytail: MP3's TBPM only, the one the tag reader
/// parses; FLAC and MP4 tempos need it to read BPM and tmpo first.
double? _taggedBpm(String abs) {
  try {
    final m = readAllMetadata(File(abs), getImage: false);
    return m is Mp3Metadata ? double.tryParse(m.bpm?.trim() ?? '') : null;
  } catch (_) {
    return null;
  }
}

/// A song's own lyrics in its tags.
String? _taggedLyrics(String abs) {
  try {
    return _str(readMetadata(File(abs)).lyrics);
  } catch (_) {
    return null;
  }
}

/// Every media file and sidecar under one folder, each path starting with
/// the folder's key. Dot-files, the skip list and links leading out of the
/// folder are left alone; a folder reached twice is walked once. Synchronous,
/// on its own isolate: an await per file on the app's isolate waits behind the
/// screens, and took 14 s for 5,000 songs.
_Walk _walkFolder(String path, String key, String realRoot) {
  final media = <({String rel, String abs, int mtimeMs, int size})>[];
  final sidecars = <String>[];
  final seen = <String>{};
  void visit(String dirAbs, String relDir, int depth) {
    if (depth > _maxDepth) return;
    final String real;
    final List<FileSystemEntity> entries;
    try {
      real = Directory(dirAbs).resolveSymbolicLinksSync();
      if (!_within(realRoot, real) || !seen.add(real)) return;
      entries = Directory(dirAbs).listSync(followLinks: false);
    } catch (_) {
      return;
    }
    String nameOf(FileSystemEntity e) => e.path.substring(e.path.lastIndexOf(Platform.pathSeparator) + 1);
    entries.sort((a, b) => nameOf(a).compareTo(nameOf(b)));
    for (final e in entries) {
      final name = nameOf(e);
      if (name.startsWith('.') || _skipDirs.contains(name)) continue;
      final rel = '$relDir/$name';
      if (!isSafeRel(rel)) continue;
      var type = e is Directory ? FileSystemEntityType.directory : (e is File ? FileSystemEntityType.file : null);
      try {
        if (e is Link) {
          // Followed only while it stays inside the folder.
          if (!_within(realRoot, e.resolveSymbolicLinksSync())) continue;
          type = FileSystemEntity.typeSync(e.path);
        }
        if (type == FileSystemEntityType.directory) {
          visit(e.path, rel, depth + 1);
        } else if (type == FileSystemEntityType.file && kindByExtension(rel) != null) {
          final st = File(e.path).statSync();
          media.add((rel: rel, abs: e.path, mtimeMs: st.modified.millisecondsSinceEpoch, size: st.size));
        } else if (type == FileSystemEntityType.file && isSidecar(rel)) {
          sidecars.add(rel);
        }
      } catch (_) {}
    }
  }

  visit(path, key, 0);
  return (media: media, sidecars: sidecars);
}

typedef _Walk = ({List<({String rel, String abs, int mtimeMs, int size})> media, List<String> sidecars});

// Top level, so the closures handed to the isolates capture nothing else.
Future<_Walk> _walkIsolated(String path, String key, String realRoot) => Isolate.run(() => _walkFolder(path, key, realRoot));
Future<Map<String, Object?>?> _readTagsIsolated(String abs) => Isolate.run(() => readLocalTags(abs));
Future<Uint8List?> _pictureIsolated(String abs) => Isolate.run(() => _embeddedPicture(abs));
Future<String?> _lyricsIsolated(String abs) => Isolate.run(() => _taggedLyrics(abs));
Future<double?> _bpmIsolated(String abs) => Isolate.run(() => _taggedBpm(abs));

/// A picture at most [_artWidth] wide: PNG when it had to shrink, else as it was.
Future<Uint8List> _shrink(Uint8List bytes) async {
  try {
    final probe = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(bytes));
    final wide = probe.width > _artWidth;
    probe.dispose();
    if (!wide) return bytes;
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: _artWidth);
    final frame = await codec.getNextFrame();
    final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    return png?.buffer.asUint8List() ?? bytes;
  } catch (_) {
    return bytes;
  }
}

// The library ---------------------------------------------------------------------

class LocalLibrary extends ChangeNotifier {
  /// [dir] and [readTags] stand in for appDataDir()/local and the isolate read
  /// in tests; [shrinkArt] for the dart:ui resize.
  LocalLibrary({Directory? dir, Future<Map<String, Object?>?> Function(String abs)? readTags, Future<Uint8List> Function(Uint8List)? shrinkArt})
    : _dirOverride = dir,
      _readTags = readTags ?? _readTagsIsolated,
      _shrinkArt = shrinkArt ?? _shrink;
  final Directory? _dirOverride;
  final Future<Map<String, Object?>?> Function(String abs) _readTags;
  final Future<Uint8List> Function(Uint8List) _shrinkArt;
  late Directory _dir;
  bool _loaded = false;

  List<_Root> _roots = [];
  Map<String, _ScannedFile> _files = {};
  List<String> _sidecars = [];
  List<({String rel, List<String> entries})> _m3u = [];

  /// Art on disk by item id, and the source each was made from.
  final Set<String> _art = {};
  Map<String, String> _artKeys = {};
  Map<String, LocalUserData> _userData = {};
  List<LocalPlaylist> _playlists = [];

  LocalCatalog? catalog;
  LocalQuery? _query;

  /// Bumped when a build comes out different, so caches of the last one go.
  int version = 0;
  String _signature = '';

  /// Bumped when the folders change, so a scan of the old ones stops.
  int _generation = 0;
  Future<void>? _scanning;
  int _scanningGen = -1;
  ({int done, int total}) progress = (done: 0, total: 0);
  String? lastScan;
  Timer? _userSave;

  bool get scanning => _scanning != null;
  List<({String path, String name, bool missing})> get roots => [for (final r in _roots) (path: r.path, name: r.name, missing: r.real == null)];
  ({int songs, int movies, int episodes}) get counts {
    int count(String type) => catalog?.index.tracks.values.where((t) => t.item['Type'] == type).length ?? 0;
    return (songs: count('Audio'), movies: count('Movie'), episodes: count('Episode'));
  }

  // On disk --------------------------------------------------------------------

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    _dir = _dirOverride ?? Directory('${(await appDataDir()).path}${Platform.pathSeparator}local');
    final artDir = Directory('${_dir.path}/art');
    await artDir.create(recursive: true);
    try {
      _readIndex(jsonDecode(await File('${_dir.path}/index.json').readAsString()));
    } catch (_) {}
    try {
      final user = jsonDecode(await File('${_dir.path}/user.json').readAsString());
      _userData = parseUserData(user is Map ? user['userData'] : null);
      _playlists = parseLocalPlaylists(user is Map ? user['playlists'] : null);
    } catch (_) {}
    for (final f in artDir.listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (name.endsWith('.partial')) {
        f.deleteSync();
      } else if (RegExp(r'^[A-Za-z0-9]{1,64}\.jpg$').hasMatch(name)) {
        _art.add(name.substring(0, name.length - 4));
      }
    }
    _artKeys.removeWhere((id, _) => !_art.contains(id));
  }

  /// The stored scan, checked: anything can be in a file.
  void _readIndex(Object? raw) {
    if (raw is! Map || raw['version'] != _indexVersion) return;
    if (raw['files'] case final Map files) {
      for (final MapEntry(:key, :value) in files.entries) {
        if (!isSafeRel(key) || value is! Map) continue;
        final added = value['added'] is String ? DateTime.tryParse(value['added'] as String) : null;
        if (value['mtimeMs'] is! num || value['size'] is! num || added == null) continue;
        _files[key as String] = _ScannedFile(
          (value['mtimeMs'] as num).round(),
          (value['size'] as num).round(),
          added.toUtc().toIso8601String(),
          parseProbe(value['probe']),
        );
      }
    }
    if (raw['sidecars'] case final List s) _sidecars = s.where(isSafeRel).cast<String>().toList();
    if (raw['m3u'] case final List m) {
      _m3u = [
        for (final p in m)
          if (p is Map && isSafeRel(p['rel']) && p['entries'] is List) (rel: p['rel'] as String, entries: (p['entries'] as List).where(isSafeRel).cast<String>().toList()),
      ];
    }
    if (raw['art'] case final Map a) {
      _artKeys = {
        for (final MapEntry(:key, :value) in a.entries)
          if (isSafeId(key) && value is String) key as String: value,
      };
    }
  }

  Future<void> _writeAtomic(String name, Object value) async {
    final tmp = File('${_dir.path}/$name.tmp');
    await tmp.writeAsString(jsonEncode(value));
    await tmp.rename('${_dir.path}/$name');
  }

  Future<void> _saveScan() => _writeAtomic('index.json', {
    'version': _indexVersion,
    'roots': [for (final r in _roots) r.path],
    'files': {for (final MapEntry(:key, :value) in _files.entries) key: value.toJson()},
    'sidecars': _sidecars,
    'm3u': [for (final p in _m3u) {'rel': p.rel, 'entries': p.entries}],
    'art': _artKeys,
  });

  Future<void> _saveUser() async {
    _userSave?.cancel();
    _userSave = null;
    if (!_loaded) return;
    await _writeAtomic('user.json', {
      'version': _indexVersion,
      'userData': _userData,
      'playlists': [for (final p in _playlists) p.toJson()],
    });
  }

  /// Writes what is waiting to be saved, at quit.
  Future<void> flush() async {
    if (_userSave != null) await _saveUser();
  }

  // Paths ----------------------------------------------------------------------

  /// The file a relative path names, resolved, or null if it is outside its
  /// folder by any route (a link swapped in since the scan included).
  String? _resolve(String rel) {
    if (!isSafeRel(rel)) return null;
    final i = rel.indexOf('/');
    final r = i > 0 ? _roots.where((x) => x.key == rel.substring(0, i)).firstOrNull : null;
    final realRoot = r?.real;
    if (r == null || realRoot == null) return null;
    final abs = [r.path, ...rel.substring(i + 1).split('/')].join(Platform.pathSeparator);
    try {
      final real = File(abs).resolveSymbolicLinksSync();
      return _within(realRoot, real) ? real : null;
    } catch (_) {
      return null;
    }
  }

  void _setRoots(List<String> paths) {
    _generation++;
    final keys = rootKeys(paths);
    _roots = [for (final (i, p) in paths.indexed) _Root(p, keys[i], folderName(p))];
    for (final r in _roots) {
      try {
        r.real = Directory(r.path).resolveSymbolicLinksSync();
      } catch (_) {}
    }
  }

  // Starting -------------------------------------------------------------------

  /// Opens the library on [paths] (the store's localLibraryRoots) and scans
  /// it. What the last scan found in a folder no longer listed goes; the rest
  /// is kept, so adding a folder reads only the new one. Favorites and
  /// playlists stay: an id is a folder's key and a path inside it.
  Future<void> start(List<String> paths) async {
    await _load();
    if (!listEquals(paths, [for (final r in _roots) r.path])) {
      _setRoots(paths);
      final keys = {for (final r in _roots) r.key};
      bool keep(String rel) => keys.contains(rel.split('/').first);
      _files.removeWhere((rel, _) => !keep(rel));
      _sidecars = _sidecars.where(keep).toList();
      _m3u = _m3u.where((p) => keep(p.rel)).toList();
      catalog = null;
    }
    if (catalog == null) _setCatalog(_build());
    notifyListeners();
    if (_roots.isNotEmpty) unawaited(scan());
  }

  /// Leaves Local mode: stops a scan, saves what is waiting.
  Future<void> stop() async {
    _generation++;
    await flush();
  }

  // Scanning -------------------------------------------------------------------

  /// Runs a scan, unless one of these folders is running: then that one is the
  /// answer. One of folders since replaced finishes (it stops early) first.
  Future<void> scan() {
    if (_scanning case final s? when _scanningGen == _generation) return s;
    final prev = _scanning;
    _scanningGen = _generation;
    late final Future<void> run;
    run = () async {
      if (prev != null) await prev;
      try {
        await _runScan();
      } catch (e) {
        log('local library scan failed: $e');
      }
      if (identical(_scanning, run)) _scanning = null;
      notifyListeners();
    }();
    _scanning = run;
    return run;
  }

  Future<void> _runScan() async {
    final gen = _generation;
    if (_roots.isEmpty) return;
    final sw = Stopwatch()..start();
    progress = (done: 0, total: 0);
    notifyListeners();
    final media = <({String rel, String abs, int mtimeMs, int size})>[];
    final sidecars = <String>[];
    // A folder that cannot be opened keeps what the last scan found in it.
    final kept = <String>{};
    for (final r in _roots) {
      try {
        r.real = await Directory(r.path).resolveSymbolicLinks();
      } catch (_) {
        r.real = null;
      }
      if (r.real == null) {
        kept.add(r.key);
        continue;
      }
      final found = await _walkIsolated(r.path, r.key, r.real!);
      if (gen != _generation) return;
      media.addAll(found.media);
      sidecars.addAll(found.sidecars);
    }
    String keyOf(String rel) => rel.split('/').first;

    // Only what changed is read again: same mtime and size means same tags.
    final files = {
      for (final MapEntry(:key, :value) in _files.entries)
        if (kept.contains(keyOf(key))) key: value,
    };
    sidecars.addAll(_sidecars.where((rel) => kept.contains(keyOf(rel))));
    final toRead = <({String rel, String abs})>[];
    final now = DateTime.now().toUtc();
    for (final m in media) {
      final old = _files[m.rel];
      if (old != null && old.mtimeMs == m.mtimeMs && old.size == m.size) {
        files[m.rel] = old;
      } else {
        // Dart reads no birth time, so a new file's first sighting is its mtime, never later than now.
        final first = old?.added ?? DateTime.fromMillisecondsSinceEpoch(min(now.millisecondsSinceEpoch, m.mtimeMs), isUtc: true).toIso8601String();
        files[m.rel] = _ScannedFile(m.mtimeMs, m.size, first, null);
        toRead.add((rel: m.rel, abs: m.abs));
      }
    }
    final walked = sw.elapsedMilliseconds;
    progress = (done: 0, total: toRead.length);
    notifyListeners();
    var lastNotify = DateTime.now();
    final queue = [...toRead];
    await Future.wait([
      for (var w = 0; w < _parallelReads; w++)
        () async {
          while (queue.isNotEmpty && gen == _generation) {
            final m = queue.removeAt(0);
            Map<String, Object?>? tags;
            try {
              tags = await _readTags(m.abs).timeout(_readTimeout);
            } catch (_) {}
            files[m.rel]!.probe = probeFromTags(tags);
            progress = (done: progress.done + 1, total: progress.total);
            if (DateTime.now().difference(lastNotify).inMilliseconds >= 250) {
              lastNotify = DateTime.now();
              notifyListeners();
            }
          }
        }(),
    ]);
    if (gen != _generation) return;

    final m3u = _m3u.where((p) => kept.contains(keyOf(p.rel))).toList();
    for (final rel in sidecars.where((r) => RegExp(r'\.m3u8?$', caseSensitive: false).hasMatch(r) && !kept.contains(keyOf(r)))) {
      final abs = _resolve(rel);
      final r = _roots.where((x) => x.key == keyOf(rel)).firstOrNull;
      if (abs == null || r == null) continue;
      try {
        final f = File(abs);
        if (await f.length() > 4 << 20) continue;
        // Read inside its own folder, then given the folder's key.
        final entries = parseM3u(readText(await f.readAsBytes()), rel.substring(r.key.length + 1), r.path);
        m3u.add((rel: rel, entries: [for (final e in entries) '${r.key}/$e']));
      } catch (_) {}
    }
    if (gen != _generation) return;
    _files = files;
    _sidecars = sidecars;
    _m3u = m3u;
    lastScan = DateTime.now().toUtc().toIso8601String();
    final read = sw.elapsedMilliseconds;
    await _rebuild(gen);
    final built = sw.elapsedMilliseconds;
    await _saveScan();
    log(
      'local scan: ${files.length} files, ${toRead.length} read, ${kept.length} of ${_roots.length} folders not found; walk ${walked}ms, read ${read - walked}ms, catalog ${built - read}ms, save ${sw.elapsedMilliseconds - built}ms',
    );
  }

  // The catalog ------------------------------------------------------------------

  LocalCatalog _build() => buildCatalog(
    files: [for (final MapEntry(:key, :value) in _files.entries) (rel: key, size: value.size, added: value.added, probe: value.probe)],
    sidecars: _sidecars,
    m3u: _m3u,
    playlists: _playlists,
    userData: _userData,
    art: _art,
    roots: [for (final r in _roots) (key: r.key, name: r.name)],
  );

  /// Builds the catalog, makes the art it is missing, and builds it again with
  /// that art if any was made.
  Future<void> _rebuild(int gen) async {
    _setCatalog(_build());
    if (await _makeArt(gen) && gen == _generation) _setCatalog(_build());
  }

  void _setCatalog(LocalCatalog next) {
    catalog = next;
    _query = LocalQuery(next.index);
    final sig = next.index.json;
    if (sig != _signature) {
      _signature = sig;
      version++;
    }
    notifyListeners();
  }

  /// Art for every item that has a source and no up-to-date picture, and none
  /// for items that have lost theirs. True when anything changed.
  Future<bool> _makeArt(int gen) async {
    final sources = catalog!.artSources;
    var changed = false;
    for (final id in [..._art]) {
      if (sources.containsKey(id)) continue;
      final f = File('${_dir.path}/art/$id.jpg');
      if (f.existsSync()) f.deleteSync();
      _art.remove(id);
      _artKeys.remove(id);
      changed = true;
    }
    for (final MapEntry(key: id, value: source) in sources.entries) {
      if (gen != _generation) return changed;
      if (!isSafeId(id)) continue;
      final abs = _resolve(source.rel);
      if (abs == null) continue;
      final String key;
      try {
        key = '${source.embedded ? 'embedded' : 'file'}:${source.rel}:${(await File(abs).stat()).modified.millisecondsSinceEpoch}';
      } catch (_) {
        continue;
      }
      if (_art.contains(id) && _artKeys[id] == key) continue;
      Uint8List? bytes;
      try {
        if (source.embedded) {
          bytes = await _pictureIsolated(abs);
        } else if (await File(abs).length() <= 30 << 20) {
          bytes = await File(abs).readAsBytes();
        }
      } catch (_) {}
      if (gen != _generation) return changed;
      if (bytes == null || bytes.isEmpty) continue;
      final partial = File('${_dir.path}/art/$id.partial');
      try {
        await partial.writeAsBytes(await _shrinkArt(bytes));
        await partial.rename('${_dir.path}/art/$id.jpg');
        _art.add(id);
        _artKeys[id] = key;
        changed = true;
      } catch (_) {
        if (partial.existsSync()) partial.deleteSync();
      }
    }
    return changed;
  }

  // What the screens read ------------------------------------------------------------

  /// What a GET to the server would answer, from the catalog.
  OfflineAnswer answer(String path, Map<String, Object?> query) =>
      _query?.answer(path, query) ?? (status: 503, body: null, unknownRoute: false);

  /// The file to play for an item.
  String? fileOf(String id) {
    final rel = catalog?.paths[id];
    return rel == null ? null : _resolve(rel);
  }

  /// An item's picture, made from the folder.
  String? artOf(String id) => _loaded && _art.contains(id) ? '${_dir.path}/art/$id.jpg' : null;

  /// A video's subtitle files beside it, with what the catalog says of each.
  /// mpv reads SRT, VTT and ASS as they are, so nothing is converted.
  List<({String path, String? title, String? language, bool forced})> subtitlesOf(String id) {
    final cat = catalog;
    if (cat == null) return const [];
    final about = {for (final s in cat.index.tracks[id]?.subs ?? const <OfflineSubtitle>[]) s.index: s};
    return [
      for (final s in cat.subs[id] ?? const <({int index, String rel})>[])
        if (_resolve(s.rel) case final p?) (path: p, title: about[s.index]?.title, language: about[s.index]?.language, forced: about[s.index]?.isForced == true),
    ];
  }

  /// A song's tempo from its tags, for the vinyl record.
  Future<double?> bpmFor(String id) async {
    final cat = catalog;
    if (cat == null || !isSafeId(id) || cat.paths[id] == null) return null;
    final abs = _resolve(cat.paths[id]!);
    return abs == null ? null : _bpmIsolated(abs);
  }

  /// A song's own lyrics: the .lrc beside it, else the ones in its tags.
  Future<({String text, bool synced})?> lyricsFor(String id) async {
    final cat = catalog;
    if (cat == null || !isSafeId(id) || cat.paths[id] == null) return null;
    ({String text, bool synced}) of(String raw) {
      final text = raw.replaceAll(RegExp(r'\r\n?'), '\n');
      return (text: text, synced: RegExp(r'^\[\d+:\d+(?:\.\d+)?\]', multiLine: true).hasMatch(text));
    }

    if (cat.lyrics[id] case final rel?) {
      if (_resolve(rel) case final abs?) {
        try {
          final text = readText(await File(abs).readAsBytes());
          if (text.trim().isNotEmpty) return of(text);
        } catch (_) {}
      }
    }
    final abs = _resolve(cat.paths[id]!);
    if (abs == null) return null;
    // ponytail: unsynced tag lyrics only; the reader does not parse SYLT.
    final text = await _lyricsIsolated(abs);
    return text == null ? null : of(text);
  }

  // What the person does --------------------------------------------------------------

  /// A favorite, a play, a position or a played mark. Answers the item's user
  /// data as kept.
  LocalUserData? change(String itemId, LocalChange raw) {
    final c = parseLocalChange(raw);
    final cat = catalog;
    if (cat == null || !isSafeId(itemId) || c == null) return null;
    final ud = applyLocalChange(_userData[itemId], c, DateTime.now());
    _userData[itemId] = ud;
    setLocalUserData(cat.index, itemId, ud);
    _userSave ??= Timer(const Duration(milliseconds: 500), () => _saveUser().catchError((_) {}));
    notifyListeners();
    return ud;
  }

  /// A playlist write the screens sent the server (local_writes.dart), on the
  /// playlists made in Cascade. One from an .m3u is the file's: Cascade never
  /// writes into the folder. The new playlist's id when one was made.
  Future<({bool ok, String? id})> playlistOp(LocalPlaylistOp op) async {
    if (catalog == null) return (ok: false, id: null);
    List<String> ids(List<String> v) => v.where(isSafeId).take(maxPlaylistEntries).toList();
    String clip(String s) => s.trim().substring(0, min(s.trim().length, 200));
    String id;
    if (op case CreatePlaylist(:final name, ids: final add)) {
      if (clip(name).isEmpty) return (ok: false, id: null);
      final r = Random.secure();
      id = [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
      _playlists.add(LocalPlaylist(id: id, name: clip(name), trackIds: ids(add), createdAt: DateTime.now().toUtc().toIso8601String()));
    } else {
      final target = switch (op) {
        AddToPlaylist(:final id) || RemoveFromPlaylist(:final id) || MoveInPlaylist(:final id) || SetPlaylist(:final id) || DeletePlaylist(:final id) => id,
        CreatePlaylist() => '',
      };
      final p = _playlists.where((x) => x.id == target).firstOrNull;
      if (p == null) return (ok: false, id: null);
      id = p.id;
      if (op is DeletePlaylist) {
        _playlists.remove(p);
      } else {
        p.trackIds = ids(applyPlaylistOp(p.trackIds, op, maxPlaylistEntries));
        if (op case SetPlaylist(:final name?) when clip(name).isNotEmpty) p.name = clip(name);
      }
    }
    await _saveUser();
    _setCatalog(_build());
    return (ok: true, id: id);
  }

  /// Whether an id is a playlist made in Cascade (and so can be changed).
  bool ownsPlaylist(String id) => _playlists.any((p) => p.id == id);

  /// What the screens send a server, done here instead (Jellyfin.write): the
  /// playlists made in Cascade, favorites and played marks, where a video
  /// stopped, and a library refresh as a rescan. Playback reports have nobody
  /// to go to; a play is kept when it starts (Library.offlinePlay). Anything
  /// else is refused, as Offline Mode refuses it.
  Future<Object?> write(String method, String path, Object? body, Map<String, Object?> query) async {
    final m = method.toUpperCase();
    final seg = [for (final s in Uri.parse(path).pathSegments) if (s.isNotEmpty) s];
    final route = seg.map((s) => s.toLowerCase()).join('/');
    if (playlistOpFor(m, path, body, query, ownsPlaylist) case final op?) {
      final r = await playlistOp(op);
      if (!r.ok) throw JellyfinError('Cascade could not change that playlist.');
      return op is CreatePlaylist ? {'Id': r.id} : null;
    }
    if (seg.length == 2 && (route.startsWith('userfavoriteitems/') || route.startsWith('userplayeditems/')) && (m == 'POST' || m == 'DELETE')) {
      final on = m == 'POST';
      final ud = change(seg[1], route.startsWith('userfavoriteitems/') ? {'kind': 'favorite', 'favorite': on} : {'kind': 'played', 'played': on});
      if (ud == null) throw JellyfinError('That is not in your library.', 404);
      return ud;
    }
    if (m == 'POST' && route == 'sessions/playing/stopped' && body is Map && body['ItemId'] is String) {
      // A video stopped: played when it was watched to the end, as the server
      // would mark it, else where it stopped. A song keeps no position.
      final id = body['ItemId'] as String;
      final item = catalog?.index.tracks[id]?.item;
      final ticks = body['PositionTicks'];
      if (item != null && item['MediaType'] == 'Video' && ticks is num && ticks > 0) {
        change(id, isWatchedPosition(ticks, item['RunTimeTicks'] as num?) ? {'kind': 'played', 'played': true} : {'kind': 'position', 'ticks': ticks});
      }
      return null;
    }
    if (route.startsWith('sessions/') || route.startsWith('livestreams/') || route == 'videos/activeencodings') return null;
    if (m == 'POST' && route == 'library/refresh') {
      unawaited(scan());
      return null;
    }
    throw JellyfinError('Not available in Local mode');
  }
}
