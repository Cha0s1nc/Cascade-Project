// Where lyrics come from, as renderer.js fetchLyricsFrom does it: SpicyLyrics
// through the Cascade Server plugin when it has a key, else the first of
// Unison and Kugou (word timed), LRCLIB and Jellyfin's own, all asked at once. A source
// can be forced instead. Results, misses included, are kept per song; nothing
// found while a source did not answer is asked for again later.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;

import 'package:http/http.dart' as http;

import 'package:cascade/core/amll.dart';
import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/karaoke_mugen.dart';
import 'package:cascade/core/lrcmux.dart';
import 'package:cascade/core/lyric_formats.dart';
import 'package:cascade/core/lyric_match.dart';
import 'package:cascade/core/lyric_sources.dart';
import 'package:cascade/core/lyrics.dart';
import 'package:cascade/core/spicy_client.dart';
import 'package:cascade/core/spicy_lyrics.dart';

/// What a fetch found: the lines and where they came from, or that the
/// song is instrumental.
class Lyrics {
  const Lyrics(this.lines, this.source, {this.credit, this.instrumental = false, this.held = false, this.romanized = false});
  final List<LyricLine> lines;
  final String source;
  final SpicyCredit? credit;
  final bool instrumental;

  /// The word ends are where the singing stops, so long notes may swell:
  /// SpicyLyrics, Cascade's own TTML, and Unison sheets that show pauses
  /// (lyrics.dart hasRealWordEnds). Never Kugou, whose words run on over a
  /// pause, so one before a gap would swell with nothing being sung.
  final bool held;

  /// A song in another script written in Latin letters (Karaoke Mugen's romaji).
  final bool romanized;

  bool get synced => lines.isNotEmpty && lines.first.start != null;
  bool get karaoke => lines.any((l) => l.words != null && l.words!.isNotEmpty);
}

/// The sources a person can force, in the menu's order; the ones with a switch
/// only while it is on (settings.dart mugenLyrics, lrcRedLyrics, lrcmuxLyrics).
const lyricSources = ['Unison', 'Kugou', 'LRCLIB', 'Jellyfin'];
List<String> forcedLyricSources({required bool mugen, required bool lrcRed, required bool lrcmux}) => [
  lyricSources.first,
  if (mugen) mugenSource,
  if (lrcRed) lrcRedSource,
  if (lrcmux) lrcmuxSource,
  ...lyricSources.skip(1),
];

/// The forced choices in server-only mode: the Cascade Server plugin's own
/// files of that kind (the desktop's cascade-karaoke and cascade-synced).
const serverLyricSources = ['Karaoke', 'Synced'];

/// Credits and "Title - " prefixes some sources put in as lines.
RegExp _meta(String title) => RegExp(
  '^${RegExp.escape(title)}\\s*-\\s*|'
  '^(composed|written|produced|arranged|performed|lyrics|music|words|publisher|作词|作曲|编曲|编词|制作人)\\s*(by)?\\s*[:：]',
  caseSensitive: false,
);

const _krcKey = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105];

/// A KRC download: skip the 'krc1' magic, XOR with the fixed key, inflate.
String decryptKrc(String base64Content) {
  final raw = base64Decode(base64Content).sublist(4);
  for (var i = 0; i < raw.length; i++) {
    raw[i] ^= _krcKey[i % 16];
  }
  return utf8.decode(zlib.decode(raw));
}

/// An LRCLIB record's lyrics: word timed, else line timed, else plain.
Lyrics? _lrclibSheet(Map d) {
  if (d['instrumental'] == true) return const Lyrics([], 'LRCLIB', instrumental: true);
  final lines = parseLRC(d['syncedLyrics'] as String? ?? '');
  final timed = d['lyricsfile'] is String ? parseLyricsfile(d['lyricsfile'] as String, lines) : null;
  if (timed != null) return Lyrics(timed, 'LRCLIB', held: hasRealWordEnds(timed));
  if (lines.isNotEmpty) return Lyrics(lines, 'LRCLIB');
  final plain = d['plainLyrics'] as String?;
  return plain != null && plain.isNotEmpty ? Lyrics(_plain(plain), 'LRCLIB (plain)') : null;
}

/// What one source found for Fix the match. `failed`: it could not be asked.
typedef SourceFound = ({String source, List<LyricMatch> found, bool failed});

List<LyricLine> _plain(String text) => [
  for (final t in text.split('\n').map((t) => t.trim()))
    if (t.isNotEmpty) LyricLine(null, null, t, null),
];

class LyricsFetcher {
  LyricsFetcher(this.jf, {http.Client? client, this.spicyKey, SpicyClient? direct, this.local, this._now = DateTime.now})
    : _http = client ?? http.Client(),
      _direct = direct ?? (_sharedDirect ??= SpicyClient(http.Client()));
  final Jellyfin jf;
  final http.Client _http;
  final DateTime Function() _now;

  /// The person's own SpicyLyrics key (spicy_lyrics.dart spicyKeySlot), for a
  /// server without Cascade Server; the plugin asks with the server's key.
  final Future<String?> Function()? spicyKey;
  final SpicyClient _direct;

