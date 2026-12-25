// The two Settings layouts (specs/007): who starts in which, the same stored
// settings under both, Custom, the notice about what Simple leaves out, links
// into Settings, and a phone's Back.
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/controls.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/settings_panel.dart';
import 'package:cascade/ui/simple_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<Settings> loaded(Map<String, Object> stored) {
  SharedPreferences.setMockInitialValues(stored);
  return Settings.load();
}

/// The app on its demo library, with Settings open.
Future<Settings> open(WidgetTester tester, {Size size = const Size(1440, 900), Map<String, Object> stored = const {'settingsLayout': 'simple'}}) async {
  addTearDown(tester.view.reset);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final s = await loaded(stored);
  final player = Player(settings: s, audio: false)..playing = false; // a playing record never settles
  await tester.pumpWidget(CascadeApp(player: player, demo: true));
  await tester.pumpAndSettle();
  player.stop();
  await tester.pumpAndSettle();
  await tester.tap(size.width < 600 ? find.text('Settings').last : find.text('Settings').first);
  await tester.pumpAndSettle();
  return s;
}

Future<void> tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

String segment(WidgetTester tester, String row) {
  final seg = tester.widget<Segmented<int>>(find.descendant(of: find.widgetWithText(SettingRow, row), matching: find.byType(Segmented<int>)));
  return seg.items[seg.value]!;
}

void main() {
  test('new installs start in Simple, everyone else stays in Advanced, and a choice is kept', () async {
    expect((await loaded({})).simpleLayout, isTrue);
    for (final used in [
      {'flutterWizardSeen': 1},
      {'server': 'https://x', 'token': 't'},
      {'accounts': '[]'},
      {'libraryMode': 'local'},
    ]) {
      expect((await loaded(used)).simpleLayout, isFalse, reason: '$used');
    }
    final first = await loaded({});
    await (await SharedPreferences.getInstance()).setInt('flutterWizardSeen', 1);
    expect((await Settings.load()).simpleLayout, isTrue, reason: 'decided once, not again after setup');
    first.setSimpleLayout(false);
    expect((await Settings.load()).simpleLayout, isFalse);
  });

  testWidgets('at most seven pages of six, in plain words, and looking around stores nothing', (tester) async {
    await open(tester);
    final prefs = await SharedPreferences.getInstance();
    Map<String, Object?> all() => {for (final k in prefs.getKeys()) if (k != 'settingsLayout') k: prefs.get(k)};
    final before = all();
    expect(simplePages.length, lessThanOrEqualTo(7));
    for (final p in simplePages.where((p) => p.id != 'downloads')) {
      await tap(tester, p.name);
      expect(find.text(p.about), findsOneWidget);
      final rows = find.descendant(of: find.byType(SimpleSettings), matching: find.byType(SettingRow));
      expect(tester.widgetList(rows).length, lessThanOrEqualTo(6), reason: p.name);
      expect(find.descendant(of: find.byType(SimpleSettings), matching: find.textContaining(RegExp('bps|bitrate|FLAC|SpicyLyrics|LRCLIB'))), findsNothing, reason: p.name);
      // To Advanced and back, on the page with the same settings.
      await tap(tester, 'Advanced');
      expect(find.byType(SimpleSettings), findsNothing);
      expect(tester.widget<PillTabs>(find.byType(PillTabs)).value, p.tab);
      await tap(tester, 'Simple');
      expect(tester.widget<SimpleSettings>(find.byType(SimpleSettings)).page, simplePageFor(p.tab));
    }
    expect(all(), before);
  });

  testWidgets('a plain choice sets what Advanced sets, and anything else reads Custom', (tester) async {
    final s = await open(tester, stored: {'settingsLayout': 'simple', 'maxStreamingBitrate': 320000});
    await tap(tester, 'Sound');
    expect(segment(tester, 'Streaming quality'), 'Custom');
    await tap(tester, 'Custom');
    expect(s.maxStreamingBitrate, 320000, reason: 'Custom changes nothing');
    await tap(tester, 'Balanced');
    expect((s.maxStreamingBitrate, s.maxVideoBitrate), (192000, 10000000));
    expect(segment(tester, 'Streaming quality'), 'Balanced');
    expect(find.text('Custom'), findsNothing);
  });

  testWidgets('settings Simple leaves out are named, and See them opens Advanced for that visit', (tester) async {
    final s = await open(tester);
    expect(find.textContaining('Some advanced settings'), findsNothing);
    s
      ..setEqEnabled(true)
      ..setAutoMix(true)
      ..setRadioEnabled(true)
      ..setAutoSkipSegments(true);
    await tester.pumpAndSettle();
    expect(find.text('Some advanced settings are changed: Auto-mix, Auto-skip intros and credits, Equalizer.'), findsOneWidget, reason: 'the demo has no server, so no Radio');
    await tap(tester, 'See them');
    expect(tester.widget<PillTabs>(find.byType(PillTabs)).value, 'playback');
    expect(s.simpleLayout, isTrue, reason: 'only this visit');
    await tap(tester, 'Albums');
    await tap(tester, 'Settings');
    expect(find.byType(SimpleSettings), findsOneWidget);
  });

  testWidgets('a link to a setting lands on it in either layout', (tester) async {
    for (final layout in ['simple', 'advanced']) {
      final s = await open(tester, stored: {'settingsLayout': layout});
      settingsLink.value = 'playback';
      await tester.pumpAndSettle();
      expect(tester.widget<PillTabs>(find.byType(PillTabs)).value, 'playback');
      expect(find.text('Auto-mix'), findsOneWidget);
      expect(s.simpleLayout, layout == 'simple');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('on a phone: the list, a page, and Back to the list before leaving', (tester) async {
    final s = await open(tester, size: const Size(390, 844), stored: {'settingsLayout': 'simple', 'narrowLayout': 'phone'});
    for (final p in simplePages.where((p) => p.id != 'downloads')) {
      expect(find.text(p.about), findsOneWidget);
      await tester.tap(find.text(p.about));
      await tester.pumpAndSettle();
      expect(find.text('All settings'), findsOneWidget, reason: p.name);
      expect(find.text('Advanced'), findsOneWidget);
      final nav = NavScope.maybeRead(tester.element(find.byType(SettingsPanel)))!;
      expect(nav.back(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('All settings'), findsNothing);
      expect(nav.back(), isFalse, reason: 'the list leaves Settings');
    }
    // Advanced has no such step, even right after a page was open.
    await tester.tap(find.text(simplePages.first.about));
    await tester.pumpAndSettle();
    await tap(tester, 'Advanced');
    expect(s.simpleLayout, isFalse);
    expect(NavScope.maybeRead(tester.element(find.byType(SettingsPanel)))!.back(), isFalse);
  });
}
