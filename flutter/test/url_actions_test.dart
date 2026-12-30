import 'dart:io';

import 'package:cascade/core/settings.dart';
import 'package:cascade/core/url_actions.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/platform/url_actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  UrlAction? p(String s) => parseUrlAction(s);

  test('reads each action, in either form and any letter case', () {
    expect(p('fallwater-cascade://next'), const UrlAction(UrlActionKind.next));
    expect(p('fallwater-cascade:next'), const UrlAction(UrlActionKind.next));
    expect(p('fallwater-cascade://next/'), const UrlAction(UrlActionKind.next));
    expect(p('FALLWATER-CASCADE://PlayPause'), const UrlAction(UrlActionKind.playPause));
    expect(p(' fallwater-cascade://prev '), const UrlAction(UrlActionKind.previous));
    expect(p('fallwater-cascade://now-playing'), const UrlAction(UrlActionKind.nowPlaying));
    for (final k in ['play', 'pause', 'like', 'shuffle', 'repeat', 'compact', 'show', 'lyrics']) {
      expect(p('fallwater-cascade://$k')?.kind.name, k, reason: k);
    }
  });

  test('turns down what is not ours', () {
    expect(p('cascade://next'), isNull);
    expect(p('https://example.com/next'), isNull);
    expect(p('fallwater-cascade://'), isNull);
    expect(p('fallwater-cascade://signout'), isNull);
    expect(p('fallwater-cascade://next/extra'), isNull);
    expect(p('fallwater-cascade://next?${'x' * 600}'), isNull);
    expect(p('not a url at all'), isNull);
  });

  test('seek takes by or to, in seconds, and nothing silly', () {
    expect(p('fallwater-cascade://seek?by=15'), const UrlAction(UrlActionKind.seek, by: 15));
    expect(p('fallwater-cascade://seek?by=-10'), const UrlAction(UrlActionKind.seek, by: -10));
    expect(p('fallwater-cascade://seek?to=90'), const UrlAction(UrlActionKind.seek, to: 90));
    expect(p('fallwater-cascade://seek'), isNull);
    expect(p('fallwater-cascade://seek?by=5&to=5'), isNull);
    expect(p('fallwater-cascade://seek?by=abc'), isNull);
    expect(p('fallwater-cascade://seek?by=0'), isNull);
    expect(p('fallwater-cascade://seek?to=-1'), isNull);
    expect(p('fallwater-cascade://seek?by=Infinity'), isNull);
    expect(p('fallwater-cascade://seek?by=NaN'), isNull);
  });

  test('volume takes by or set, in percent', () {
    expect(p('fallwater-cascade://volume?by=5'), const UrlAction(UrlActionKind.volume, by: 5));
    expect(p('fallwater-cascade://volume?by=-5'), const UrlAction(UrlActionKind.volume, by: -5));
    expect(p('fallwater-cascade://volume?set=40'), const UrlAction(UrlActionKind.volume, to: 40));
    expect(p('fallwater-cascade://volume?set=101'), isNull);
    expect(p('fallwater-cascade://volume?by=200'), isNull);
    expect(p('fallwater-cascade://volume'), isNull);
  });

  test('a launch passes on only its links', () {
    expect(urlActionsInArgs(['--benchmark', 'fallwater-cascade://next', 'fallwater-cascade://nope', 'other']), [const UrlAction(UrlActionKind.next)]);
    expect(urlActionsInArgs(const []), isEmpty);
  });

  test('targets stay inside the song and the volume range', () {
    const fwd = UrlAction(UrlActionKind.seek, by: 30), back = UrlAction(UrlActionKind.seek, by: -30);
    expect(seekTarget(fwd, 100, 200), 130);
    expect(seekTarget(fwd, 190, 200), 200);
    expect(seekTarget(back, 10, 200), 0);
    expect(seekTarget(const UrlAction(UrlActionKind.seek, to: 500), 0, 200), 200);
    // A live stream with no length: forward is taken as asked.
    expect(seekTarget(fwd, 100, 0), 130);
    expect(volumeTarget(const UrlAction(UrlActionKind.volume, by: 10), 0.95), 1);
    expect(volumeTarget(const UrlAction(UrlActionKind.volume, by: -10), 0.05), 0);
    expect(volumeTarget(const UrlAction(UrlActionKind.volume, to: 40), 0.9), 0.4);
  });

  group('running them', () {
    late Player player;
    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      player = Player(audio: false, settings: await Settings.load())..playing = false;
      UrlActions.usePlayer(player);
    });
    tearDown(() {
      UrlActions.usePlayer(null);
      UrlActions.screen(null);
      player.dispose();
    });

    test('volume, shuffle and repeat reach the player', () async {
      await player.setVolume(0.5);
      UrlActions.run(const UrlAction(UrlActionKind.volume, by: 10));
      await pumpEventQueue();
      expect(player.volume, closeTo(0.6, 1e-9));
      UrlActions.run(const UrlAction(UrlActionKind.volume, to: 20));
      await pumpEventQueue();
      expect(player.volume, closeTo(0.2, 1e-9));
      final shuffle = player.shuffle, repeat = player.repeat;
      UrlActions.run(const UrlAction(UrlActionKind.shuffle));
      UrlActions.run(const UrlAction(UrlActionKind.repeat));
      await pumpEventQueue();
      expect(player.shuffle, !shuffle);
      expect(player.repeat, isNot(repeat));
    });

    test('screen actions go to the desktop layout, and nowhere without it', () async {
      final got = <UrlActionKind>[];
      // Nothing to take it: only the window would come forward.
      UrlActions.run(const UrlAction(UrlActionKind.compact));
      await pumpEventQueue();
      expect(got, isEmpty);
      UrlActions.screen((a) {
        got.add(a.kind);
        return true;
      });
      for (final k in [UrlActionKind.compact, UrlActionKind.nowPlaying, UrlActionKind.lyrics]) {
        UrlActions.run(UrlAction(k));
      }
      await pumpEventQueue();
      expect(got, [UrlActionKind.compact, UrlActionKind.nowPlaying, UrlActionKind.lyrics]);
    });

    test('seek jumps from where the song is, inside its length', () async {
      final song = player.song;
      if (song == null) return markTestSkipped('no song to seek in');
      final from = player.position;
      UrlActions.run(const UrlAction(UrlActionKind.seek, by: 30));
      await pumpEventQueue();
      expect(player.position, seekTarget(const UrlAction(UrlActionKind.seek, by: 30), from, player.length));
      UrlActions.run(const UrlAction(UrlActionKind.seek, to: 99999));
      await pumpEventQueue();
      expect(player.position, player.length);
    });
  });

  test('Linux: the system is told once that the menu entry takes links', () async {
    final home = Directory.systemTemp.createTempSync('cascade-links');
    addTearDown(() => home.deleteSync(recursive: true));
    final apps = Directory('${home.path}/.local/share/applications');
    final entry = File('${apps.path}/xyz.chaosinc.cascade.desktop');
    const line = 'MimeType=x-scheme-handler/fallwater-cascade;';
    final told = <String>[];
    Future<void> claim() => UrlActions.claimLinkType(
      home.path,
      refresh: (dir) async {
        told.add(dir);
        File('$dir/mimeinfo.cache').writeAsStringSync('[MIME Cache]\nx-scheme-handler/fallwater-cascade=xyz.chaosinc.cascade.desktop;\n');
      },
    );
    await claim();
    expect(told, isEmpty, reason: 'no entry, nothing to do');

    // As the classic app's switch leaves it: the line is there, the list is not.
    apps.createSync(recursive: true);
    entry.writeAsStringSync('[Desktop Entry]\nName=Cascade\n$line\n');
    await claim();
    await claim();
    expect(told, [apps.path]);

    // An entry from before links existed.
    File('${apps.path}/mimeinfo.cache').deleteSync();
    entry.writeAsStringSync('[Desktop Entry]\nName=Cascade');
    await claim();
    expect(entry.readAsStringSync(), '[Desktop Entry]\nName=Cascade\n$line\n');
    expect(told, hasLength(2));

    // Someone's own choice.
    File('${apps.path}/mimeinfo.cache').deleteSync();
    entry.writeAsStringSync('[Desktop Entry]\nMimeType=audio/flac;\n');
    await claim();
    expect(told, hasLength(2));
  });
}
