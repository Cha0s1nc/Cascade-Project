// iTunes album art, ported from the desktop's itunes-art.ts and renderer.js's
// fetchItunesArt: public, keyless, needs no reachable server. Used for the
// Discord presence, which fetches large_image from Discord's own servers, so a
// Jellyfin URL (private host, token in it) never works there.
//
// The search is fuzzy and results[0] is often a tribute or someone else's
// single, so candidates are matched against what was asked for; no match is
// no art (Discord shows the app icon), never the wrong art.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

String _clean(String s) {
  // ponytail: strips the common Latin accents by hand (Dart has no NFD in the
  // stdlib); a letter outside the table just drops out like punctuation.
  const from = 'àáâãäåèéêëìíîïòóôõöùúûüýÿñç', to = 'aaaaaaeeeeiiiiooooouuuuyync';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

/// [_clean] minus edition furniture: "(Deluxe Edition)", "- Single", "- EP".
String _base(String s) =>
    _clean(s.replaceAll(RegExp(r'\s*[(\[][^)\]]*[)\]]'), ' ').replaceAll(RegExp(r'\s+-\s+(single|ep)\s*$', caseSensitive: false), ''));

/// Whether two artist spellings plausibly name the same act.
// ponytail: substring match, as the desktop's; only a tiebreak or a gate for an
// already title-matched album.
bool itunesArtistMatches(String got, String want) {
  final w = _base(want);
  if (w.isEmpty) return true;
  final g = _base(got);
  return g.isNotEmpty && (g == w || g.contains(w) || w.contains(g));
}

const _compilationArtists = {'various artists', 'various', 'va'};

/// The best-matching album's artwork at [size] px, or null when nothing fits.
String? pickItunesArt(List<Object?>? results, String artist, String album, {int size = 600}) {
  final wantAlbum = _base(album), wantArtist = _base(artist);
  final anyArtist = wantArtist.isEmpty || _compilationArtists.contains(wantArtist);
  String? best;
  var bestScore = 0;
  for (final r in results ?? const []) {
    if (r is! Map) continue;
    final url = r['artworkUrl100'];
    if (url is! String || url.isEmpty) continue;
    final name = r['collectionName'] as String? ?? '';
    final by = r['collectionArtistName'] as String? ?? r['artistName'] as String? ?? '';
    final byArtist = itunesArtistMatches(by, wantArtist);
    if (!byArtist && !anyArtist) continue;
    final albumScore = wantAlbum.isEmpty
        ? (byArtist ? 1 : 0)
        : _clean(name) == _clean(album)
        ? 3
        : _base(name) == wantAlbum
        ? 2
        : 0;
    if (albumScore == 0) continue;
    final score = albumScore * 2 + (byArtist ? 1 : 0);
    if (score > bestScore) {
      bestScore = score;
      best = url;
    }
  }
  return best?.replaceFirst(RegExp(r'\d+x\d+bb'), '${size}x${size}bb');
}

// ponytail: unbounded maps; one entry per album or artist played in a run.
final _art = <String, Future<String?>>{};
final _discog = <String, Future<List<Object?>>>{};
http.Client? itunesClient;
http.Client get _http => itunesClient ??= http.Client();
const _timeout = Duration(seconds: 7);

Future<Object?> _get(String path, Map<String, String> q) async {
  final r = await _http.get(Uri.https('itunes.apple.com', path, q)).timeout(_timeout);
  // A 403 is iTunes' ~20 a minute limit, not an answer about the album.
  if (r.statusCode != 200) throw StateError('itunes ${r.statusCode}');
  return jsonDecode(r.body);
}

/// The artist's albums, for when the search index lacks the album.
Future<List<Object?>> _discography(String artist) {
  final key = artist.toLowerCase();
  return _discog[key] ??= () async {
    try {
      final a = ((await _get('/search', {'term': artist, 'entity': 'musicArtist', 'limit': '1'}) as Map)['results'] as List?)?.firstOrNull;
      if (a is! Map || a['artistId'] == null || !itunesArtistMatches(a['artistName'] as String? ?? '', artist)) return const <Object?>[];
      final r = await _get('/lookup', {'id': '${a['artistId']}', 'entity': 'album', 'limit': '200'}) as Map;
      return [for (final x in r['results'] as List? ?? const []) if (x is Map && x['wrapperType'] == 'collection') x];
    } catch (_) {
      _discog.remove(key);
      return const <Object?>[];
    }
  }();
}

/// The album's iTunes cover, or null. A failed lookup is forgotten so the next
/// play asks again; a real "never heard of it" is remembered.
Future<String?> itunesArt(String artist, String album) {
  final key = '$artist|||$album'.toLowerCase();
  return _art[key] ??= () async {
    try {
      final d = await _get('/search', {'term': '$artist $album'.trim(), 'entity': 'album', 'limit': '15', 'media': 'music'}) as Map;
      var url = pickItunesArt(d['results'] as List?, artist, album);
      if (url == null && artist.isNotEmpty && album.isNotEmpty) url = pickItunesArt(await _discography(artist), artist, album);
      return url;
    } catch (_) {
      _art.remove(key);
      return null;
    }
  }();
}
