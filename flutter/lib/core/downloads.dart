// Downloads, kept as the desktop's offline catalog (core/offline_index.dart):
// what the person asked for (an album, a playlist, a song), the files and
// covers on disk, each item's library, and the plays and likes made offline.
// The catalog is what Offline Mode answers the library from
// (core/offline_query.dart), so the same screens work with no server.
// Files: <support>/<folder>/index.json, media/<id>.<ext>, subs/<id>.<n>.vtt,
// art/<id>.jpg, one folder per account (core/accounts.dart; the first keeps
// 'downloads'). Movies and episodes as the desktop's offline.js: the original
// when this device plays it, else the server's MP4 (core/offline_video.dart),
// text subtitles as WebVTT beside it and the intro and credits segments.
// ponytail: one download at a time; a half-finished file starts over.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:cascade/core/profile.dart';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/log.dart';
import 'package:cascade/core/offline_index.dart';
import 'package:cascade/core/offline_mode.dart' show failureKind, probeDelayMs;
import 'package:cascade/core/offline_video.dart';

const _fields = 'MediaSources,UserData,Genres,GenreItems,ArtistItems,AlbumArtists,Overview,DateCreated,SortName,ChildCount,ProductionYear';

/// What a movie or episode is stored with, as the desktop's VIDEO_DL_FIELDS.
const videoFields = 'Overview,MediaStreams,MediaSources,Genres,Chapters,DateCreated,SortName,OfficialRating,CommunityRating,UserData,ProductionYear';

/// What mpv plays as it is: every video container and codec. The download
/// profile keeps these and adds the server's MP4 for a quality cap.
const _videoDevice = <String, dynamic>{
  'Name': 'Cascade Flutter',
  'DirectPlayProfiles': [
    {'Type': 'Video'},
  ],
  'CodecProfiles': <Object?>[],
};

bool isVideoItem(Map item) => item['Type'] == 'Movie' || item['Type'] == 'Episode';

/// A saved subtitle for the player: the file and how to list it.
typedef SavedSubtitle = ({String path, String? language, String? title, bool forced, bool isDefault});

/// The next download does not fit under the storage limit.
class _OverLimit implements Exception {
  const _OverLimit();
}

class Downloads extends ChangeNotifier {
  Downloads({Directory? dir, http.Client? client}) : _dirOverride = dir, _http = client ?? http.Client();
  final Directory? _dirOverride;
  final http.Client _http;
  late Directory _dir;
  OfflineIndex index = emptyIndex();

  /// What is downloading: the track, how far (0-1), and the last failure.
  String? current;
  double progress = 0;
  String? error;
  Jellyfin? _jf;

  /// For a video coming in: what the server is doing ('direct', 'remux' or
  /// 'reencode'), so the page can say so; null for music.
  String? outcome;

  /// The video download quality (core/offline_video.dart's videoQualities)
  /// and whether watched episodes go, read from the settings when needed.
  String Function() videoQuality = () => 'original';
  bool Function() removeWatched = () => false;

  /// The storage limit in bytes, or null for none.
  num? Function() limitBytes = () => null;

  /// Items that would take the downloads past the limit. They wait, and are
  /// no failure: more room (the limit raised, something removed) frees them.
  final overLimit = <String>{};

  /// The limit setting changed.
  void limitChanged() => _roomAgain();

  void _roomAgain() {
    if (overLimit.isEmpty) return;
    overLimit.clear();
    notifyListeners();
    _run();
  }

  /// Throws when [adding] more bytes do not fit.
  void _checkRoom(num adding) {
    if (overStorageLimit(totalBytes(index), adding, limitBytes())) throw const _OverLimit();
  }

  /// Where the downloads are, for the room left on that disk.
  String get path => _dir.path;

  /// A transcode under way, so a cancel can stop the server's encode.
  String? _playSession;

  /// The active account's folder, under the app's support folder.
  String folder = 'downloads';

