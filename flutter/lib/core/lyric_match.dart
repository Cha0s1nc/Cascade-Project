// "Fix the match": what each lyrics source found for a song, put in order by
// Cascade's own checks, best first, with why. Pure; lyrics_fetch.dart does the
// asking.
import 'dart:math';

import 'lyric_sources.dart' show nameKey, sameName, searchTitle;
import 'lyrics.dart';
import 'spicy_lyrics.dart' show LyricPick;

/// How its lyrics are timed. `unknown` for one not downloaded from a source that has several kinds.
enum SheetTiming { plain, lines, unknown, words }

/// One result: a source's own id for it ([pick]), what the source says it is,
/// and its lyrics where they came with the answer.
class LyricMatch {
  const LyricMatch({
    required this.pick,
    required this.title,
    required this.artist,
    this.titles = const [],
    this.artists = const [],
    this.album,
    this.seconds,
    this.lines,
    this.timing = SheetTiming.unknown,
    this.held = false,
    this.romanized = false,
    this.vouched = false,
  });
  final LyricPick pick;
  final String title, artist;

  /// Other spellings it knows them by.
  final List<String> titles, artists;
  final String? album;
  final double? seconds;
  final List<LyricLine>? lines;
  final SheetTiming timing;

  /// Real pauses between words, so long notes may swell.
  final bool held;

  /// A song in another script written in Latin letters.
  final bool romanized;

  /// The source itself rates it an exact match (SpicyLyrics).
  final bool vouched;

  /// The same with its lyrics, once downloaded.
  LyricMatch withSheet(List<LyricLine> sheet, {bool held = false, bool romanized = false}) => LyricMatch(
    pick: pick,
    title: title,
    artist: artist,
    titles: titles,
    artists: artists,
    album: album,
    seconds: seconds,
    lines: sheet,
    timing: timingOf(sheet),
    held: held,
    romanized: romanized,
    vouched: vouched,
  );
}

SheetTiming timingOf(List<LyricLine> lines) => lines.any((l) => l.words?.isNotEmpty ?? false)
    ? SheetTiming.words
    : lines.any((l) => l.start != null)
    ? SheetTiming.lines
    : SheetTiming.plain;

/// What is being looked for: the song's own tags, or what the person typed.
class LyricWanted {
  LyricWanted({required String title, required String artist, required this.seconds, String? typed})
    : _title = nameKey(searchTitle(title)),
      _artist = nameKey(artist),
      _typed = typed == null ? null : nameKey(typed);
  final String _title, _artist;
  final String? _typed;
  final int seconds;

  bool? _title_(LyricMatch m) {
    final found = [
      for (final n in [m.title, ...m.titles]) nameKey(searchTitle(n)),
    ];
    // Typed words are the person's word on it, whatever the tags say.
    if (_typed case final q?) return found.any((f) => f.isNotEmpty && ' $q '.contains(' $f ')) ? true : null;
    return _any([for (final f in found) sameName(_title, f)]);
  }

  bool? _artist_(LyricMatch m) {
    final found = [
      for (final n in [m.artist, ...m.artists]) nameKey(n),
    ];
    if (_typed case final q?) return found.any((f) => f.isNotEmpty && ' $q '.contains(' $f ')) ? true : null;
    return _any([for (final f in found) sameName(_artist, f)]);
  }

  static bool? _any(List<bool?> l) => l.contains(true) ? true : (l.contains(null) ? null : false);
}

/// A result in its place: how good it is, and why in a few plain words.
typedef RankedMatch = ({LyricMatch match, bool best, bool fits, String why});

/// How far a length may be off before it is likely another version (2 s).
const _lengthSlack = 2.0;

final _latinWord = RegExp(r'[a-z]{3,}');
bool _comparable(List<LyricLine> l) => _latinWord.allMatches(l.map((x) => x.text).join(' ').toLowerCase()).map((m) => m[0]).toSet().length >= 5;

/// Whether [m]'s words are the song's, by what the other sources have: true
/// when one agrees, false when none of those that can be compared does.
bool? _agrees(LyricMatch m, List<LyricMatch> all) {
  if (m.vouched) return true;
  final own = m.lines;
  if (own == null || !_comparable(own)) return null;
  bool? out;
  for (final o in all) {
    if (o.pick.source == m.pick.source || o.lines == null || !_comparable(o.lines!)) continue;
    if (lyricsTextMatch(own, o.lines)) return true;
    out = false;
  }
  return out;
}

