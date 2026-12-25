// Settings after the 2.5 cleanup (US4): one home per setting, the person's
// SpicyLyrics key kept out of shared_preferences, one-time tips, and the
// Show messages switch.
import 'package:cascade/core/electron_import.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/controls.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/style_menu.dart';
import 'package:cascade/ui/tips.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('no setting lives in both Settings and the Style menu', (tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false)..playing = false; // a playing record never settles
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();
    player.stop();
    await tester.pumpAndSettle();

    final inSettings = <String>{};
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    for (final t in ['Library', 'Playback', 'Lyrics', 'Integrations', 'Account', 'About']) {
      await tester.tap(find.text(t).last);
      await tester.pumpAndSettle();
      inSettings
        ..addAll(tester.widgetList<SettingRow>(find.byType(SettingRow)).map((w) => w.title))
        ..addAll(tester.widgetList<ToggleRow>(find.byType(ToggleRow)).map((w) => w.title))
        ..addAll(tester.widgetList<ChoiceRow<String>>(find.byType(ChoiceRow<String>)).map((w) => w.title))
        ..addAll(tester.widgetList<SliderRow>(find.byType(SliderRow)).map((w) => w.title));
    }
    expect(inSettings, containsAll(['Lyrics source', 'Crossfade']), reason: 'behavior lives in Settings');

    final inStyle = <String>{};
    await tester.tap(find.byTooltip('Style').first);
    await tester.pumpAndSettle();
    for (final t in ['Appearance', 'Now Playing', 'Lyrics', 'Transitions', 'Presets']) {
      await tester.tap(find.text(t).last);
      await tester.pumpAndSettle();
      // The Style menu's row titles: 13 px, medium weight.
      inStyle.addAll(
        tester
            .widgetList<Text>(find.descendant(of: find.byType(StyleMenu), matching: find.byType(Text)))
            .where((w) => w.style?.fontSize == 13 && w.style?.fontWeight == FontWeight.w500 && w.data != null)
            .map((w) => w.data!),
      );
    }
    expect(inStyle, contains('Text size'));
    expect(inSettings.intersection(inStyle), isEmpty);
  });

  test('the desktop\'s SpicyLyrics key never lands in shared_preferences', () {
    final s = electronSettings({'spicyLyricsKey': 'sl_sk_testtesttest', 'uiScale': 1.1});
    expect(s.keys.where((k) => k.toLowerCase().contains('spicy')), isEmpty);
  });

  Widget host(Player p, Widget child) => PlayerScope(
    player: p,
    child: MaterialApp(home: Scaffold(body: Center(child: child))),
  );

  testWidgets('a tip shows once, goes with Got it, and stays gone', (tester) async {
    resetTipsForTest();
    final p = Player(audio: false);
    Widget target() => const TipTarget(tip: 't1', text: 'Hello tip', child: SizedBox(width: 40, height: 40));
    await tester.pumpWidget(host(p, target()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Hello tip'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pump();
    expect(find.text('Hello tip'), findsNothing);
    expect(p.settings.tipSeen('t1'), isTrue);

    resetTipsForTest(); // past the quiet gap
    await tester.pumpWidget(host(p, const SizedBox()));
    await tester.pumpWidget(host(p, target()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Hello tip'), findsNothing, reason: 'seen');

    p.settings.resetTips();
    resetTipsForTest();
    await tester.pumpWidget(host(p, const SizedBox()));
    await tester.pumpWidget(host(p, target()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Hello tip'), findsOneWidget, reason: 'Reset tips brings it back');
    await tester.tap(find.text('Turn off tips'));
    await tester.pump();
    expect(find.text('Hello tip'), findsNothing);
    expect(p.settings.tipsOff, isTrue);
    await tester.pumpWidget(const SizedBox());
    p.dispose();
  });

  testWidgets('a second tip waits out the quiet gap', (tester) async {
    resetTipsForTest();
    final p = Player(audio: false);
    await tester.pumpWidget(host(p, const TipTarget(tip: 'a', text: 'First', child: SizedBox(width: 40, height: 40))));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Got it'));
    await tester.pumpWidget(host(p, const TipTarget(key: ValueKey('b'), tip: 'b', text: 'Second', child: SizedBox(width: 40, height: 40))));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Second'), findsNothing);
    // The tour's next stop is the one tip that does not wait.
    await tester.pumpWidget(host(p, const TipTarget(key: ValueKey('c'), tip: 'c', text: 'Next stop', chained: true, child: SizedBox(width: 40, height: 40))));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Next stop'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    p.dispose();
  });

  testWidgets('a tip lets go when its page is paused (under Now Playing)', (tester) async {
    resetTipsForTest();
    final p = Player(audio: false);
    Widget page(bool on) => TickerMode(enabled: on, child: const TipTarget(tip: 'u', text: 'Under', child: SizedBox(width: 40, height: 40)));
    await tester.pumpWidget(host(p, page(true)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Under'), findsOneWidget);
    await tester.pumpWidget(host(p, page(false)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Under'), findsNothing);
    expect(p.settings.tipSeen('u'), isFalse, reason: 'not seen, so it can come back');
    await tester.pumpWidget(const SizedBox());
    p.dispose();
  });

  testWidgets('Show messages off hides confirmations, not errors', (tester) async {
    final p = Player(audio: false, settings: Settings.memory()..setMessagesOff(true));
    late BuildContext ctx;
    await tester.pumpWidget(host(p, Builder(builder: (c) => (ctx = c, const SizedBox()).$2)));
    toast(ctx, 'Added to playlist');
    await tester.pump();
    expect(find.text('Added to playlist'), findsNothing);
    toast(ctx, 'Could not add', error: true);
    await tester.pump();
    expect(find.text('Could not add'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    p.dispose();
  });
}