  /// Bumped on every switch, so a download that was running for the last
  /// account stops instead of going on with its session.
  int _generation = 0;

  /// Another account's downloads, and its session to fetch them with.
  Future<void> useFolder(String name, Jellyfin? jf) async {
    _generation++;
    _retry?.cancel();
    _attempt = 0;
    failed.clear();
    _cutOff.clear();
    overLimit.clear();
    folder = name;
    _jf = jf;
    current = null;
    progress = 0;
    error = null;
    index = emptyIndex();
    await load();
    _run();
  }

  Future<void> load() async {
    _dir = _dirOverride ?? Directory('${(await appDataDir()).path}/$folder');
    await Directory('${_dir.path}/media').create(recursive: true);
    await Directory('${_dir.path}/art').create(recursive: true);
    await Directory('${_dir.path}/subs').create(recursive: true);
    try {
      final raw = jsonDecode(await File('${_dir.path}/index.json').readAsString());
      index = raw is Map && raw['songs'] is List ? _fromFirstFormat(raw['songs'] as List) : parseIndex(raw);
    } on PathNotFoundException {
      // Nothing downloaded yet.
    } catch (e) {
      // The next save would write over it: kept aside, so it can be looked at.
      log('downloads catalog unreadable: $e');
      try {
        await File('${_dir.path}/index.json').copy('${_dir.path}/index.unreadable.json');
      } catch (_) {}
    }
    final onDisk = [
      for (final f in Directory('${_dir.path}/media').listSync().whereType<File>())
        if (!f.path.endsWith('.part')) 'media/${f.uri.pathSegments.last}',
      for (final f in Directory('${_dir.path}/subs').listSync().whereType<File>()) 'subs/${f.uri.pathSegments.last}',
    ];
    // ponytail: files nobody lists are left alone, unlike the desktop: an
    // index that failed to read would otherwise take every download with it.
    reconcile(index, onDisk);
    notifyListeners();
  }

  /// The first Flutter build kept a plain list of songs: each becomes a
  /// collection of one, its file moved under media/.
  OfflineIndex _fromFirstFormat(List songs) {
    final idx = emptyIndex();
    for (final e in songs.whereType<Map>()) {
      final item = (e['item'] as Map?)?.cast<String, dynamic>();
      final file = e['file'] as String?;
      if (item == null || file == null) continue;
      final old = File('${_dir.path}/$file');
      if (!old.existsSync()) continue;
      old.renameSync('${_dir.path}/media/$file');
      addCollection(idx, item, [item]);
      markReady(idx, item['Id'] as String, 'media/$file', File('${_dir.path}/media/$file').lengthSync());
    }
    return idx;
  }

  /// The catalog changed outside this class: saved, and drawn again.
  Future<void> changed() async {
    await save();
    notifyListeners();
  }

  Future<void> _saving = Future.value();

  /// One write at a time, whole or not at all: a half-written catalog would
  /// lose every download. What is saved is the catalog as it is right now,
  /// in the folder it belongs to, even if the account changes meanwhile.
  Future<void> save() {
    final path = '${_dir.path}/index.json', json = index.json;
    final write = _saving.then((_) async {
      await File('$path.tmp').writeAsString(json, flush: true);
      await File('$path.tmp').rename(path);
    });
    _saving = write.then((_) {}, onError: (Object e) => log('downloads catalog not saved: $e'));
    return write;
  }

  bool has(String id) => readyFile(index, id) != null;
  bool waiting(String id) => index.tracks.containsKey(id) && !has(id);

  String? fileOf(String id) {
    final f = readyFile(index, id);
    return f == null ? null : '${_dir.path}/$f';
  }

  /// A downloaded video's saved subtitles, for the player to add.
  List<SavedSubtitle> subtitlesOf(String id) => [
    for (final x in index.tracks[id]?.subs ?? const <OfflineSubtitle>[])
      if (File('${_dir.path}/${x.file}').existsSync())
        (path: '${_dir.path}/${x.file}', language: x.language, title: x.title, forced: x.isForced == true, isDefault: x.isDefault == true),
  ];

