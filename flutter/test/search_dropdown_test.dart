// T097: typing in the title bar's search shows top matches under it and stays
// on the page; Enter (or See all results) opens the Search page.
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('typing shows the dropdown, Enter opens the page, Escape closes', (tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();

    final field = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Search your library');
    await tester.tap(field);
    await tester.enterText(field, 'abc');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('See all results'), findsOneWidget);
    expect(find.text('Results for "abc"'), findsNothing, reason: 'typing no longer leaves the page');
    final box = find.ancestor(of: find.text('See all results'), matching: find.byType(SingleChildScrollView)).first;
    expect(tester.getCenter(box).dx, moreOrLessEquals(tester.getCenter(field).dx, epsilon: 2), reason: 'the box sits centered under the field');

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Results for "abc"'), findsOneWidget);
    expect(find.text('See all results'), findsNothing, reason: 'the Search page shows them all');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('See all results'), findsNothing);
  });
}
