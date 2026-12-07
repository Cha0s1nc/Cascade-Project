// Local mode's answers to what the screens send a server, a port of
// desktop/src/core/local-writes.ts (docs/local-mode-plan.md, section 4).
// Reads already answer from the catalog (offline_query.dart); this is the rest:
//
// - playlistOpFor: the playlist writes Library sends Jellyfin (post and del in
//   jellyfin.dart), as the operation local_library.dart makes on the playlists
//   kept in Cascade.
// - LocalQuery: the engine, plus the playlists made in Cascade that hold
//   nothing yet. The engine lists a playlist only while it holds something
//   ready, which is right for downloads and leaves a new playlist nowhere to be
//   found and filled.
import 'jellyfin.dart' show Item;
import 'offline_index.dart';
import 'offline_query.dart';

/// A playlist change, as local_library.dart makes it.
sealed class LocalPlaylistOp {
  const LocalPlaylistOp();
}

class CreatePlaylist extends LocalPlaylistOp {
  const CreatePlaylist(this.name, this.ids);
  final String name;
  final List<String> ids;
}

class AddToPlaylist extends LocalPlaylistOp {
  const AddToPlaylist(this.id, this.ids);
  final String id;
  final List<String> ids;
}

/// Every entry of these tracks: in the catalog a playlist entry's id is its
/// track's, so two copies of one track cannot be told apart.
class RemoveFromPlaylist extends LocalPlaylistOp {
  const RemoveFromPlaylist(this.id, this.ids);
  final String id;
  final List<String> ids;
}

/// The first entry of a track, to a new position.
class MoveInPlaylist extends LocalPlaylistOp {
  const MoveInPlaylist(this.id, this.entryId, this.to);
  final String id, entryId;
  final int to;
}

class SetPlaylist extends LocalPlaylistOp {
  const SetPlaylist(this.id, {this.name, this.ids});
  final String id;
  final String? name;
  final List<String>? ids;
}

class DeletePlaylist extends LocalPlaylistOp {
  const DeletePlaylist(this.id);
  final String id;
}

final _id = RegExp(r'^[A-Za-z0-9-]{1,64}$');
List<String> _idList(Object? v) => (v is String ? v : '').split(',').map((s) => s.trim()).where(_id.hasMatch).toList();

/// The operation a Jellyfin playlist write stands for, or null when the request
/// is anything else (which then fails as it does offline). [path] is what
/// Library hands jellyfin.dart, [body] the object post would send as JSON,
/// [query] its query; [isPlaylist] says whether an id is a playlist the catalog
/// holds, so DELETE /Items/{id} never reaches a song.
LocalPlaylistOp? playlistOpFor(String method, String path, Object? body, Map<String, Object?> query, bool Function(String id) isPlaylist) {
  final Uri u;
  try {
    u = Uri.parse(path);
  } catch (_) {
    return null;
  }
  final seg = [for (final s in u.pathSegments) if (s.isNotEmpty) Uri.decodeComponent(s)];
  final params = {...u.queryParameters, ...query};
  Object? q(String k) => params.entries.where((e) => e.key.toLowerCase() == k.toLowerCase()).firstOrNull?.value;
  final m = method.toUpperCase();
  final json = body is Map ? body : const {};
  final bodyIds = json['Ids'] is List ? (json['Ids'] as List).whereType<String>().where(_id.hasMatch).toList() : null;
  final name = (json['Name'] is String ? json['Name'] as String : (q('Name') is String ? q('Name') as String : '')).trim();
  final lower = seg.map((s) => s.toLowerCase()).toList();

  if (m == 'POST' && lower.length == 1 && lower[0] == 'playlists') {
    return name.isEmpty ? null : CreatePlaylist(name, bodyIds?.isNotEmpty == true ? bodyIds! : _idList(q('Ids')));
  }
  if (lower.isEmpty || (lower[0] != 'playlists' && !(lower[0] == 'items' && lower.length == 2))) return null;
  final id = seg.length > 1 ? seg[1] : '';
  if (id.isEmpty || !_id.hasMatch(id) || !isPlaylist(id)) return null;
  if (lower[0] == 'items') return m == 'DELETE' ? DeletePlaylist(id) : null;
  if (m == 'POST' && lower.length == 2) {
    final newName = json['Name'] is String && (json['Name'] as String).trim().isNotEmpty ? (json['Name'] as String).trim() : null;
    return SetPlaylist(id, name: newName, ids: bodyIds);
  }
  if (lower.length < 3 || lower[2] != 'items') return null;
  if (m == 'POST' && lower.length == 3) return AddToPlaylist(id, _idList(q('Ids')));
  if (m == 'DELETE' && lower.length == 3) return RemoveFromPlaylist(id, _idList(q('EntryIds')));
  if (m == 'POST' && lower.length == 6 && lower[4] == 'move' && _id.hasMatch(seg[3]) && RegExp(r'^\d{1,6}$').hasMatch(seg[5])) {
    return MoveInPlaylist(id, seg[3], int.parse(seg[5]));
  }
  return null;
}