  /// Local mode (core/local_library.dart lyricsFor): a song's own lyrics, the
  /// .lrc beside it or the ones in its tags, asked where Jellyfin's would be.
  /// There is no server, so no plugin either.
  final Future<({String text, bool synced})?> Function(String id)? local;

  /// One per computer, as its cache is.
  static SpicyClient? _sharedDirect;

  Future<String?> _ownKey() async {
    final k = await spicyKey?.call();
    return k != null && spicyKeyProblem(k) == null ? k.trim() : null;
  }

  /// With Offline Mode on, the lyrics saved with a download (Local mode still
  /// asks as usual), and what to do with ones found for a downloaded song.
  Lyrics? Function(String id)? saved;
  void Function(String id, Lyrics found)? onFound;

  static const _timeout = Duration(seconds: 8);

  /// For Karaoke Mugen's search and file together: the others wait on it too.
  static const _mugenTimeout = Duration(seconds: 6);

  /// For all of Kugou's searches and downloads together: the others wait on it.
  static const _kugouTimeout = Duration(seconds: 10);
  static const _agent = {'User-Agent': 'Cascade Flutter (https://cascade.chaosinc.xyz)'};

  /// What lrc.red and lrcmux ask for: the app, a link and an address to reach us.
  static const _contactAgent = {'User-Agent': 'Cascade Flutter (https://cascade.chaosinc.xyz; contact@chaosinc.xyz)'};

  /// When lrcmux may be asked next: one at a time, and later when it says so.
  static DateTime _lrcmuxNext = DateTime(0);

  /// lrcmux's answer, at its pace: null for a miss, or while it wants to be left alone.
  Future<Object?> _askLrcmux(Uri url, {void Function()? unanswered}) async {
    final now = DateTime.now(), wait = _lrcmuxNext.difference(now);
    if (wait > _timeout) {
      unanswered?.call(); // told to stay away for a while
      return null;
    }
    _lrcmuxNext = (wait.isNegative ? now : _lrcmuxNext).add(lrcmuxSpacing);
    if (!wait.isNegative) await Future<void>.delayed(wait);
    final res = await _http.get(url, headers: _contactAgent).timeout(_timeout);
    if (res.statusCode == 429) {
      _lrcmuxNext = DateTime.now().add(Duration(seconds: int.tryParse(res.headers['retry-after'] ?? '') ?? 60));
    }
    if (sourceDown(res.statusCode)) unanswered?.call();
    return res.statusCode == 200 ? jsonDecode(utf8.decode(res.bodyBytes)) : null;
  }

  final _cache = <String, Lyrics?>{};

  /// Songs nothing was found for while a source did not answer: when to ask
  /// again, a minute later at first and twice as long each time, to half an hour.
  final _again = <String, ({DateTime at, int tries})>{};

  /// Server-only mode (the desktop's serverOnlyMode): only the Cascade Server
  /// plugin is asked, so no lyrics provider outside the server hears what is
  /// playing. Changing it forgets what was found the other way.
  bool get serverOnly => _serverOnly;
  bool _serverOnly = false;
  set serverOnly(bool on) {
    if (on != _serverOnly) _cache.clear();
    _serverOnly = on;
  }

  /// Karaoke Mugen is asked (settings.dart mugenLyrics, on by default), as [lrcRed].
  bool get mugen => _mugen;
  bool _mugen = true;
  set mugen(bool on) {
    if (on != _mugen) _cache.clear();
    _mugen = on;
  }

  /// lrc.red is asked (settings.dart lrcRedLyrics, off by default). Changing it
  /// forgets what was found the other way.
  bool get lrcRed => _lrcRed;
  bool _lrcRed = false;
  set lrcRed(bool on) {
    if (on != _lrcRed) _cache.clear();
    _lrcRed = on;
  }

  /// lrcmux is asked (settings.dart lrcmuxLyrics, off by default), as [lrcRed].
  bool get lrcmux => _lrcmux;
  bool _lrcmux = false;
  set lrcmux(bool on) {
    if (on != _lrcmux) _cache.clear();
    _lrcmux = on;
  }

  /// The plugin: whether it answered, which routes, and what it can do. With no
  /// answer ([_pluginKnown] false) the next song asks again.
  bool _pluginKnown = true;
  Future<({bool present, bool legacy, Set<String> caps})>? _plugin;

  Future<({bool present, bool legacy, Set<String> caps})> plugin() => _plugin ??= () async {
    if (local != null) return (present: false, legacy: false, caps: const <String>{});
    var caps = <String>{};
    Future<int?> status(String path) async {
      try {
        final res = await _http.get(Uri.parse('${jf.server}/$path'), headers: jf.headers).timeout(_timeout);
        if (res.statusCode == 200) {
          try {
            final c = (jsonDecode(res.body) as Map)['capabilities'];
            if (c is List) caps = c.whereType<String>().toSet();
          } catch (_) {}
        }
        return res.statusCode;
      } catch (_) {
        return null;
      }
    }

    final s = await status('CascadeServer/Info');
    _pluginKnown = !sourceDown(s);
    if (s != 404) return (present: true, legacy: false, caps: caps); // unknown counts as present
    final l = await status('CascadeLyrics/Info');
    _pluginKnown = !sourceDown(l);
    return (present: l != 404, legacy: true, caps: caps);
  }();

