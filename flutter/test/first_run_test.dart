// The wizard opens on the welcome slide, whose opening plays inside the card;
// a click skips it, and Next goes on to the setup steps.
import 'dart:io' show Platform;

import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/first_run.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/title_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('welcome plays, a click skips it, Next goes to the steps', (tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();
    final home = tester.element(find.byType(Navigator).first);
    showFirstRun(home, LibraryScope.read(home), player.settings);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(tester.takeException(), isNull);
    final welcome = find.text('Welcome to Cascade');
    expect(
      tester.widget<Opacity>(find.ancestor(of: welcome, matching: find.byType(Opacity)).first).opacity,
      0,
      reason: 'the text waits for the splash',
    );

    await tester.tap(find.byType(Dialog), warnIfMissed: false);
    await tester.pump();
    expect(
      tester.widget<Opacity>(find.ancestor(of: welcome, matching: find.byType(Opacity)).first).opacity,
      1,
      reason: 'a click skips to the end',
    );

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Crossfade'), findsWidgets);
    expect(find.text('Back'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(welcome, findsOneWidget);
    expect(
      tester.widget<Opacity>(find.ancestor(of: welcome, matching: find.byType(Opacity)).first).opacity,
      1,
      reason: 'no replay on the way back',
    );
  });

  testWidgets('someone past the first run sees only the lyrics step, its switches as in Settings', (tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();
    final home = tester.element(find.byType(Navigator).first);
    showFirstRun(home, LibraryScope.read(home), player.settings, seen: 1);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final card = find.byType(Dialog);
    Finder inCard(String t) => find.descendant(of: card, matching: find.text(t));
    expect(inCard('Lyrics'), findsOneWidget);
    expect(inCard('Welcome to Cascade'), findsNothing);
    expect(inCard('Back'), findsNothing);
    final switches = tester.widgetList<SwitchListTile>(find.descendant(of: card, matching: find.byType(SwitchListTile))).map((w) => w.value);
    expect(switches, [true, false, false], reason: 'only Karaoke Mugen starts on');
    await tester.tap(inCard('Also use lrcmux'));
    await tester.pumpAndSettle();
    expect(player.settings.lrcmuxLyrics, isTrue);
    await tester.tap(inCard('Done'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
  });

  // Windows and Linux draw their own window buttons, and the wizard's barrier
  // used to sit on top of them, so the X did nothing until setup was done.
  for (final width in [1280.0, 700.0]) {
    testWidgets('the window X closes Cascade while the wizard is open ($width px)', (tester) async {
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      final asked = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (c) async {
        asked.add(c.method);
        if (c.method == 'getBounds') return {'x': 0.0, 'y': 0.0, 'width': width, 'height': 800.0};
        return c.method.startsWith('is') ? false : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), null));
      inlineTitleBar = true;
      addTearDown(() => inlineTitleBar = false);
      final player = Player(audio: false, settings: await Settings.load())..playing = false;
      if (width < 900) player.settings.setNarrowLayout('phone');
      await tester.pumpWidget(CascadeApp(player: player, demo: true));
      await tester.pumpAndSettle();
      final home = tester.element(find.byType(Navigator).first);
      showFirstRun(home, LibraryScope.read(home), player.settings);
      await tester.pumpAndSettle();
      expect(find.text('Welcome to Cascade'), findsOneWidget);

      // The copy above the barrier sits exactly over the bar underneath.
      final close = find.byTooltip('Close');
      expect(close, findsNWidgets(2));
      expect(tester.getCenter(close.first), tester.getCenter(close.last));

      await tester.tap(close.last);
      await tester.pump();
      expect(asked, contains('close'));
      expect(find.text('Welcome to Cascade'), findsOneWidget, reason: 'the wizard stays, unfinished, so it comes back next launch');
    }, skip: !(Platform.isLinux || Platform.isWindows));
  }
}
