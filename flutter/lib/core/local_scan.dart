// Local mode's rules (docs/local-mode-plan.md), a port of
// desktop/src/core/local-scan.ts: a folder on this computer read as a library.
// Pure, so what decides an id and whether a file is a song, a movie or an
// episode is tested here; local_library.dart walks the folders, reads the tags
// and owns the files.
//
// The output is the Offline Mode catalog (offline_index.dart), the same value a
// download builds, so offline_query.dart answers every screen from it
// unchanged. Each file's catalog path is a made-up "media/<id>.<ext>"; the real
// path is in LocalCatalog.paths.
//
// Ids hash exactly as the classic app's do, so favorites, plays and playlists
// carry over between the two apps. Unlike the classic app nothing is left out
// as unplayable: mpv plays what Chromium cannot, so `playability` is not here.
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'jellyfin.dart' show Item;
import 'local_user_data.dart';
import 'offline_index.dart';
import 'unicode_nfc.dart';

// Ids -------------------------------------------------------------------------

/// Names compare without case, outer space or doubled spaces, in one Unicode
/// form (macOS hands back file names decomposed).
String normName(String s) => nfc(s).trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// A path relative to the library root, with forward slashes, in NFC.
String normRel(String rel) => nfc(rel).replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');

/// 32 hex characters, which isSafeId accepts and Jellyfin's own ids look like.
/// [kind] keeps an artist and a genre of the same name apart.
String _hashId(String kind, String seed) => sha1.convert(utf8.encode('$kind:$seed')).toString().substring(0, 32);

// ponytail: an id is the file's path, so moving or renaming a file loses its
// plays and favorites. Key on an audio fingerprint if that bites.
String fileId(String rel) => _hashId('file', normRel(rel));
// [scope] is the folder's key (rootKeys) in a library of several folders, so an
// album or show in two folders is two, as in two Jellyfin libraries.
String _scoped(String seed, String scope) => scope.isNotEmpty ? '$seed\u0000$scope' : seed;
String albumId(String albumArtist, String album, [String scope = '']) => _hashId('album', _scoped('${normName(albumArtist)}\u0000${normName(album)}', scope));
String artistId(String name) => _hashId('artist', normName(name));
String genreId(String name) => _hashId('genre', normName(name));
String seriesId(String name, [String scope = '']) => _hashId('series', _scoped(normName(name), scope));
String seasonId(String series, int season, [String scope = '']) => _hashId('season', _scoped('${normName(series)}\u0000$season', scope));
String playlistFileId(String rel) => _hashId('m3u', normRel(rel));

/// The library views Local mode lists, each only while it holds something.
const localLibraries = {
  'music': {'Id': 'cascade-local-music', 'Name': 'Music', 'CollectionType': 'music'},
  'movies': {'Id': 'cascade-local-movies', 'Name': 'Movies', 'CollectionType': 'movies'},
  'tvshows': {'Id': 'cascade-local-shows', 'Name': 'TV Shows', 'CollectionType': 'tvshows'},
};

/// A folder's name as the person sees it: the last part of its path.
String folderName(String p) {
  final last = p.replaceFirst(RegExp(r'[\\/]+$'), '').split(RegExp(r'[\\/]')).last;
  return last.isEmpty ? p : last;
}

// ponytail: a folder's key is its name, so a folder moved or remounted keeps
// its ids, and a renamed one loses them, as a renamed file does. Two folders of
// one name fall back to their whole paths.
/// Each folder's key: the first part of its files' paths in the scan, and what
/// keeps their ids and libraries apart. 12 hex characters.
List<String> rootKeys(List<String> paths) {
  final used = <String>{};
  return [
    for (final p in paths)
      () {
        var key = _hashId('root', normName(folderName(p))).substring(0, 12);
        if (used.contains(key)) key = _hashId('root', nfc(p)).substring(0, 12);
        used.add(key);
        return key;
      }(),
  ];
}

/// One folder of a library of several: its key and its name.
typedef LocalRoot = ({String key, String name});

// What a file is ----------------------------------------------------------------

const _audioExts = {'mp3', 'flac', 'm4a', 'm4b', 'aac', 'ogg', 'oga', 'opus', 'wav', 'wma', 'aif', 'aiff', 'ape', 'wv', 'dsf', 'dff', 'mpc', 'alac'};
const _videoExts = {'avi', 'ts', 'm2ts', 'mts', 'mpg', 'mpeg', 'wmv', 'ogv', 'flv', '3gp'};

/// A container that holds music or film: the file's own streams decide.
const _ambiguousExts = {'mp4', 'm4v', 'webm', 'mkv', 'mka', 'mov'};

/// What an ambiguous container is taken for when its streams could not be read.
const _ambiguousDefault = {'mp4': 'video', 'm4v': 'video', 'webm': 'video', 'mkv': 'video', 'mka': 'audio', 'mov': 'video'};

String extOf(String rel) {
  final name = rel.substring(rel.lastIndexOf('/') + 1);
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(dot + 1).toLowerCase() : '';
}

