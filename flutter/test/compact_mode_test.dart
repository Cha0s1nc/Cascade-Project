// Compact mode: the cascade at every size, its keys, the prompt that offers it,
// and that the full window's screens come back as they were.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/window_place.dart';
import 'package:cascade/core/album_colors.dart';
import 'package:cascade/core/compact.dart';
import 'package:cascade/core/data.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/compact_library.dart';
import 'package:cascade/ui/compact_mode.dart';
import 'package:cascade/ui/desktop.dart';
import 'package:cascade/ui/lyrics_view.dart' show tuningJson;
import 'package:cascade/ui/now_playing.dart';
import 'package:cascade/ui/panels.dart' show CompactButton;
import 'package:cascade/ui/title_bar.dart';
import 'package:cascade/ui/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Not a phone, whose bigger touch targets never meet Compact mode.
const computer = TargetPlatformVariant({TargetPlatform.windows});

const question = 'Would you like to go into Compact mode?';

/// A stand-in for the system's window.
class FakeWindow {
  FakeWindow(this.tester) {
    messenger.setMockMethodCallHandler(const MethodChannel('cascade/window'), (_) async => tiled);
    messenger.setMockMethodCallHandler(const MethodChannel('dev.leanflutter.plugins/screen_retriever'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (c) async {
      final a = c.arguments as Map? ?? const {};
      asked[c.method] = a;
      switch (c.method) {
        case 'isMaximized':
          return maximized;
        case 'maximize' || 'unmaximize':
          maximized = c.method == 'maximize';
        case 'isFullScreen' || 'isMinimized':
          return false;
        case 'getBounds':
          return {'x': bounds.left, 'y': bounds.top, 'width': bounds.width, 'height': bounds.height};
        case 'setBounds':
          bounds = Rect.fromLTWH(
            (a['x'] as num?)?.toDouble() ?? bounds.left,
            (a['y'] as num?)?.toDouble() ?? bounds.top,
            (a['width'] as num?)?.toDouble() ?? bounds.width,
            (a['height'] as num?)?.toDouble() ?? bounds.height,
          );
          tester.view.physicalSize = bounds.size;
      }
      return null;
    });
    inlineTitleBar = true;
    addTearDown(() => inlineTitleBar = false);
  }
  final WidgetTester tester;
  late final messenger = tester.binding.defaultBinaryMessenger;
  var bounds = const Rect.fromLTWH(200, 100, 1440, 900);
  var maximized = false, tiled = false;
  final asked = <String, Object?>{};

  bool get onTop => (asked['setAlwaysOnTop'] as Map)['isAlwaysOnTop'] as bool;

  Future<void> event(String name) =>
      messenger.handlePlatformMessage('window_manager', const StandardMethodCodec().encodeMethodCall(MethodCall('onEvent', {'eventName': name})), (_) {});

  /// The person drags an edge to [size] and lets go.
  Future<void> drag(Size size) async {
    bounds = bounds.topLeft & size;
    tester.view.physicalSize = size;
    await event(Platform.isLinux ? 'resize' : 'resized');
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
}

void main() {
  tearDown(() => compactMode.value = false);

  test('a window that would leave the screen moves just enough', () {
    const screen = Rect.fromLTWH(0, 25, 1440, 875);
    expect(keptInside(const Rect.fromLTWH(1300, 700, 320, 660), screen), const Rect.fromLTWH(1120, 240, 320, 660));
    expect(keptInside(const Rect.fromLTWH(50, 60, 320, 120), screen), const Rect.fromLTWH(50, 60, 320, 120));
    expect(keptInside(const Rect.fromLTWH(-900, 0, 320, 120), screen), const Rect.fromLTWH(0, 25, 320, 120));
  });

  Future<Player> start(WidgetTester tester, {Map<String, Object> stored = const {}}) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(stored);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    player.settings.setReduceMotion('on');
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();
    return player;
  }

  // The lyrics keep drawing while they show, so nothing ever settles.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('every size draws without overflowing, with its controls', (tester) async {
    final player = await start(tester);
    // The smallest the window goes, Windows' narrower inside, and up.
    for (final size in const [
      Size(320, 116),
      Size(304, 108),
      Size(320, 160),
      Size(304, 200),
      Size(320, 300),
      Size(320, compactOpenHeight),
      Size(304, 480),
      Size(900, 700),
    ]) {
      for (final card in CompactCard.values) {
        // By way of the full window, as when it is opened there.
        compactMode.value = false;
        tester.view.physicalSize = const Size(1440, 900);
        await tester.pump();
        player.settings.setCompactCard(card.name);
        compactMode.value = true;
        tester.view.physicalSize = size;
        await settle(tester);
        expect(tester.takeException(), isNull, reason: '$size $card');
        for (final tip in ['Previous', 'Next', 'Back to the full window', 'Keep above other windows']) {
          expect(find.byTooltip(tip), findsOneWidget, reason: '$size $tip');
        }
        final open = size.height >= compactOpenHeight;
        expect(find.byType(LyricsPanel), open && card == CompactCard.lyrics ? findsOneWidget : findsNothing);
        expect(find.byType(QueuePanel), open && card == CompactCard.queue ? findsOneWidget : findsNothing);
        expect(find.byType(CompactLibrary), open && card == CompactCard.library ? findsOneWidget : findsNothing);
      }
    }
    player.stop();
    await settle(tester);
    expect(find.text('Nothing playing'), findsWidgets);
  }, variant: computer);

  testWidgets('an edge brings its card forward, and Library plays in place', (tester) async {
    final player = await start(tester);
    compactMode.value = true;
    tester.view.physicalSize = const Size(320, 640);
    await settle(tester);
    final library = tester.getTopLeft(find.text('Library')).dy;
    await tester.tap(find.text('Up next'));
    await settle(tester);
    expect(player.settings.compactCard, 'queue');
    expect(find.byTooltip('Shuffle'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Library')).dy, library, reason: 'below the open card either way');
    await tester.tap(find.text('Library'));
    await settle(tester);
    expect(tester.getTopLeft(find.text('Library')).dy, lessThan(library));
    expect(find.byType(QueuePanel), findsNothing);
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump(const Duration(milliseconds: 300));
    await settle(tester);
    expect(find.textContaining('No matches'), findsOneWidget);
    // Space types; Escape empties the field, and Compact mode stays.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text('Playlists'), findsOneWidget);
    expect(compactMode.value, isTrue);
    player.stop();
    await tester.tap(find.text('Favorites').first);
    await settle(tester);
    expect(player.song, isNotNull);
    expect(compactMode.value, isTrue);
    expect(tester.takeException(), isNull);
  }, variant: computer);

  testWidgets('a cover tints the cards, and leaving gives the accent back', (tester) async {
    final player = await start(tester);
    tuningJson = File('../shared/tuning-defaults.json').readAsStringSync();
    addTearDown(() => tuningJson = null);
    localArt = (_) => null; // no downloads folder here
    const song = Song('Tinted', 'Someone', 'Album', 2020, 200, inRainbows, id: 'tinted', image: 'http://localhost/cover');
    const red = BlobColor(200, 30, 40, hue: 25, chroma: 0.18);
    for (final light in [false, true]) {
      coverColors['${song.image}|$light'] = const [red];
    }
    compactMode.value = true;
    tester.view.physicalSize = const Size(320, 640);
    await settle(tester);
    await player.play(song, [song]);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Tinted'), findsOneWidget);
    final shades = compactShades(const [red], light: false)!;
    final colors = [
      for (final e in tester.widgetList<AnimatedContainer>(find.byType(AnimatedContainer)))
        if (e.decoration case BoxDecoration(:final color?)) color.toARGB32(),
    ];
    expect(colors, containsAll(shades.skip(1)));
    expect(K.art, isNotNull);
    tester.view.physicalSize = const Size(1440, 900);
    compactMode.value = false;
    await settle(tester);
    expect(K.art, isNull);
    expect(tester.takeException(), isNull);
  }, variant: computer);

  testWidgets('keys work, and Escape goes back to the same page, size and place', (tester) async {
    final player = await start(tester);
    final window = FakeWindow(tester)..maximized = true;
    await tester.tap(find.text('Songs').first);
    await tester.pumpAndSettle();
    final page = tester.element(find.byType(CustomScrollView).last);
    final width = (page.renderObject! as RenderBox).size.width;

    openCompact(tester.element(find.byType(PlayerBar)));
    await settle(tester);
    expect(compactMode.value, isTrue);
    expect(window.bounds.size, const Size(320, 540));
    expect(window.onTop, isFalse);
    await tester.tap(find.byTooltip('Keep above other windows'));
    await settle(tester);
    expect(window.onTop, isTrue);
    expect(player.settings.compactPinned, isTrue);
    expect(page.mounted, isTrue);
    expect((page.renderObject! as RenderBox).size.width, width, reason: 'the page behind keeps its size');

    // The cards button: the strip, and back.
    await tester.tap(find.byTooltip('Shrink to a strip'));
    await settle(tester);
    expect(window.bounds.height, compactStrip);
    await tester.tap(find.byTooltip('Show the cards'));
    await settle(tester);
    expect(window.bounds.height, 540);

    final was = player.playing;
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(player.playing, !was);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    window.bounds = const Rect.fromLTWH(40, 50, 400, 520); // dragged

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(compactMode.value, isFalse);
    expect(window.bounds, const Rect.fromLTWH(200, 100, 1440, 900));
    expect(window.maximized, isTrue);
    expect(window.onTop, isFalse);
    expect((window.asked['setPreventClose'] as Map)['isPreventClose'], isFalse);
    expect(page.mounted, isTrue);

    // Opened again: where and how it was left, pinned.
    openCompact(tester.element(find.byType(PlayerBar)));
    await settle(tester);
    expect(window.bounds, const Rect.fromLTWH(40, 50, 400, 520));
    expect(window.onTop, isTrue);
    // The system's close button goes back too.
    await window.event('close');
    await settle(tester);
    expect(compactMode.value, isFalse);
  }, variant: computer);

  testWidgets('the pills and controls fade when nothing moves, in place, and come back', (tester) async {
    final player = await start(tester);
    player.settings.setCompactCard('lyrics');
    FakeWindow(tester);
    openCompact(tester.element(find.byType(PlayerBar)));
    await settle(tester);
    double shown(Finder f) => tester.widget<AnimatedOpacity>(find.ancestor(of: f, matching: find.byType(AnimatedOpacity)).first).opacity;
    final pause = find.descendant(of: find.byType(CompactView), matching: find.byType(PlayCircle));
    final pill = find.descendant(of: find.byType(CompactView), matching: find.byTooltip('Lyrics source'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(pause));
    await tester.pump();
    expect(shown(pause), 1);
    final at = tester.getRect(pause);

    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(shown(pause), 0);
    expect(shown(pill), 0);
    expect(tester.getRect(pause), at, reason: 'nothing slides');

    await mouse.moveBy(const Offset(3, 0));
    await settle(tester);
    expect(shown(pause), 1);
    expect(shown(pill), 1);
    expect(
      find.descendant(of: pill, matching: find.textContaining('·')),
      findsNothing,
      reason: 'only the kind: Karaoke, Synced or Plain',
    );

    // A resting pointer can still press what is under it.
    await tester.pump(const Duration(seconds: 4));
    expect(shown(pause), 0);
    final was = player.playing;
    await mouse.down(tester.getCenter(pause));
    await mouse.up();
    await tester.pump();
    expect(player.playing, !was);
    expect(shown(pause), 1);
  }, variant: computer);

  testWidgets('the Touch Bar has the Now Playing set, and its down arrow opens the full window', (tester) async {
    Map? bar;
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('cascade/touchbar');
    messenger.setMockMethodCallHandler(channel, (c) async => c.method == 'state' ? bar = c.arguments as Map : null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> tap(String what) async {
      await messenger.handlePlatformMessage('cascade/touchbar', const StandardMethodCodec().encodeMethodCall(MethodCall('tap', what)), (_) {});
      await settle(tester);
    }

    final player = await start(tester);
    final window = FakeWindow(tester)..bounds = const Rect.fromLTWH(200, 100, 800, 600);
    expect(bar!['nowPlaying'], isFalse);
    player.settings.setCompactCard('queue');
    openCompact(tester.element(find.byType(PlayerBar)));
    await settle(tester);
    expect(bar!['nowPlaying'], isTrue);
    expect(bar!['lyrics'], isFalse);
    await tap('lyrics');
    expect(player.settings.compactCard, 'lyrics');
    expect(bar!['lyrics'], isTrue);
    await tap('lyrics');
    expect(player.settings.compactCard, 'queue');
    expect(bar!['lyrics'], isFalse);

    await tap('back');
    expect(compactMode.value, isFalse);
    expect(window.bounds, const Rect.fromLTWH(200, 100, 1200, 720), reason: 'it was smaller, so it grows');
    expect(bar!['nowPlaying'], isFalse);
  }, skip: !Platform.isMacOS);

  testWidgets('shrinking the window asks once, and yes returns to the size before', (tester) async {
    await start(tester);
    final window = FakeWindow(tester);
    // Set up again with the window ours, as the app starts.
    await tester.pumpWidget(const SizedBox());
    final player = await start(tester);
    await settle(tester);

    await window.drag(const Size(1100, 800));
    expect(find.text(question), findsNothing);
    await window.drag(const Size(700, 700));
    expect(find.text(question), findsOneWidget);
    expect(find.text('This mode will hide some tabs, controls, and is more suitable for smaller display modes (like a MiniPlayer)'), findsOneWidget);
    final box = tester.getRect(find.byType(Checkbox));
    expect(box.left + (box.width - 18) / 2 - tester.getTopLeft(find.text(question)).dx, lessThan(4), reason: 'the checkbox lines up with the text');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text(question), findsNothing);
    expect(compactMode.value, isFalse);
    expect(window.bounds.size, const Size(700, 700));
    await window.drag(const Size(660, 700));
    expect(find.text(question), findsNothing, reason: 'asked already');

    // Roomy again: the question goes away unanswered.
    await window.drag(const Size(1000, 800));
    await window.drag(const Size(700, 700));
    expect(find.text(question), findsOneWidget);
    await window.drag(const Size(1000, 800));
    expect(find.text(question), findsNothing);

    await window.drag(const Size(700, 700));
    await tester.tap(find.text('Go compact'));
    await settle(tester);
    expect(compactMode.value, isTrue);
    // Quitting now opens the full window at its roomy size next time.
    final kept = savedWindowBounds(jsonDecode((await SharedPreferences.getInstance()).getString('windowState')!));
    expect(kept!.size, const Size(1000, 800));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(window.bounds.size, const Size(1000, 800));

    await window.drag(const Size(700, 700));
    await tester.tap(find.text("Don't ask again"));
    await tester.pump();
    await tester.tap(find.text('Not now'));
    await settle(tester);
    expect(player.settings.compactPrompt, isFalse);
    await window.drag(const Size(1000, 800));
    await window.drag(const Size(700, 700));
    expect(find.text(question), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: computer);

  testWidgets('a window snapped to a screen edge is not asked about', (tester) async {
    final window = FakeWindow(tester)..tiled = true;
    await start(tester);
    await window.drag(const Size(640, 900));
    expect(find.text(question), findsNothing);
    window.tiled = false;
    await window.drag(const Size(1200, 900));
    await window.drag(const Size(680, 900));
    expect(find.text(question), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
  }, variant: computer);

  testWidgets('from a maximized window, its normal size is kept', (tester) async {
    final window = FakeWindow(tester);
    await start(tester);
    const normal = Rect.fromLTWH(300, 40, 1050, 700);
    await keepWindowPlace(normal, true);
    // As Linux answers: still the maximized size once unmaximized.
    window
      ..maximized = true
      ..bounds = const Rect.fromLTWH(0, 0, 1906, 875);
    openCompact(tester.element(find.byType(CompactButton))).ignore();
    await settle(tester);
    expect(compactMode.value, isTrue);
    expect(savedWindowBounds(jsonDecode((await SharedPreferences.getInstance()).getString('windowState')!)), normal);
    closeCompact().ignore();
    await settle(tester);
    expect(window.maximized, isTrue);
    expect(window.bounds, normal);
  }, variant: computer);

  testWidgets('a title too long to fit slides, and is cut when motion is reduced', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(width: 60, child: Marquee('A title that is far too long to fit', style: TextStyle(fontSize: 13))),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Center(
            child: SizedBox(width: 60, child: Marquee('A title that is far too long to fit', style: TextStyle(fontSize: 13))),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FullText), findsOneWidget);
  });
}