  static String _pinQuery(String? pin) => pin == null ? '' : '&spotifyId=$pin';

  String _pluginUrl(bool legacy, String id) => legacy ? '${jf.server}/Audio/$id/CascadeLyrics' : '${jf.server}/CascadeServer/Lyrics/$id';

  /// Lyrics made with Cascade Server's editor (or saved by this person): their
  /// own copy or TTML saved for everyone, which the plugin answers ahead of
  /// SpicyLyrics. TTML comes in SpicyLyrics' syllable shape, but is not theirs:
  /// no SpicyLyrics credit, and kept like any other lyrics. Null for anything else.
  Lyrics? edited(Map d) {
    final owner = d['owner'];
    final label = owner == 'mine' ? 'Your lyrics' : 'Cascade';
    if (d['type'] == 'ttml') {
      final conv = convertSpicyLyrics(d['lyrics']);
      return conv == null ? null : Lyrics(conv.lines, label, held: true);
    }
    if (owner != 'mine' || d['lrc'] is! String) return null;
    final lines = parseLRC(d['lrc'] as String);
    return lines.isEmpty ? null : Lyrics(lines, label);
  }

  /// The song's lyrics, or null when no source has them. [forced] is one of
  /// [lyricSources]; a forced answer is not kept. [pin] is the SpicyLyrics
  /// match the person picked for this song (spicy_lyrics.dart SpicyOverride):
  /// asked for first, and when SpicyLyrics no longer has it, the automatic
  /// match is asked for instead. A changed pin needs [forget] first.
  ///
  /// [pick] is a match picked at another source (Fix the match), which comes
  /// before everything else. A source that is off now, or no longer has it, is
  /// passed over for the automatic choice.
  ///
  /// [lookAhead] is a fetch for a song not playing yet: SpicyLyrics asked
  /// from here (no plugin) waits until it plays, so a song only skipped past
  /// tells no one, and that answer is not kept.
  Future<Lyrics?> fetch(Song s, {String? forced, String? pin, LyricPick? pick, bool lookAhead = false}) async {
    // Never kept as an answer: back online, a song without any is asked for.
    if (jf.offline != null && local == null) return _cache[s.id] ?? saved?.call(s.id);
    if (forced == null && has(s.id)) return _cache[s.id];
    if (!isSpotifyTrackId(pin)) pin = null;
    // A source that did not answer: finding nothing then is not "no lyrics".
    var failed = false;
    void unanswered() => failed = true;
    Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
      final res = await _http.get(url, headers: headers);
      if (sourceDown(res.statusCode)) unanswered();
      return res;
    }

    Future<Lyrics?> safe(Future<Lyrics?> Function() f) => f().catchError((Object e) {
      if (e is JellyfinError ? sourceDown(e.status) : e is Exception) unanswered();
      return null;
    });

    if (!_pluginKnown) {
      _plugin = null;
      _pluginKnown = true;
    }
    if (pick != null && forced == null) {
      final l = await safe(() => _picked(s, pick));
      if (l != null) {
        _keep(s.id, l);
        return l;
      }
    }
    final meta = _meta(s.title);
    List<LyricLine> clean(List<LyricLine> l) => l.where((x) => !meta.hasMatch(x.text)).toList();

    final artist = lookupArtist(s.albumArtist, s.artist);

    Future<Lyrics?> unison() async {
      final res = await get(unisonUrl(s.title, artist, s.album, s.seconds), headers: _agent).timeout(_timeout);
      final found = res.statusCode == 200 ? parseUnison(jsonDecode(utf8.decode(res.bodyBytes)), s.seconds) : null;
      return found == null ? null : Lyrics(found.lines, 'Unison', credit: found.credit, held: found.held);
    }

    Future<Lyrics?> red() async {
      if (!_lrcRed) return null;
      final sr = await get(lrcRedSearchUrl(s.title, artist), headers: _contactAgent).timeout(_timeout);
      final isrc = sr.statusCode == 200 ? lrcRedPick(jsonDecode(utf8.decode(sr.bodyBytes)), s.title, artist, s.seconds) : null;
      if (isrc == null) return null;
      final res = await get(lrcRedLyricsUrl(isrc), headers: _contactAgent).timeout(_timeout);
      final found = res.statusCode == 200 ? parseLrcRed(utf8.decode(res.bodyBytes), isrc, s.seconds) : null;
      return found == null ? null : Lyrics(found.lines, lrcRedSource, credit: found.credit, held: found.held);
    }

    Future<Lyrics?> mux() async {
      if (!_lrcmux) return null;
      final found = parseLrcmux(await _askLrcmux(lrcmuxUrl(s.title, artist, s.album, s.seconds), unanswered: unanswered), s.title, artist, s.seconds);
      return found == null ? null : Lyrics(found.lines, lrcmuxSource, credit: found.credit, held: found.held);
    }

