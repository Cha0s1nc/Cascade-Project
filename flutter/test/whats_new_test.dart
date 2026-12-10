// T079: What's New shows a version's Flutter section of CHANGELOG.md.
import 'package:cascade/ui/whats_new.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _log = '''# Changelog

Intro.

## 2.6.0 (2027-01-10)

### Flutter

- Newer

## 2.5.0 (2026-12-20)

### Desktop

- Classic only

### Flutter

Welcome over.

#### Major changes
- **Lighter**, about *a seventh* of the CPU
\t- on the same VMs
- See [the site](https://cascade.chaosinc.xyz) and `CASCADE_PROFILE`

### Android

- Phone

## 2.4.1 (2026-11-02)

### Desktop

- Old
''';

void main() {
  test('flutterNotes takes only that version\'s Flutter section', () {
    final notes = flutterNotes(_log, '2.5.0')!;
    expect(notes, startsWith('Welcome over.'));
    expect(notes, endsWith('`CASCADE_PROFILE`'));
    expect(notes, isNot(contains('Classic only')));
    expect(notes, isNot(contains('Phone')));
    expect(flutterNotes(_log, '2.6.0'), '- Newer');
    expect(flutterNotes(_log, '2.4.1'), isNull, reason: 'no Flutter section');
    expect(flutterNotes(_log, '2.5'), isNull, reason: 'a version is matched whole');
    expect(flutterNotes(_log.replaceFirst('Welcome over.', 'TODO(Jon): write this'), '2.5.0'), isNull, reason: 'the skeleton never shows');
    expect(flutterNotes(_log.replaceAll('\n', '\r\n'), '2.6.0'), '- Newer');
  });

  testWidgets('the dialog shows the version, headings, items and links', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: WhatsNew(version: '2.5.0', notes: flutterNotes(_log, '2.5.0')!),
      ),
    );
    expect(find.text('CASCADE 2.5.0'), findsOneWidget);
    expect(find.text("What's new"), findsOneWidget);
    expect(find.text('MAJOR CHANGES'), findsOneWidget);
    expect(find.text('Welcome over.'), findsOneWidget);
    expect(find.textContaining('Lighter, about a seventh of the CPU', findRichText: true), findsOneWidget, reason: 'the marks are gone');
    expect(find.textContaining('on the same VMs', findRichText: true), findsOneWidget);
    expect(find.text('the site'), findsOneWidget, reason: 'a link shows its text');
    expect(find.text('Full changelog'), findsOneWidget);
    expect(find.text('Got it'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
