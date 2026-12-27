// The translator's bookkeeping against a fake engine, and (only when a built
// library and a downloaded model are pointed at) the real bergamot.
import 'dart:async';
import 'dart:io';

import 'package:cascade/core/log.dart';
import 'package:cascade/core/lyric_translation.dart';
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

/// Fails on [bad] lines, [times] times each (for good when null), or on all.
class _Flaky extends _Fake {
  _Flaky(this.bad, {this.times});
  final bool Function(String) bad;
  final int? times;
  final _failed = <String, int>{};
  @override
  Future<String> translate(String key, String text) async {
    final n = _failed[text] ?? 0;
    if (bad(text) && (times == null || n < times!)) {
      _failed[text] = n + 1;
      asked.add('!$text');
      throw StateError('cannot do "$text"');
    }
    return super.translate(key, text);
  }
}

/// Never answers its first [until] lines.
class _Hangs extends _Fake {
  _Hangs({required this.until});
  final int until;
  @override
  Future<String> translate(String key, String text) {
    if (asked.length >= until) return super.translate(key, text);
    asked.add(text);
    return Completer<String>().future;
  }
}

class _Mac extends AppleTranslation {
  _Mac(this.status, this.engine, {this.deaf = 0});
  Map<String, AppleLanguageStatus> status;
  final LineEngine engine;

  /// How many times asking for the languages fails first.
  int deaf;
  @override
  Future<bool> get supported async => true;
  @override
  Future<Map<String, AppleLanguageStatus>> availability(List<String> keys) async {
    if (deaf-- > 0) throw StateError('not now');
    return status;
  }

  @override
  Future<String> translate(String key, String text) => engine.translate(key, text);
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

  const sheet = ['すべての人間は生まれながらにして自由である', '互いに同胞の精神をもって', '理性と良心とを授けられており', '行動しなければならない'];
  LyricTranslator make({required LineEngine mozilla, AppleTranslation? apple, Settings? settings, bool library = true}) => LyricTranslator(
    settings: settings ?? (Settings.memory()..setLyricsTranslateOn(true)),
    models: models,
    cache: TranslationCache(File('${dir.path}/t.json')),
    mozilla: mozilla,
    apple: apple,
    libraryLoads: () => library,
  );

  test('a line that fails is passed over and tried again, and never ends the song', () async {
    final once = _Flaky((t) => t == sheet[1], times: 1);
    final a = make(mozilla: once);
    await a.show(sheet, sheet, () => 0);
    expect(once.asked, [sheet[0], '!${sheet[1]}', sheet[2], sheet[3], sheet[1]]);
    expect(a.under(sheet, 1, sheet[1]), 'EN(${sheet[1]})');
    expect(a.troubleWith(sheet), isNull);

    final never = _Flaky((t) => t == 'これは訳せない行です');
    final lines = [...sheet, 'これは訳せない行です'];
    final b = make(mozilla: never);
    await b.show(lines, lines, () => 0);
    expect(b.under(lines, 0, lines[0]), isNotNull);
    expect(b.under(lines, 4, lines[4]), isNull);
    expect(b.troubleWith(lines), TranslationTrouble.partly);
    expect(b.whyNot(lines), '1 line would not translate.');
    final before = never.asked.length;
    await b.retry();
    expect(never.asked.sublist(before), ['!${lines[4]}', '!${lines[4]}'], reason: 'only what is missing');
  });

  test('an engine that does nothing says so, stays said, and is asked again only by a press', () async {
    var broken = true;
    final fake = _Flaky((_) => broken);
    final t = make(mozilla: fake);
    await t.show(sheet, sheet, () => 0);
    expect(fake.asked, hasLength(3), reason: 'three in a row is enough');
    expect(t.troubleWith(sheet), TranslationTrouble.failed);
    expect(t.whyNot(sheet), 'Cascade could not translate this song.');
    await t.show(sheet, sheet, () => 0);
    expect(fake.asked, hasLength(3));
    broken = false;
    await t.retry();
    expect(t.troubleWith(sheet), isNull);
    expect(t.under(sheet, 0, sheet[0]), isNotNull);
  });

