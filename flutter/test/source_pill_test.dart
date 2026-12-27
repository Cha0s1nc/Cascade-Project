// The lyrics source pill is small, and its menu opens under it at a width of
// its own, and holds only the sources (Fix the match and Edit lyrics moved to the top bar).
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/desktop.dart' show PlayerBar;
import 'package:cascade/ui/now_playing.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the source menu opens under the pill, wider than it', (tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();
    NowPlayingScope.of(tester.element(find.byType(PlayerBar))).show(NpPanel.lyrics);
    // Not pumpAndSettle: Now Playing's background drifts for good.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final pill = find.byTooltip('Lyrics source');
    final pillRect = tester.getRect(pill);
    await tester.tap(pill);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final menu = find.ancestor(of: find.text('Best available'), matching: find.byWidgetPredicate((w) => w is Material && w.type == MaterialType.card));
    final menuRect = tester.getRect(menu.first);
    expect(menuRect.width, PillLook.menuWidth);
    expect(pillRect.width, lessThan(PillLook.menuWidth));
    expect(pillRect.height, lessThan(26));
    expect(menuRect.left, closeTo(pillRect.left, 0.5));
    expect(menuRect.top, greaterThan(pillRect.bottom), reason: 'under the pill, not over it');
    expect(find.text('Fix the match…'), findsNothing);
    expect(find.text('Edit lyrics…'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });
}
