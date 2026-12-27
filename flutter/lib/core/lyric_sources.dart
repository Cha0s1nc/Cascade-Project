// Finding a song on Kugou and Unison: what to ask, and which answers are the
// song being played. Pure; lyrics_fetch.dart does the asking. Ported from
// desktop/src/core/kugou.ts and unison.ts.
import 'lyric_formats.dart';
import 'lyrics.dart';
import 'spicy_lyrics.dart' show SpicyCredit;

final _extra = RegExp(
  r'^(?:feat\b|ft\b|featuring\b|with\b|from\b|bonus\b|deluxe\b|explicit\b|clean\b|album version|single version|original mix|mono\b|stereo\b)|\bremaster(?:ed)?\b',
  caseSensitive: false,
);
final _brackets = RegExp(r'\s*[(\[]([^()\[\]]*)[)\]]');
final _tail = RegExp(r'\s+-\s+([^-]+)$');
final _feat = RegExp(r'\s+(?:feat\.?|ft\.)\s+.*$', caseSensitive: false);

/// A title as other catalogs write it: no "- 2011 Remaster", "(feat. X)" or
/// "[Deluxe]", but a live, acoustic or remix version stays named as one.
String searchTitle(String title) {
  String drop(Match m) => _extra.hasMatch(m[1]!.trim()) ? '' : m[0]!;
  final out = title.replaceAllMapped(_brackets, drop).replaceFirstMapped(_tail, drop).replaceFirst(_feat, '').trim();
  return out.isEmpty ? title.trim() : out;
}

final _various = RegExp(r'^(?:various(?: artists?)?|va|v\.a\.)$', caseSensitive: false);

/// The artist to look a song up by: the album's, but the song's own on a
/// compilation, since no catalog files a song under "Various Artists".
String lookupArtist(String albumArtist, String artist) {
  final album = albumArtist.trim();
  return album.isNotEmpty && !(artist.isNotEmpty && _various.hasMatch(album)) ? album : artist;
}

/// The Kugou searches to try, in order, until one gives lyrics. Its search
/// answers nothing at random for a song it has, so the first is asked twice;
/// the title alone finds songs filed under another spelling of the artist.
List<String> kugouSearches(String title, String artist) {
  final short = searchTitle(title);
  final all = artist.isEmpty ? [title, title, short] : ['$artist - $title', '$artist - $title', '$artist - $short', short];
  return [
    for (final (i, q) in all.indexed)
      if (i < 2 || !all.take(i).contains(q)) q,
  ];
}

const _accents = {
  'a': 'àáâãäåāăą', 'c': 'çćĉċč', 'd': 'ďḍ', 'e': 'èéêëēĕėęě', 'g': 'ĝğġģ', 'h': 'ĥḥ', 'i': 'ìíîïĩīĭįı', 'j': 'ĵ', 'k': 'ķ', 'l': 'ĺļľ',
  'n': 'ñńņňṅ', 'o': 'òóôõöōŏőǒ', 'r': 'ŕŗř', 's': 'śŝşšșṣ', 't': 'ţťțṭ', 'u': 'ùúûüũūŭůűųǔ', 'w': 'ŵ', 'y': 'ýÿŷ', 'z': 'źżž', //
};
final _bare = {
  for (final MapEntry(:key, :value) in _accents.entries)
    for (final c in value.split('')) c: key,
};
final _notName = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final _latin = RegExp(r'^[a-z0-9 ]+$');

String _plain(Object? v) =>
    v is String ? v.toLowerCase().split('').map((c) => _bare[c] ?? c).join().replaceAll(RegExp('[\u0300-\u036f]'), '').replaceAll(_notName, ' ').trim() : '';

/// Whether two names are the same thing: true when one holds the other, false
/// when they differ, null when they cannot be compared (another script, or
/// simplified against traditional Chinese).
bool? _sameName(String a, String b) {
  if (a.isEmpty || b.isEmpty) return null;
  if (' $a '.contains(' $b ') || ' $b '.contains(' $a ') || a.replaceAll(' ', '') == b.replaceAll(' ', '')) return true;
  return _latin.hasMatch(a) && _latin.hasMatch(b) ? false : null;
}

