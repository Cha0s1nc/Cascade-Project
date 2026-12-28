// SpicyLyrics API response to Cascade's lyric lines, the credit the API's
// terms require, and the pure parts of asking it directly (key and id checks,
// URLs, cache freshness, backoff). Ported from desktop/src/core/spicy-lyrics.ts.
// Every API time is seconds as a float; Cascade keeps ticks (1 s = 10,000,000).
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:math';

import 'lyrics.dart';

const _ticksPerSec = 10000000;

/// A person credited on a community sync.
typedef SpicyContributor = ({String name, String? url});

/// What the lyrics UI must show next to SpicyLyrics lyrics, and Unison's
/// (lyric_sources.dart). [provider] always; uploader and maker only for a
/// community sync. [url] links the provider, which only Unison asks for.
typedef SpicyCredit = ({String provider, String? url, SpicyContributor? uploader, SpicyContributor? maker});

/// Converted lines plus their credit.
typedef SpicyConversion = ({List<LyricLine> lines, SpicyCredit credit});

const _providerLabel = {
  'spicy_lyrics': 'Spicy Lyrics',
  'apple_music': 'Apple Music via Spicy Lyrics',
  'spotify': 'Spotify via Spicy Lyrics',
  'unknown': 'Spicy Lyrics',
};

List _arr(Object? v) => v is List ? v : const [];
String _str(Object? v) => v is String ? v : '';

int? _ticks(Object? sec) => sec is num && sec.isFinite && sec >= 0 ? (sec * _ticksPerSec).round() : null;

/// Only an https link is ever handed to the OS: it came from a third party.
String? safeCreditUrl(Object? url) {
  if (url is! String) return null;
  final u = Uri.tryParse(url);
  return u != null && u.scheme == 'https' && u.host.isNotEmpty ? u.toString() : null;
}

SpicyContributor? _contributor(Object? v) {
  if (v is! Map) return null;
  final name = _str(v['username']).trim();
  return name.isEmpty ? null : (name: name, url: safeCreditUrl(v['url']));
}

/// The credit for a response body. Uploader and maker are read only for a community sync.
SpicyCredit spicyCredit(Object? body) {
  final b = body is Map ? body : const {};
  final source = _providerLabel.containsKey(_str(b['source'])) ? _str(b['source']) : 'unknown';
  final attr = source == 'spicy_lyrics' && b['UploadAttribution'] is Map ? b['UploadAttribution'] as Map : null;
  return (
    provider: _providerLabel[source]!,
    url: null,
    uploader: attr == null ? null : _contributor(attr['Uploader']),
    maker: attr == null ? null : _contributor(attr['Maker']),
  );
}

List<LyricWord> _groupWords(Object? group) {
  final out = <LyricWord>[];
  final syls = group is Map ? _arr(group['Syllables']) : const [];
  int? prevEnd = group is Map ? _ticks(group['StartTime']) : null;
  for (var i = 0; i < syls.length; i++) {
    final s = syls[i];
    if (s is! Map) continue;
    final text = _str(s['Text']);
    if (text.isEmpty) continue;
    final start = _ticks(s['StartTime']) ?? prevEnd;
    if (start == null) continue;
    final end = _ticks(s['EndTime']);
    final last = i == syls.length - 1;
    out.add(LyricWord(start, end, text + (s['IsPartOfWord'] == true || last ? '' : ' ')));
    prevEnd = end ?? start;
  }
  return out;
}

List<LyricLine> _syllableLines(List content) {
  final lines = <LyricLine>[];
  for (final c in content) {
    if (c is! Map) continue;
    final words = _groupWords(c['Lead']);
    final background = <LyricWord>[];
    for (final bg in _arr(c['Background'])) {
      final bw = _groupWords(bg);
      if (bw.isEmpty) continue;
      if (background.isNotEmpty) background.last.text = '${background.last.text.trimRight()} ';
      background.addAll(bw);
    }
    if (words.isEmpty) continue;
    final lead = c['Lead'] is Map ? c['Lead'] as Map : const {};
    final start = _ticks(lead['StartTime']) ?? words.first.start;
    final end = _ticks(lead['EndTime']) ?? words.last.end;
    final text = words.map((w) => w.text).join().trim();
    if (text.isNotEmpty) {
      lines.add(LyricLine(start, end, text, words, background: background.isEmpty ? null : background, opposite: c['OppositeAligned'] == true));
    }
  }
  return lines;
}