String _baseOf(String rel) {
  final name = rel.substring(rel.lastIndexOf('/') + 1);
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

String _dirOf(String rel) {
  final i = rel.lastIndexOf('/');
  return i < 0 ? '' : rel.substring(0, i);
}

/// Whether the scanner should read a file as media, and what its extension
/// alone says it is: 'audio', 'video', 'ambiguous' or null.
String? kindByExtension(String rel) {
  final ext = extOf(rel);
  if (_audioExts.contains(ext)) return 'audio';
  if (_videoExts.contains(ext)) return 'video';
  if (_ambiguousExts.contains(ext)) return 'ambiguous';
  return null;
}

/// Subtitle files mpv reads beside a video. The classic app takes .srt and .vtt
/// only, since Chromium reads nothing else.
const _subtitleExts = ['srt', 'vtt', 'ass', 'ssa'];

/// Files the scanner keeps beside the media: lyrics, subtitles, art, playlists.
bool isSidecar(String rel) => const ['lrc', 'elrc', ..._subtitleExts, 'jpg', 'jpeg', 'png', 'webp', 'm3u', 'm3u8'].contains(extOf(rel));

/// Song or film ('audio' or 'video'), from the extension, then the file's own
/// streams.
String? classify(String rel, LocalProbe? probe) {
  final byExt = kindByExtension(rel);
  if (byExt != 'ambiguous') return byExt;
  if (probe?.hasVideo != null) return probe!.hasVideo! ? 'video' : 'audio';
  return _ambiguousDefault[extOf(rel)];
}

// What the tag reader found ------------------------------------------------------

/// One file's tags and streams. Kept in the scan cache, so read back through
/// parseProbe, never trusted.
class LocalProbe {
  LocalProbe();
  String? title, albumArtist, album, videoCodec, audioCodec;
  List<String>? artists, genres;
  num? track, disc, year, durationSec, trackGainDb, albumGainDb, width, height, channels;
  bool? hasVideo;

  /// A picture is embedded, so an album with no cover file can use it.
  bool? embeddedArt;

  Map<String, Object?> toJson() => {
    'title': ?title,
    'artists': ?artists,
    'albumArtist': ?albumArtist,
    'album': ?album,
    'track': ?track,
    'disc': ?disc,
    'year': ?year,
    'genres': ?genres,
    'durationSec': ?durationSec,
    'trackGainDb': ?trackGainDb,
    'albumGainDb': ?albumGainDb,
    'hasVideo': ?hasVideo,
    'videoCodec': ?videoCodec,
    'audioCodec': ?audioCodec,
    'width': ?width,
    'height': ?height,
    'channels': ?channels,
    if (embeddedArt == true) 'embeddedArt': true,
  };
}

bool _finite(Object? v) => v is num && v.isFinite;

String? _cleanText(Object? v, [int max = 500]) {
  if (v is! String) return null;
  final s = v.replaceAll(RegExp(r'[\u0000-\u001f]'), ' ').trim();
  if (s.isEmpty) return null;
  return s.length > max ? s.substring(0, max) : s;
}

List<String>? _cleanList(Object? v) {
  if (v is! List) return null;
  final out = <String>[];
  for (final x in v) {
    final s = _cleanText(x);
    if (s != null && !out.any((o) => normName(o) == normName(s))) out.add(s);
    if (out.length >= 50) break;
  }
  return out.isEmpty ? null : out;
}

/// A stored probe, checked field by field.
LocalProbe? parseProbe(Object? raw) {
  if (raw is! Map) return null;
  final p = LocalProbe()
    ..title = _cleanText(raw['title'])
    ..albumArtist = _cleanText(raw['albumArtist'])
    ..album = _cleanText(raw['album'])
    ..videoCodec = _cleanText(raw['videoCodec'])
    ..audioCodec = _cleanText(raw['audioCodec'])
    ..artists = _cleanList(raw['artists'])
    ..genres = _cleanList(raw['genres']);
  num? n(String k) => _finite(raw[k]) ? raw[k] as num : null;
  p
    ..track = n('track')
    ..disc = n('disc')
    ..year = n('year')
    ..durationSec = n('durationSec')
    ..trackGainDb = n('trackGainDb')
    ..albumGainDb = n('albumGainDb')
    ..width = n('width')
    ..height = n('height')
    ..channels = n('channels')
    ..hasVideo = raw['hasVideo'] is bool ? raw['hasVideo'] as bool : null
    ..embeddedArt = raw['embeddedArt'] == true ? true : null;
  return p;
}

/// Jellyfin's name for a codec, from what a tag reader or mpv calls it:
/// Matroska codec ids (V_MPEG4/ISO/AVC), MP4 sample entries (avc1, hvc1, mp4a),
/// display names (MPEG-4/AAC, MPEG 1 Layer 3) or ffmpeg's names (h264, hevc).
/// Null when it is not one Cascade knows.
String? codecName(Object? raw) {
  if (raw is! String) return null;
  final s = raw.trim().toLowerCase().replaceAll(RegExp(r'^<|>$'), '');
  if (s.isEmpty) return null;
  const table = [
    (r'^(avc[1-4]|h\.?264|v_mpeg4/iso/avc|mpeg4/iso/avc)', 'h264'),
    (r'^(hvc1|hev1|h\.?265|hevc|v_mpegh/iso/hevc|mpegh/iso/hevc)', 'hevc'),
    (r'^(vp08|v_vp8|vp8)', 'vp8'),
    (r'^(vp09|v_vp9|vp9)', 'vp9'),
    (r'^(av01|v_av1|av1)', 'av1'),
    (r'^(v_mpeg2|mp2v|mpeg-?2 video|mpeg2video)', 'mpeg2video'),
    (r'^(mp4v|v_mpeg4/iso/(asp|sp|ap)|xvid|divx)', 'mpeg4'),
    (r'^(wvc1|v_ms/vfw/wvc1|vc-?1)', 'vc1'),
    (r'^(v_theora|theora)', 'theora'),
    (r'^(a_aac|mp4a|mpeg-4/aac|aac)', 'aac'),
    (r'^(a_mpeg/l3|\.mp3|mpeg [12](\.5)? layer 3|mp3)', 'mp3'),
    (r'^(a_mpeg/l2|mpeg [12] layer 2|mp2)', 'mp2'),
    (r'^(a_flac|flac)', 'flac'),
    (r'^(a_opus|opus)', 'opus'),
    (r'^(a_vorbis|vorbis)', 'vorbis'),
    (r'^(a_eac3|ec-3|e-ac-?3|eac3)', 'eac3'),
    (r'^(a_ac3|ac-3|ac3)', 'ac3'),
    (r'^(a_dts|dts)', 'dts'),
    (r'^(a_truehd|mlpa|truehd)', 'truehd'),
    (r'^(alac)', 'alac'),
    (r'^(a_pcm|pcm|lpcm|sowt|twos|ipcm)', 'pcm'),
    (r'^(wma|windows media audio)', 'wma'),
  ];
  for (final (re, name) in table) {
    if (RegExp(re).hasMatch(s)) return name;
  }
  return null;
}

/// A ReplayGain value as tags write it ("-6.50 dB"), in dB.
num? replayGainDb(Object? v) {
  if (v is num) return v.isFinite ? v : null;
  if (v is! String) return null;
  final m = RegExp(r'^\s*([+-]?\d+(?:\.\d+)?)\s*(?:db)?\s*$', caseSensitive: false).firstMatch(v);
  return m == null ? null : num.parse(m[1]!);
}

/// One probe from what the tag reader and, for video, mpv found, values picked
/// and checked as the classic app's probeFromMetadata picks them. [tags] holds
/// title, artists (a list, each maybe joined), albumArtist, album, track,
/// disc, year, genres (a list, each maybe joined), durationSec, trackGainDb,
/// albumGainDb, embeddedArt, and from mpv hasVideo, videoCodec, audioCodec,
/// width, height and channels.
LocalProbe? probeFromTags(Object? tags) {
  if (tags is! Map) return null;
  List<String> split(Object? list, RegExp sep) =>
      list is List ? [for (final x in list) if (x is String) ...x.split(sep)] : const [];
  num? positive(Object? v) => _finite(v) && (v as num) > 0 ? v : null;
  return parseProbe({
    'title': tags['title'],
    // A joined artist tag ("A; B") is split as Jellyfin splits it, but not on
    // "/", which AC/DC needs.
    'artists': split(tags['artists'], RegExp(r'\s*;\s*')),
    'albumArtist': tags['albumArtist'],
    'album': tags['album'],
    'track': positive(tags['track']),
    'disc': positive(tags['disc']),
    'year': positive(tags['year']),
    'genres': split(tags['genres'], RegExp(r'\s*[;|/]\s*')),
    'durationSec': positive(tags['durationSec']),
    'trackGainDb': replayGainDb(tags['trackGainDb']),
    'albumGainDb': replayGainDb(tags['albumGainDb']),
    'hasVideo': tags['hasVideo'],
    'videoCodec': codecName(tags['videoCodec']),
    'audioCodec': codecName(tags['audioCodec']),
    'width': positive(tags['width']),
    'height': positive(tags['height']),
    'channels': positive(tags['channels']),
    'embeddedArt': tags['embeddedArt'],
  });
}

/// The container a direct-play profile names a file by.
String containerOf(String rel) {
  final ext = extOf(rel);
  return const {'m4v': 'mp4', 'm4b': 'm4a', 'oga': 'ogg', 'mpeg': 'mpg', 'mts': 'm2ts'}[ext] ?? ext;
}

// Names --------------------------------------------------------------------------

/// Release details a scene-style name carries after the title.
final _releaseTag = RegExp(
  r'[\s._[(-](?:2160p|1080p|720p|576p|480p|4k|uhd|web-?dl|web-?rip|webrip|hdtv|blu-?ray|bdrip|brrip|dvdrip|hdrip|remux|x26[45]|h\.?26[45]|hevc|avc|10bit|aac|ac3|dts|proper|repack|extended|unrated)(?=$|[\s._\])-])',
  caseSensitive: false,
);

/// A scene-style name ("The.Matrix.1080p") as words, release tags dropped.
/// Names with spaces keep their dots ("Mr. Robot").
String _words(String x) =>
    (x.contains(' ') ? x : x.replaceAll(RegExp(r'[._]+'), ' ')).replaceAll(RegExp(r'\s+'), ' ').replaceFirst(RegExp(r'[\s-]+$'), '').trim();

String _cleanName(String s) {
  // Padded, so text that is all tags ("720p.WEB" after an episode number) comes
  // to nothing; the match sits one character later in the padding.
  final tag = _releaseTag.firstMatch(' $s');
  return _words(tag != null ? s.substring(0, (tag.start - 1).clamp(0, s.length)) : s);
}

/// "Name (2010)", "Name [2010]", "Name.2010.1080p": the name and the year. A
/// year in brackets wins ("Blade Runner 2049 (2017)"), else the last bare one
/// after the name.
({String name, int? year}) parseNameYear(String s) {
  final paren = RegExp(r'^(.*?\S)[\s._]*[([]((?:19|20)\d{2})[)\]]').firstMatch(s);
  if (paren != null) {
    final name = _cleanName(paren[1]!);
    if (name.isNotEmpty) return (name: name, year: int.parse(paren[2]!));
  }
  final bare = RegExp(r'[\s._]((?:19|20)\d{2})(?=[\s._-]|$)').allMatches(s).lastOrNull;
  if (bare != null && bare.start > 0) {
    final name = _cleanName(s.substring(0, bare.start));
    if (name.isNotEmpty) return (name: name, year: int.parse(bare[1]!));
  }
  // A name that is nothing but a tag ("Extended") is still its name.
  final name = _cleanName(s);
  return (name: name.isNotEmpty ? name : _words(s), year: null);
}

final _seasonFolder = RegExp(r'^(?:season|series|staffel|saison|temporada|s)[\s._-]*(\d{1,3})$', caseSensitive: false);
final _specialsFolder = RegExp(r'^specials?$', caseSensitive: false);
final _episodeSxE = RegExp(r'[Ss](\d{1,3})[\s._-]*[Ee](\d{1,4})(?:[-Ee]+\d{1,4})*');
final _episodeX = RegExp(r'(?:^|[^\d])(\d{1,2})x(\d{1,3})(?![\d])');

typedef EpisodeName = ({String series, int season, int? episode, String title});

/// Jellyfin's TV naming: S01E02 or 1x02 in the file name, or a "Season 01" (or
/// "Specials") folder. The show is the folder above the season folder, else
/// the folder the file is in when the file name starts with it, else the file
/// name before the episode number. Null when nothing says episode.
EpisodeName? parseEpisode(String rel) {
  final parts = normRel(rel).split('/');
  final base = _baseOf(parts.last);
  final folders = parts.sublist(0, parts.length - 1);
  var seasonAt = -1;
  int? folderSeason;
  for (var i = folders.length - 1; i >= 0; i--) {
    final m = _seasonFolder.firstMatch(folders[i]);
    if (m != null) {
      seasonAt = i;
      folderSeason = int.parse(m[1]!);
      break;
    }
    if (_specialsFolder.hasMatch(folders[i])) {
      seasonAt = i;
      folderSeason = 0;
      break;
    }
  }
  final sxe = _episodeSxE.firstMatch(base) ?? _episodeX.firstMatch(base);
  if (sxe == null && seasonAt < 0) return null;

  var season = folderSeason ?? 1;
  int? episode;
  var before = '', after = base;
  if (sxe != null) {
    season = int.parse(sxe[1]!);
    episode = int.parse(sxe[2]!);
    before = base.substring(0, sxe.start);
    after = base.substring(sxe.end);
  } else {
    // In a season folder: "E02 Title", "02 - Title", "Show 02".
    final m = RegExp(r'(?:^|[\s._-])[Ee](\d{1,4})(?![\d])').firstMatch(base) ?? RegExp(r'^(\d{1,4})(?![\d])').firstMatch(base);
    if (m != null) {
      episode = int.parse(m[1]!);
      before = base.substring(0, m.start);
      after = base.substring(m.end);
    }
  }

  String fromFolder(String? f) => f != null && f.isNotEmpty ? parseNameYear(f).name : '';
  final prefix = _cleanName(before.replaceFirst(RegExp(r'[\s._-]+$'), ''));
  // The folder the episode sits in, unless that is its season folder.
  final own = seasonAt < 0 ? fromFolder(folders.lastOrNull) : '';
  var series = seasonAt > 0 ? fromFolder(folders[seasonAt - 1]) : '';
  if (series.isEmpty && own.isNotEmpty && (prefix.isEmpty || normName(prefix).startsWith(normName(own)))) series = own;
  if (series.isEmpty) {
    final fromPrefix = parseNameYear(prefix).name;
    series = fromPrefix.isNotEmpty ? fromPrefix : (own.isNotEmpty ? own : 'Unknown Show');
  }

  final title = _cleanName(after.replaceFirst(RegExp(r'^[\s._-]+'), ''));
  return (
    series: series,
    season: season,
    episode: episode,
    title: title.isNotEmpty ? title : (episode != null ? 'Episode $episode' : _cleanName(base)),
  );
}

/// A movie's name and year: its folder's when that reads "Name (2010)", else
/// the file's.
({String name, int? year}) parseMovie(String rel) {
  final parts = normRel(rel).split('/');
  final file = parseNameYear(_baseOf(parts.last));
  final folder = parts.length > 1 ? parseNameYear(parts[parts.length - 2]) : null;
  if (folder?.year != null) return folder!;
  return file;
}

/// "01 Title", "1-01 Title", "01. Title": the disc, the track and the title.
({int? disc, int? track, String title}) parseTrackFileName(String base) {
  final m = RegExp(r'^(?:(\d{1,2})[-.])?(\d{1,3})(?:[\s._-]+|\.\s*)(.+)$').firstMatch(base);
  if (m != null && m[3]!.trim().isNotEmpty) {
    return (disc: m[1] != null ? int.parse(m[1]!) : null, track: int.parse(m[2]!), title: m[3]!.trim());
  }
  return (disc: null, track: null, title: base.trim());
}

final _discFolder = RegExp(r'^(?:cd|disc|disk)[\s._-]*\d{1,2}$', caseSensitive: false);

// Sidecars -------------------------------------------------------------------------

const _artNames = ['cover', 'folder', 'front', 'album', 'poster'];
const _artExts = ['jpg', 'jpeg', 'png', 'webp'];

/// The first art file in a folder named like a cover, in _artNames order.
String? _folderArt(String dir, Map<String, List<String>> byDir) {
  final files = byDir[dir] ?? const <String>[];
  for (final name in _artNames) {
    for (final f in files) {
      if (_baseOf(f).toLowerCase() == name && _artExts.contains(extOf(f))) return f;
    }
  }
  return null;
}

/// `<file>.jpg` or `<file>-poster.jpg` beside a video.
String? _fileArt(String rel, Map<String, List<String>> byDir) {
  final base = _baseOf(rel).toLowerCase();
  for (final f in byDir[_dirOf(rel)] ?? const <String>[]) {
    final b = _baseOf(f).toLowerCase();
    if (_artExts.contains(extOf(f)) && (b == base || b == '$base-poster' || b == '$base-thumb')) return f;
  }
  return null;
}

/// `<file>.lrc`, matched without case.
String? lyricsSidecar(String rel, List<String> sidecars) {
  final base = _baseOf(rel).toLowerCase();
  final dir = _dirOf(rel);
  for (final f in sidecars) {
    if (_dirOf(f) == dir && const ['lrc', 'elrc'].contains(extOf(f)) && _baseOf(f).toLowerCase() == base) return f;
  }
  return null;
}

typedef SubtitleSidecar = ({String rel, String? language, bool forced, bool isDefault});

/// `<file>.srt`, `<file>.en.srt`, `<file>.en.forced.vtt`: Jellyfin's naming.
List<SubtitleSidecar> subtitleSidecars(String rel, List<String> sidecars) {
  final base = _baseOf(rel).toLowerCase();
  final dir = _dirOf(rel);
  final out = <SubtitleSidecar>[];
  for (final f in sidecars) {
    if (_dirOf(f) != dir || !_subtitleExts.contains(extOf(f))) continue;
    final b = _baseOf(f);
    if (b.toLowerCase() != base && !b.toLowerCase().startsWith('$base.')) continue;
    final flags = b.substring(base.length).split('.').where((s) => s.isNotEmpty).map((s) => s.toLowerCase());
    String? language;
    var forced = false, isDefault = false;
    for (final flag in flags) {
      if (flag == 'forced') {
        forced = true;
      } else if (flag == 'default') {
        isDefault = true;
      } else if (RegExp(r'^[a-z]{2,3}(-[a-z0-9]{2,8})?$').hasMatch(flag) && language == null) {
        language = flag;
      }
    }
    out.add((rel: f, language: language, forced: forced, isDefault: isDefault));
  }
  return out..sort((a, b) => a.rel.compareTo(b.rel));
}

/// The library files an .m3u or .m3u8 lists, relative to the root, in order.
/// Entries are relative to the playlist's folder or absolute; URLs, comments
/// and anything outside the root are dropped. [root] is the library's absolute
/// path, either slash.
List<String> parseM3u(String text, String playlistRel, String root) {
  final rootNorm = root.replaceAll('\\', '/').replaceFirst(RegExp(r'/+$'), '');
  final windows = RegExp(r'^[A-Za-z]:/').hasMatch(rootNorm);
  final out = <String>[];
  for (var line in text.replaceFirst(RegExp('^﻿'), '').split(RegExp(r'\r?\n'))) {
    line = line.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (RegExp(r'^file://', caseSensitive: false).hasMatch(line)) {
      try {
        line = Uri.decodeComponent(Uri.parse(line).path).replaceFirstMapped(RegExp(r'^/([A-Za-z]:/)'), (m) => m[1]!);
      } catch (_) {
        continue;
      }
    } else if (RegExp(r'^[a-z][a-z0-9+.-]+://', caseSensitive: false).hasMatch(line)) {
      continue;
    }
    var p = line.replaceAll('\\', '/');
    if (p.startsWith('/') || RegExp(r'^[A-Za-z]:/').hasMatch(p)) {
      final within = windows ? p.toLowerCase().startsWith('${rootNorm.toLowerCase()}/') : p.startsWith('$rootNorm/');
      if (!within) continue;
      p = p.substring(rootNorm.length + 1);
    } else {
      final dir = _dirOf(normRel(playlistRel));
      p = dir.isNotEmpty ? '$dir/$p' : p;
    }
    final parts = <String>[];
    var escaped = false;
    for (final seg in p.split('/')) {
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..') {
        if (parts.isEmpty) {
          escaped = true;
          break;
        }
        parts.removeLast();
        continue;
      }
      parts.add(seg);
    }
    if (!escaped && parts.isNotEmpty) out.add(normRel(parts.join('/')));
  }
  return out;
}