  /// A downloaded cover for an item, if there is one.
  String? artOf(String id) {
    final f = File('${_dir.path}/art/$id.jpg');
    return f.existsSync() ? f.path : null;
  }

  /// The downloaded songs.
  List<Item> get items => [
    for (final t in index.tracks.values)
      if (t.file != null && !isVideoItem(t.item)) t.item,
  ];

  /// Movies, seasons and shows asked for, newest first.
  List<OfflineCollection> get videoDownloads => [
    for (final c in index.collections)
      if (const {'Movie', 'Episode', 'Season', 'Series'}.contains(c.item['Type'])) c,
  ];

  int get bytes => totalBytes(index).round();

  /// Download [songs] as [collection] (an album or playlist item; null for
  /// songs on their own, each its own collection). The server's libraries,
  /// the user and each item's library are stored too, so the catalog
  /// answers offline the way the server would.
  Future<void> add(Jellyfin jf, List<Song> songs, {Item? collection, List<Item> views = const [], Map? user}) async {
    _jf = jf;
    final ids = [
      for (final s in songs)
        if (s.id.isNotEmpty) s.id,
    ];
    if (ids.isEmpty) return;
    final items = <Item>[];
    for (var i = 0; i < ids.length; i += 100) {
      final res = await jf.get('/Items', {'userId': jf.userId, 'Ids': ids.skip(i).take(100).join(','), 'Fields': _fields});
      items.addAll(((res as Map)['Items'] as List).cast<Item>());
    }
    await _store(jf, items, collection, views, user);
  }

  /// A movie, an episode, a season or a whole show to watch without the
  /// server. A season is an Item of Type Season with its SeriesId. [burnIn] is
  /// a picture subtitle's stream index to burn into a movie or an episode.
  /// Throws a [StateError] with what to tell the person when nothing in it
  /// can be downloaded.
  Future<void> addVideo(Jellyfin jf, Item item, {List<Item> views = const [], Map? user, int? burnIn}) async {
    final id = item['Id'] as String;
    final type = item['Type'];
    List<Item> list(Object? r) => ((r is Map ? r['Items'] : null) as List? ?? const []).cast<Item>();
    late List<Item> items;
    late Item collection;
    var containers = const <Item>[];
    if (type == 'Movie' || type == 'Episode') {
      final full = (await jf.get('/Items/$id', {'userId': jf.userId, 'Fields': videoFields})) as Item;
      items = [full];
      collection = full;
      if (type == 'Episode') containers = await _containers(jf, full['SeriesId'] as String?, full['SeasonId'] as String?);
    } else if (type == 'Season') {
      final series = item['SeriesId'] as String;
      items = list(await jf.get('/Shows/$series/Episodes', {'userId': jf.userId, 'seasonId': id, 'Fields': videoFields}));
      collection = item;
      containers = await _containers(jf, series, id);
    } else {
      items = list(await jf.get('/Shows/$id/Episodes', {'userId': jf.userId, 'Fields': videoFields}));
      collection = item;
      containers = await _containers(jf, id, null);
    }
    items = items.where(isVideoItem).toList();
    if (items.isEmpty) throw StateError('There is nothing to download in that.');
    await _store(jf, items, collection, views, user, containers: containers, burnIn: burnIn);
  }

  /// The show and seasons episodes belong to, so their pages work offline.
  Future<List<Item>> _containers(Jellyfin jf, String? seriesId, String? seasonId) async {
    if (seriesId == null) return const [];
    final series = await jf
        .get('/Items/$seriesId', {'userId': jf.userId, 'Fields': 'Overview,Genres,DateCreated,SortName,ProductionYear,OfficialRating,CommunityRating'})
        .then((r) => r as Item?, onError: (_) => null);
    final seasons = await jf
        .get('/Shows/$seriesId/Seasons', {'userId': jf.userId})
        .then((r) => ((r as Map)['Items'] as List).cast<Item>(), onError: (_) => const <Item>[]);
    return [?series, ...seasons.where((s) => seasonId == null || s['Id'] == seasonId)];
  }