/// Whether a found title and artist are this song's: at least one matches and
/// neither is somebody else's.
bool sameSong(String title, String artist, String foundTitle, String foundArtist) {
  final same = [_sameName(_plain(searchTitle(title)), _plain(searchTitle(foundTitle))), _sameName(_plain(artist), _plain(foundArtist))];
  return !same.contains(false) && same.contains(true);
}

/// A name reduced to its letters and digits for comparing, and [_sameName] of two.
String nameKey(Object? v) => _plain(v);
bool? sameName(String a, String b) => _sameName(a, b);

/// How far a candidate's length may be from the song's (5 s).
const _maxLengthDiffMs = 5000;

/// How many candidates are downloaded per song, at most.
const kugouTries = 3;

/// The candidates that can be this song, nearest length first (in Kugou's own
/// order where equal): the length fits, and of title and artist at least one
/// matches and neither is somebody else's.
List<({String id, String accesskey})> kugouMatches(Object? candidates, String title, String artist, int durationMs) {
  if (candidates is! List) return const [];
  final wantTitle = _plain(searchTitle(title)), wantArtist = _plain(artist);
  final fits = <({int off, int at, String id, String accesskey})>[];
  for (final (i, c) in candidates.indexed) {
    if (c is! Map || c['id'] == null || c['accesskey'] is! String || (c['accesskey'] as String).isEmpty) continue;
    final d = c['duration'];
    final off = durationMs > 0 && d is num && d > 0 ? (d - durationMs).abs().round() : 0;
    final same = [_sameName(wantTitle, _plain(searchTitle('${c['song'] ?? ''}'))), _sameName(wantArtist, _plain(c['singer']))];
    if (off > _maxLengthDiffMs || same.contains(false) || !same.contains(true)) continue;
    // To the second: finer than that says nothing about which sync is better.
    fits.add((off: (off / 1000).round(), at: i, id: '${c['id']}', accesskey: c['accesskey'] as String));
  }
  fits.sort((a, b) => a.off != b.off ? a.off.compareTo(b.off) : a.at.compareTo(b.at));
  return [for (final f in fits) (id: f.id, accesskey: f.accesskey)];
}

/// lrc.red: word-timed TTML for most songs, no key, on two conditions: say who
/// is asking (lyrics_fetch.dart) and link back wherever its data shows. It does
/// not say where its lyrics come from, and they appear to be Apple Music's, so
/// it is off until the person turns it on, with that said beside the switch.
const lrcRedSource = 'lrc.red';

Uri lrcRedSearchUrl(String title, String artist) => Uri.https('lrc.red', '/search.json', {'q': '${searchTitle(title)} $artist'.trim()});
Uri lrcRedLyricsUrl(String isrc) => Uri.https('lrc.red', '/s/$isrc.ttml');

final _isrc = RegExp(r'^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$');

/// How far a hit's length may be from the song's (2 s).
const _maxHitDiffSec = 2;

/// The hit that is this song: title and artist match and the length fits, the
/// exact title first, then the nearest length. Null when there is none.
String? lrcRedPick(Object? json, String title, String artist, int seconds) {
  final hits = json is Map ? json['hits'] : null;
  if (hits is! List || seconds <= 0) return null;
  final wantTitle = _plain(searchTitle(title)), wantArtist = _plain(artist);
  ({bool exact, double off, String isrc})? best;
  for (final h in hits) {
    if (h is! Map || h['isrc'] is! String || !_isrc.hasMatch(h['isrc'] as String) || h['duration'] is! num) continue;
    final name = _plain(searchTitle('${h['title'] ?? ''}')), off = ((h['duration'] as num) - seconds).abs().toDouble();
    final same = [_sameName(wantTitle, name), _sameName(wantArtist, _plain(h['artist']))];
    if (off > _maxHitDiffSec || same.contains(false) || !same.contains(true)) continue;
    final exact = name == wantTitle;
    if (best == null || (exact && !best.exact) || (exact == best.exact && off < best.off)) best = (exact: exact, off: off, isrc: h['isrc'] as String);
  }
  return best?.isrc;
}

