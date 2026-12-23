// Back online: sends what happened offline and brings the downloads catalog
// up to date. offline_sync.dart decides, this fetches and posts, as
// renderer.js syncOffline does on the desktop. Everything the server takes
// leaves its queue (and the disk) before the next is sent, so a connection
// that drops partway never sends anything twice.
import 'package:cascade/core/downloads.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/log.dart';
import 'package:cascade/core/offline_index.dart';
import 'package:cascade/core/offline_sync.dart';

class OfflineCatchUp {
  OfflineCatchUp(this.downloads);
  final Downloads downloads;

  /// One at a time: two would each send the same plays.
  bool _busy = false;

  /// A replay the connection cut short. What is left was already cleared to
  /// send, and the plays that did land changed the server's history, so the
  /// compare would hold the rest for nothing. Kept for this run of the app
  /// and this catalog; after a relaunch the rest is held, and Downloads asks.
  OfflineIndex? _unfinished;

  bool _mine(OfflineIndex idx) => identical(downloads.index, idx);

  /// After each load that reached the server.
  Future<void> run(Jellyfin j) async {
    if (_busy) return;
    _busy = true;
    final idx = downloads.index;
    try {
      // Read before anything is sent, which would change it.
      final history = await _history(j);
      if (!_mine(idx)) return;
      if (!identical(_unfinished, idx)) _unfinished = null;
      final resume = _unfinished != null && idx.plays.isNotEmpty && !idx.playsHeld;
      switch (resume ? 'replay' : playsCatchUp(idx.plays, idx.history, idx.playsHeld, history)) {
        case 'replay':
          await _replay(j, idx, resumed: resume);
        case 'hold':
          idx.playsHeld = true;
      }
      if (!_mine(idx)) return;
      await _sendChanges(j, idx);
      await _refresh(j, idx);
    } catch (e) {
      log('offline sync: $e');
    } finally {
      _busy = false;
      if (_mine(idx)) await downloads.changed();
    }
  }

  /// Downloads' Add to history: the held plays go to the server after all,
  /// with their own times. False when some are still waiting.
  Future<bool> addHeld(Jellyfin j) async {
    if (_busy || j.offline != null) return false;
    _busy = true;
    final idx = downloads.index;
    try {
      idx.playsHeld = false;
      await _replay(j, idx);
      if (_mine(idx)) await _refresh(j, idx);
    } catch (e) {
      log('offline plays: $e');
    } finally {
      _busy = false;
      if (_mine(idx)) await downloads.changed();
    }
    return !idx.plays.any((p) => p['userId'] == j.userId);
  }

  /// Downloads' Discard: the held plays are dropped, and the catalog goes
  /// back to the server's counts when it can be asked.
  Future<void> discardHeld(Jellyfin? j) async {
    final idx = downloads.index;
    if (_busy || !idx.playsHeld) return;
    idx
      ..plays.clear()
      ..playsHeld = false;
    await downloads.changed();
    if (j == null || j.offline != null) return;
    try {
      await _refresh(j, idx);
      if (_mine(idx)) await downloads.changed();
    } catch (e) {
      log('offline plays: $e');
    }
  }

  Future<List<Item>> _history(Jellyfin j) async => _items(await j.get('/Items', {...historyQuery, 'userId': j.userId}));

  static List<Item> _items(Object? res) => ((res is Map ? res['Items'] : null) as List? ?? const []).cast<Item>();

  /// Oldest first, each with the time it happened.
  Future<void> _replay(Jellyfin j, OfflineIndex idx, {bool resumed = false}) async {
    _unfinished = idx;
    var first = resumed;
    for (final p in playsOldestFirst(idx.plays.where((p) => p['userId'] == j.userId).toList())) {
      if (!_mine(idx)) return;
      try {
        // The one the connection dropped on may have landed without its
        // answer: the server then has this very time as its last play.
        if (!(first && await _landed(j, p))) {
          await j.post('/UserPlayedItems/${p['itemId']}', null, {'userId': j.userId, 'datePlayed': p['date']});
        }
      } on JellyfinError catch (e) {
        // Gone, or never valid: it would jam every play behind it.
        if (!dropsPlay(e.status ?? 0)) {
          log('offline play ${p['itemId']} waits: $e');
          return;
        }
      } catch (e) {
        log('offline play ${p['itemId']} waits: $e');
        return;
      }
      first = false;
      idx.plays.remove(p);
      if (_mine(idx)) await downloads.save();
    }
    _unfinished = null;
  }