  Future<void> _store(Jellyfin jf, List<Item> items, Item? collection, List<Item> views, Map? user, {List<Item> containers = const [], int? burnIn}) async {
    _jf = jf;
    if (views.isNotEmpty) setLibraries(index, views);
    if (user != null) setUser(index, user);
    if (collection != null) {
      addCollection(index, collection, items, containers);
      if (burnIn != null && items.length == 1) setBurnIn(index, items.first['Id'] as String, burnIn);
    } else {
      for (final it in items) {
        addCollection(index, it, [it]);
      }
    }
    // Asked for again: a fresh try.
    for (final it in items) {
      failed.remove(it['Id']);
      _cutOff.remove(it['Id']);
    }
    // Each album's library, from its ancestors (Jellyfin 12 ignores ParentId
    // when Ids is given, so asking per library would misplace them).
    for (final MapEntry(key: key, value: group) in placementGroups(index, unplacedTrackIds(index)).entries) {
      try {
        final anc = await jf.get('/Items/$key/Ancestors', {'userId': jf.userId});
        final lib = libraryFromAncestors(index, anc);
        if (lib != null) assignLibrary(index, group, lib);
      } catch (_) {}
    }
    await save();
    notifyListeners();
    _run();
  }

  bool _running = false;

  /// Works through what is pending. A failure never takes anything off the
  /// list: an item the server judged goes to [failed] and the next one runs;
  /// one cut off by the connection waits, and when the server cannot be
  /// reached at all everything after it would fail the same way, so the
  /// queue stops there and tries again by itself (as the desktop's pump).
  Future<void> _run() async {
    final jf = _jf, generation = _generation;
    if (_running || jf == null) return;
    _running = true;
    _retry?.cancel();
    error = null;
    var again = true;
    // Offline (jf.offline set) starts nothing; coming back resumes.
    while (generation == _generation && jf.offline == null) {
      final id = pendingTrackIds(index).where((id) => !failed.containsKey(id) && !_cutOff.contains(id) && !overLimit.contains(id)).firstOrNull;
      if (id == null) break;
      final item = index.tracks[id]!.item;
      current = id;
      progress = 0;
      _reached = false;
      notifyListeners();
      try {
        // A song's size is known before asking; a video's comes with the
        // server's answer, since the quality setting changes it.
        final size = ((item['MediaSources'] as List?)?.firstOrNull as Map?)?['Size'];
        _checkRoom(size is num && !isVideoItem(item) ? size : 1);
        if (isVideoItem(item)) {
          await _video(jf, id, item, generation);
        } else {
          await _song(jf, id, item, generation);
        }
        if (_wanted(id, generation)) _attempt = 0;
      } on _OverLimit {
        if (_wanted(id, generation)) overLimit.add(id);
      } catch (e) {
        log('download $id failed: $e');
        // Cancelled, or another account's catalog by now: nothing to note.
        if (!_wanted(id, generation)) continue;
        final name = item['Name'] ?? 'an item';
        final judged = e is StateError || (e is JellyfinError && e.status != null && e.status != 401 && failureKind(e.status) != 'unreachable');
        if (e is FileSystemException) {
          // A full disk: trying again by itself would only fill it again.
          _cutOff.add(id);
          error = 'Could not save $name on this device: ${e.osError?.message ?? e.message}';
          again = false;
          break;
        } else if (judged || e is! JellyfinError && e is! IOException && e is! TimeoutException && e is! http.ClientException) {
          failed[id] = e is StateError ? e.message : '$e';
          error = 'Could not download $name: ${failed[id]}';
        } else {
          _cutOff.add(id);
          if (!_reached) {
            error = 'Could not reach the server. The downloads left go on by themselves once it answers.';
            break;
          }
          error = 'The download of $name was interrupted. It will be tried again.';
        }
      } finally {
        outcome = null;
        _playSession = null;
      }
    }
    _running = false;
    // Switched to another account part way: its own downloads go on now.
    if (generation != _generation) return _run();
    current = null;
    onIdle?.call();
    if (again && jf.offline == null && _cutOff.isNotEmpty) {
      _retry = Timer(retryDelay(_attempt++), () => resume(jf));
    }
    notifyListeners();
  }

