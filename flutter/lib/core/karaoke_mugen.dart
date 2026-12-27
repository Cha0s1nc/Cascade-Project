// Karaoke Mugen (kara.moe): karaoke files timed by hand, syllable by syllable,
// mostly anime and Japanese songs. Free to use under CC BY-SA 4.0, which asks
// for the makers' names, a link and the licence wherever the timing shows.
// Which song is it, and reading its .ass files. Pure; lyrics_fetch.dart does
// the asking, one search and one file per song.
import 'dart:math';

import 'lyric_match.dart' show LyricMatch, SheetTiming, matchesPerSource, secondsOf;
import 'lyric_sources.dart' show nameKey, sameName, searchTitle;
import 'lyrics.dart';
import 'spicy_lyrics.dart' show SpicyCredit;

const mugenSource = 'Karaoke Mugen';
const mugenProvider = 'Lyrics from Karaoke Mugen';

/// The licence line its credit carries (now_playing.dart lyricsCreditParts);
/// "adapted" because the file is turned into Cascade's own lines.
const mugenLicense = (name: 'CC BY-SA 4.0, adapted', url: 'https://creativecommons.org/licenses/by-sa/4.0/');

/// `ignoreCollections`: without it, the search leaves out Western songs.
Uri mugenSearchUrl(String title, String artist) => Uri.https('kara.moe', '/api/karas/search', {
  // Bare words: a quote or a leading minus means something in its search.
  'filter': '${searchTitle(title)} $artist'.replaceAll(_notWord, ' ').trim(),
  'size': '15',
  'ignoreCollections': 'true',
});
Uri mugenSongUrl(String kid) => Uri.https('kara.moe', '/api/karas/$kid');
Uri mugenFileUrl(String file) => Uri.https('kara.moe', '/downloads/lyrics/$file');