  Future<bool> _landed(Jellyfin j, OfflinePlay p) async {
    final item = _items(await j.get('/Items', {'userId': j.userId, 'Ids': p['itemId'], 'Fields': 'UserData'})).firstOrNull;
    final at = DateTime.tryParse('${(item?['UserData'] as Map?)?['LastPlayedDate']}'), sent = DateTime.tryParse('${p['date']}');
    return at != null && sent != null && at.difference(sent).abs() < const Duration(seconds: 1);
  }

  /// Likes, watched marks and positions, one update an item, each only when
  /// the server's copy is older. One it could not take yet stays queued.
  Future<void> _sendChanges(Jellyfin j, OfflineIndex idx) async {
    // Changes made while this runs are not in here, so they stay.
    final mine = idx.changes.where((c) => c['userId'] == j.userId).toList();
    final updates = coalesceChanges(mine);
    final sent = <Object?>{};
    void done(Object? itemId) => sent.add(itemId);
    // A like that ended where it began comes to no update at all.
    final wanted = {for (final u in updates) u['itemId']};
    for (final c in mine) {
      if (!wanted.contains(c['itemId'])) done(c['itemId']);
    }
    try {
      for (var i = 0; i < updates.length; i += 100) {
        final chunk = updates.skip(i).take(100).toList();
        final items = _items(await j.get('/Items', {'userId': j.userId, 'Ids': chunk.map((u) => u['itemId']).join(','), 'Fields': 'UserData'}));
        final byId = {for (final it in items) it['Id']: it};
        for (final u in chunk) {
          final id = u['itemId'], send = updateToSend(u, byId[id]);
          try {
            if (send?['userData'] case final Map ud) await j.post('/UserItems/$id/UserData', ud, {'userId': j.userId});
            if (send?['favorite'] case final bool on) {
              if (on) {
                await j.post('/UserFavoriteItems/$id', null, {'userId': j.userId});
              } else if (!await j.del('/UserFavoriteItems/$id', {'userId': j.userId})) {
                continue;
              }
            }
          } on JellyfinError catch (e) {
            if (e.status == null) rethrow;
            if (!dropsPlay(e.status!)) continue;
          }
          done(id);
        }
      }
    } finally {
      final gone = mine.where((c) => sent.contains(c['itemId'])).toSet();
      idx.changes.removeWhere(gone.contains);
      if (_mine(idx)) await downloads.save();
    }
  }

  /// The catalog's user data and the history snapshot, as the server has
  /// them now, what was just sent included. Not the snapshot while plays
  /// still wait for the compare: it must stay what it was when they were made.
  Future<void> _refresh(Jellyfin j, OfflineIndex idx) async {
    final ids = userDataIds(idx);
    for (var i = 0; i < ids.length; i += 100) {
      final items = _items(await j.get('/Items', {'userId': j.userId, 'Ids': ids.skip(i).take(100).join(','), 'Fields': 'UserData'}));
      if (!_mine(idx)) return;
      refreshUserData(idx, items);
    }
    await snapshot(j);
  }

  /// The server's play history as it is now, for the next compare.
  Future<void> snapshot(Jellyfin j) async {
    final idx = downloads.index;
    if (idx.tracks.isEmpty || (idx.plays.isNotEmpty && !idx.playsHeld)) return;
    final items = await _history(j);
    // A play queued while it was asked for: the old snapshot is the right one.
    if (!_mine(idx) || (idx.plays.isNotEmpty && !idx.playsHeld)) return;
    setHistory(idx, items, DateTime.now());
    await downloads.save();
  }
}
