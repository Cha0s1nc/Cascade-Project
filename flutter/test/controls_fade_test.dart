// Now Playing's controls: they hide while another window is the active one,
// the lyrics pill fills in under the pointer, and the file format's pill opens
// its details.
import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/compact_mode.dart';
import 'package:cascade/ui/controls_fade.dart';
import 'package:cascade/ui/desktop.dart' show PlayerBar;
import 'package:cascade/ui/now_playing.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/title_bar.dart';
import 'package:cascade/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const flac = {
  'MediaSources': [
    {
      'Container': 'flac',
      'MediaStreams': [
        {'Type': 'Audio', 'Codec': 'flac', 'BitDepth': 24, 'SampleRate': 96000, 'BitRate': 2304000},
      ],
    },
  ],
};

const sheet = {
  'Lyrics': [
    {'Start': 0, 'Text': 'First line'},
    {'Start': 2000000000, 'Text': 'Second line'},
  ],
};
var _songs = 0;

class Converting extends Player {
  Converting({required super.settings}) : super(audio: false);
  @override
  bool get converted => true;
}

Future<void> event(WidgetTester tester, String name) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
  'window_manager',
  const StandardMethodCodec().encodeMethodCall(MethodCall('onEvent', {'eventName': name})),
  (_) {},
);