// Playlists made in Cascade ------------------------------------------------------------

class LocalPlaylist {
  LocalPlaylist({required this.id, required this.name, required this.trackIds, required this.createdAt});
  final String id;
  String name;
  List<String> trackIds;

  /// ISO 8601.
  final String createdAt;

  Map<String, Object?> toJson() => {'Id': id, 'Name': name, 'trackIds': trackIds, 'createdAt': createdAt};
}

/// Most entries one playlist keeps.
const maxPlaylistEntries = 10000;

String _isoUtc(DateTime d) => DateTime.fromMillisecondsSinceEpoch(d.millisecondsSinceEpoch, isUtc: true).toIso8601String();

List<LocalPlaylist> parseLocalPlaylists(Object? raw) {
  if (raw is! List) return [];
  final seen = <String>{};
  final out = <LocalPlaylist>[];
  for (final p in raw) {
    if (p is! Map || !isSafeId(p['Id']) || seen.contains(p['Id'])) continue;
    final name = _cleanText(p['Name'], 200);
    if (name == null) continue;
    seen.add(p['Id'] as String);
    // A date alone is UTC midnight, as JavaScript reads it.
    final raw = p['createdAt'] is String ? p['createdAt'] as String : null;
    final at = raw == null ? null : DateTime.tryParse(RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw) ? '${raw}T00:00:00Z' : raw);
    out.add(
      LocalPlaylist(
        id: p['Id'] as String,
        name: name,
        trackIds: p['trackIds'] is List ? (p['trackIds'] as List).where(isSafeId).cast<String>().take(maxPlaylistEntries).toList() : [],
        createdAt: _isoUtc(at ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)),
      ),
    );
  }
  return out;
}

