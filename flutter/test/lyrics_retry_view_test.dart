// Now Playing left open on a song no source answered for: the lyrics come by
// themselves once one does, and nothing asks after it closes.
import 'dart:async';
import 'dart:convert';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/ui/now_playing.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Library extends Library {
  _Library(this._f);
  final LyricsFetcher _f;
  @override
  LyricsFetcher? get lyrics => _f;
}

void main() {
  testWidgets('lyrics come by themselves after a timeout', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var down = true, asked = 0;
    final f = LyricsFetcher(
      Jellyfin('local://library', 'local', token: 'local'),
      client: MockClient((req) async {
        if (req.url.host != 'lrclib.net') return http.Response('', 404);
        if (req.url.queryParameters['track_name'] == 'Paper Lanterns') asked++; // not the next song's
        return down ? throw TimeoutException('slow') : http.Response(jsonEncode({'plainLyrics': 'Paper lanterns'}), 200);
      }),
      local: (_) async => null,
      now: tester.binding.clock.now,
    );
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    const song = Song('Paper Lanterns', 'The Example', 'Glow', 2020, 214, inRainbows, id: 's1');
    Widget app(Widget child) => MaterialApp(
      home: Material(
        child: LibraryScope(
          library: _Library(f),
          child: PlayerScope(player: player, child: child),
        ),
      ),
    );
    await tester.pumpWidget(app(const LyricsPanel(song: song, size: 30)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('No lyrics for this one.'), findsOneWidget);
    expect(asked, 1);

    await tester.pump(const Duration(seconds: 61)); // still down
    await tester.pump();
    expect(asked, 2);
    expect(find.text('No lyrics for this one.'), findsOneWidget);
    down = false;
    await tester.pump(const Duration(seconds: 90));
    expect(asked, 2, reason: 'two minutes this time');
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 3);
    expect(find.text('No lyrics for this one.'), findsNothing);
    expect(find.textContaining('Paper lanterns', findRichText: true), findsWidgets);

    down = true;
    f.forget('s1');
    await tester.pumpWidget(app(const LyricsPanel(key: ValueKey('again'), song: song, size: 30)));
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 4);
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pump(const Duration(minutes: 5));
    expect(asked, 4, reason: 'closed');
    player.dispose();
  });
}
