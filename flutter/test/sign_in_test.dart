// The sign-in screen (T080, T082): the art side only when wide, and the
// found-servers list's three states. Structure, not pixels: CI is Linux.
import 'dart:async';

import 'package:cascade/core/server_discovery.dart';
import 'package:cascade/ui/sign_in.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // On its own: the demo app behind it would not fit the narrow case.
  Future<void> open(WidgetTester tester, Size size, ServerDiscovery d, {bool adding = false}) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: SignIn(discovery: d, adding: adding),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  ServerDiscovery fake({Future<List<({String raw, String from})>> Function(Duration)? lan}) => ServerDiscovery(
    computer: false,
    saved: () async => ['https://media.example.com'],
    lan: lan ?? (_) async => [(raw: '{"Address": "http://192.168.1.94:8096", "Id": "rog", "Name": "ChaosStreams"}', from: '192.168.1.94')],
    probe: (base) async => {'Id': 'den', 'ServerName': 'Den'},
  );

  testWidgets('wide: the art side, the headline and the found servers with their pills', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, const Size(1440, 900), fake());
    expect(find.byKey(const ValueKey('sign-in-art')), findsOneWidget);
    expect(find.text('Login to Jellyfin'), findsOneWidget);
    expect(find.text('SERVERS FOUND'), findsOneWidget);
    expect(find.text('Den'), findsOneWidget);
    expect(find.text('ChaosStreams'), findsOneWidget);
    expect(find.text('SAVED'), findsOneWidget);
    expect(find.text('LAN'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^ChaosStreams, http://192\.168\.1\.94:8096, found on the LAN')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('narrow: one column, no art', (tester) async {
    await open(tester, const Size(600, 900), fake());
    expect(find.byKey(const ValueKey('sign-in-art')), findsNothing);
    expect(find.text('Login to Jellyfin'), findsOneWidget);
  });

  testWidgets('in between: the art gives way and the form still fits', (tester) async {
    await open(tester, const Size(1000, 640), fake());
    expect(tester.getSize(find.byKey(const ValueKey('sign-in-art'))).width, 1000 - 520 - 80);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picking a server fills the address', (tester) async {
    await open(tester, const Size(1440, 900), fake());
    await tester.tap(find.text('ChaosStreams'));
    await tester.pump();
    expect(find.widgetWithText(TextField, 'http://192.168.1.94:8096'), findsOneWidget);
  });

  testWidgets('looking, then nothing found; Add account shows the list too', (tester) async {
    final lan = Completer<List<({String raw, String from})>>();
    await open(
      tester,
      const Size(1440, 900),
      ServerDiscovery(computer: false, saved: () async => const [], lan: (_) => lan.future, probe: (_) async => null),
      adding: true,
    );
    expect(find.text('Add an account'), findsOneWidget);
    expect(find.text('Looking for servers…'), findsOneWidget);
    lan.complete(const []);
    await tester.pump();
    await tester.pump();
    expect(find.text('Nothing found. Type your server\'s address instead.'), findsOneWidget);
  });
}
