// The Vinyl record's scratch: heard when somebody pauses or resumes with Now
// Playing open, and for nothing else that stops or starts the music.
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Heard extends Player {
  _Heard(Settings settings) : super(audio: false, settings: settings);
  final heard = <bool>[];

  @override
  void scratch(bool play) => heard.add(play);

  /// As the real one when the queue runs out.
  void runOut() {
    playing = false;
    notifyListeners();
  }
}

void main() {
  Future<_Heard> open(WidgetTester tester, {Map<String, Object> prefs = const {}, bool nowPlaying = true}) async {
    SharedPreferences.setMockInitialValues({'coverAnim': 'vinyl', ...prefs});
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    final p = _Heard(await Settings.load());
    await tester.pumpWidget(CascadeApp(player: p, demo: true));
    await tester.pump(const Duration(seconds: 1));
    if (nowPlaying) {
      await tester.tap(find.byTooltip('Lyrics'));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
    return p;
  }

  Future<void> close(WidgetTester tester) => tester.pumpWidget(const SizedBox());

  testWidgets('a pause and a resume scratch once each, however quick', (tester) async {
    final p = await open(tester);
    await p.toggle();
    await tester.pump(const Duration(milliseconds: 500));
    await p.setPlaying(true); // a media key, or a remote
    await tester.pump(const Duration(milliseconds: 40));
    expect(p.heard, [false, true]);
    await p.toggle();
    await p.toggle();
    await p.toggle();
    expect(p.heard, [false, true, false, true, false]);
    await p.setPlaying(false); // already paused
    await tester.pump(const Duration(milliseconds: 500));
    expect(p.heard, hasLength(5));
    await close(tester);
  });

  testWidgets('a skip, a seek, the sleep timer and the queue running out are quiet', (tester) async {
    final p = await open(tester);
    await p.next();
    await tester.pump(const Duration(seconds: 1));
    await p.seek(20);
    p.setSleepTimer(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 2));
    expect(p.playing, isFalse);
    await p.next(); // from paused, the next song plays
    await tester.pump(const Duration(seconds: 1));
    expect(p.playing, isTrue);
    p.runOut();
    await tester.pump(const Duration(seconds: 2));
    expect(p.heard, isEmpty);
    await close(tester);
  });

  testWidgets('in a room, a guest hears their own press, not the host\'s', (tester) async {
    final p = await open(tester);
    await p.setPlaying(false, byHand: false); // the host paused
    await tester.pump(const Duration(milliseconds: 500));
    expect(p.heard, isEmpty);
    p.remoteDriver = (action, [_]) => true;
    await p.toggle(); // asks the host
    expect(p.playing, isFalse);
    await p.setPlaying(true, byHand: false); // who says yes
    expect(p.heard, [true]);
    await close(tester);
  });

  for (final (name, prefs, nowPlaying) in [
    ('with the switch off', {'recordScratch': false}, true),
    ('with another cover style', {'coverAnim': 'swipe'}, true),
    ('with Reduce motion', {'reduceMotion': 'on'}, true),
    ('with Now Playing closed', <String, Object>{}, false),
  ]) {
    testWidgets('$name a pause is quiet', (tester) async {
      final p = await open(tester, prefs: prefs, nowPlaying: nowPlaying);
      await p.toggle();
      await tester.pump(const Duration(milliseconds: 500));
      await p.toggle();
      await tester.pump(const Duration(milliseconds: 500));
      expect(p.heard, isEmpty);
      p.playing = false;
      await close(tester);
    });
  }

  testWidgets('a hidden window is quiet', (tester) async {
    final p = await open(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await p.toggle();
    expect(p.heard, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await close(tester);
  });
}
