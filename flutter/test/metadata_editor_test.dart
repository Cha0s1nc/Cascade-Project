// The metadata editor against a stand-in server that keeps what it is sent, as
// Jellyfin does: the whole record, with artists only from ArtistItems.
import 'dart:convert';

import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/ui/metadata_editor.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Map<String, dynamic> record;
  late List<Map> sent;
  late Player player;
  late Library lib;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    record = {
      'Id': 's1',
      'Type': 'Audio',
      'Name': 'Earfquake',
      'Album': 'IGOR',
      'ArtistItems': [
        {'Name': 'Tyler, The Creator', 'Id': 'a1'},
      ],
      'Genres': ['Hip-Hop'],
      'LockedFields': <String>[],
      'Extra': 'kept',
    };
    sent = [];
    final j = Jellyfin(
      'http://server',
      'dev',
      token: 't',
      userId: 'u',
      client: MockClient((q) async {
        if (q.method == 'POST' && q.url.path == '/Items/s1') {
          sent.add(jsonDecode(q.body) as Map);
          record = {...sent.last};
          return http.Response('', 204);
        }
        return http.Response(jsonEncode(q.url.path == '/Items/s1' ? record : {'Version': '12.3.0'}), 200, headers: {'content-type': 'application/json'});
      }),
    );
    lib = Library()
      ..jf = j
      ..policy = {'IsAdministrator': true};
    player = Player(audio: false)
      ..playing = false
      ..song = j.song(record)
      ..queue = [j.song(record)];
  });
  tearDown(() => player.dispose());

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => LibraryScope(
          library: lib,
          child: PlayerScope(player: player, child: child!),
        ),
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(onPressed: () => openMetadataEditor(c, 's1'), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder box(String text) => find.widgetWithText(TextField, text);

  testWidgets('a save changes only what was edited, and shows everywhere', (tester) async {
    await open(tester);
    await tester.enterText(box('Earfquake'), 'EARFQUAKE');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(sent.single['Name'], 'EARFQUAKE');
    expect(sent.single['ArtistItems'], [
      {'Name': 'Tyler, The Creator', 'Id': 'a1'},
    ]);
    expect(sent.single['Extra'], 'kept');
    expect(find.byType(MetadataEditor), findsNothing);
    expect(player.song!.title, 'EARFQUAKE');
    expect(player.queue.single.title, 'EARFQUAKE');
    expect(lib.edits, 1);
  });

  testWidgets('someone else\'s change to the same field asks first', (tester) async {
    await open(tester);
    await tester.enterText(box('IGOR'), 'Mine');
    await tester.pump();
    record = {
      ...record,
      'Album': 'Theirs',
      'Genres': ['Rap'],
    };
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Changed elsewhere meanwhile'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.tap(find.text('Save mine'));
    await tester.pumpAndSettle();
    expect(sent.single['Album'], 'Mine');
    expect(sent.single['Genres'], ['Rap'], reason: 'their other change stays');
  });

  testWidgets('a bad number is refused, and leaving with edits asks', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField).at(6), 'x');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Discard your changes?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(MetadataEditor), findsNothing);
  });

  test('greyed out, with why, unless an admin is online', () {
    expect(editMetadataBlocked(lib), isNull);
    lib.policy = {'IsAdministrator': false};
    expect(editMetadataBlocked(lib), contains('admin'));
  });
}