// The catalog --------------------------------------------------------------------------

/// One media file as the scan found it.
typedef LocalFile = ({
  String rel,
  int size,

  /// When the scan first saw it (ISO 8601): Recently Added sorts by it.
  String added,

  /// Null when its tags could not be read.
  LocalProbe? probe,
});

/// Where an item's art comes from: a picture file ([embedded] false) or the
/// picture embedded in a media file, by its path.
typedef ArtSource = ({String rel, bool embedded});

class LocalCatalog {
  LocalCatalog(this.index, this.paths, this.lyrics, this.subs, this.artSources);
  final OfflineIndex index;

  /// Item id to its file, relative (`<folder key>/...` with several folders).
  final Map<String, String> paths;

  /// Item id to its sidecar lyrics file.
  final Map<String, String> lyrics;

  /// Item id to its subtitle files, by the stream index the catalog gives them.
  final Map<String, List<({int index, String rel})>> subs;

  /// Art the catalog would show, by item id.
  final Map<String, ArtSource> artSources;
}

int? _ticksOf(num? sec) => sec != null && sec > 0 ? (sec * 10000000).round() : null;
List<Map<String, Object?>> _nameIds(List<String> names, String Function(String) idOf) => [
  for (final n in names) {'Id': idOf(n), 'Name': n},
];

