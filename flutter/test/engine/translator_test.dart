// The translator's bookkeeping against a fake engine, and (only when a built
// library and a downloaded model are pointed at) the real bergamot.
import 'dart:io';

import 'package:cascade/core/settings.dart';
import 'package:cascade/core/translation_cache.dart';
import 'package:cascade/core/translation_models.dart';
import 'package:cascade/engine/translator.dart';
import 'package:flutter_test/flutter_test.dart';

class _Fake implements LineEngine {
  final asked = <String>[];
  @override
  Future<String> translate(String key, String text) async {
    asked.add(text);
    return 'EN($text)';
  }
}

void main() {
  late Directory dir;
  late TranslationModels models;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('cascade-translator-');
    models = TranslationModels(dir, TranslationManifest.parse(File('assets/translation-models.json').readAsStringSync()));
    Directory('${dir.path}/ja').createSync(); // "downloaded"
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('asks each line once, from the playhead on, cached lines not at all, and shows what changed', () async {
    final fake = _Fake();
    final cache = TranslationCache(File('${dir.path}/t.json'));
    await cache.put('mozilla|ja|すべての人間は生まれながらにして自由である', 'All human beings are born free');
    final settings = Settings.memory()..setLyricsTranslateOn(true);
    final t = LyricTranslator(settings: settings, models: models, cache: cache, mozilla: fake);
    final lines = ['すべての人間は生まれながらにして自由である', 'Oh oh oh', '互いに同胞の精神をもって', '理性と良心とを授けられており', '互いに同胞の精神をもって', 'Baby I love you 愛してる'];
    await t.show(lines, lines, () => 3);
    expect(fake.asked, ['理性と良心とを授けられており', '互いに同胞の精神をもって', '愛してる'], reason: 'from line 3, wrapping; the chorus once; English skipped');
    expect(t.status, '');
    expect(t.under(lines, 0, lines[0]), 'All human beings are born free');
    expect(t.under(lines, 1, lines[1]), isNull);
    expect(t.under(lines, 4, lines[4]), 'EN(互いに同胞の精神をもって)');
    expect(t.under(lines, 5, lines[5]), 'EN(愛してる)');
    expect(t.under(['other sheet'], 0, lines[0]), isNull, reason: 'only the sheet it translated');
    await t.show(lines, lines, () => 0);
    expect(fake.asked, hasLength(3), reason: 'a finished sheet is not translated again');
  });

  test('nothing happens with translations off, or for an English sheet', () async {
    final fake = _Fake();
    final settings = Settings.memory();
    final t = LyricTranslator(settings: settings, models: models, cache: TranslationCache(File('${dir.path}/t.json')), mozilla: fake);
    const ja = ['すべての人間は生まれながらにして自由である', '理性と良心とを授けられており'];
    await t.show(ja, ja, () => 0);
    settings.setLyricsTranslateOn(true);
    const en = ['All human beings are born free and equal in dignity'];
    await t.show(en, en, () => 0);
    expect(fake.asked, isEmpty);
    expect(t.languageFor(ja), 'ja');
    final noLib = LyricTranslator(settings: settings, models: models, cache: t.cache, mozilla: fake, libraryLoads: () => false);
    expect(noLib.languageFor(ja), isNull, reason: 'no library, no Cascade models, no button');
  });

  // CASCADE_TRANSLATE_LIB=<built dylib/so/dll> CASCADE_TRANSLATE_MODELS=<folder holding ja/>
  final lib = Platform.environment['CASCADE_TRANSLATE_LIB'], real = Platform.environment['CASCADE_TRANSLATE_MODELS'];
  test(
    'the real library translates Japanese into English',
    () async {
      final m = TranslationModels(Directory(real!), models.manifest);
      final b = Bergamot(m, library: lib);
      expect(b.available, isTrue);
      final english = await b.translate('ja', 'すべての人間は、生まれながらにして自由である。');
      expect(english.toLowerCase(), contains('free'));
      expect(await b.translate('ja', '人間は、理性と良心とを授けられている。'), isNotEmpty, reason: 'the loaded model is reused');
      await b.stop();
    },
    skip: lib == null || real == null ? 'set CASCADE_TRANSLATE_LIB and CASCADE_TRANSLATE_MODELS' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
