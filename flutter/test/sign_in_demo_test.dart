// The demo is for trying the app out while building it: a release build's
// sign-in screen does not offer it.
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/sign_in.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the demo link shows in debug runs and not in a release', (tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();
    final home = Navigator.of(tester.element(find.byType(Navigator).first));

    home.push(MaterialPageRoute<void>(builder: (_) => const SignIn()));
    await tester.pumpAndSettle();
    expect(find.text('Look around the demo instead'), findsOneWidget, reason: 'tests run in debug mode');
    home.pop();
    await tester.pumpAndSettle();

    home.push(MaterialPageRoute<void>(builder: (_) => const SignIn(showDemo: false)));
    await tester.pumpAndSettle();
    expect(find.text('Look around the demo instead'), findsNothing);
    expect(find.text('Or use a folder on this computer'), findsWidgets, reason: 'only the demo goes');
  });
}