/// The results, best first. In order: whether it is this song (title, artist
/// and length), whether its words agree with the other sources', how finely it
/// is timed, real pauses, and how close the length is.
List<RankedMatch> rankMatches(List<LyricMatch> all, LyricWanted want) {
  final scored = [
    for (final (i, m) in all.indexed)
      () {
        final title = want._title_(m), artist = want._artist_(m), agrees = _agrees(m, all);
        final off = want.seconds > 0 && m.seconds != null ? m.seconds! - want.seconds : null;
        final wrong = title == false || artist == false, long = off != null && off.abs() > _lengthSlack;
        final sure = !wrong && !long && (title == true && artist == true || m.vouched);
        final timing = switch (m.timing) {
          SheetTiming.words => m.romanized ? 3 : 4,
          SheetTiming.unknown => m.vouched ? 4 : 2,
          SheetTiming.lines => 1,
          SheetTiming.plain => 0,
        };
        final score = [wrong ? 0 : (long ? 1 : (sure ? 3 : 2)), agrees == null ? 1 : (agrees ? 2 : 0), timing, m.held ? 1 : 0, -(off?.abs().round() ?? 1), -i];
        final why = [
          if (title == false) 'Different title',
          if (artist == false) 'Different artist',
          if (long) '${off.abs() < 60 ? '${off.abs().round()} s' : matchLength(off.abs())} ${off > 0 ? 'longer' : 'shorter'}, likely another version',
          if (!wrong && !long) (sure ? (off == null ? 'Same song' : 'Same song and length') : 'Might be this song'),
          if (agrees == false) 'words differ from the other sources',
          if (agrees == true && m.lines != null) 'words check out',
          if (m.held) 'real pauses',
          if (m.romanized) 'romaji',
        ].join(', ');
        return (match: m, score: score, fits: sure && agrees != false, why: why);
      }(),
  ];
  scored.sort((a, b) {
    for (var i = 0; i < a.score.length; i++) {
      if (a.score[i] != b.score[i]) return b.score[i].compareTo(a.score[i]);
    }
    return 0;
  });
  return [for (final (i, s) in scored.indexed) (match: s.match, best: i == 0 && s.fits, fits: s.fits, why: s.why)];
}

/// Of one source's results not downloaded yet, the one worth a download: the
/// best that can be this song. Null when none can.
LyricMatch? worthADownload(List<LyricMatch> found, LyricWanted want) {
  final top = rankMatches(found, want).firstOrNull;
  return top != null && top.fits ? top.match : null;
}

double? secondsOf(Object? v, {int per = 1}) => v is num && v.isFinite && v > 0 ? v / per : null;

String _str(Object? v) => v is String ? v.trim() : '';
List<String> _strs(Object? v) => v is List ? v.whereType<String>().toList() : const [];
List<Map> _maps(Object? v) => [
  for (final x in v is List ? v : const [])
    if (x is Map) x,
];

/// How many results of one source are listed.
const matchesPerSource = 5;

/// Unison's search (`/lyrics/search?q=`): its word-timed sheets.
List<LyricMatch> unisonMatches(Object? json) => [
  for (final r in _maps(
    json is Map ? json['data'] : null,
  ).where((r) => r['id'] is int && r['format'] == 'ttml' && r['syncType'] == 'richsync').take(matchesPerSource))
    LyricMatch(
      pick: (source: 'Unison', id: '${r['id']}'),
      timing: SheetTiming.words,
      title: _str(r['song']),
      artist: _str(r['artist']),
      album: r['album'] is String ? r['album'] as String : null,
      seconds: secondsOf(r['duration']),
    ),
];

/// lrc.red's search.
List<LyricMatch> lrcRedMatches(Object? json) => [
  for (final r in _maps(json is Map ? json['hits'] : null).where((r) => isIsrc(r['isrc'])).take(matchesPerSource))
    LyricMatch(pick: (source: 'lrc.red', id: r['isrc'] as String), title: _str(r['title']), artist: _str(r['artist']), seconds: secondsOf(r['duration'])),
];

final _isrc = RegExp(r'^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$');
bool isIsrc(Object? v) => v is String && _isrc.hasMatch(v);

/// Kugou's search. The id carries the access key its download needs.
List<LyricMatch> kugouResults(Object? json) => [
  for (final r in _maps(json is Map ? json['candidates'] : null).where((r) => kugouPick('${r['id']}:${r['accesskey']}') != null).take(matchesPerSource))
    LyricMatch(
      pick: (source: 'Kugou', id: '${r['id']}:${r['accesskey']}'),
      timing: SheetTiming.words,
      title: _str(r['song']),
      artist: _str(r['singer']),
      seconds: secondsOf(r['duration'], per: 1000),
    ),
];

final _kugouId = RegExp(r'^(\d+):([A-Za-z0-9]+)$');
({String id, String accesskey})? kugouPick(String id) {
  final m = _kugouId.firstMatch(id);
  return m == null ? null : (id: m[1]!, accesskey: m[2]!);
}

/// AMLL's songs as Cascade Server lists them (`Amll/Search`).
List<LyricMatch> amllMatches(Object? json) => [
  for (final r in _maps(json is Map ? json['results'] : null).where((r) => r['file'] is String).take(matchesPerSource))
    LyricMatch(
      pick: (source: 'AMLL', id: r['file'] as String),
      timing: SheetTiming.words,
      title: _str(r['title']),
      artist: _str(r['artist']),
      titles: _strs(r['titles']),
      artists: _strs(r['artists']),
      album: r['album'] is String ? r['album'] as String : null,
    ),
];

/// A length as "3:45", empty for none.
String matchLength(double? s) => s == null ? '' : '${s.round() ~/ 60}:${max(0, s.round() % 60).toString().padLeft(2, '0')}';