List<LyricLine> _lineLines(List content) {
  final lines = <LyricLine>[];
  for (final c in content) {
    if (c is! Map) continue;
    final text = _str(c['Text']).trim();
    final start = _ticks(c['StartTime']);
    if (text.isNotEmpty && start != null) lines.add(LyricLine(start, _ticks(c['EndTime']), text, null, opposite: c['OppositeAligned'] == true));
  }
  return lines;
}

/// Untimed lines have a null start, the same shape LRCLIB's plain lyrics use.
List<LyricLine> _staticLines(List list) => [
  for (final l in list)
    if (l is Map && _str(l['Text']).trim().isNotEmpty) LyricLine(null, null, _str(l['Text']).trim(), null),
];

/// How far past the end of the file a sync may run before it is another version (seconds).
const spicyEndToleranceSec = 1.5;

/// Whether a sync can belong to the file being played: a sync whose EndTime runs past the file's length is for a longer version. Passes when there is nothing to judge.
bool spicyFitsTrack(Object? raw, double durationSec) {
  final body = raw is Map && raw['Body'] is Map ? raw['Body'] : raw;
  final end = body is Map ? body['EndTime'] : null;
  if (end is! num || !end.isFinite || !(durationSec > 0)) return true;
  return end <= durationSec + spicyEndToleranceSec;
}

/// Converts a SpicyLyrics response (the envelope or just its Body) into lines and credit. Null when nothing is usable.
SpicyConversion? convertSpicyLyrics(Object? raw) {
  final body = raw is Map && raw['Body'] is Map ? raw['Body'] : raw;
  if (body is! Map) return null;
  final List<LyricLine> lines;
  switch (body['Type']) {
    case 'Syllable':
      lines = _syllableLines(_arr(body['Content']));
    case 'Line':
      lines = _lineLines(_arr(body['Content']));
    case 'Static':
      lines = _staticLines(_arr(body['Lines']));
    default:
      return null;
  }
  return lines.isEmpty ? null : (lines: lines, credit: spicyCredit(body));
}

final _bareId = RegExp(r'^[A-Za-z0-9]{22}$');
final _uriId = RegExp(r'^spotify:track:([A-Za-z0-9]{22})$');
final _linkId = RegExp(r'^(?:https?://)?open\.spotify\.com/(?:intl-[a-z-]+/)?(?:embed/)?track/([A-Za-z0-9]{22})(?:[/?#].*)?$', caseSensitive: false);

/// The Spotify track id in a pasted share link, spotify:track: URI or bare id. Null otherwise.
String? parseSpotifyTrackId(Object? input) {
  if (input is! String) return null;
  final s = input.trim();
  if (_bareId.hasMatch(s)) return s;
  return _uriId.firstMatch(s)?[1] ?? _linkId.firstMatch(s)?[1];
}

final _spicyKey = RegExp(r'^sl_(sk|pk)_[A-Za-z0-9_-]{8,256}$');

/// A SpicyLyrics key as the dashboard hands it out: secret or public.
bool isSpicyKey(Object? v) => v is String && _spicyKey.hasMatch(v.trim());

/// A Spotify track id: 22 base62 characters.
bool isSpotifyTrackId(Object? v) => v is String && _bareId.hasMatch(v);

/// Ids tried per song, most likely first.
const maxSpicyCandidates = 3;

/// How long a SpicyLyrics miss stops the same track being asked again.
const spicyMissMs = 24 * 60 * 60 * 1000;

/// How long a SpicyLyrics answer is kept (25 days, under the terms' 30).
const spicyCacheMs = 25 * 24 * 60 * 60 * 1000;

/// Whether an answer saved at [savedAtMs] is still kept. A future date is not trusted.
bool spicyCacheFresh(Object? savedAtMs, int nowMs) => savedAtMs is num && savedAtMs.isFinite && savedAtMs <= nowMs && nowMs - savedAtMs < spicyCacheMs;