    // Which searches, and which answers are this song: lyric_sources.dart.
    Future<Lyrics?> kugou() async {
      final tried = <String>{};
      String? answered; // a search that had candidates is not repeated
      for (final keyword in kugouSearches(s.title, artist)) {
        if (keyword == answered) continue;
        final sr = await get(
          Uri.parse('http://lyrics.kugou.com/search?ver=1&man=yes&client=pc&keyword=${Uri.encodeComponent(keyword)}&duration=${s.seconds * 1000}'),
        );
        final candidates = sr.statusCode == 200 ? (jsonDecode(sr.body) as Map)['candidates'] : null;
        if (candidates is List && candidates.isNotEmpty) answered = keyword;
        for (final c in kugouMatches(candidates, s.title, artist, s.seconds * 1000)) {
          if (tried.length >= kugouTries) return null;
          if (!tried.add(c.id)) continue;
          final dl = await get(
            Uri.parse(
              'http://lyrics.kugou.com/download?ver=1&client=pc&id=${Uri.encodeComponent(c.id)}&accesskey=${Uri.encodeComponent(c.accesskey)}&fmt=krc&charset=utf8',
            ),
          );
          final content = dl.statusCode == 200 ? (jsonDecode(dl.body) as Map)['content'] as String? : null;
          if (content == null || content.isEmpty) continue;
          final lines = clean(parseKrc(decryptKrc(content)));
          // Only word-timed lyrics count; plain lines are LRCLIB's to give.
          if (lines.any((l) => (l.words ?? const []).isNotEmpty)) return Lyrics(lines, 'Kugou');
        }
      }
      return null;
    }

    Future<Lyrics?> lrclib() async {
      final q = {'artist_name': artist, 'track_name': s.title, 'album_name': s.album, 'duration': '${s.seconds}'};
      final res = await get(Uri.https('lrclib.net', '/api/get', q), headers: _agent).timeout(_timeout);
      return res.statusCode == 200 ? _lrclibSheet(jsonDecode(utf8.decode(res.bodyBytes)) as Map) : null;
    }

    Future<Lyrics?> jellyfin() async {
      if (local case final own?) {
        final l = await own(s.id);
        if (l == null) return null;
        final lines = l.synced ? clean(parseLRC(l.text)) : _plain(l.text);
        return lines.isEmpty ? null : Lyrics(lines, l.synced ? 'Your file' : 'Your file (plain)');
      }
      final d = await jf.get('/Audio/${s.id}/Lyrics') as Map;
      final lines = [
        for (final l in (d['Lyrics'] as List? ?? const []).cast<Map>())
          if ((l['Text'] as String? ?? '').isNotEmpty) LyricLine(l['Start'] as int?, null, l['Text'] as String, null),
      ];
      return lines.isEmpty ? null : Lyrics(lines, 'Jellyfin');
    }

    // Asked of the plugin first: the person's own edited lyrics or TTML saved for
    // everyone (with ttml=true), then SpicyLyrics.
    Future<Lyrics?> spicy([String? pin]) async {
      final p = await plugin();
      if (!p.present) {
        final key = await _ownKey();
        if (key == null || lookAhead) return null;
        final artist = s.artist.isEmpty ? s.albumArtist : s.artist;
        final raw = await _direct.find(
          key: key,
          itemId: s.id,
          title: s.title,
          artist: artist,
          album: s.album,
          seconds: s.seconds.toDouble(),
          pin: pin,
          unanswered: unanswered,
        );
        final conv = raw == null ? null : convertSpicyLyrics(raw);
        return conv == null ? null : Lyrics(conv.lines, conv.credit.provider, credit: conv.credit, held: true);
      }
      final ttml = p.caps.contains('ttml-lyrics');
      if (!p.present || !(p.caps.contains('syllable') || ttml)) return null;
      final res = await get(
        Uri.parse('${_pluginUrl(p.legacy, s.id)}?syllable=true&spicyOnly=true${ttml ? '&ttml=true' : ''}${_pinQuery(pin)}'),
        headers: jf.headers,
      ).timeout(_timeout);
      final d = res.statusCode == 200 ? jsonDecode(res.body) as Map : const {};
      if (edited(d) case final e?) return e;
      // A picked match skips the length check: the person chose that release.
      final conv = d['type'] == 'syllable' && (pin != null || spicyFitsTrack(d['spicy'], s.seconds.toDouble())) ? convertSpicyLyrics(d['spicy']) : null;
      if (conv == null) return pin == null ? null : spicy();
      return Lyrics(conv.lines, conv.credit.provider, credit: conv.credit, held: true);
    }

    // AMLL's database is on the server, which has its index, so nothing but the
    // server is asked.
    Future<Lyrics?> amll() async {
      final p = await plugin();
      if (!p.caps.contains('amll')) return null;
      final res = await get(Uri.parse('${_pluginUrl(p.legacy, s.id)}/Amll'), headers: jf.headers).timeout(_timeout);
      final found = res.statusCode == 200 ? parseAmll((jsonDecode(utf8.decode(res.bodyBytes)) as Map)['amll'], s.seconds) : null;
      return found == null ? null : Lyrics(found.lines, amllSource, credit: found.credit, held: found.held);
    }