  test("where macOS translates nothing, Cascade's own model does it if it is here, and is offered if not", () async {
    final own = _Fake();
    final t = make(mozilla: own, apple: _Mac({'ja': AppleLanguageStatus.installed}, _Flaky((_) => true)));
    await t.show(sheet, sheet, () => 0);
    expect(own.asked, sheet);
    expect(t.troubleWith(sheet), isNull);

    Directory('${dir.path}/ja').deleteSync();
    final u = make(mozilla: own, apple: _Mac({'ja': AppleLanguageStatus.installed}, _Flaky((_) => true)));
    final other = [...sheet.reversed];
    own.asked.clear();
    await u.show(other, other, () => 0);
    expect(own.asked, isEmpty, reason: 'nothing downloads unasked');
    expect(u.whyNot(other), 'macOS could not translate this song.');
    expect(u.modelOffer(other)?.key, 'ja');
    expect(u.modelOffer(other)!.bytes, greaterThan(10000000));
    Directory('${dir.path}/ja').createSync(); // stands in for the download
    await u.useOwnModel();
    expect(own.asked, other);
    // A debug build has no library for it: said, not offered.
    final v = make(mozilla: own, library: false, apple: _Mac({'ja': AppleLanguageStatus.installed}, _Flaky((_) => true)));
    await v.show(sheet, sheet, () => 0);
    expect(v.troubleWith(sheet), TranslationTrouble.failed);
    expect(v.modelOffer(sheet), isNull);
  });

  test('an engine that hangs is given up on, and one that recovers finishes the song', () async {
    final stuck = _Hangs(until: 99), t = make(mozilla: stuck)..lineTimeout = const Duration(milliseconds: 30);
    final going = t.show(sheet, sheet, () => 0);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(t.status, isNotEmpty, reason: 'it shows it is working');
    await going;
    expect(stuck.asked, hasLength(2));
    expect(t.troubleWith(sheet), TranslationTrouble.failed);

    final once = _Hangs(until: 1), u = make(mozilla: once)..lineTimeout = const Duration(milliseconds: 30);
    await u.show(sheet, sheet, () => 0);
    expect(once.asked, [...sheet, sheet[0]]);
    expect(u.troubleWith(sheet), isNull);
  });

  test("a language macOS lacks: a press asks to install it, a song coming up takes Cascade's model", () async {
    final own = _Fake(), settings = Settings.memory();
    final t = make(mozilla: own, settings: settings, apple: _Mac({'ja': AppleLanguageStatus.supported, 'fr': AppleLanguageStatus.supported}, _Fake()));
    await t.show(sheet, sheet, () => 0);
    await t.toggle();
    expect(t.pendingInstall, 'ja');
    expect(t.troubleWith(sheet), TranslationTrouble.needsInstall);
    expect(own.asked, isEmpty);
    final next = [...sheet.reversed];
    await t.show(next, next, () => 0);
    expect(own.asked, hasLength(4));
    expect(t.pendingInstall, isNull);
    // Nor is one downloaded for it unasked.
    const ko = ['오늘 밤 하늘 아래 우리 둘이서', '너의 목소리가 들려오는 창가', '다시 한번 나를 불러 주세요'];
    (t.apple! as _Mac).status = {'ko': AppleLanguageStatus.supported};
    await t.show(ko, ko, () => 0);
    expect(t.troubleWith(ko), TranslationTrouble.needsInstall);
    (t.apple! as _Mac).status = {'fr': AppleLanguageStatus.supported};
    // No model of Cascade's for French.
    const fr = ['Je marche seul dans la nuit', 'Et tu ne viens pas sur le pont', 'Les étoiles sont dans un seau'];
    await t.show(fr, fr, () => 0);
    expect(t.troubleWith(fr), TranslationTrouble.needsInstall);
    expect(t.whyNot(fr), 'French is not installed in macOS yet.');
  });

