// Translations land under their lines in the lyric view, from the view's own
// show() (started while it builds), and go when Translate is switched off.
import 'dart:io';

import 'package:cascade/core/lyrics.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/translation_cache.dart';
import 'package:cascade/core/translation_models.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/engine/translator.dart';
import 'package:cascade/ui/lyrics_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Fake implements LineEngine {
  @override
  Future<String> translate(String key, String text) async => 'EN($text)';
}

void main() {
  testWidgets('translations show under their lines', (tester) async {
    final dir = Directory.systemTemp.createTempSync('cascade-tview-');
    addTearDown(() => dir.deleteSync(recursive: true));
    Directory('${dir.path}/ja').createSync();
    final settings = Settings.memory()..setLyricsTranslateOn(true);
    final models = TranslationModels(dir, TranslationManifest.parse(File('assets/translation-models.json').readAsStringSync()));
    lyricTranslator = LyricTranslator(settings: settings, models: models, cache: TranslationCache(File('${dir.path}/none/t.json')), mozilla: _Fake());
    addTearDown(() => lyricTranslator = null);
    final lyrics = Lyrics([
      LyricLine(0, null, 'すべての人間は生まれながらにして自由である', null),
      LyricLine(40000000, null, 'Oh oh oh', null),
      LyricLine(80000000, null, '理性と良心とを授けられており', null),
    ], 'Test');
    final player = Player(audio: false, settings: settings);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LyricsView(player: player, lyrics: lyrics),
        ),
      ),
    );
    // The cache reads a file: real time for that, then frames.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('EN(理性と良心とを授けられており)'), findsOneWidget);
    expect(find.text('EN(Oh oh oh)'), findsNothing, reason: 'English lines are not sent');

    settings.setLyricsTranslateOn(false);
    lyricTranslator!.notifyListeners();
    await tester.pump();
    expect(find.textContaining('EN('), findsNothing);
    await tester.pump(const Duration(seconds: 3)); // the cache's save
    await tester.pumpWidget(const SizedBox());
    player.dispose(); // its 1 s tick
  });
}
