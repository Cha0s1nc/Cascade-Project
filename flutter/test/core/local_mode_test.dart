// Local mode through Library, as the screens use it: reads come from the
// folder's catalog, writes stay on this computer, and nothing reaches the
// downloads' offline queue or a server.
import 'dart:io';

import 'package:cascade/core/downloads.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/core/local_library.dart';
import 'package:cascade/core/local_scan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('cascade-localmode-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('Library runs on a folder with no server', () async {
    SharedPreferences.setMockInitialValues({'libraryIds': ['server-lib'], 'singleLibraryMode': true});
    final music = Directory('${tmp.path}/Music');
    for (final rel in ['A/One/01 First.mp3', 'A/One/02 Second.mp3', 'Films/Film (2020)/Film (2020).mkv']) {
      File('${music.path}/$rel')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1]);
    }
    Future<Map<String, Object?>?> tags(String abs) async => abs.endsWith('.mkv')
        ? {'hasVideo': true, 'durationSec': 100}
        : {
            'title': abs.contains('First') ? 'First' : 'Second',
            'artists': ['A'],
            'album': 'One',
          };
    final local = LocalLibrary(dir: Directory('${tmp.path}/data'), readTags: tags, shrinkArt: (b) async => b);
    await local.start([music.path]);
    await local.scan();
    final downloads = Downloads(dir: Directory('${tmp.path}/downloads'));
    await downloads.load();
    final lib = Library()..downloads = downloads;
    await lib.useLocal(local);

    expect(lib.error, isNull);
    expect(lib.signedIn, isTrue);
    expect(lib.singleLibrary, isFalse, reason: "Local mode reads its own keys, not the server's");
    expect(lib.musicLibs.map((l) => l['Name']), ['Music']);
    expect(lib.recentlyAdded.map((a) => a.title), ['One']);
    final songs = await lib.songItems();
    expect(songs.map((s) => s['Name']).toList()..sort(), ['First', 'Second']);
    final first = songs.firstWhere((s) => s['Name'] == 'First')['Id'] as String;

    // A like and a play are kept in the folder's user data, not queued for a server.
    await lib.toggleFavorite(first, false);
    lib.offlinePlay(first);
    final ud = local.catalog!.index.tracks[first]!.item['UserData'] as Map;
    expect((ud['IsFavorite'], ud['PlayCount']), (true, 1));
    expect(downloads.index.changes, isEmpty);
    expect(downloads.index.plays, isEmpty);

    // Playlists made in Cascade, through the same calls as on a server.
    final id = await lib.createPlaylist('Mix', [first]);
    expect(id, isNotNull);
    await lib.addToPlaylist(id!, [first]);
    expect(local.catalog!.index.collections.firstWhere((c) => c.item['Id'] == id).trackIds, [first, first]);
    await lib.renamePlaylist(id, 'Renamed');
    expect((await lib.playlistItems()).map((p) => p['Name']), contains('Renamed'));
    expect(await lib.deleteItem(id), isTrue);
    expect(await lib.deleteItem(first), isFalse, reason: 'a song is never deleted from the folder');

    // A film stopped partway keeps its place; watched to the end, it is played.
    final film = fileId('${rootKeys([music.path]).first}/Films/Film (2020)/Film (2020).mkv');
    await lib.jf!.post('/Sessions/Playing/Stopped', {'ItemId': film, 'PositionTicks': 300000000});
    expect((local.catalog!.index.tracks[film]!.item['UserData'] as Map)['PlaybackPositionTicks'], 300000000);
    await lib.jf!.post('/Sessions/Playing/Stopped', {'ItemId': film, 'PositionTicks': 990000000});
    expect((local.catalog!.index.tracks[film]!.item['UserData'] as Map)['Played'], isTrue);
    expect(() => lib.jf!.post('/Items/$film/Refresh'), throwsA(anything), reason: 'anything else is refused');

    // The library choices are kept under Local mode's keys.
    await lib.setSingleLibrary(true);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('localSingleLibraryMode'), isTrue);
    expect(prefs.getStringList('libraryIds'), ['server-lib']);

    await lib.leaveLocal();
    expect((lib.local, lib.jf, lib.offline), (null, null, false));
  });
}
