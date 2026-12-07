// Ported from desktop/test/local-writes.test.ts, with the requests as Library
// hands them to jellyfin.dart (path, body object, query) instead of URLs.
import 'dart:convert';

import 'package:cascade/core/local_scan.dart';
import 'package:cascade/core/local_writes.dart';
import 'package:cascade/core/offline_index.dart';
import 'package:flutter_test/flutter_test.dart';

const _p = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _a = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _b = 'cccccccccccccccccccccccccccccccc';
bool _isPlaylist(String id) => id == _p;

String _describe(LocalPlaylistOp? op) => switch (op) {
  null => 'null',
  CreatePlaylist(:final name, :final ids) => 'create $name $ids',
  AddToPlaylist(:final id, :final ids) => 'add $id $ids',
  RemoveFromPlaylist(:final id, :final ids) => 'remove $id $ids',
  MoveInPlaylist(:final id, :final entryId, :final to) => 'move $id $entryId $to',
  SetPlaylist(:final id, :final name, :final ids) => 'set $id $name $ids',
  DeletePlaylist(:final id) => 'delete $id',
};

String _op(String method, String path, [Object? body, Map<String, Object?> query = const {}]) => _describe(playlistOpFor(method, path, body, query, _isPlaylist));

void main() {
  test('the playlist writes Library sends become local operations', () {
    // createPlaylist: name and ids in the body.
    expect(_op('POST', '/Playlists', {
      'Name': 'Road Trip',
      'Ids': [_a, _b],
      'UserId': 'local',
      'MediaType': 'Audio',
    }), 'create Road Trip [$_a, $_b]');
    // The classic app's form: name and ids in the query.
    expect(_op('POST', '/Playlists?Name=Road%20Trip&Ids=$_a,$_b&UserId=local&MediaType=Audio'), 'create Road Trip [$_a, $_b]');
    expect(_op('POST', '/Playlists', {
      'Name': 'Empty',
      'Ids': <String>[],
    }), 'create Empty []');
    expect(_op('POST', '/Playlists', {'Name': ' '}), 'null', reason: 'a playlist needs a name');
    // addToPlaylist.
    expect(_op('POST', '/Playlists/$_p/Items', null, {'ids': _a, 'userId': 'local'}), 'add $_p [$_a]');
    // Removing an entry.
    expect(_op('DELETE', '/Playlists/$_p/Items', null, {'EntryIds': _b}), 'remove $_p [$_b]');
    // Moving one.
    expect(_op('POST', '/Playlists/$_p/Items/$_a/Move/3'), 'move $_p $_a 3');
    // setPlaylistSongs and renamePlaylist.
    expect(_op('POST', '/Playlists/$_p', {
      'Ids': [_b, _a],
    }), 'set $_p null [$_b, $_a]');
    expect(_op('POST', '/Playlists/$_p', {'Name': 'New name'}), 'set $_p New name null');
    // deleteItem, only for a playlist.
    expect(_op('DELETE', '/Items/$_p'), 'delete $_p');
    expect(_op('DELETE', '/Items/$_a'), 'null', reason: 'never a song');
    // Anything else stays refused.
    expect(_op('POST', '/Playlists/$_a/Items', null, {'Ids': _b}), 'null', reason: 'not a playlist the catalog holds');
    expect(_op('POST', '/UserFavoriteItems/$_a'), 'null');
    expect(_op('POST', '/Items/$_p', {}), 'null', reason: 'details through the admin route');
    expect(_op('POST', '/CascadeServer/Playlists/$_p/Details', {}), 'null');
    expect(_op('GET', '/Playlists/$_p/Items'), 'null');
    expect(_op('POST', '/Playlists/$_p/Items/$_a/Move/x'), 'null');
    expect(_op('POST', '/Playlists?Name=x&Ids=$_a,../etc,'), 'create x [$_a]', reason: 'ids are checked');
  });

  test('operations change a playlist as Jellyfin would', () {
    const ids = [_a, _b, _a];
    expect(applyPlaylistOp(ids, const AddToPlaylist(_p, [_b]), 100), [_a, _b, _a, _b]);
    expect(applyPlaylistOp(ids, const AddToPlaylist(_p, [_b, _b]), 4), [_a, _b, _a, _b], reason: 'capped');
    expect(applyPlaylistOp(ids, const RemoveFromPlaylist(_p, [_a]), 100), [_b], reason: 'every entry of the track');
    expect(applyPlaylistOp(ids, const MoveInPlaylist(_p, _b, 0), 100), [_b, _a, _a]);
    expect(applyPlaylistOp(ids, const MoveInPlaylist(_p, _a, 99), 100), [_b, _a, _a], reason: 'past the end is the end');
    expect(applyPlaylistOp(ids, const MoveInPlaylist(_p, 'dddddddddddddddddddddddddddddddd', 0), 100), ids);
    expect(applyPlaylistOp(ids, const SetPlaylist(_p, ids: [_b]), 100), [_b]);
    expect(applyPlaylistOp(ids, const SetPlaylist(_p, name: 'Renamed'), 100), ids, reason: 'a rename keeps the entries');
  });

  test('a playlist made in Cascade shows while it holds nothing', () {
    final song = (
      rel: 'a/01 Song.mp3',
      size: 1,
      added: '2026-10-01T00:00:00.000Z',
      probe: parseProbe({
        'title': 'Song',
        'artists': ['X'],
        'album': 'Y',
        'audioCodec': 'mp3',
      }),
    );
    final cat = buildCatalog(
      files: [song],
      sidecars: [],
      m3u: [],
      playlists: [
        LocalPlaylist(id: _p, name: 'Brand new', trackIds: [], createdAt: '2026-10-02T00:00:00.000Z'),
        LocalPlaylist(id: _a, name: 'Already', trackIds: [fileId(song.rel)], createdAt: '2026-10-02T00:00:00.000Z'),
      ],
      userData: {},
      art: {},
    );
    final q = LocalQuery(parseIndex(jsonDecode(jsonEncode(cat.index.toJson()))));
    final list = q.answer('/Items', {'IncludeItemTypes': 'Playlist', 'Recursive': true, 'SortBy': 'SortName'}).body as Map;
    expect((list['Items'] as List).map((p) => [p['Name'], p['ChildCount']]), [
      ['Already', 1],
      ['Brand new', 0],
    ]);
    expect(list['TotalRecordCount'], 2);
    expect((q.answer('/Items/$_p').body as Map)['Name'], 'Brand new');
    expect(q.answer('/Playlists/$_p/Items').body, {'Items': <Object>[], 'TotalRecordCount': 0, 'StartIndex': 0});
    expect(q.answer('/Playlists/$_p').body, {'OpenAccess': false, 'Shares': <Object>[], 'ItemIds': <Object>[]});
    // Lists narrowed to something an empty playlist cannot match are left alone.
    expect(((q.answer('/Items', {'IncludeItemTypes': 'Playlist', 'ParentId': 'cascade-local-music'}).body as Map)['Items'] as List).length, 1);
    expect(((q.answer('/Items', {'IncludeItemTypes': 'Audio'}).body as Map)['Items'] as List).length, 1);
    expect(q.answer('/Items/$_b').status, 404);
  });
}
