// Dialogs and pushed pages sit above the home page, so the library, player
// and downloads have to be reachable from there too (main.dart puts them over
// the navigator). Audio calibration was a red "Null check operator" screen.
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/audio_calibration.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/sign_in.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('a dialog and a pushed page reach the library and the player', (tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();
    final home = tester.element(find.byType(Navigator).first);

    showAudioCalibration(home);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(LibraryScope.read(tester.element(find.byType(Dialog).first)), isNotNull);
    Navigator.of(home).pop();
    await tester.pumpAndSettle();

    Navigator.of(home).push(MaterialPageRoute<void>(builder: (_) => const SignIn(adding: true)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Add an account'), findsOneWidget);
    expect(PlayerScope.read(tester.element(find.byType(SignIn))), same(player));
  });
}
