// SpicyLyrics asked from the app itself, with the person's own key, for when
// the Cascade Server plugin cannot ask: a server without the plugin. A port of
// desktop/spicy-client.js; the rules are spicy_lyrics.dart's.
//
// What leaves the machine, per song played (never for a look ahead at the
// next song): its title, artist and album to ListenBrainz Labs to find Spotify
// track ids, then one of those ids to SpicyLyrics. Both answers are kept, so a
// song played again asks nothing: the ids until the item changes, the lyrics
// for spicyCacheMs (the terms allow 30 days).
//
// Layout under the app's folder, spicy-cache/:
//   <spotifyId>.json  {savedAt, raw}: SpicyLyrics' answer as it came
//   ids.json          item id -> {ids, checkedAt}: what ListenBrainz found
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:cascade/core/profile.dart';
import 'package:cascade/core/spicy_lyrics.dart';

class SpicyClient {
  SpicyClient(this._http, {Future<Directory> Function()? dir, int Function()? now})
    : _dirOf = dir ?? (() async => Directory('${(await appDataDir()).path}${Platform.pathSeparator}spicy-cache')),
      _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final http.Client _http;
  final Future<Directory> Function() _dirOf;
  final int Function() _now;

  /// MetaBrainz asks not to be hammered: one lookup at a time, a second apart.
  static const _spacingMs = 1000, _maxIds = 20000;
  static const _timeout = Duration(seconds: 8);
  static const _agent = {'User-Agent': 'Cascade Flutter (https://cascade.chaosinc.xyz)'};
  static final _itemId = RegExp(r'^[A-Za-z0-9-]{1,64}$');

  /// Spotify id -> when SpicyLyrics last had nothing for it. Memory only.
  final _misses = <String, int>{};

  /// Until when each service is left alone after a rate limit.
  final _paused = {'spicy': 0, 'listenbrainz': 0};
  Map<String, ({List<String> ids, int checkedAt})>? _ids;
  Future<void> _lbChain = Future.value();
  int _lbLast = 0;
  bool _pruned = false;

  Future<File> _file(String name) async => File('${(await _dirOf()).path}${Platform.pathSeparator}$name');

  Future<Map<String, ({List<String> ids, int checkedAt})>> _loadIds() async {
    if (_ids case final ids?) return ids;
    final ids = <String, ({List<String> ids, int checkedAt})>{};
    try {
      final raw = jsonDecode(await (await _file('ids.json')).readAsString());
      for (final MapEntry(:key, :value) in (raw as Map).entries) {
        if (key is! String || !_itemId.hasMatch(key) || value is! Map || value['ids'] is! List || value['checkedAt'] is! num) continue;
        ids[key] = (ids: (value['ids'] as List).where(isSpotifyTrackId).cast<String>().take(10).toList(), checkedAt: (value['checkedAt'] as num).toInt());
      }
    } catch (_) {}
    return _ids = ids;
  }