  /// Items the server turned down or sent broken, with why, until asked for
  /// again. Memory only: a relaunch tries them once more.
  final failed = <String, String>{};

  /// Items the connection dropped, waiting for the next try.
  final _cutOff = <String>{};

  /// The server answered for the item now running.
  bool _reached = false;
  int _attempt = 0;
  Timer? _retry;

  /// How long to wait before trying again: 30 s doubling to five minutes.
  Duration Function(int attempt) retryDelay = (n) => Duration(milliseconds: probeDelayMs(n));

  /// The queue has stopped: nothing more to fetch for now.
  void Function()? onIdle;

  /// Goes on with what is still to come in: at launch, and when the server
  /// is back.
  void resume(Jellyfin jf) {
    _jf = jf;
    _cutOff.clear();
    overLimit.clear();
    _run();
  }

  /// Tries the failed ones again, by hand.
  void retryFailed() {
    failed.clear();
    _cutOff.clear();
    _attempt = 0;
    _run();
  }

  @override
  void dispose() {
    // One still coming in stops at its next check, and nothing follows it.
    _generation++;
    _jf = null;
    _retry?.cancel();
    super.dispose();
  }

  /// Whether a download that was running is still wanted: not cancelled or
  /// removed, and the same account.
  bool _wanted(String id, int generation) => generation == _generation && index.tracks.containsKey(id);

  Future<void> _song(Jellyfin jf, String id, Item item, int generation) async {
    final ext = (((item['MediaSources'] as List?)?.firstOrNull as Map?)?['Container'] as String? ?? 'audio').split(',').first;
    final name = 'media/$id.$ext';
    final part = File('${_dir.path}/$name.part');
    try {
      final got = await _fetch(Uri.parse('${jf.server}/Items/$id/Download'), jf, part, id, generation, null);
      // Switched accounts part way (the same song on both): the file is the
      // old folder's, so it is not marked done in the new one's catalog.
      if (!_wanted(id, generation)) {
        if (part.existsSync()) part.deleteSync();
        return;
      }
      await part.rename('${_dir.path}/$name');
      markReady(index, id, name, got.received, DateTime.now());
      await _art(jf, item['AlbumId'] as String? ?? id, item['AlbumPrimaryImageTag'] as String? ?? (item['ImageTags'] as Map?)?['Primary'] as String?);
      await _collectionArt(jf);
      await save();
    } catch (_) {
      if (part.existsSync()) part.deleteSync();
      rethrow;
    }
  }

  /// Nothing for this long and the connection counts as dropped (a laptop
  /// that slept, a Wi-Fi change): it would otherwise hang there for good.
  static const _stall = Duration(minutes: 2);