typedef _Song = ({
  LocalFile file,
  String id,
  String key,
  LocalProbe probe,
  String title,
  num? track,
  num? disc,
  List<String> artists,
  String album,
  String groupKey,
  num? year,
});

/// Builds the catalog the query engine answers from. Deterministic: the same
/// files give the same catalog, whatever order they were found in. [roots] are
/// the folders in the order they were added: with them, every path starts with
/// its folder's key, and each folder is its own library. [art] holds the ids
/// whose art is on disk.
LocalCatalog buildCatalog({
  required List<LocalFile> files,
  required List<String> sidecars,
  required List<({String rel, List<String> entries})> m3u,
  required List<LocalPlaylist> playlists,
  required Map<String, LocalUserData> userData,
  required Set<String> art,
  List<LocalRoot>? roots,
}) {
  final index = emptyIndex();
  final paths = <String, String>{};
  final sizes = <String, int>{};
  final lyrics = <String, String>{};
  final subs = <String, List<({int index, String rel})>>{};
  final artSources = <String, ArtSource>{};
  final rootNames = {for (final r in roots ?? const <LocalRoot>[]) r.key: r.name};

  /// A path's folder key and its path inside that folder, which is what the
  /// naming rules read. Without roots, the whole path is inside one folder.
  ({String key, String inner}) split(String rel) {
    if (roots == null) return (key: '', inner: rel);
    final i = rel.indexOf('/');
    return i < 0 ? (key: rel, inner: '') : (key: rel.substring(0, i), inner: rel.substring(i + 1));
  }

  Map<String, Object?> ud(String id) => userData[id] != null ? {'UserData': {...userData[id]!}} : const {};
  bool tagged(String id) => art.contains(id);

  final byDir = <String, List<String>>{};
  for (final s in sidecars) {
    final rel = normRel(s);
    (byDir[_dirOf(rel)] ??= []).add(rel);
  }
  // The sidecars in a file's own folder: the only ones that can be its own.
  List<String> near(String rel) => byDir[_dirOf(rel)] ?? const [];

  final sorted = [for (final f in files) (rel: normRel(f.rel), size: f.size, added: f.added, probe: f.probe)]..sort((a, b) => a.rel.compareTo(b.rel));
  final songs = <_Song>[];
  final movies = <({LocalFile file, String id, String key, String inner, LocalProbe probe})>[];
  final episodes = <({LocalFile file, String id, String key, String inner, LocalProbe probe, EpisodeName ep})>[];

  for (final f in sorted) {
    final kind = classify(f.rel, f.probe);
    if (kind == null) continue;
    final id = fileId(f.rel);
    final probe = f.probe ?? LocalProbe();
    final (:key, :inner) = split(f.rel);
    if (kind == 'video') {
      final ep = parseEpisode(inner);
      if (ep != null) {
        episodes.add((file: f, id: id, key: key, inner: inner, probe: probe, ep: ep));
      } else {
        movies.add((file: f, id: id, key: key, inner: inner, probe: probe));
      }
      continue;
    }
    final fromName = parseTrackFileName(_baseOf(inner));
    final parts = inner.split('/');
    var albumDir = _dirOf(inner);
    if (_discFolder.hasMatch(parts.length >= 2 ? parts[parts.length - 2] : '')) albumDir = _dirOf(albumDir);
    final albumFolder = albumDir.isNotEmpty ? albumDir.substring(albumDir.lastIndexOf('/') + 1) : '';
    final folder = albumFolder.isNotEmpty ? parseNameYear(albumFolder) : null;
    final album = probe.album ?? folder?.name ?? 'Unknown Album';
    final parentDir = _dirOf(albumDir);
    final artistFolder = albumDir.contains('/') ? parseNameYear(parentDir.substring(parentDir.lastIndexOf('/') + 1)).name : '';
    songs.add((
      file: f,
      id: id,
      key: key,
      probe: probe,
      title: probe.title ?? fromName.title,
      track: probe.track ?? fromName.track,
      disc: probe.disc ?? fromName.disc,
      artists: probe.artists ?? (probe.albumArtist != null ? [probe.albumArtist!] : (artistFolder.isNotEmpty ? [artistFolder] : ['Unknown Artist'])),
      album: album,
      groupKey: '$key\u0000$albumDir\u0000${normName(album)}',
      year: probe.year ?? folder?.year,
    ));
  }

  // Music: an album is a folder's tracks that name one album. Its artist is the
  // album artist tag, else the one artist they share, else Various Artists, so
  // a compilation stays one album.
  final groups = <String, List<_Song>>{};
  for (final s in songs) {
    (groups[s.groupKey] ??= []).add(s);
  }
  final albums = <String, ({Item item, List<Item> tracks, String dir, List<String?> embedded})>{};
  for (final group in groups.values) {
    final taggedArtist = group.map((s) => s.probe.albumArtist).whereType<String>().firstOrNull;
    final firstArtists = group.first.artists;
    final shared = group.every((s) => normName(s.artists.first) == normName(firstArtists.first)) ? firstArtists.first : null;
    final albumArtist = taggedArtist ?? shared ?? 'Various Artists';
    final aid = albumId(albumArtist, group.first.album, group.first.key);
    var entry = albums[aid];
    if (entry == null) {
      final year = group.map((s) => s.year).whereType<num>().firstOrNull;
      final gain = group.map((s) => s.probe.albumGainDb).whereType<num>().firstOrNull;
      entry = (
        item: <String, dynamic>{
          'Id': aid,
          'Name': group.first.album,
          'Type': 'MusicAlbum',
          'AlbumArtist': albumArtist,
          'AlbumArtists': _nameIds([albumArtist], artistId),
          'ProductionYear': ?year,
          'NormalizationGain': ?gain,
          if (tagged(aid)) 'ImageTags': {'Primary': 'local'},
          ...ud(aid),
        },
        tracks: <Item>[],
        dir: _dirOf(group.first.file.rel),
        embedded: <String?>[null],
      );
      albums[aid] = entry;
    }
    entry.embedded[0] ??= group.where((s) => s.probe.embeddedArt == true).firstOrNull?.file.rel;
    for (final s in group) {
      final genres = s.probe.genres ?? const <String>[];
      entry.tracks.add({
        'Id': s.id,
        'Name': s.title,
        'Type': 'Audio',
        'MediaType': 'Audio',
        'Album': s.album,
        'AlbumId': aid,
        'AlbumArtist': albumArtist,
        if (tagged(aid)) 'AlbumPrimaryImageTag': 'local',
        'Artists': s.artists,
        'ArtistItems': _nameIds(s.artists, artistId),
        'AlbumArtists': _nameIds([albumArtist], artistId),
        'Genres': genres,
        'GenreItems': _nameIds(genres, genreId),
        'IndexNumber': ?s.track,
        'ParentIndexNumber': ?s.disc,
        'ProductionYear': ?s.year,
        'RunTimeTicks': ?_ticksOf(s.probe.durationSec),
        'NormalizationGain': ?s.probe.trackGainDb,
        'DateCreated': s.file.added,
        'MediaSources': [
          {'Id': s.id, 'Container': containerOf(s.file.rel), 'Size': s.file.size},
        ],
        ...ud(s.id),
      });
      final lrc = lyricsSidecar(s.file.rel, near(s.file.rel));
      if (lrc != null) lyrics[s.id] = lrc;
      paths[s.id] = s.file.rel;
      sizes[s.id] = s.file.size;
    }
  }
  num n(Object? v, num fallback) => v is num ? v : fallback;
  for (final e in albums.entries.toList()..sort((x, y) => x.key.compareTo(y.key))) {
    final a = e.value;
    a.tracks.sort((x, y) {
      final byDisc = n(x['ParentIndexNumber'], 1).compareTo(n(y['ParentIndexNumber'], 1));
      if (byDisc != 0) return byDisc;
      final byTrack = n(x['IndexNumber'], 1e9).compareTo(n(y['IndexNumber'], 1e9));
      return byTrack != 0 ? byTrack : paths[x['Id']]!.compareTo(paths[y['Id']]!);
    });
    a.item['ChildCount'] = a.tracks.length;
    a.item['DateCreated'] = (a.tracks.map((t) => t['DateCreated'] as String).toList()..sort()).last;
    addCollection(index, a.item, a.tracks);
    final cover = _folderArt(a.dir, byDir);
    if (cover != null) {
      artSources[e.key] = (rel: cover, embedded: false);
    } else if (a.embedded[0] != null) {
      artSources[e.key] = (rel: a.embedded[0]!, embedded: true);
    }
  }

  // Video
  String subTitle(SubtitleSidecar s) => [s.language?.toUpperCase() ?? 'Subtitles', if (s.forced) 'Forced'].join(' ');
  List<Map<String, Object?>> videoStreams(LocalProbe probe, List<SubtitleSidecar> subFiles) => [
    {'Type': 'Video', 'Index': 0, 'Codec': ?probe.videoCodec, 'Width': ?probe.width, 'Height': ?probe.height},
    if (probe.audioCodec != null) {'Type': 'Audio', 'Index': 1, 'Codec': probe.audioCodec, 'IsDefault': true, 'Channels': ?probe.channels},
    for (final (i, s) in subFiles.indexed)
      {
        'Type': 'Subtitle',
        'Index': 2 + i,
        'Codec': switch (extOf(s.rel)) {
          'srt' => 'srt',
          'ass' || 'ssa' => 'ass',
          _ => 'webvtt',
        },
        'IsExternal': true,
        'IsTextSubtitleStream': true,
        'Language': ?s.language,
        'DisplayTitle': subTitle(s),
        'IsDefault': s.isDefault,
        'IsForced': s.forced,
      },
  ];
  void saveSubs(String id, List<SubtitleSidecar> subFiles) {
    if (subFiles.isEmpty) return;
    subs[id] = [for (final (i, s) in subFiles.indexed) (index: 2 + i, rel: s.rel)];
    setSubtitles(index, id, [
      for (final (i, s) in subFiles.indexed)
        {'index': 2 + i, 'file': 'subs/$id.${2 + i}.vtt', 'language': ?s.language, 'title': subTitle(s), 'isDefault': s.isDefault, 'isForced': s.forced},
    ]);
  }

  final videoCount = <String, int>{};
  for (final rel in [...movies.map((m) => m.file.rel), ...episodes.map((e) => e.file.rel)]) {
    videoCount[_dirOf(rel)] = (videoCount[_dirOf(rel)] ?? 0) + 1;
  }

  for (final m in movies) {
    final (:name, :year) = parseMovie(m.inner);
    final subFiles = subtitleSidecars(m.file.rel, near(m.file.rel));
    final artFile = _fileArt(m.file.rel, byDir) ?? (videoCount[_dirOf(m.file.rel)] == 1 ? _folderArt(_dirOf(m.file.rel), byDir) : null);
    if (artFile != null) artSources[m.id] = (rel: artFile, embedded: false);
    final item = <String, dynamic>{
      'Id': m.id,
      'Name': name,
      'Type': 'Movie',
      'MediaType': 'Video',
      'ProductionYear': ?year,
      'RunTimeTicks': ?_ticksOf(m.probe.durationSec),
      if (tagged(m.id)) 'ImageTags': {'Primary': 'local'},
      'DateCreated': m.file.added,
      'MediaSources': [
        {'Id': m.id, 'Container': containerOf(m.file.rel), 'Size': m.file.size},
      ],
      'MediaStreams': videoStreams(m.probe, subFiles),
      ...ud(m.id),
    };
    addCollection(index, item, [item]);
    paths[m.id] = m.file.rel;
    sizes[m.id] = m.file.size;
    saveSubs(m.id, subFiles);
  }

  final shows = <String, ({Item item, Map<int, Item> seasons, List<Item> episodes})>{};
  // An episode's subtitles are set once its show's collection holds it.
  final saveSubsLater = <(String, List<SubtitleSidecar>)>[];
  for (final e in episodes) {
    final sid = seriesId(e.ep.series, e.key);
    var show = shows[sid];
    // The show's folder: the one above a season folder, or the episode's own.
    final parts = e.inner.split('/');
    final inSeason = parts.length > 2 && (_seasonFolder.hasMatch(parts[parts.length - 2]) || _specialsFolder.hasMatch(parts[parts.length - 2]));
    final showInner = inSeason ? _dirOf(_dirOf(e.inner)) : _dirOf(e.inner);
    // The same folder as the sidecars know it, under its key.
    final showDir = e.key.isNotEmpty ? (showInner.isNotEmpty ? '${e.key}/$showInner' : '') : showInner;
    final showName = showInner.substring(showInner.lastIndexOf('/') + 1);
    if (show == null) {
      final year = showInner.isNotEmpty ? parseNameYear(showName).year : null;
      show = (
        item: <String, dynamic>{
          'Id': sid,
          'Name': e.ep.series,
          'Type': 'Series',
          'ProductionYear': ?year,
          if (tagged(sid)) 'ImageTags': {'Primary': 'local'},
          ...ud(sid),
        },
        seasons: <int, Item>{},
        episodes: <Item>[],
      );
      shows[sid] = show;
      final artFile = showDir.isNotEmpty && normName(parseNameYear(showName).name) == normName(e.ep.series) ? _folderArt(showDir, byDir) : null;
      if (artFile != null) artSources[sid] = (rel: artFile, embedded: false);
    }
    final zid = seasonId(e.ep.series, e.ep.season, e.key);
    if (!show.seasons.containsKey(e.ep.season)) {
      show.seasons[e.ep.season] = {
        'Id': zid,
        'Name': e.ep.season == 0 ? 'Specials' : 'Season ${e.ep.season}',
        'Type': 'Season',
        'IndexNumber': e.ep.season,
        'SeriesId': sid,
        'SeriesName': e.ep.series,
        if (tagged(zid)) 'ImageTags': {'Primary': 'local'},
        ...ud(zid),
      };
      if (inSeason) {
        final artFile = _folderArt(_dirOf(e.file.rel), byDir);
        if (artFile != null) artSources[zid] = (rel: artFile, embedded: false);
      }
    }
    final subFiles = subtitleSidecars(e.file.rel, near(e.file.rel));
    final still = _fileArt(e.file.rel, byDir);
    if (still != null) artSources[e.id] = (rel: still, embedded: false);
    show.episodes.add({
      'Id': e.id,
      'Name': e.ep.title,
      'Type': 'Episode',
      'MediaType': 'Video',
      'SeriesId': sid,
      'SeriesName': e.ep.series,
      'SeasonId': zid,
      'SeasonName': show.seasons[e.ep.season]!['Name'],
      'ParentIndexNumber': e.ep.season,
      'IndexNumber': ?e.ep.episode,
      if (tagged(sid)) 'SeriesPrimaryImageTag': 'local',
      if (tagged(e.id)) 'ImageTags': {'Primary': 'local'},
      'RunTimeTicks': ?_ticksOf(e.probe.durationSec),
      'DateCreated': e.file.added,
      'MediaSources': [
        {'Id': e.id, 'Container': containerOf(e.file.rel), 'Size': e.file.size},
      ],
      'MediaStreams': videoStreams(e.probe, subFiles),
      ...ud(e.id),
    });
    paths[e.id] = e.file.rel;
    sizes[e.id] = e.file.size;
    saveSubsLater.add((e.id, subFiles));
  }
  for (final entry in shows.entries.toList()..sort((x, y) => x.key.compareTo(y.key))) {
    final show = entry.value;
    show.episodes.sort((x, y) {
      final bySeason = n(x['ParentIndexNumber'], 0).compareTo(n(y['ParentIndexNumber'], 0));
      if (bySeason != 0) return bySeason;
      final byEpisode = n(x['IndexNumber'], 1e9).compareTo(n(y['IndexNumber'], 1e9));
      return byEpisode != 0 ? byEpisode : paths[x['Id']]!.compareTo(paths[y['Id']]!);
    });
    show.item['DateCreated'] = (show.episodes.map((t) => t['DateCreated'] as String).toList()..sort()).last;
    show.item['ChildCount'] = show.seasons.length;
    final seasons = show.seasons.values.toList()..sort((a, b) => n(a['IndexNumber'], 0).compareTo(n(b['IndexNumber'], 0)));
    addCollection(index, show.item, show.episodes, [show.item, ...seasons]);
  }
  for (final (id, subFiles) in saveSubsLater) {
    saveSubs(id, subFiles);
  }

  // Playlists: the folders' .m3u files, then the ones made in Cascade.
  final idByRel = {for (final e in paths.entries) e.value: e.key};
  final idByRelLower = {for (final e in paths.entries) e.value.toLowerCase(): e.key};
  Item? trackItem(String id) => index.tracks[id]?.item;
  for (final p in [...m3u]..sort((a, b) => a.rel.compareTo(b.rel))) {
    final items = [
      for (final r in p.entries)
        if ((idByRel[r] ?? idByRelLower[r.toLowerCase()]) case final id?) ?trackItem(id),
    ];
    if (items.isEmpty) continue;
    final pid = playlistFileId(p.rel);
    // CanDelete false: the file is the person's, so Cascade offers no editing.
    addCollection(index, {'Id': pid, 'Name': _words(_baseOf(p.rel)), 'Type': 'Playlist', 'ChildCount': items.length, 'CanDelete': false, ...ud(pid)}, items);
  }
  for (final p in playlists) {
    final items = [
      for (final id in p.trackIds) ?trackItem(id),
    ];
    // An empty playlist still shows, so a new one can be filled. The engine
    // lists only playlists holding something ready, so localQuery adds it.
    addCollection(index, {'Id': p.id, 'Name': p.name, 'Type': 'Playlist', 'ChildCount': items.length, 'DateCreated': p.createdAt, 'CanDelete': true, ...ud(p.id)}, items);
  }

  // Every item is a file on disk, so every one is ready. Each folder holds up
  // to one library of each kind, named after the folder when there are several,
  // so the merge and single-library choices read them as Jellyfin's.
  final views = <Map<String, Object?>>[];
  final viewIds = <String>{};
  for (final MapEntry(key: id, value: rel) in paths.entries) {
    markReady(index, id, 'media/$id.${extOf(rel).isEmpty ? 'bin' : extOf(rel)}', sizes[id] ?? 0);
    final type = index.tracks[id]!.item['Type'];
    final kind = type == 'Movie' ? 'movies' : (type == 'Episode' ? 'tvshows' : 'music');
    final key = split(rel).key;
    final base = localLibraries[kind]!;
    final libId = key.isNotEmpty ? '${base['Id']}-$key' : base['Id']!;
    index.tracks[id]!.library = libId;
    if (viewIds.add(libId)) {
      views.add({...base, 'Id': libId, 'Name': roots != null && roots.length > 1 ? (rootNames[key] ?? base['Name']) : base['Name'], 'Type': 'CollectionFolder'});
    }
  }
  // In the order the folders were added, music before video within each.
  final bases = localLibraries.values.map((b) => b['Id']!).toList();
  int order(Map<String, Object?> v) {
    final id = v['Id'] as String;
    final at = roots != null ? roots.indexWhere((r) => id.endsWith('-${r.key}')) : 0;
    return at * 3 + bases.indexWhere(id.startsWith);
  }

  setLibraries(index, views..sort((a, b) => order(a) - order(b)));
  setUser(index, {
    'Id': localUserId,
    'Name': 'You',
    'Policy': {'IsAdministrator': false, 'EnableContentDeletion': false, 'EnableContentDownloading': false},
  });
  return LocalCatalog(index, paths, lyrics, subs, artSources);
}