/// A playlist's entries after an operation (not create or delete).
List<String> applyPlaylistOp(List<String> trackIds, LocalPlaylistOp op, int max) => switch (op) {
  AddToPlaylist(:final ids) => [...trackIds, ...ids].take(max).toList(),
  RemoveFromPlaylist(:final ids) => trackIds.where((id) => !ids.contains(id)).toList(),
  MoveInPlaylist(:final entryId, :final to) => () {
    final from = trackIds.indexOf(entryId);
    if (from < 0) return [...trackIds];
    final out = [...trackIds];
    final moved = out.removeAt(from);
    out.insert(to.clamp(0, out.length), moved);
    return out;
  }(),
  SetPlaylist(:final ids) => ids != null ? ids.take(max).toList() : [...trackIds],
  _ => [...trackIds],
};

String _normId(String id) => id.toLowerCase().replaceAll('-', '');

/// The engine over Local mode's catalog, with playlists that hold nothing ready
/// answered too: in the playlist lists, by id, and as empty.
class LocalQuery {
  LocalQuery(OfflineIndex index)
    : _engine = OfflineQuery(index),
      _empty = [
        for (final c in index.collections)
          if (c.item['Type'] == 'Playlist' && !c.trackIds.any((id) => index.tracks[id]?.file != null)) {...c.item, 'ChildCount': 0},
      ];
  final OfflineQuery _engine;
  final List<Item> _empty;

  OfflineAnswer answer(String path, [Map<String, Object?> params = const {}, double Function()? random]) {
    final answer = _engine.answer(path, params, random);
    if (_empty.isEmpty) return answer;
    final seg = path.split('?').first.split('/').where((s) => s.isNotEmpty).map((s) => s.toLowerCase()).toList();
    final id = seg.length > 1 ? _normId(seg[1]) : '';
    final hit = _empty.where((p) => _normId(p['Id'] as String) == id).firstOrNull;
    OfflineAnswer ok(Object? body) => (status: 200, body: body, unknownRoute: false);
    if (hit != null && answer.status == 404) {
      if (seg.length == 2 && seg[0] == 'items') return ok(hit);
      if (seg.length == 3 && seg[0] == 'playlists' && seg[2] == 'items') return ok({'Items': <Item>[], 'TotalRecordCount': 0, 'StartIndex': 0});
      if (seg.length == 2 && seg[0] == 'playlists') return ok({'OpenAccess': false, 'Shares': <Object>[], 'ItemIds': <String>[]});
    }
    if (seg.length == 1 && seg[0] == 'items' && answer.status == 200) return _withEmpty(answer, params);
    return answer;
  }

  /// A playlist list (/Items?IncludeItemTypes=Playlist, nothing narrowing it
  /// further) with the empty playlists added and the list put back in order.
  OfflineAnswer _withEmpty(OfflineAnswer answer, Map<String, Object?> params) {
    final p = {for (final e in params.entries) e.key.toLowerCase(): '${e.value ?? ''}'};
    final types = (p['includeitemtypes'] ?? '').split(',').map((s) => s.trim().toLowerCase()).where((s) => s.isNotEmpty).toList();
    if (types.length != 1 || types[0] != 'playlist') return answer;
    if (const ['parentid', 'ids', 'searchterm', 'filters', 'isfavorite', 'startindex', 'limit'].any((k) => (p[k] ?? '').isNotEmpty)) return answer;
    final body = answer.body is Map ? answer.body as Map : const {};
    final items = [...((body['Items'] as List?) ?? const []).cast<Item>(), ..._empty];
    final desc = (p['sortorder'] ?? '').toLowerCase().startsWith('descending');
    String key(Item i) => ((i['SortName'] ?? i['Name'] ?? '') as String).toLowerCase();
    items.sort((a, b) => key(a).compareTo(key(b)) * (desc ? -1 : 1));
    return (
      status: answer.status,
      body: {...body, 'Items': items, 'TotalRecordCount': ((body['TotalRecordCount'] as num?) ?? 0) + _empty.length},
      unknownRoute: answer.unknownRoute,
    );
  }
}