  test('macOS not answering at launch does not lose its translations', () async {
    final mac = _Fake();
    final t = make(mozilla: _Fake(), library: false, apple: _Mac({'ja': AppleLanguageStatus.installed}, mac, deaf: 3));
    await t.refreshApple(); // both tries fail
    expect(t.languageFor(sheet), isNull);
    await t.show(sheet, sheet, () => 0); // one more fails, then it answers
    expect(mac.asked, sheet);
  });

  test('nothing here takes the language, or no telling what it is: said, and a pick settles it', () async {
    final own = _Fake();
    final t = make(mozilla: own);
    const de = ['Ich warte auf dich in der Nacht', 'Und das Licht ist noch an', 'Du kommst nicht mit dem Zug'];
    await t.show(de, de, () => 0);
    expect(t.troubleWith(de), TranslationTrouble.noEngine);
    expect(t.whyNot(de), 'Cascade cannot translate German on this computer.');
    const odd = ['Tranvía azul, ventana rota', 'Lluvia lenta, calles vacías', 'Nadie espera, nadie llama'];
    await t.show(odd, odd, () => 0);
    expect(t.troubleWith(odd), TranslationTrouble.unknown);
    Directory('${dir.path}/es').createSync();
    await t.pickLanguage(odd, 'es');
    expect(own.asked, odd);
    expect(t.troubleWith(odd), isNull);
    expect(t.settings.lyricLanguage('nothing'), isNull);
    const en = ['We are walking home and the lights are on', 'So take my hand and do not go'];
    await t.show(en, en, () => 0);
    expect(t.troubleWith(en), isNull, reason: 'English needs nothing');
  });

  test("romaji takes its English from the song's Japanese lyrics, or says why not", () async {
    const romaji = ['Kimi no koe ga kikoeru yoru ni', 'Mado wo akete kaze wo matsu', 'Boku wa mada koko ni iru yo', 'Hoshi ga hitotsu ochite kita'];
    const starts = [0, 50000000, 100000000, 150000000];
    final own = _Fake(), t = make(mozilla: own);
    await t.show(romaji, romaji, () => 0, starts: starts);
    expect(own.asked, isEmpty, reason: 'never sent as another language');
    expect(t.troubleWith(romaji), TranslationTrouble.romanized);
    expect(t.whyNot(romaji), startsWith('These lyrics are Japanese in English letters'));
    t.inOwnScript = (lang) async => lang == 'ja' ? [for (final (i, l) in sheet.indexed) (start: starts[i] + 2000000, text: l)] : null;
    await t.retry();
    expect(own.asked, sheet);
    expect(t.under(romaji, 2, romaji[2]), 'EN(${sheet[2]})');
    expect(t.troubleWith(romaji), isNull);
  });

  test('failures are kept over a restart, without a word of the lyrics, in a small file', () async {
    final f = File('${dir.path}/problems.log');
    keepProblems(f);
    addTearDown(() => keepProblems(File('${dir.path}/other.log')));
    await make(mozilla: _Flaky((_) => true)).show(sheet, sheet, () => 0);
    final kept = f.readAsStringSync();
    expect(kept, contains('could not do line 1 of 4'));
    for (final l in sheet) {
      expect(kept, isNot(contains(l)));
    }
    logProblem('could not reach https://server/x?ApiKey=abc123');
    expect(f.readAsStringSync(), isNot(contains('abc123')));
    for (var i = 0; i < 3000; i++) {
      logProblem('a line to fill the file with, number $i');
    }
    expect(f.lengthSync(), lessThan(70 * 1024));
    expect(f.readAsLinesSync().last, endsWith('number 2999'));
    recentLog.clear();
    keepProblems(f);
    expect(recentLog.last, contains('(kept)'));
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