/// The lyrics URL for a Spotify id.
String spicyLyricsUrl(String spotifyId) => 'https://api.spicylyrics.org/v1/lyrics/${Uri.encodeComponent(spotifyId)}';

/// Whether [status] (null for no answer) is a source in trouble rather than its answer about a song.
bool sourceDown(int? status) => status == null || status == 408 || status == 429 || status >= 500;

/// How long to leave a service alone after it answered [status], from Retry-After (seconds or a date) or X-RateLimit-Reset-In. 60 s for a bare 429, else 0. Capped at a day.
int backoffMs(int status, {String? retryAfter, String? resetIn, required int nowMs}) {
  int cap(num ms) => max(0, min(ms, 24 * 60 * 60 * 1000)).toInt();
  final ra = (retryAfter ?? '').trim();
  if (ra.isNotEmpty) {
    if (RegExp(r'^\d+$').hasMatch(ra)) return cap(int.parse(ra) * 1000);
    DateTime? at;
    try {
      at = HttpDate.parse(ra);
    } catch (_) {
      at = DateTime.tryParse(ra);
    }
    if (at != null) return cap(at.millisecondsSinceEpoch - nowMs);
  }
  final reset = double.tryParse((resetIn ?? '').trim());
  if (status == 429 && resetIn != null && resetIn.isNotEmpty && reset != null && reset.isFinite) return cap(reset * 1000);
  return status == 429 ? 60000 : 0;
}

/// A match picked at another source, by its name there (lyrics_fetch.dart) and
/// that source's own id for it.
typedef LyricPick = ({String source, String id});

/// A person's fix for one song (data-model.md SpicyLyrics override): a pinned
/// SpicyLyrics match or one picked at another source, a timing shift, or both.
/// Kept per account in the store key spicyOverrides, where the classic app
/// reads the SpicyLyrics ones too. A match its source no longer has falls back
/// to the automatic one (lyrics_fetch.dart) and keeps the shift.
typedef SpicyOverride = ({String? spicyId, int offsetMs, LyricPick? pick});

/// The furthest a sync can be nudged either way.
const maxSpicyOffsetMs = 5000;

/// The secret-store slot (accounts.dart TokenStore) for the person's own key, one per computer.
const spicyKeySlot = 'spicylyrics';

/// Why a key cannot be saved, or null when it can (spicy-client.js
/// spicy-set-key). A public key would fail every request as a plain 403,
/// which reads as "no lyrics", so it is refused here.
String? spicyKeyProblem(String key) {
  if (!isSpicyKey(key)) return "That doesn't look like a Spicy Lyrics key (sl_sk_...).";
  if (key.trim().startsWith('sl_pk_')) return "That's a public key (sl_pk_...), which Spicy Lyrics refuses outside a website. Paste the app's secret key (sl_sk_...).";
  return null;
}

/// How long a song ListenBrainz knew no Spotify id for waits before asking again.
const spotifyIdRetryMs = 7 * 24 * 60 * 60 * 1000;

/// ListenBrainz Labs' keyless metadata lookup, as the plugin asks it.
String listenBrainzUrl(String artist, String album, String title) =>
    'https://labs.api.listenbrainz.org/spotify-id-from-metadata/json?artist_name=${Uri.encodeQueryComponent(artist)}&release_name=${Uri.encodeQueryComponent(album)}&track_name=${Uri.encodeQueryComponent(title)}';

/// The Spotify ids in a ListenBrainz answer, first match first, no repeats.
List<String> spotifyIdsFromListenBrainz(Object? body) {
  final first = body is List && body.isNotEmpty ? body.first : null;
  final list = first is Map && first['spotify_track_ids'] is List ? first['spotify_track_ids'] as List : const [];
  return {
    for (final v in list)
      if (isSpotifyTrackId(v)) v as String,
  }.toList();
}

SpicyOverride? _override(Object? id, Object? offset, Object? picked) {
  final spicyId = isSpotifyTrackId(id) ? id as String : null;
  // One or the other: a SpicyLyrics pin wins, as the classic app would have it.
  final pick = switch (picked) {
    {'source': String source, 'id': String id} when spicyId == null && source.isNotEmpty && id.isNotEmpty && id.length <= 500 => (source: source, id: id),
    _ => null,
  };
  final ms = offset is num && offset.isFinite ? offset.round().clamp(-maxSpicyOffsetMs, maxSpicyOffsetMs) : 0;
  return spicyId == null && pick == null && ms == 0 ? null : (spicyId: spicyId, offsetMs: ms, pick: pick);
}

