import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:cascade/core/electron_handover.dart';
import 'package:cascade/core/electron_import.dart';

void main() {
  test('the desktop\'s types become typed settings', () {
    final s = electronSettings({
      'crossfadeEnabled': true,
      'discordRpcEnabled': 'true', // the desktop kept this one as a string
      'crossfadeSeconds': 8,
      'maxStreamingBitrate': '320000',
      'volume': 0.5,
      'repeatMode': 'all',
      'libraryIds': ['a', 'b', 3],
      'movieLibraryIds': '["m"]',
      'eqMusic': {
        'enabled': true,
        'bands': [1, 2, 3, 4, 5],
      },
      'smartPlaylists': '[]',
      'token': 'secret',
      'serverUrl': 'https://example.test',
    });
    expect(s['crossfadeEnabled'], true);
    expect(s['discordRpcEnabled'], true);
    expect(s['crossfadeSeconds'], 8);
    expect(s['maxStreamingBitrate'], 320000);
    expect(s['volume'], 0.5);
    expect(s['repeatMode'], 'all');
    expect(s['libraryIds'], ['a', 'b']);
    expect(s['movieLibraryIds'], ['m']);
    expect(s['eqMusic'], '{"enabled":true,"bands":[1,2,3,4,5]}');
    expect(s['smartPlaylists'], '[]');
    expect(s.containsKey('token'), isFalse); // the sign-in stays with the desktop
    expect(s.containsKey('serverUrl'), isFalse);
  });

  test("2.5's lyric look and translation switches come over", () {
    final s = electronSettings({
      'lyricStyle': '{"pastBlur":2,"lineGap":12}',
      'lyricsTranslationEnabled': false,
      'lyricsTranslateOn': true,
      'appleTranslationEnabled': false,
      'appleTranslationMozillaChosen': ['ja', 'ko'],
    });
    expect(s['lyricStyle'], '{"pastBlur":2,"lineGap":12}');
    expect([s['lyricsTranslationEnabled'], s['lyricsTranslateOn'], s['appleTranslationEnabled']], [false, true, false]);
    expect(s['appleTranslationMozillaChosen'], ['ja', 'ko']);
  });

  test('garbage is left out, not guessed', () {
    final s = electronSettings({'crossfadeEnabled': 'yes', 'volume': 'loud', 'libraryIds': 7, 'repeatMode': ''});
    expect(s, isEmpty);
  });

  test('a Mac handover never says the classic app is still installed', () {
    // Electron swapped this app in place of itself, so the way back is Switch back.
    expect(classicAppNote({'kind': 'mac', 'platform': 'darwin'}), contains('switch back'));
    expect(classicAppNote({'kind': 'mac'}), isNot(contains('still installed')));
    for (final kind in ['nsis', 'AppImage', 'deb', 'rpm', null]) {
      expect(classicAppNote({'kind': kind}), 'The classic app is still installed.');
    }
  });

  test("Local mode's keys and user data come over", () async {
    expect(
      electronSettings({
        'libraryMode': 'local',
        'localLibraryRoots': ['/Users/me/Music', '/Volumes/Drive/Films'],
        'localLibraryIds': '["cascade-local-music-2ab24a2fce04"]',
        'localSingleLibraryMode': 'true',
        'localLastQueue': '{"ids":["a"]}',
      }),
      {
        'libraryMode': 'local',
        'localLibraryRoots': ['/Users/me/Music', '/Volumes/Drive/Films'],
        'localLibraryIds': ['cascade-local-music-2ab24a2fce04'],
        'localSingleLibraryMode': true,
        'localLastQueue': '{"ids":["a"]}',
      },
    );
    final tmp = Directory.systemTemp.createTempSync('cascade-handover-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final classic = Directory('${tmp.path}/classic'), mine = Directory('${tmp.path}/mine');
    File('${classic.path}/local/user.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"version":2,"userData":{},"playlists":[]}');
    await copyLocalUserData(classic, mine);
    expect(File('${mine.path}/local/user.json').readAsStringSync(), contains('"version":2'));
    File('${mine.path}/local/user.json').writeAsStringSync('mine');
    await copyLocalUserData(classic, mine);
    expect(File('${mine.path}/local/user.json').readAsStringSync(), 'mine', reason: 'what is here already is kept');
    await copyLocalUserData(mine, classic, replace: true);
    expect(File('${classic.path}/local/user.json').readAsStringSync(), 'mine', reason: 'switching back takes the newer copy');
    await copyLocalUserData(Directory('${tmp.path}/none'), mine);
  });
  test('setup done in the desktop app means no wizard here (T104)', () {
    expect(electronSettings({'wizardSeenRevision': 5, 'firstRunWizardSeen': true})[firstRunSeenKey], firstRunRevision);
    expect(electronSettings({'firstRunWizardSeen': true})[firstRunSeenKey], firstRunRevision, reason: 'from before revisions');
    expect(electronSettings({'wizardSeenRevision': '3'})[firstRunSeenKey], firstRunRevision);
    expect(electronSettings({'wizardSeenRevision': 0}).containsKey(firstRunSeenKey), isFalse, reason: 'revision 0 is a fresh install');
    expect(electronSettings({}).containsKey(firstRunSeenKey), isFalse);
  });
}
