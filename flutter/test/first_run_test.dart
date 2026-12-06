// The wizard opens on the welcome slide, whose opening plays inside the card;
// a click skips it, and Next goes on to the setup steps.
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/first_run.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:flutter/material.dart';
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
    expect(tester.widget<Opacity>(find.ancestor(of: welcome, matching: find.byType(Opacity)).first).opacity, 0, reason: 'the text waits for the splash');

    await tester.tap(find.byType(Dialog), warnIfMissed: false);
    await tester.pump();
    expect(tester.widget<Opacity>(find.ancestor(of: welcome, matching: find.byType(Opacity)).first).opacity, 1, reason: 'a click skips to the end');

    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Crossfade'), findsWidgets);
    expect(find.text('Back'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(welcome, findsOneWidget);
    expect(tester.widget<Opacity>(find.ancestor(of: welcome, matching: find.byType(Opacity)).first).opacity, 1, reason: 'no replay on the way back');
  });
}