  /// Streams [url] into [part], with progress over the announced length or
  /// [estimate]. Stops early when the download stops being wanted.
  Future<({int status, int received, int? expected, String? disposition, String? type})> _fetch(
    Uri url,
    Jellyfin jf,
    File part,
    String id,
    int generation,
    int? estimate,
  ) async {
    final res = await _http.send(http.Request('GET', url)..headers.addAll(jf.headers)).timeout(_stall);
    _reached = true;
    if (res.statusCode >= 300) {
      await res.stream.drain<void>().catchError((_) {});
      throw JellyfinError(
        res.statusCode == 403 ? 'The server does not allow this account to download.' : 'The server refused (${res.statusCode})',
        res.statusCode,
      );
    }
    final total = res.contentLength ?? 0;
    final of = total > 0 ? total : (estimate ?? 0);
    if (of > 0) {
      try {
        _checkRoom(of);
      } catch (_) {
        res.stream.listen(null).cancel().ignore();
        rethrow;
      }
    }
    var got = 0;
    final sink = part.openWrite();
    try {
      await for (final chunk in res.stream.timeout(_stall)) {
        // Cancelled or removed while it came in: stop the transfer.
        if (!_wanted(id, generation)) break;
        got += chunk.length;
        // The size was unknown, or a guess that fell short.
        _checkRoom(got);
        sink.add(chunk);
        if (of > 0) {
          progress = (got / of).clamp(0.0, 1.0);
          notifyListeners();
        }
      }
    } finally {
      await sink.close();
    }
    return (
      status: res.statusCode,
      received: got,
      expected: total > 0 ? total : null,
      disposition: res.headers['content-disposition'],
      type: res.headers['content-type'],
    );
  }

  /// A movie or episode: asks the server how (the original, or its MP4 when
  /// the quality setting or this device needs one), saves the text subtitles
  /// and segments, then the file, and checks a transcode reached the end.
  Future<void> _video(Jellyfin jf, String id, Item item, int generation) async {
    final t = index.tracks[id]!;
    final profile = downloadProfile(_videoDevice, parseVideoQuality(videoQuality()), audioCodecs: 'aac,ac3,eac3', maxAudioChannels: '6');
    final info = await jf.post('/Items/$id/PlaybackInfo', downloadPlaybackInfoBody(jf.userId ?? '', profile, t.burnIn), {'userId': jf.userId});
    _reached = true;
    final source = ((info is Map ? info['MediaSources'] : null) as List?)?.firstOrNull;
    if (source is! Map) throw StateError('The server offered no way to download this.');
    final src = source.cast<String, dynamic>();
    final how = downloadOutcome(src);
    final transcode = src['TranscodingUrl'];
    // Only a path on this server: the sign-in header must never go elsewhere.
    if (how != 'direct' && (transcode is! String || !RegExp(r'^/[^/\\]').hasMatch(transcode))) {
      throw StateError('The server offered no way to download this.');
    }
    // Before the subtitles are fetched or the server starts converting.
    if (estimatedBytes(how, src, item['RunTimeTicks'] as num?) case final size? when size > 0) _checkRoom(size);
    outcome = how;
    _playSession = info['PlaySessionId'] as String?;
    setOutcome(index, id, how);
    notifyListeners();
    await _videoExtras(jf, id, src, generation);
    if (!_wanted(id, generation)) return;
    final part = File('${_dir.path}/media/$id.part');
    final url = Uri.parse(how == 'direct' ? '${jf.server}/Items/$id/Download' : '${jf.server}$transcode');
    final estimate = estimatedBytes(how, src, item['RunTimeTicks'] as num?);
    try {
      final got = await _fetch(url, jf, part, id, generation, estimate);
      if (!_wanted(id, generation)) {
        if (part.existsSync()) part.deleteSync();
        if (how != 'direct') _stopEncoding(jf);
        return;
      }
      var verdict = judgeDownload(
        status: got.status,
        expected: got.expected,
        received: got.received,
        contentDisposition: got.disposition,
        contentType: got.type,
        video: true,
      );
      // A transcode has no length to check: its last fragment must reach the end.
      if (verdict.ok && how != 'direct' && !isWholeTranscode(_fragmentEnd(part), item['RunTimeTicks'] as num?)) {
        verdict = (ok: false, ext: null, message: 'The server stopped converting partway. Try again.');
      }
      if (!verdict.ok) throw StateError(verdict.message ?? 'A download was cut short.');
      final name = 'media/$id.${how == 'direct' ? verdict.ext : 'mp4'}';
      await part.rename('${_dir.path}/$name');
      markReady(index, id, name, got.received, DateTime.now());
      // The poster or still, its show's and its season's, for the pages offline.
      await _art(jf, id, (item['ImageTags'] as Map?)?['Primary'] as String?);
      await _art(jf, item['SeriesId'] as String? ?? '', item['SeriesPrimaryImageTag'] as String?);
      for (final c in index.containers.values) {
        await _art(jf, c['Id'] as String? ?? '', (c['ImageTags'] as Map?)?['Primary'] as String?);
      }
      await _collectionArt(jf);
      await save();
    } catch (_) {
      if (part.existsSync()) part.deleteSync();
      if (how != 'direct') _stopEncoding(jf);
      rethrow;
    }
  }

