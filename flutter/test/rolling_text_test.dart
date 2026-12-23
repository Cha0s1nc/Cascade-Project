import 'package:cascade/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a changed place rolls, the rest stay, and it reads as one string', (t) async {
    Widget at(String s) => MaterialApp(home: Center(child: RollingText(s)));
    await t.pumpWidget(at('9:59'));
    await t.pumpWidget(at('10:00'));
    await t.pump(const Duration(milliseconds: 100));
    // Mid-roll: the old 5 and 9s on their way out beside the new 0s, the colon untouched.
    expect(find.text('5'), findsOneWidget);
    expect(find.text('0'), findsNWidgets(3));
    expect(find.text(':'), findsOneWidget);
    await t.pumpAndSettle();
    expect(find.text('9'), findsNothing);
    expect(find.text('1'), findsOneWidget);
    expect(find.bySemanticsLabel('10:00'), findsOneWidget);
  });
}
