// The miniplayer's three layouts, its keys, and that the full window's screens
// come back as they were.
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/desktop.dart';
import 'package:cascade/ui/miniplayer.dart';
import 'package:cascade/ui/now_playing.dart';
import 'package:cascade/ui/title_bar.dart';
import 'package:cascade/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Not a phone, whose bigger touch targets never meet the miniplayer.
const computer = TargetPlatformVariant({TargetPlatform.windows});

void main() {
  tearDown(() => miniMode.value = false);

  test('the layout follows the height, and the button goes around', () {
    expect([100.0, 179.0, 180.0, 379.0, 380.0, 900.0].map((h) => miniSizeOf(h, 320).name), ['strip', 'strip', 'cover', 'cover', 'panel', 'panel']);
    var h = miniStripHeight;
    final seen = [for (var i = 0; i < 4; i++) miniSizeOf(h = miniHeightFor(nextMiniSize(h, 320), 320), 320).name];
    expect(seen, ['cover', 'panel', 'strip', 'cover']);
  });

  test('a window that would leave the screen moves just enough', () {
    const screen = Rect.fromLTWH(0, 25, 1440, 875);
    expect(keptInside(const Rect.fromLTWH(1300, 700, 320, 660), screen), const Rect.fromLTWH(1120, 240, 320, 660));
    expect(keptInside(const Rect.fromLTWH(50, 60, 320, 120), screen), const Rect.fromLTWH(50, 60, 320, 120));
    expect(keptInside(const Rect.fromLTWH(-900, 0, 320, 120), screen), const Rect.fromLTWH(0, 25, 320, 120));
  });

  Future<Player> start(WidgetTester tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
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
    miniMode.value = true;
    for (final s in MiniSize.values) {
      tester.view.physicalSize = Size(320, miniHeightFor(s, 320));
      await settle(tester);
      for (final tip in ['Previous', 'Next', 'Back to the full window']) {
        expect(find.byTooltip(tip), findsOneWidget, reason: '$s $tip');
      }
      expect(find.byType(LyricsPanel), s == MiniSize.panel ? findsOneWidget : findsNothing);
    }
    await tester.tap(find.text('Up next'));
    await settle(tester);
    expect(find.byType(QueuePanel), findsOneWidget);
    expect(find.byTooltip('Turn on Auto-mix').evaluate().length + find.byTooltip('Turn off Auto-mix').evaluate().length, 1);
    // The smallest the window goes, and Windows' narrower inside.
    for (final size in const [Size(320, 116), Size(304, 108), Size(304, 632)]) {
      tester.view.physicalSize = size;
      await settle(tester);
    }
    expect(tester.takeException(), isNull);
    player.stop();
    await settle(tester);
    expect(find.text('Nothing playing'), findsOneWidget);
  }, variant: computer);

  testWidgets('keys work, and Escape goes back to the same page, size and place', (tester) async {
    final player = await start(tester);
    // A stand-in for the system's window.
    var bounds = const Rect.fromLTWH(200, 100, 1440, 900);
    var maximized = true;
    final asked = <String, Object?>{};
    final messenger = tester.binding.defaultBinaryMessenger;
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
    await tester.tap(find.text('Songs').first);
    await tester.pumpAndSettle();
    final page = tester.element(find.byType(CustomScrollView).last);
    final width = (page.renderObject! as RenderBox).size.width;

    openMiniplayer(tester.element(find.byType(PlayerBar)));
    await settle(tester);
    expect(miniMode.value, isTrue);
    expect(bounds.size, const Size(miniWidth, miniStripHeight));
    expect((asked['setAlwaysOnTop'] as Map)['isAlwaysOnTop'], isTrue);
    expect(page.mounted, isTrue);
    expect((page.renderObject! as RenderBox).size.width, width, reason: 'the page behind keeps its size');

    final was = player.playing;
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(player.playing, !was);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    bounds = const Rect.fromLTWH(40, 50, miniWidth, miniStripHeight); // dragged

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(miniMode.value, isFalse);
    expect(bounds, const Rect.fromLTWH(200, 100, 1440, 900));
    expect(maximized, isTrue);
    expect((asked['setAlwaysOnTop'] as Map)['isAlwaysOnTop'], isFalse);
    expect((asked['setPreventClose'] as Map)['isPreventClose'], isFalse);
    expect(page.mounted, isTrue);

    // Opened again: where it was dragged to.
    openMiniplayer(tester.element(find.byType(PlayerBar)));
    await settle(tester);
    expect(bounds, const Rect.fromLTWH(40, 50, miniWidth, miniStripHeight));
    // The system's close button goes back too.
    await messenger.handlePlatformMessage(
      'window_manager',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('onEvent', {'eventName': 'close'})),
      (_) {},
    );
    await settle(tester);
    expect(miniMode.value, isFalse);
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