  /// Text subtitles as WebVTT and the media segments. A failure here costs
  /// those extras, never the film.
  Future<void> _videoExtras(Jellyfin jf, String id, Map<String, dynamic> source, int generation) async {
    final subs = <Map<String, Object?>>[];
    final sourceId = source['Id'];
    for (final st in (source['MediaStreams'] as List? ?? const []).whereType<Map>()) {
      final n = st['Index'];
      if (st['Type'] != 'Subtitle' || st['IsTextSubtitleStream'] != true || n is! int || sourceId is! String || !isSafeId(sourceId)) continue;
      final file = 'subs/$id.$n.vtt';
      if (!isSafeSubtitlePath(file)) continue;
      try {
        final res = await _http.get(Uri.parse('${jf.server}/Videos/$id/$sourceId/Subtitles/$n/0/Stream.vtt'), headers: jf.headers).timeout(_stall);
        if (res.statusCode != 200 || !_wanted(id, generation)) continue;
        await File('${_dir.path}/$file').writeAsBytes(res.bodyBytes);
        subs.add({
          'index': n,
          'file': file,
          'language': st['Language'],
          'title': st['DisplayTitle'],
          'isDefault': st['IsDefault'] == true,
          'isForced': st['IsForced'] == true,
        });
      } catch (_) {}
    }
    if (!_wanted(id, generation)) return;
    setSubtitles(index, id, subs);
    try {
      final r = await jf.get('/MediaSegments/$id');
      if (_wanted(id, generation)) setSegments(index, id, ((r is Map ? r['Items'] : null) as List? ?? const []));
    } catch (_) {}
  }

  /// Stops the server's encode for a transcode nobody will finish reading.
  /// Never without a session id: without one the server stops every encode
  /// this device has, a film being watched included.
  void _stopEncoding(Jellyfin jf) {
    final session = _playSession;
    if (session == null) return;
    jf.del('/Videos/ActiveEncodings', {'deviceId': jf.deviceId, 'playSessionId': session}).ignore();
  }

  /// Where a downloaded fragmented MP4 ends, reading box headers only.
  static double? _fragmentEnd(File f) {
    RandomAccessFile? raf;
    try {
      raf = f.openSync();
      final r = raf;
      return fragmentedEndSeconds((offset, length) {
        r.setPositionSync(offset);
        return r.readSync(length);
      }, r.lengthSync());
    } catch (_) {
      return null;
    } finally {
      raf?.closeSync();
    }
  }

  Future<void> _collectionArt(Jellyfin jf) async {
    for (final c in index.collections) {
      await _art(jf, c.item['Id'] as String, (c.item['ImageTags'] as Map?)?['Primary'] as String?);
    }
  }

  Future<void> _art(Jellyfin jf, String id, String? tag) async {
    if (tag == null || !isSafeId(id)) return;
    final f = File('${_dir.path}/art/$id.jpg');
    if (f.existsSync()) return;
    try {
      final res = await _http
          .get(Uri.parse('${jf.server}/Items/$id/Images/Primary?tag=$tag&maxWidth=600&quality=90'), headers: jf.headers)
          .timeout(const Duration(seconds: 30));
      if (res.statusCode == 200) await f.writeAsBytes(res.bodyBytes);
    } catch (_) {}
  }