/// spicyOverrides as stored, `{itemId: {spicyId?, offsetMs, pick?: {source, id}}}`. Anything malformed is dropped.
Map<String, SpicyOverride> parseSpicyOverrides(String? json) {
  Object? d;
  try {
    d = json == null ? null : jsonDecode(json);
  } catch (_) {}
  return {
    if (d is Map)
      for (final MapEntry(:key, :value) in d.entries)
        if (key is String && value is Map) key: ?_override(value['spicyId'], value['offsetMs'], value['pick']),
  };
}

String encodeSpicyOverrides(Map<String, SpicyOverride> m) => jsonEncode({
  for (final MapEntry(:key, :value) in m.entries)
    key: {
      'spicyId': ?value.spicyId,
      'offsetMs': value.offsetMs,
      if (value.pick case final p?) 'pick': {'source': p.source, 'id': p.id},
    },
});

/// [m] with [itemId]'s fix set (the shift clamped), or removed when it pins nothing and shifts nothing.
Map<String, SpicyOverride> withSpicyOverride(Map<String, SpicyOverride> m, String itemId, {String? spicyId, int offsetMs = 0, LyricPick? pick}) {
  final o = _override(spicyId, offsetMs, pick == null ? null : {'source': pick.source, 'id': pick.id}), out = {...m};
  if (o == null) {
    out.remove(itemId);
  } else {
    out[itemId] = o;
  }
  return out;
}

/// Copies of [lines] with every line and word time moved [offsetMs] later (earlier when negative), never before 0. Untimed lines stay untimed.
List<LyricLine> shiftLyrics(List<LyricLine> lines, int offsetMs) {
  if (offsetMs == 0) return lines;
  final d = offsetMs * 10000;
  int at(int t) => max(0, t + d);
  int? maybe(int? t) => t == null ? null : at(t);
  List<LyricWord>? words(List<LyricWord>? w) => w?.map((x) => LyricWord(at(x.start), maybe(x.end), x.text)).toList();
  return [for (final l in lines) LyricLine(maybe(l.start), maybe(l.end), l.text, words(l.words), background: words(l.background), opposite: l.opposite)];
}

/// One release a search found.
typedef SpicyTrack = ({String id, String title, String artists, String? album, double? seconds, String tier});

/// GET /v1/tracks/search (API v1.1.0): [title] with artist, album and length, or free text [q], never both. Needs the person's own key.
Uri spicySearchUrl({String? q, String? title, String? artist, String? album, double? seconds}) {
  String? field(String? v) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? null : (t.length > 200 ? t.substring(0, 200) : t);
  }

  final t = field(title);
  return Uri.https('api.spicylyrics.org', '/v1/tracks/search', {
    if (t == null)
      'q': ?field(q)
    else ...{
      'title': t,
      'artist': ?field(artist),
      'album': ?field(album),
      if (seconds != null && seconds > 0 && seconds <= 86400) 'duration': '$seconds',
    },
  });
}

/// A search answer, best first, each result followed by its other releases. Ids come from a third party, so each is checked.
List<SpicyTrack> parseSpicySearch(Object? json) {
  final body = json is Map ? json['Body'] : null;
  final out = <SpicyTrack>[], seen = <String>{};
  double? secs(Object? v) => v is num && v.isFinite && v > 0 ? v.toDouble() : null;
  for (final r in body is Map ? _arr(body['results']) : const []) {
    if (r is! Map) continue;
    final artists = _arr(r['artists']).whereType<String>().join(', '), title = _str(r['title']), tier = _str(r['tier']);
    for (final v in [r, ..._arr(r['variants'])]) {
      final id = v is Map ? v['id'] : null;
      if (!isSpotifyTrackId(id) || !seen.add(id as String)) continue;
      out.add((id: id, title: title, artists: artists, album: v['album'] is String ? v['album'] as String : null, seconds: secs(v['duration']), tier: tier));
    }
  }
  return out;
}