final _notWord = RegExp(r"[^\p{L}\p{M}\p{N}']+", unicode: true);
bool isMugenId(String id) => _kid.hasMatch(id);
final _kid = RegExp(r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$');
final _file = RegExp(r'^[\w-]+\.ass$');

/// Files taken from another collection, or by no one named: who may license
/// those is unclear, so they are left alone.
const _unclear = {'kara moe', 'bakaclub', 'enseeiht japan7', 'ultrastar songs', 'ultrastarsongs', 'yt2ass'};

/// Recordings that are not the song as its title names it, unless it does too.
const _otherVersions = {'off vocal', 'alternative', 'acoustic', 'metal'};

/// How far a karaoke's length may be from the song's (2 s). Strict, since most
/// are timed to a 90 second TV cut.
const _maxDiffSec = 2;

/// A karaoke that is this song: its page's id, its file, who made it and the
/// languages it is sung in.
typedef MugenHit = ({String kid, String file, List<String> authors, List<String> langs});

List<Map> _tags(Map k, String type) => [
  for (final t in k[type] is List ? k[type] as List : const [])
    if (t is Map && t['name'] is String) t,
];
List<String> _names(Map k, String type) => [for (final t in _tags(k, type)) (t['name'] as String).trim()];

/// One karaoke of an answer, or null when it is not theirs to license or has no
/// file ([_unclear]).
MugenHit? mugenHit(Object? k) {
  if (k is! Map || k['repository'] != 'kara.moe') return null;
  final kid = '${k['kid']}', authors = _names(k, 'authors');
  final infos = [
    for (final l in k['lyrics_infos'] is List ? k['lyrics_infos'] as List : const [])
      if (l is Map) l,
  ];
  final file = '${(infos.where((l) => l['default'] == true).firstOrNull ?? infos.firstOrNull)?['filename']}';
  if (!_kid.hasMatch(kid) || !_file.hasMatch(file) || authors.isEmpty) return null;
  if ([...authors, ..._names(k, 'groups')].any((n) => _unclear.contains(nameKey(n)))) return null;
  return (kid: kid, file: file, authors: authors, langs: _names(k, 'langs'));
}

List<String> _titles(Map k) => [
  for (final t in [...k['titles'] is Map ? (k['titles'] as Map).values : const [], ...k['titles_aliases'] is List ? k['titles_aliases'] as List : const []])
    '$t',
];

/// Its singers under every spelling the answer has: "Kenshi Yonezu", "Yonezu Kenshi", 米津玄師.
List<String> _singers(Map k, Map i18n) => [
  for (final t in [..._tags(k, 'singers'), ..._tags(k, 'singergroups')])
    for (final n in [t['name'], ...i18n[t['tid']] is Map ? (i18n[t['tid']] as Map).values : const []]) '$n',
];

Map _i18n(Object? json) => json is Map && json['i18n'] is Map ? json['i18n'] as Map : const {};

/// The search answer's karaoke of this song: the title and the singer are its
/// own and the length fits, the exact title first, then the nearest length.
MugenHit? mugenPick(Object? json, String title, String artist, int seconds) {
  final found = json is Map ? json['content'] : null, i18n = _i18n(json);
  if (found is! List || seconds <= 0) return null;
  final want = nameKey(searchTitle(title)), singer = nameKey(artist);
  ({bool exact, double off, MugenHit hit})? best;
  for (final k in found) {
    final hit = mugenHit(k);
    if (hit == null || k['duration'] is! num) continue;
    final versions = [for (final v in _names(k as Map, 'versions')) nameKey(v)];
    if (versions.any((v) => _otherVersions.contains(v) && !' ${nameKey(title)} '.contains(' $v '))) continue;
    final off = ((k['duration'] as num) - seconds).abs().toDouble();
    if (off > _maxDiffSec) continue;
    final titles = [for (final t in _titles(k)) nameKey(searchTitle(t))];
    final exact = titles.any((t) => t.replaceAll(' ', '') == want.replaceAll(' ', ''));
    if (!exact && !titles.any((t) => sameName(want, t) == true)) continue;
    final sung = [for (final n in _singers(k, i18n)) _sameSinger(singer, nameKey(n))];
    // Not one it can be compared with: only the very same title will do, and no cover.
    if (!sung.contains(true) && (sung.contains(false) || !exact || versions.contains('cover'))) continue;
    if (best == null || (exact && !best.exact) || (exact == best.exact && off < best.off)) best = (exact: exact, off: off, hit: hit);
  }
  return best?.hit;
}

/// Every karaoke of a search answer, for picking one by hand.
List<LyricMatch> mugenMatches(Object? json) => [
  for (final k in (json is Map && json['content'] is List ? json['content'] as List : const []).where((k) => mugenHit(k) != null).take(matchesPerSource))
    () {
      final titles = _titles(k as Map), singers = _singers(k, _i18n(json)), versions = _names(k, 'versions');
      return LyricMatch(
        pick: (source: mugenSource, id: '${k['kid']}'),
        timing: SheetTiming.words,
        // The version by its name, since that is what is wrong with most of them.
        title: '${titles.firstOrNull ?? ''}${versions.isEmpty ? '' : ' (${versions.join(', ')})'}',
        artist: _names(k, 'singers').followedBy(_names(k, 'singergroups')).join(', '),
        titles: [for (final t in titles) '$t${versions.isEmpty ? '' : ' (${versions.join(', ')})'}'],
        artists: [for (final s in singers) s, for (final s in singers) s.split(' ').reversed.join(' ')],
        seconds: secondsOf(k['duration']),
      );
    }(),
];

/// [sameName], whichever way round the family name goes.
bool? _sameSinger(String a, String b) => sameName(a, b) == false && _sorted(a) == _sorted(b) ? true : sameName(a, b);
String _sorted(String s) => (s.split(' ')..sort()).join(' ');

/// Languages not written in Latin letters, whose karaokes are mostly romanized.
const _otherScripts = {'jpn', 'kor', 'chi', 'yue', 'rus', 'ukr', 'ara', 'heb', 'gre', 'tha', 'hin'};
final _otherScript = RegExp(r'(?=\p{L})\P{Script=Latin}', unicode: true);

bool _inLatin(List<LyricLine> lines, List<String> langs) =>
    langs.any(_otherScripts.contains) && lines.where((l) => _otherScript.hasMatch(l.text)).length * 4 < lines.length;

/// Its file's lines and credit. `romanized`: a song in another script written
/// in Latin letters (romaji), so a sheet in the song's own script is the better
/// one. Null when it has no word times or runs past the song.
({List<LyricLine> lines, SpicyCredit credit, bool held, bool romanized})? parseMugen(String ass, MugenHit hit, int seconds) {
  final lines = parseAssKaraoke(ass);
  if (lines == null || !_kid.hasMatch(hit.kid) || hit.authors.isEmpty) return null;
  if (seconds > 0 && lines.last.start! > (seconds + _maxDiffSec) * _ticksPerSec) return null;
  return (
    lines: lines,
    held: hasRealWordEnds(lines),
    romanized: _inLatin(lines, hit.langs),
    credit: (provider: mugenProvider, url: 'https://kara.moe/kara/${hit.kid}', uploader: null, maker: (name: hit.authors.join(', '), url: null)),
  );
}

/// The same from Cascade Server, which picked the song and passes its file on.
({List<LyricLine> lines, SpicyCredit credit, bool held, bool romanized})? parseMugenAnswer(Object? json, int seconds) {
  if (json case {'kid': String kid, 'file': String file, 'authors': List authors, 'langs': List langs, 'ass': String ass}) {
    return parseMugen(ass, (kid: kid, file: file, authors: authors.whereType<String>().toList(), langs: langs.whereType<String>().toList()), seconds);
  }
  return null;
}

/// Whether a credit is Karaoke Mugen's, which has the licence on it too.
bool isMugenCredit(SpicyCredit? c) => c?.provider == mugenProvider;

/// Whether a karaoke starts where [synced], the same song's line times, does
/// (within 1.5 s). A video as long as the song can still open on a scene, and
/// then every word would be late. The first lines of a sheet can be its title
/// or credits, so any of its first four will do.
bool mugenStartsWith(List<LyricLine> lines, List<LyricLine>? synced) {
  final first = lines.firstOrNull?.start, starts = [for (final l in synced ?? const <LyricLine>[]) ?l.start].take(4);
  return first == null || starts.isEmpty || starts.any((s) => (s - first).abs() <= _startSlack);
}

const _ticksPerSec = 10000000;
const _ticksPerCs = 100000;
const _startSlack = 15000000;

final _event = RegExp(r'^(Comment|Dialogue):\s*(.*)$');
final _time = RegExp(r'^(\d+):(\d\d):(\d\d)[.:](\d\d)$');
final _piece = RegExp(r'\{([^}]*)\}|([^{]+)');
final _k = RegExp(r'\\[kK][fo]?(\d+)');

/// The lines of an .ass karaoke, each syllable with its own time, or null when
/// it has none. The timed source is in `Comment` lines marked `karaoke`; the
/// `fx` lines beside them are effects made from it. A few files have only
/// `Dialogue` lines, timed themselves.
///
/// A syllable is `{\k37}text`, 37 hundredths of a second long, and an empty one
/// is a pause. Syllables of one word touch, a space ends the word.
List<LyricLine>? parseAssKaraoke(String ass) {
  final source = <LyricLine>[], shown = <LyricLine>[];
  for (final raw in ass.split('\n')) {
    final m = _event.firstMatch(raw.trim());
    if (m == null || !raw.contains(_k)) continue;
    // Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    final f = m[2]!.split(',');
    if (f.length < 10) continue;
    final effect = f[8].trim().toLowerCase(), start = _assTicks(f[1]);
    if (start == null) continue;
    final into = effect == 'karaoke' ? source : (m[1] == 'Dialogue' && effect.isEmpty ? shown : null);
    if (into == null) continue;
    final line = _assLine(start, f.skip(9).join(','));
    if (line != null) into.add(line);
  }
  final lines = source.isNotEmpty ? source : shown;
  if (lines.where((l) => l.words!.length > 1).length * 2 < lines.length || lines.isEmpty) return null;
  final order = [for (final (i, l) in lines.indexed) (i, l)]
    ..sort((a, b) => a.$2.start != b.$2.start ? a.$2.start!.compareTo(b.$2.start!) : a.$1.compareTo(b.$1));
  final seen = <String>{};
  // The same line drawn in two places is one line.
  return [
    for (final (_, l) in order)
      if (seen.add('${l.start} ${l.text}')) l,
  ];
}

int? _assTicks(String s) {
  final m = _time.firstMatch(s.trim());
  return m == null ? null : (int.parse(m[1]!) * 3600 + int.parse(m[2]!) * 60 + int.parse(m[3]!)) * _ticksPerSec + int.parse(m[4]!) * _ticksPerCs;
}

LyricLine? _assLine(int start, String text) {
  final words = <LyricWord>[];
  var at = start, end = start;
  // Whether the words so far are followed by a space.
  var space = false;
  void add(String raw) {
    // Furigana: "kanji|reading", and "#|reading" for more of the same kanji.
    final reading = raw.indexOf(RegExp(r'[|｜]'));
    final t = (reading < 0 ? raw : raw.substring(0, reading)).replaceAll(RegExp(r'\\[Nnh]'), ' ');
    final bare = t.trim();
    if (reading >= 0 && (bare == '#' || bare == '＃')) {
      if (words.isNotEmpty) words.last.end = end;
      return;
    }
    if (bare.isEmpty) {
      if (t.isNotEmpty) space = true;
      return;
    }
    if (words.isNotEmpty && (space || t.startsWith(' ') || t.startsWith('\u3000'))) words.last.text += ' ';
    words.add(LyricWord(at, end, bare));
    space = t.trimRight().length != t.length;
  }

  var pending = '';
  for (final m in _piece.allMatches(text)) {
    if (m[2] case final t?) {
      pending += t;
      continue;
    }
    for (final k in _k.allMatches(m[1]!)) {
      add(pending);
      pending = '';
      at = end;
      end = at + int.parse(k[1]!) * _ticksPerCs;
    }
  }
  add(pending);
  if (words.isEmpty) return null;
  for (var i = 0; i + 1 < words.length; i++) {
    words[i].end = max(words[i].start, min(words[i].end!, words[i + 1].start));
  }
  return LyricLine(words.first.start, words.last.end, words.map((w) => w.text).join(), words);
}