    // Romaji waits its turn behind the sheets in the song's own script.
    Lyrics? romaji;
    late final line = safe(lrclib);
    Future<Lyrics?> karaoke() async {
      if (!_mugen) return null;
      final sr = await get(mugenSearchUrl(s.title, artist), headers: _contactAgent);
      final hit = sr.statusCode == 200 ? mugenPick(jsonDecode(utf8.decode(sr.bodyBytes)), s.title, artist, s.seconds) : null;
      if (hit == null) return null;
      final res = await get(mugenFileUrl(hit.file), headers: _contactAgent);
      final found = res.statusCode == 200 ? parseMugen(utf8.decode(res.bodyBytes, allowMalformed: true), hit, s.seconds) : null;
      if (found == null || (forced == null && !mugenStartsWith(found.lines, (await line)?.lines))) return null;
      final l = Lyrics(found.lines, mugenSource, credit: found.credit, held: found.held);
      if (!found.romanized || forced != null) return l;
      romaji = l;
      return null;
    }

    // Unison, then AMLL, Karaoke Mugen, lrc.red and lrcmux: each only for a song the ones before
    // lack or cannot tell the held notes of, so it hears of no more songs than
    // it has to. The first that can tell them wins, else the first there is.
    Future<Lyrics?> wordTimed() async {
      Lyrics? best;
      for (final ask in [unison, amll, () => karaoke().timeout(_mugenTimeout), red, mux]) {
        final l = await safe(ask);
        if (l?.held == true) return l;
        best ??= l;
      }
      return best;
    }

    // The plugin alone: SpicyLyrics when it has them and they fit this file,
    // else the plugin's own karaoke or synced file. A forced kind means
    // exactly that kind of file.
    Future<Lyrics?> cascade() async {
      final p = await plugin();
      if (!p.present) return null;
      final want = switch (forced) {
        'Karaoke' => 'karaoke',
        'Synced' => 'synced',
        _ => null,
      };
      Future<Map> ask(bool syllable, {String? pin, bool live = false}) async {
        final q = [
          if (syllable) 'syllable=true',
          if (p.caps.contains('ttml-lyrics')) 'ttml=true',
          if (syllable && pin != null) 'spotifyId=$pin',
          if (live && p.caps.contains('unison')) 'unison=true',
          if (live && p.caps.contains('amll')) 'amll=true',
          if (live && p.caps.contains('karaoke-mugen')) 'mugen=true',
          if (live && p.caps.contains('lrc-red')) 'lrcRed=true',
          if (live && p.caps.contains('lrcmux')) 'lrcmux=true',
        ];
        final res = await get(Uri.parse('${_pluginUrl(p.legacy, s.id)}${q.isEmpty ? '' : '?${q.join('&')}'}'), headers: jf.headers).timeout(_timeout);
        if (res.statusCode != 200) throw JellyfinError('HTTP ${res.statusCode}', res.statusCode);
        return jsonDecode(res.body) as Map;
      }

      final syllable = want == null && p.caps.contains('syllable');
      // It passes on Unison's answers, and those of the others its admin has on,
      // to an app that shows their credit.
      final live = want == null;
      Map d;
      try {
        d = await ask(syllable, pin: pin, live: live);
      } on JellyfinError {
        if (pin == null) rethrow;
        d = const {};
      }
      if (want == null) {
        final e = edited(d);
        if (e != null) return e;
      }
      // A picked match SpicyLyrics no longer has: the plugin's own choice instead.
      if (syllable && pin != null && d['type'] != 'syllable') d = await ask(true, live: live);
      if (d['type'] == 'syllable') {
        final conv = pin != null || spicyFitsTrack(d['spicy'], s.seconds.toDouble()) ? convertSpicyLyrics(d['spicy']) : null;
        if (conv != null) return Lyrics(conv.lines, conv.credit.provider, credit: conv.credit, held: true);
        d = await ask(false, live: live);
      }
      if (d['type'] == 'unison') {
        final found = parseUnison(d['unison'], s.seconds);
        if (found != null) return Lyrics(found.lines, 'Unison', credit: found.credit, held: found.held);
        d = await ask(false);
      }
      if (d['type'] == 'amll') {
        final found = parseAmll(d['amll'], s.seconds);
        if (found != null) return Lyrics(found.lines, amllSource, credit: found.credit, held: found.held);
        d = await ask(false);
      }
      if (d['type'] == 'mugen') {
        final found = parseMugenAnswer(d['mugen'], s.seconds);
        if (found != null) return Lyrics(found.lines, mugenSource, credit: found.credit, held: found.held);
        d = await ask(false);
      }
      if (d['type'] == 'lrcred') {
        final red = d['lrcRed'] as Map, found = parseLrcRed('${red['ttml']}', '${red['isrc']}', s.seconds);
        if (found != null) return Lyrics(found.lines, lrcRedSource, credit: found.credit, held: found.held);
        d = await ask(false);
      }
      if (d['type'] == 'lrcmux') {
        final found = parseLrcmux(d['lrcmux'], s.title, artist, s.seconds);
        if (found != null) return Lyrics(found.lines, lrcmuxSource, credit: found.credit, held: found.held);
        d = await ask(false);
      }
      final lrc = d['lrc'] as String?;
      if (lrc == null || (want != null && d['type'] != want)) return null;
      final lines = clean(parseLRC(lrc));
      return lines.isEmpty ? null : Lyrics(lines, forced ?? 'Cascade');
    }

