// Fix the match's list: results from every source as they come, the best one
// marked, a tap picking one, and what is said when a source is down.
import 'dart:async';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/core/lyric_match.dart';
import 'package:cascade/core/lyrics.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/ui/fix_match.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Fetcher extends LyricsFetcher {
  _Fetcher() : super(Jellyfin('https://jf.test', 'D', token: 't'));
  final typed = <String?>[];
  late StreamController<SourceFound> out;

  @override
  Stream<SourceFound> findMatches(Song s, {String? typed}) {
    this.typed.add(typed);
    return (out = StreamController<SourceFound>()).stream;
  }
}

class _Library extends Library {
  _Library(this._f);
  final _Fetcher _f;
  @override
  LyricsFetcher? get lyrics => _f;
}

LyricMatch match(
  String source,
  String id, {
  String title = 'Paper Lanterns',
  double seconds = 214,
  bool words = true,
  bool held = false,
  String text = 'paper lanterns floating over quiet water',
}) => LyricMatch(pick: (source: source, id: id), title: title, artist: 'The Example', seconds: seconds).withSheet([
  LyricLine(0, null, text, words ? [LyricWord(0, 1, text)] : null),
], held: held);

void main() {
  testWidgets('results come in best first, a tap picks one, and Clear goes back', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await Settings.load(), f = _Fetcher();
    const song = Song('Paper Lanterns', 'The Example', 'Glow', 2020, 214, inRainbows, id: 's1');
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: LibraryScope(
            library: _Library(f),
            child: SizedBox(
              width: 440,
              height: 640,
              child: FixMatch(song: song, settings: settings, onClose: () {}, tall: true),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(f.typed, [null], reason: "the song's own tags first");
    f.out.add((source: 'LRCLIB', found: [match('LRCLIB', '9', words: false)], failed: false));
    await tester.pump();
    expect(find.text('LRCLIB · 3:34 · Synced'), findsOneWidget);
    expect(find.text('Best match'), findsOneWidget);
    f.out
      ..add((
        source: 'Unison',
        found: [
          match('Unison', '2', held: true),
          match('Unison', '1', title: 'Paper Lanterns (Live)', seconds: 260),
        ],
        failed: false,
      ))
      ..add((source: 'Kugou', found: const [], failed: true));
    unawaited(f.out.close());
    await tester.pump();
    await tester.pump();
    expect(find.text('Best match'), findsOneWidget);
    double y(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(y('Unison · 3:34 · Karaoke'), lessThan(y('LRCLIB · 3:34 · Synced')));
    expect(y('LRCLIB · 3:34 · Synced'), lessThan(y('Unison · 4:20 · Karaoke')));
    expect(find.text('Could not reach Kugou.'), findsOneWidget);

    await tester.tap(find.text('LRCLIB · 3:34 · Synced'));
    await tester.pump();
    expect(settings.spicyOverrides['s1']?.pick, (source: 'LRCLIB', id: '9'));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pump();
    expect(settings.spicyOverrides['s1'], (spicyId: null, offsetMs: 50, pick: (source: 'LRCLIB', id: '9')), reason: 'a nudge keeps the pick');
    await tester.tap(find.text('Clear'));
    await tester.pump();
    expect(settings.spicyOverrides, isEmpty);

    await tester.enterText(find.byType(TextField), 'https://open.spotify.com/track/6b2oQwSGFkzsMtQruIWm2p');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(settings.spicyOverrides['s1']?.spicyId, '6b2oQwSGFkzsMtQruIWm2p');
    await tester.enterText(find.byType(TextField), 'the example lanterns');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(f.typed, [null, 'the example lanterns']);
    unawaited(f.out.close());
    await tester.pump();
    await tester.pump();
    expect(find.text('Nothing found for that.'), findsOneWidget);
  });
}