/// Its TTML as lines, credited to the song's page there. Null when only the lines are timed.
({List<LyricLine> lines, SpicyCredit credit, bool held})? parseLrcRed(String ttml, String isrc, int seconds) {
  final lines = parseTtmlLyrics(ttml);
  if (lines == null || !lines.any((l) => l.words?.isNotEmpty ?? false) || !_isrc.hasMatch(isrc)) return null;
  if (seconds > 0 && lines.last.start! > seconds * 10000000 + _endToleranceTicks) return null;
  return (lines: lines, held: hasRealWordEnds(lines), credit: (provider: 'Lyrics from lrc.red', url: 'https://lrc.red/s/$isrc', uploader: null, maker: null));
}

/// The words Unison's attribution rules ask for.
const unisonProvider = 'Lyrics from Unison';

/// Whether a credit is Unison's rather than SpicyLyrics'.
bool isUnisonCredit(SpicyCredit? c) => c?.provider == unisonProvider;

/// Unison (unison.betterlyrics.org), Better Lyrics' community lyrics: public,
/// no key, word-timed TTML made by hand. Free to use in an open source app
/// that credits Unison and the submitter, both linked, wherever the lyrics
/// show. Their length match (2 s) keeps other versions out.
Uri unisonUrl(String title, String artist, String album, int seconds) => Uri.https('unison.betterlyrics.org', '/lyrics', {
  'song': searchTitle(title),
  'artist': artist,
  if (album.isNotEmpty) 'album': album,
  if (seconds > 0) 'duration': '$seconds',
});

final _videoId = RegExp(r'^[\w-]{11}$');
final _keyId = RegExp(r'^[0-9a-f]{16,128}$', caseSensitive: false);

/// How far past the end of the file a sync may run before it is for another version (1.5 s).
const _endToleranceTicks = 15000000;

/// An answer's word-timed lines and credit. Null for anything only line-timed
/// or plain (LRCLIB's and the server's to give), for a sync that runs past the
/// song, for one timed to a linked video (it can be another release), and for
/// an answer with no one to credit.
///
/// `held`: whether this sheet's word ends can be trusted for held notes. Most
/// submitters stop a word where the singing stops, some run every word up to
/// the next, so it is judged song by song ([hasRealWordEnds]).
({List<LyricLine> lines, SpicyCredit credit, bool held})? parseUnison(Object? json, int seconds) {
  final d = json is Map ? json['data'] : null;
  if (d is! Map || d['matchedBy'] == 'linked_video' || d['format'] != 'ttml' || d['syncType'] != 'richsync' || d['lyrics'] is! String) return null;
  final by = d['submitter'] is Map ? d['submitter'] as Map : const {}, video = d['videoId'], key = by['keyId'];
  final name = by['displayName'] is String ? (by['displayName'] as String).trim() : '';
  if (name.isEmpty || video is! String || !_videoId.hasMatch(video)) return null;
  final lines = parseTtmlLyrics(d['lyrics'] as String);
  if (lines == null || !lines.any((l) => l.words?.isNotEmpty ?? false)) return null;
  if (seconds > 0 && lines.last.start! > seconds * 10000000 + _endToleranceTicks) return null;
  return (
    lines: lines,
    held: hasRealWordEnds(lines),
    credit: (
      provider: unisonProvider,
      url: 'https://unison.betterlyrics.org/song/$video',
      uploader: (name: name, url: key is String && _keyId.hasMatch(key) ? 'https://unison.betterlyrics.org/curator/$key' : null),
      maker: null,
    ),
  );
}