  Future<void> _saveIds() async {
    var ids = _ids!;
    if (ids.length > _maxIds) {
      final keep = ids.entries.toList()..sort((a, b) => b.value.checkedAt - a.value.checkedAt);
      ids = _ids = Map.fromEntries(keep.take(_maxIds));
    }
    try {
      final f = await _file('ids.json');
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          for (final e in ids.entries) e.key: {'ids': e.value.ids, 'checkedAt': e.value.checkedAt},
        }),
      );
      await tmp.rename(f.path);
    } catch (_) {}
  }

  Future<http.Response> _get(String url, Map<String, String> headers, String service) async {
    final res = await _http.get(Uri.parse(url), headers: {..._agent, ...headers}).timeout(_timeout);
    final wait = backoffMs(res.statusCode, retryAfter: res.headers['retry-after'], resetIn: res.headers['x-ratelimit-reset-in'], nowMs: _now());
    if (wait > 0) _paused[service] = [_paused[service]!, _now() + wait].reduce((a, b) => a > b ? a : b);
    return res;
  }

  /// One ListenBrainz lookup, in turn and spaced. Null when it could not be
  /// asked, so a failure is not remembered as "no ids".
  Future<List<String>?> _listenBrainz(String artist, String album, String title) {
    final run = _lbChain.then((_) async {
      if (_now() < _paused['listenbrainz']!) return null;
      final wait = _lbLast + _spacingMs - _now();
      if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
      try {
        final res = await _get(listenBrainzUrl(artist, album, title), const {'Accept': 'application/json'}, 'listenbrainz');
        return res.statusCode == 200 ? spotifyIdsFromListenBrainz(jsonDecode(res.body)) : null;
      } catch (_) {
        return null;
      } finally {
        _lbLast = _now();
      }
    });
    _lbChain = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// The song's Spotify ids, most likely first: remembered, or looked up.
  Future<List<String>> _candidates(String itemId, String artist, String album, String title, void Function()? unanswered) async {
    final known = (await _loadIds())[itemId];
    if (known != null && known.ids.isNotEmpty) return known.ids;
    if (known != null && _now() - known.checkedAt < spotifyIdRetryMs) return const [];
    if (artist.isEmpty || title.isEmpty) return const [];
    var found = await _listenBrainz(artist, album, title);
    if (found != null && found.isEmpty && album.isNotEmpty) found = await _listenBrainz(artist, '', title);
    if (found == null) {
      unanswered?.call();
      return const [];
    }
    _ids![itemId] = (ids: found, checkedAt: _now());
    await _saveIds();
    return found;
  }

  Future<Map?> _cached(String id) async {
    final f = await _file('$id.json');
    try {
      final entry = jsonDecode(await f.readAsString());
      if (entry is Map && spicyCacheFresh(entry['savedAt'], _now()) && entry['raw'] is Map) return entry['raw'] as Map;
      await f.delete();
    } catch (_) {}
    return null;
  }

  /// SpicyLyrics' answer for one Spotify id: cached, or asked.
  Future<Map?> _lyricsFor(String id, String key, void Function()? unanswered) async {
    if (await _cached(id) case final hit?) return hit;
    if (_now() - (_misses[id] ?? -spicyMissMs) < spicyMissMs) return null;
    if (_now() < _paused['spicy']!) {
      unanswered?.call();
      return null;
    }
    try {
      final res = await _get(spicyLyricsUrl(id), {'Authorization': 'Bearer $key', 'Accept': 'application/json'}, 'spicy');
      if (res.statusCode != 200) {
        // A rate limit (a pause, above) or a server in trouble says nothing about the track.
        sourceDown(res.statusCode) ? unanswered?.call() : _misses[id] = _now();
        return null;
      }
      final raw = jsonDecode(res.body);
      if (raw is! Map || raw['Body'] == null) {
        _misses[id] = _now();
        return null;
      }
      final f = await _file('$id.json');
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode({'savedAt': _now(), 'raw': raw}));
      _misses.remove(id);
      return raw;
    } catch (_) {
      unanswered?.call();
      return null;
    }
  }

  /// Expired answers go, so nothing outlives what the terms allow.
  Future<void> _prune() async {
    try {
      await for (final f in (await _dirOf()).list()) {
        if (f is! File || !RegExp(r'[/\\][A-Za-z0-9]{22}\.json$').hasMatch(f.path)) continue;
        try {
          final entry = jsonDecode(await f.readAsString());
          if (entry is! Map || !spicyCacheFresh(entry['savedAt'], _now())) await f.delete();
        } catch (_) {
          await f.delete();
        }
      }
    } catch (_) {}
  }

  /// The SpicyLyrics answer for a song, or null: no Spotify id, no lyrics, a
  /// pause after a rate limit, or a sync made for a longer version. A Spotify
  /// id the person picked ([pin]) is used as it is, as the plugin does.
  /// [unanswered] is called when a service could not be asked or did not answer.
  Future<Map?> find({
    required String key,
    required String itemId,
    required String title,
    required String artist,
    required String album,
    required double seconds,
    String? pin,
    void Function()? unanswered,
  }) async {
    if (!_pruned) {
      _pruned = true;
      unawaited(_prune());
    }
    if (!_itemId.hasMatch(itemId)) return null;
    String str(String v) => v.trim().length > 300 ? v.trim().substring(0, 300) : v.trim();
    final manual = isSpotifyTrackId(pin) ? pin : null;
    final list = manual != null ? [manual] : await _candidates(itemId, str(artist), str(album), str(title), unanswered);
    for (final id in list.take(maxSpicyCandidates)) {
      final raw = await _lyricsFor(id, key, unanswered);
      if (raw == null) continue;
      if (manual == null && !spicyFitsTrack(raw, seconds)) continue;
      // The one that worked goes first next time.
      final known = _ids?[itemId];
      if (manual == null && known != null && known.ids.first != id) {
        _ids![itemId] = (ids: [id, ...known.ids.where((x) => x != id)], checkedAt: known.checkedAt);
        await _saveIds();
      }
      return raw;
    }
    return null;
  }
}
