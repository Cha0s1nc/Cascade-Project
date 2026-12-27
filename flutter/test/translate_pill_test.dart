// Translation from Now Playing: the Translate pill's states, and the lyrics
// menu, which always reaches it. The lyrics are made up for the test.
import 'dart:io';

import 'package:cascade/core/settings.dart';
import 'package:cascade/core/translation_cache.dart';
import 'package:cascade/core/translation_models.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/engine/translator.dart';
import 'package:cascade/ui/desktop.dart' show PlayerBar;
import 'package:cascade/ui/now_playing.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'controls_fade_test.dart' show inView, open, wait;

const japanese = ['すべての人間は生まれながらにして自由である', '互いに同胞の精神をもって', '理性と良心とを授けられており', '行動しなければならない'];
const english = ['We are walking home and the lights are on', 'So take my hand and do not go', 'The rain is on the roof'];
const german = ['Ich warte auf dich in der Nacht', 'Und das Licht ist noch an', 'Du kommst nicht mit dem Zug'];

Map lrc(List<String> lines) => {
  'Lyrics': [
    for (final (i, l) in lines.indexed) {'Start': i * 60000000, 'Text': l},
  ],
};

class _Engine implements LineEngine {
  bool broken = false;
  @override
  Future<String> translate(String key, String text) async => broken ? throw StateError('no') : 'EN($text)';
}

void main() {
  late Directory dir;
  late _Engine engine;

  Future<Settings> start(WidgetTester tester, List<String> lines) async {
    dir = Directory.systemTemp.createTempSync('cascade-pill-');
    addTearDown(() => dir.deleteSync(recursive: true));
    Directory('${dir.path}/ja').createSync(); // "downloaded"
    Directory('${dir.path}/es').createSync();
    engine = _Engine();
    await open(tester, lyrics: lrc(lines));
    final bar = tester.element(find.byType(PlayerBar));
    final Player player = PlayerScope.read(bar);
    lyricTranslator = LyricTranslator(
      settings: player.settings,
      models: TranslationModels(dir, TranslationManifest.parse(File('assets/translation-models.json').readAsStringSync())),
      cache: TranslationCache(File('${dir.path}/none/t.json')),
      mozilla: engine,
    );
    addTearDown(() => lyricTranslator = null);
    // Opened again, now that there is a translator.
    NowPlayingScope.read(bar).close();
    await wait(tester, 1500);
    NowPlayingScope.read(bar).show(NpPanel.lyrics);
    await wait(tester, 1500);
    return player.settings;
  }

  // The cache and the models are files: real time for those, then frames.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await wait(tester, 150);
    }
  }

  SmallPill pill(WidgetTester tester) => tester.widget<SmallPill>(inView(find.byWidgetPredicate((w) => w is SmallPill && w.icon != null)));
  final any = inView(find.byWidgetPredicate((w) => w is SmallPill && w.icon != null));
  Future<void> menu(WidgetTester tester) async {
    await tester.tap(inView(find.byTooltip('Lyrics source')));
    await wait(tester, 400);
  }

  Future<void> close(WidgetTester tester) async {
    await wait(tester, 3000); // the cache's save
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  }

  testWidgets('Translate goes on, stays on, and off again, from the pill and the menu', (tester) async {
    final settings = await start(tester, japanese);
    expect((pill(tester).label, pill(tester).active), ('Translate', false));
    expect(pill(tester).rest, greaterThan(0), reason: 'does not fade as far as the lyrics pill');
    await tester.tap(any);
    await settle(tester);
    expect((pill(tester).label, pill(tester).active), ('Translated', true));
    expect(find.textContaining('EN('), findsWidgets);
    expect(settings.lyricsTranslateOn, isTrue);

    await menu(tester);
    expect(find.text('Stays on for every song'), findsOneWidget);
    expect(find.text('Language: Japanese…'), findsOneWidget);
    await tester.tap(find.text('Translate to English'));
    await settle(tester);
    expect(find.textContaining('EN('), findsNothing);
    expect(pill(tester).label, 'Translate');
    await close(tester);
  });

  testWidgets('a failure stays up with the reason, and Try again', (tester) async {
    await start(tester, japanese);
    engine.broken = true;
    await tester.tap(any);
    await settle(tester);
    await wait(tester, 6000);
    expect((pill(tester).label, pill(tester).lit), ('Try again', true));
    await menu(tester);
    expect(find.text('Cascade could not translate this song.'), findsOneWidget);
    engine.broken = false;
    await tester.tap(find.text('Try again').last);
    await settle(tester);
    expect(pill(tester).label, 'Translated');
    await close(tester);
  });

  testWidgets('English songs have no Translate pill, on or off, but the menu has the switch', (tester) async {
    final settings = await start(tester, english);
    expect(any, findsNothing);
    await menu(tester);
    expect(find.text('Language: English…'), findsOneWidget);
    await tester.tap(find.text('Translate to English'));
    await settle(tester);
    expect(settings.lyricsTranslateOn, isTrue);
    expect(any, findsNothing);
    await close(tester);
  });

  testWidgets('a language nothing here takes says so, and another can be picked', (tester) async {
    final settings = await start(tester, german);
    settings.setLyricsTranslateOn(true);
    lyricTranslator!.setEnabled(true);
    await settle(tester);
    expect(pill(tester).label, "Can't translate");
    await tester.tap(any);
    await wait(tester, 400);
    expect(find.text('Cascade cannot translate German on this computer.'), findsOneWidget);
    await tester.tap(find.text('Language: German…'));
    await wait(tester, 600);
    await tester.tap(find.text('Spanish'));
    await settle(tester);
    expect(pill(tester).label, 'Translated');
    await close(tester);
  });
}
