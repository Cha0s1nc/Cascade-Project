// Media info and Refresh metadata from a song's menu, against a stand-in server.
import 'dart:convert';

import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/ui/media_info.dart';
import 'package:cascade/ui/metadata_editor.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const record = {
  'Id': 's1',
  'Name': 'Earfquake',
  'Artists': ['Tyler, The Creator'],
  'RunTimeTicks': 1900000000,
  'Container': 'flac',
  'Size': 20971520,
  'MediaStreams': [
    {'Type': 'EmbeddedImage', 'Codec': 'mjpeg'},
    {'Type': 'Audio', 'Codec': 'flac', 'BitRate': 912400, 'SampleRate': 44100, 'Channels': 2},
  ],
};

void main() {
  test('the audio stream is read, not the cover, and empty rows are left out', () {
    final rows = {for (final (k, v) in mediaInfoRows(record, (_) => 'date')) k: v};
    expect(rows, {
      'Title': 'Earfquake',
      'Artist': 'Tyler, The Creator',
      'Duration': '3:10',
      'Bitrate': '912 kbps',
      'Codec': 'FLAC',
      'Container': 'FLAC',
      'Sample rate': '44100 Hz',
      'Channels': '2',
      'Size': '20.0 MB',
      'Played': 'Never',
    });
    expect(mediaInfoRows(const {}, (_) => ''), [('Played', 'Never')]);
  });

  test('refresh is greyed out for accounts that are not administrators', () {
    expect(editMetadataOff(Library()..policy = {'IsAdministrator': false}), contains(refreshMetadataLabel));
    expect(editMetadataOff(Library()..policy = {'IsAdministrator': true}), isEmpty);
  });

  testWidgets('info shows, and a refresh says what the server answered', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var status = 204;
    final posts = <Uri>[];
    final lib = Library()
      ..jf = Jellyfin(
        'http://server',
        'dev',
        token: 't',
        userId: 'u',
        client: MockClient((q) async {
          if (q.method == 'POST') {
            posts.add(q.url);
            return http.Response('', status);
          }
          return http.Response(jsonEncode(record), 200);
        }),
      );
    final player = Player(audio: false)..playing = false;
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => LibraryScope(
          library: lib,
          child: PlayerScope(player: player, child: child!),
        ),
        home: Scaffold(
          body: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );

    showMediaInfo(ctx, 's1');
    await tester.pumpAndSettle();
    expect(find.text('912 kbps'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await refreshMetadata(ctx, 's1');
    await tester.pumpAndSettle();
    expect(posts.single.path, '/Items/s1/Refresh');
    expect(posts.single.queryParameters['ReplaceAllMetadata'], 'false');
    expect(find.text('Metadata refresh queued'), findsOneWidget);

    status = 403;
    await refreshMetadata(ctx, 's1');
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not queue a metadata refresh'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });
}