  /// A downloaded video stopped at [positionTicks]: 90 percent in or more is
  /// watched, as far as removing watched episodes goes.
  Future<void> noteWatched(String id, num positionTicks) async {
    final t = index.tracks[id];
    if (t == null || t.file == null || !isVideoItem(t.item) || !isWatchedPosition(positionTicks, t.item['RunTimeTicks'] as num?)) return;
    markWatched(index, id, DateTime.now());
    await save();
    await sweepWatched();
  }

  /// Removes episodes finished over a day ago, when the setting is on: at
  /// launch, hourly, and after a downloaded episode stops. Returns how many.
  Future<int> sweepWatched() async {
    if (!removeWatched()) return 0;
    final ids = watchedToRemove(index, DateTime.now());
    if (ids.isEmpty) return 0;
    await _drop(removeTracks(index, ids));
    return ids.length;
  }

  /// Whether a downloaded show fetches its new episodes as they arrive.
  bool following(String seriesId) => collectionOf(index, seriesId)?.follow != null;

  Future<void> setFollowing(String seriesId, bool on) async {
    setFollow(index, seriesId, on, DateTime.now());
    await save();
    notifyListeners();
  }

  bool _syncing = false;

  /// Fetches the new episodes of every show followed for them. Online only:
  /// after sign-in and hourly.
  Future<void> syncFollowed(Jellyfin jf) async {
    final followed = [
      for (final c in index.collections)
        if (c.follow != null) c.item['Id'] as String,
    ];
    if (_syncing || followed.isEmpty) return;
    _syncing = true;
    _jf = jf;
    try {
      for (final id in followed) {
        final r = await jf.get('/Shows/$id/Episodes', {'userId': jf.userId, 'Fields': videoFields}).then((r) => r, onError: (_) => null);
        final fresh = newEpisodes(index, id, ((r is Map ? r['Items'] : null) as List? ?? const []).cast<Item>());
        if (fresh.isEmpty) continue;
        addToCollection(index, id, fresh);
        for (final c in await _containers(jf, id, null)) {
          if (c['Id'] is String && isSafeId(c['Id'])) index.containers[c['Id'] as String] = slimItem(c);
        }
      }
      await save();
    } finally {
      _syncing = false;
    }
    notifyListeners();
    _run();
  }

  /// Remove songs (from every collection holding them), or whole collections.
  /// One still coming in stops (the loop sees it gone).
  Future<void> remove(Iterable<String> ids) async {
    final list = ids.toList();
    await _drop([
      ...removeTracks(index, list),
      for (final id in list)
        if (collectionOf(index, id) != null) ...removeCollection(index, id),
    ]);
  }

  /// Remove downloads as they were made (an album, a playlist, a song on its
  /// own), keeping files another download still holds: removing an album
  /// leaves its songs in a downloaded playlist. Ids that are not a download
  /// are skipped. One still coming in stops.
  Future<void> removeCollections(Iterable<String> ids) async => _drop([
    for (final id in ids)
      if (collectionOf(index, id) != null) ...removeCollection(index, id),
  ]);

  /// Stop everything still to come in; what has landed stays.
  Future<void> cancelAll() => remove(pendingTrackIds(index));

  /// Whether [collectionId] (an album, a playlist, a song on its own) is a
  /// download, and if so whether it is all here.
  ({int done, int total})? downloadOf(String collectionId) => collectionOf(index, collectionId) == null ? null : collectionProgress(index, collectionId);

  Future<void> _drop(List<String> files) async {
    for (final f in files) {
      final file = File('${_dir.path}/$f');
      if (file.existsSync()) file.deleteSync();
    }
    failed.removeWhere((id, _) => !index.tracks.containsKey(id));
    _cutOff.removeWhere((id) => !index.tracks.containsKey(id));
    overLimit.removeWhere((id) => !index.tracks.containsKey(id));
    await save();
    notifyListeners();
    if (files.isNotEmpty) _roomAgain();
  }
}