Future<void> wait(WidgetTester tester, int ms) async {
  for (var i = 0; i < ms; i += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The app with Now Playing open in [layout], over a server that has [item].
Future<TestGesture> open(
  WidgetTester tester, {
  String layout = 'under',
  Map? item = flac,
  Map lyrics = sheet,
  bool converting = false,
  bool still = false,
  Size size = const Size(1440, 900),
}) async {
  addTearDown(tester.view.reset);
  // Hover and focus count as with a mouse and keyboard, not a test's touch mode.
  FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (_) async => null);
  final settings = await Settings.load();
  settings.setNowPlayingLayout(layout);
  settings.setReduceMotion(still ? 'on' : 'off');
  final player = (converting ? Converting(settings: settings) : Player(audio: false, settings: settings))..playing = false;
  await tester.pumpWidget(CascadeApp(player: player, demo: true));
  await tester.pumpAndSettle();
  final bar = tester.element(find.byType(PlayerBar));
  LibraryScope.read(bar).jf = Jellyfin(
    'http://server',
    'dev',
    token: 't',
    userId: 'u',
    client: MockClient(
      (q) async => http.Response.bytes(
        utf8.encode(jsonEncode(q.url.path.endsWith('/Lyrics') ? lyrics : item)),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      ),
    ),
  );
  // A new song each time: its details are kept for the session.
  final song = Song('A song', 'Someone', 'An album', 2026, 290, reckoner.art, id: 's${_songs++}');
  await player.play(song, [song]);
  player.playing = false;
  // Only now: the title bar's own window calls are not what this is about.
  inlineTitleBar = true;
  addTearDown(() async {
    inlineTitleBar = false;
    compactMode.value = false;
  });
  NowPlayingScope.read(bar).show(NpPanel.lyrics);
  await wait(tester, 1500);
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  addTearDown(mouse.removePointer);
  await mouse.addPointer(location: const Offset(300, 40));
  await tester.pump();
  return mouse;
}

Finder inView(Finder f) => find.descendant(of: find.byType(NowPlayingView), matching: f);
bool hidden(WidgetTester tester, Finder f) => tester.widget<Fades>(find.ancestor(of: inView(f), matching: find.byType(Fades)).first).hidden;

SmallPill pill(WidgetTester tester) => tester.widget<SmallPill>(inView(find.byType(SmallPill)).last);
BoxDecoration box(WidgetTester tester, Finder pill) =>
    tester.widget<Container>(find.descendant(of: pill, matching: find.byType(Container)).first).decoration! as BoxDecoration;

void main() {
  final play = find.byType(PlayCircle), source = find.byTooltip('Lyrics source');

  Future<void> close(WidgetTester tester) async {
    await event(tester, 'focus');
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  }

  testWidgets('the usual layout hides its controls only while another window is active', (tester) async {
    final mouse = await open(tester);
    final details = find.byTooltip('File details');
    await wait(tester, 8000);
    expect(hidden(tester, play), isFalse, reason: 'no idle time here');
    final cover = tester.getRect(find.byType(ArtStack).last), at = tester.getRect(inView(play));

    // A switch away and straight back does nothing.
    await event(tester, 'blur');
    await wait(tester, 100);
    await event(tester, 'focus');
    await wait(tester, 5000);
    expect(hidden(tester, play), isFalse);

    await event(tester, 'blur');
    await wait(tester, 300);
    for (final f in [play, source, details, find.text('Queue')]) {
      expect(hidden(tester, f), isTrue);
    }
    await wait(tester, 600);
    expect(tester.getRect(find.byType(ArtStack).last), cover);
    expect(tester.getRect(inView(play)), at, reason: 'nothing slides');

    // The pointer brings them back with the window still inactive, for a while.
    await mouse.moveBy(const Offset(5, 5));
    await wait(tester, 100);
    expect(hidden(tester, play), isFalse);
    await wait(tester, 4000);
    expect(hidden(tester, play), isTrue);

    await event(tester, 'focus');
    await tester.pump();
    expect(hidden(tester, play), isFalse);
    await close(tester);
  });

  testWidgets("Focus keeps the lyrics' credit clear of its controls", (tester) async {
    await open(tester, layout: 'focus');
    final credit = tester.getRect(find.byType(LyricsCredit).last);
    expect(credit.height, greaterThan(0));
    expect(credit.overlaps(tester.getRect(inView(find.byType(Slider)).first)), isFalse);
    expect(credit.bottom, lessThan(tester.getRect(inView(play)).top));
    await close(tester);
  });

  testWidgets('Focus hides at once in an inactive window, and not under an open menu', (tester) async {
    final mouse = await open(tester, layout: 'focus');
    await mouse.moveBy(const Offset(5, 5));
    await wait(tester, 100);
    expect(hidden(tester, play), isFalse);
    await tester.tap(inView(source));
    await wait(tester, 500);
    expect(find.text('Best available'), findsOneWidget);
    await event(tester, 'blur');
    await wait(tester, 5000);
    expect(hidden(tester, play), isFalse, reason: 'the menu is open');
    expect(pill(tester).lit, isTrue);
    await tester.tapAt(const Offset(5, 500));
    await wait(tester, 4000);
    expect(find.text('Best available'), findsNothing);
    expect(hidden(tester, play), isTrue);
    await close(tester);
  });

  testWidgets('a control Tab is on stays in sight; a click on the seek bar does not hold them', (tester) async {
    await open(tester, layout: 'focus');
    final slider = inView(find.byType(Slider)).first;
    await tester.tapAt(tester.getCenter(slider), kind: PointerDeviceKind.mouse);
    await wait(tester, 4500);
    expect(hidden(tester, play), isTrue);
    // Past the title bar and the sidebar, to the view's own.
    bool within() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<NowPlayingView>() != null;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    for (var i = 0; i < 60 && !within(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(within(), isTrue);
    await wait(tester, 8000);
    expect(hidden(tester, play), isFalse);
    await close(tester);
  });

  testWidgets('Compact mode hides them too', (tester) async {
    final mouse = await open(tester);
    compactMode.value = true;
    await wait(tester, 600);
    Fades fades() => tester.widget<Fades>(find.descendant(of: find.byType(CompactView), matching: find.byType(Fades)).first);
    await mouse.moveBy(const Offset(5, 5));
    await wait(tester, 100);
    expect(fades().hidden, isFalse);
    await event(tester, 'blur');
    await wait(tester, 300);
    expect(fades().hidden, isTrue);
    await mouse.moveBy(const Offset(5, 5));
    await wait(tester, 100);
    expect(fades().hidden, isFalse);
    await close(tester);
  });

  testWidgets('the lyrics pill is clear until the pointer is over the lyrics', (tester) async {
    final mouse = await open(tester);
    final it = inView(find.byType(SmallPill)).last;
    double fill() => box(tester, it).color!.a;
    double label() => tester.widget<Text>(find.descendant(of: it, matching: find.byType(Text))).style!.color!.a;
    expect(fill(), PillLook.restFill);
    expect(label(), closeTo(PillLook.restLabel, 0.01));
    // Over the lyrics, away from the pill itself.
    final panel = tester.getRect(inView(find.byType(LyricsPanel)).last);
    await mouse.moveTo(panel.bottomRight - const Offset(20, 60));
    await wait(tester, 100);
    expect(fill(), inExclusiveRange(0.0, PillLook.hoverFill), reason: 'it fades in');
    await wait(tester, 600);
    expect(fill(), closeTo(PillLook.hoverFill, 0.01));
    expect(label(), closeTo(1, 0.01));
    await mouse.moveTo(const Offset(300, 40));
    await wait(tester, 600);
    expect(fill(), PillLook.restFill);
    // The keyboard lights it as the pointer does.
    for (var i = 0; i < 60 && !pill(tester).on; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.pump();
    }
    expect(pill(tester).on, isTrue, reason: 'Tab reaches it');
    await wait(tester, 600);
    expect(fill(), closeTo(PillLook.hoverFill, 0.01));
    await close(tester);
  });

  testWidgets('its label at rest is stronger in light mode only', (tester) async {
    await open(tester);
    final settings = PlayerScope.read(tester.element(find.byType(NowPlayingView))).settings;
    final it = inView(find.byType(SmallPill)).last;
    double label() => tester.widget<Text>(find.descendant(of: it, matching: find.byType(Text))).style!.color!.a;
    for (final (mode, alpha) in [('dark', 0.25), ('light', 0.45), ('dark', 0.25)]) {
      settings.setThemeMode(mode);
      await wait(tester, 1000);
      expect(label(), closeTo(alpha, 0.005), reason: mode);
      expect(box(tester, it).color!.a, PillLook.restFill);
    }
    await close(tester);
  });

  testWidgets('with motion reduced the pill switches without a fade', (tester) async {
    final mouse = await open(tester, still: true);
    await mouse.moveTo(tester.getCenter(inView(find.byType(LyricsPanel)).last));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(box(tester, inView(find.byType(SmallPill)).last).color!.a, closeTo(PillLook.hoverFill, 0.01));
    await close(tester);
  });

  testWidgets("the file's format opens its details, and Escape closes only them", (tester) async {
    await open(tester);
    final details = inView(find.byTooltip('File details'));
    expect(find.descendant(of: details, matching: find.text('FLAC')), findsOneWidget);
    expect(find.text('96 kHz'), findsNothing);
    final row = tester.getRect(details);
    await tester.tap(details);
    await wait(tester, 400);
    for (final t in ['24-bit', '96 kHz', '2304 kbps']) {
      expect(find.text(t), findsOneWidget);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await wait(tester, 400);
    expect(find.text('96 kHz'), findsNothing);
    expect(NowPlayingScope.read(tester.element(find.byType(PlayerBar))).open, isTrue);
    expect(tester.getRect(details), row);
    await tester.tap(details);
    await wait(tester, 400);
    await tester.tapAt(const Offset(900, 880));
    await wait(tester, 400);
    expect(find.text('96 kHz'), findsNothing);
    await close(tester);
  });

  testWidgets('a converted song says so, and shows both files, inside a small window', (tester) async {
    await open(tester, converting: true, size: const Size(760, 600));
    final details = inView(find.byTooltip('File details'));
    expect(find.descendant(of: details, matching: find.text('FLAC \u2192 MP3')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('FLAC, converted to MP3')), findsOneWidget);
    await tester.tap(details);
    await wait(tester, 400);
    for (final t in ['PLAYING', 'ORIGINAL FILE', '320 kbps', '2304 kbps']) {
      expect(find.text(t), findsOneWidget);
      expect(const Rect.fromLTWH(0, 0, 760, 600).contains(tester.getRect(find.text(t)).bottomRight), isTrue);
    }
    await close(tester);
  });

  testWidgets('a song with no file details shows no pill, in the same space', (tester) async {
    await open(tester, item: null);
    expect(inView(find.byTooltip('File details')), findsNothing);
    expect(tester.getSize(inView(find.byType(QualityPill))).height, 24);
    await close(tester);
  });
}