    // Local mode has no server to keep to.
    if (_serverOnly && local == null) {
      final found = await safe(cascade);
      if (forced == null) _keep(s.id, found, failed: failed || !_pluginKnown);
      return found;
    }

    if (forced != null) {
      return safe(switch (forced) {
        'Unison' => unison,
        mugenSource => () => karaoke().timeout(_mugenTimeout),
        lrcRedSource => red,
        lrcmuxSource => mux,
        'Kugou' => () => kugou().timeout(_kugouTimeout),
        'LRCLIB' => lrclib,
        _ => jellyfin,
      });
    }
    // Local mode: a synced .lrc the person put beside the song wins, and the web
    // is not asked. A picked SpicyLyrics match still beats it; plain lyrics from
    // the tags still lose to synced ones from the web.
    if (local != null && pin == null) {
      if (await safe(jellyfin) case final own? when own.synced) return _cache[s.id] = own;
    }
    final r = await Future.wait([safe(() => spicy(pin)), wordTimed(), safe(() => kugou().timeout(_kugouTimeout)), line, safe(jellyfin)]);
    // Kugou's search guesses where LRCLIB's lookup is exact: when the two hold
    // different words, Kugou found another song.
    if (!lyricsTextMatch(r[2]?.lines, r[3]?.lines)) r[2] = null;
    // Word times beat the script: romaji still goes ahead of line times.
    r.insert(r[3]?.karaoke == true ? 4 : 3, romaji);
    final instrumental = r.whereType<Lyrics>().where((l) => l.instrumental).firstOrNull;
    final found = instrumental ?? r.whereType<Lyrics>().firstOrNull;
    final skipped = lookAhead && !(await plugin()).present && await _ownKey() != null;
    if (!skipped) _keep(s.id, found, failed: failed || !_pluginKnown);
    return found;
  }

  /// Sheets downloaded while Fix the match looked, so picking one asks nothing.
  final _sheets = <LyricPick, Lyrics>{};

  bool get _onlyServer => _serverOnly && local == null;

  /// Whether [source] may be asked now: its switch is on, and it is the server
  /// itself where only that is asked.
  bool _mayAsk(String source) => switch (source) {
    amllSource => local == null,
    'Cascade' => _onlyServer,
    _ when _onlyServer => false,
    mugenSource => _mugen,
    lrcRedSource => _lrcRed,
    lrcmuxSource => _lrcmux,
    _ => true,
  };

  /// The lyrics of a match picked at [LyricPick.source], by its id there. No
  /// length check: the person chose it.
  Future<Lyrics?> _picked(Song s, LyricPick p) async {
    if (!_mayAsk(p.source)) return null;
    if (_sheets[p] case final had?) return had;
    Future<http.Response?> get(Uri url, Map<String, String> headers) async {
      final res = await _http.get(url, headers: headers).timeout(_timeout);
      return res.statusCode == 200 ? res : null;
    }

    Object? json(http.Response? r) => r == null ? null : jsonDecode(utf8.decode(r.bodyBytes));
    Lyrics? of(({List<LyricLine> lines, SpicyCredit credit, bool held})? f) => f == null ? null : Lyrics(f.lines, p.source, credit: f.credit, held: f.held);

    final Lyrics? found;
    switch (p.source) {
      case 'Unison' when int.tryParse(p.id) != null:
        found = of(parseUnison(json(await get(Uri.https('unison.betterlyrics.org', '/lyrics/${p.id}'), _agent)), 0));
      case mugenSource when isMugenId(p.id):
        final hit = mugenHit(json(await get(mugenSongUrl(p.id), _contactAgent)));
        final ass = hit == null ? null : await get(mugenFileUrl(hit.file), _contactAgent);
        final f = ass == null ? null : parseMugen(utf8.decode(ass.bodyBytes, allowMalformed: true), hit!, 0);
        found = f == null ? null : Lyrics(f.lines, p.source, credit: f.credit, held: f.held, romanized: f.romanized);
      case lrcRedSource when isIsrc(p.id):
        final ttml = await get(lrcRedLyricsUrl(p.id), _contactAgent);
        found = ttml == null ? null : of(parseLrcRed(utf8.decode(ttml.bodyBytes), p.id, 0));
      case lrcmuxSource:
        final url = lrcmuxPickUrl(p.id);
        final q = url?.queryParameters ?? const {};
        found = url == null ? null : of(parseLrcmux(await _askLrcmux(url), q['title'] ?? '', q['artist'] ?? '', 0));
      case amllSource:
        final info = await plugin();
        if (!info.caps.contains('amll')) return null;
        final d = json(await get(Uri.parse('${_pluginUrl(info.legacy, s.id)}/Amll?file=${Uri.encodeQueryComponent(p.id)}'), jf.headers));
        found = d is Map ? of(parseAmll(d['amll'], 0)) : null;
      case 'Kugou':
        final k = kugouPick(p.id);
        if (k == null) return null;
        final d = json(
          await get(
            Uri.http('lyrics.kugou.com', '/download', {'ver': '1', 'client': 'pc', 'id': k.id, 'accesskey': k.accesskey, 'fmt': 'krc', 'charset': 'utf8'}),
            const {},
          ),
        );
        final content = d is Map ? d['content'] : null;
        if (content is! String || content.isEmpty) return null;
        final meta = _meta(s.title), lines = parseKrc(decryptKrc(content)).where((l) => !meta.hasMatch(l.text)).toList();
        found = lines.isEmpty ? null : Lyrics(lines, 'Kugou');
      case 'LRCLIB' when int.tryParse(p.id) != null:
        final d = json(await get(Uri.https('lrclib.net', '/api/get/${p.id}'), _agent));
        found = d is Map ? _lrclibSheet(d) : null;
      case 'Jellyfin':
        found = await fetch(s, forced: 'Jellyfin');
      case 'Cascade' when serverLyricSources.contains(p.id):
        found = await fetch(s, forced: p.id);
      default:
        return null;
    }
    if (found != null) _sheets[p] = found;
    return found;
  }

  /// Fix the match: every source that may be asked is searched at once, by the
  /// song's own tags or by what the person [typed], and each is told of as it
  /// answers, so a slow or dead one holds up nothing. Of a source that answers
  /// with names alone, only the best that can be this song is downloaded.
  Stream<SourceFound> findMatches(Song s, {String? typed}) {
    final artist = lookupArtist(s.albumArtist, s.artist), q = typed?.trim() ?? '${searchTitle(s.title)} $artist'.trim();
    final want = LyricWanted(title: s.title, artist: artist, seconds: s.seconds, typed: typed);
    Future<Object?> json(Uri url, Map<String, String> headers) async {
      final res = await _http.get(url, headers: headers).timeout(_timeout);
      if (res.statusCode == 404) return null;
      if (res.statusCode != 200) throw StateError('HTTP ${res.statusCode}');
      return jsonDecode(utf8.decode(res.bodyBytes));
    }

    LyricMatch own(LyricPick p, Lyrics l) =>
        LyricMatch(pick: p, title: s.title, artist: artist, album: s.album, seconds: s.seconds.toDouble()).withSheet(l.lines, held: l.held);

    // LRCLIB's search answers with the lyrics themselves.
    late final lrclib = () async {
      final d = await json(
        Uri.https('lrclib.net', '/api/search', typed == null ? {'track_name': searchTitle(s.title), 'artist_name': artist} : {'q': q}),
        _agent,
      );
      final out = <LyricMatch>[];
      for (final r in d is List ? d.whereType<Map>() : const <Map>[]) {
        final l = r['id'] is int ? _lrclibSheet(r) : null;
        if (l == null || l.lines.isEmpty) continue;
        final p = (source: 'LRCLIB', id: '${r['id']}');
        _sheets[p] = l;
        out.add(
          LyricMatch(
            pick: p,
            title: '${r['trackName'] ?? ''}',
            artist: '${r['artistName'] ?? ''}',
            album: r['albumName'] as String?,
            seconds: secondsOf(r['duration']),
          ).withSheet(l.lines, held: l.held),
        );
      }
      return [for (final m in rankMatches(out, want).take(matchesPerSource)) m.match];
    }();

    final asks = <String, Future<List<LyricMatch>?> Function()>{
      'SpicyLyrics': () async {
        final key = _onlyServer ? null : await _ownKey();
        final onServer = key == null && (await plugin()).caps.contains('spicy-search');
        if (key == null && !onServer) return null;
        final tracks = key != null
            ? await searchSpicy(
                typed == null ? spicySearchUrl(title: s.title, artist: s.searchArtist, album: s.album, seconds: s.seconds.toDouble()) : spicySearchUrl(q: q),
                key,
              )
            : await searchSpicyOnServer(s.id, q: typed);
        return [
          for (final t in tracks.take(matchesPerSource))
            LyricMatch(
              pick: (source: 'SpicyLyrics', id: t.id),
              title: t.title,
              artist: t.artists,
              album: t.album,
              seconds: t.seconds,
              vouched: t.tier == 'exact',
            ),
        ];
      },
      'Unison': () async => unisonMatches(await json(Uri.https('unison.betterlyrics.org', '/lyrics/search', {'q': q}), _agent)),
      amllSource: () async {
        final p = await plugin();
        if (!p.caps.contains('amll')) return null;
        final d = await json(Uri.parse('${_pluginUrl(p.legacy, s.id)}/Amll/Search${typed == null ? '' : '?q=${Uri.encodeQueryComponent(q)}'}'), jf.headers);
        return amllMatches(d);
      },
      mugenSource: () async => mugenMatches(await json(mugenSearchUrl(typed ?? s.title, typed == null ? artist : ''), _contactAgent)),
      lrcRedSource: () async => lrcRedMatches(await json(typed == null ? lrcRedSearchUrl(s.title, artist) : lrcRedSearchUrl(q, ''), _contactAgent)),
      lrcmuxSource: () async {
        // It has no search, only a lookup, so typed words are looked up as the
        // song LRCLIB takes them for.
        final as = typed == null ? null : (await lrclib.catchError((Object _) => const <LyricMatch>[])).firstOrNull;
        if (typed != null && as == null) return const [];
        final d = await _askLrcmux(as == null ? lrcmuxUrl(s.title, artist, s.album, s.seconds) : lrcmuxUrl(as.title, as.artist, '', as.seconds?.round() ?? 0));
        return [?lrcmuxMatch(d)];
      },
      'Kugou': () async => kugouResults(
        await json(
          Uri.http('lyrics.kugou.com', '/search', {
            'ver': '1',
            'man': 'yes',
            'client': 'pc',
            'keyword': typed == null ? kugouSearches(s.title, artist).first : q,
            'duration': '${s.seconds * 1000}',
          }),
          const {},
        ),
      ),
      'LRCLIB': () => lrclib,
      'Jellyfin': () async => [if (await fetch(s, forced: 'Jellyfin') case final l? when l.lines.isNotEmpty) own((source: 'Jellyfin', id: s.id), l)],
      'Cascade': () async => [
        for (final kind in serverLyricSources)
          if (await fetch(s, forced: kind) case final l? when l.lines.isNotEmpty) own((source: 'Cascade', id: kind), l),
      ],
    };

    final out = StreamController<SourceFound>();
    Future<void> ask(String source, Future<List<LyricMatch>?> Function() f) async {
      try {
        var found = await f().timeout(_kugouTimeout);
        if (found == null) return; // not set up here
        final top = found.any((m) => m.lines != null) || source == 'SpicyLyrics' ? null : worthADownload(found, want);
        final sheet = top == null ? null : await _picked(s, top.pick).catchError((Object _) => null);
        if (sheet != null) {
          found = [for (final m in found) identical(m, top) ? m.withSheet(sheet.lines, held: sheet.held, romanized: sheet.romanized) : m];
        }
        if (!out.isClosed) out.add((source: source, found: found, failed: false));
      } catch (_) {
        if (!out.isClosed) out.add((source: source, found: const [], failed: true));
      }
    }

    Future.wait([
      for (final MapEntry(:key, :value) in asks.entries)
        if (key == 'SpicyLyrics' || _mayAsk(key)) ask(key, value),
    ]).whenComplete(out.close);
    return out.stream;
  }

  void _keep(String id, Lyrics? found, {bool failed = false}) {
    _cache[id] = found;
    if (found == null && failed) {
      final tries = _again[id]?.tries ?? 0;
      _again[id] = (at: _now().add(Duration(minutes: min(1 << min(tries, 5), 30))), tries: tries + 1);
    } else {
      _again.remove(id);
    }
    if (found != null && found.lines.isNotEmpty) onFound?.call(id, found);
  }

  /// Everything fetched is stale (the person's key changed).
  void clear() => _cache.clear();

  /// SpicyLyrics' search with the person's own [key] ([spicySearchUrl]).
  /// Throws with SpicyLyrics' own message when it refuses.
  Future<List<SpicyTrack>> searchSpicy(Uri url, String key) async =>
      _searchAnswer(await _http.get(url, headers: {..._agent, 'Authorization': 'Bearer $key'}).timeout(_timeout));

  /// The same search through Cascade Server with the server's key (its
  /// 'spicy-search' capability), for song [itemId]: by its own tags, or by [q].
  Future<List<SpicyTrack>> searchSpicyOnServer(String itemId, {String? q}) async {
    final url = Uri.parse(
      '${jf.server}/CascadeServer/SpicyLyrics/Search',
    ).replace(queryParameters: {'itemId': itemId, if (q != null && q.trim().isNotEmpty) 'q': q.trim()});
    return _searchAnswer(await _http.get(url, headers: jf.headers).timeout(_timeout));
  }

  static List<SpicyTrack> _searchAnswer(http.Response res) {
    Object? d;
    try {
      d = jsonDecode(res.body);
    } catch (_) {}
    if (res.statusCode != 200) {
      final msg = d is Map && d['Body'] is Map ? (d['Body'] as Map)['message'] : null;
      throw StateError(msg is String && msg.isNotEmpty ? msg : 'SpicyLyrics answered ${res.statusCode}.');
    }
    return parseSpicySearch(d);
  }

  /// Ask again next time (a source was down rather than missing the song).
  void forget(String id) => _cache.remove(id);

  /// How long until asking for this song again is worth it, when nothing was
  /// found but a source did not answer; null for a real answer.
  Duration? retryIn(String id) => _cache.containsKey(id) ? _again[id]?.at.difference(_now()) : null;

  /// Already fetched: the lyrics (or null for none), without waiting.
  bool has(String id) => _cache.containsKey(id) && (retryIn(id) ?? const Duration(days: 1)) > Duration.zero;
  Lyrics? cached(String id) => _cache[id];
}
