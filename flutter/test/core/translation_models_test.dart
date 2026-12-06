// Ported from desktop/test/translation-models.test.ts. Same fixture source as
// there: Article 1 of the UDHR, public domain, rather than in-copyright lyrics.
import 'package:cascade/core/lyric_translation.dart';
import 'package:flutter_test/flutter_test.dart';

const udhr = {
  'en':
      'All human beings are born free and equal in dignity and rights. They are endowed with reason and conscience and should act towards one another in a spirit of brotherhood.',
  'es':
      'Todos los seres humanos nacen libres e iguales en dignidad y derechos y, dotados como estan de razon y conciencia, deben comportarse fraternalmente los unos con los otros.',
  'fr':
      'Tous les etres humains naissent libres et egaux en dignite et en droits. Ils sont doues de raison et de conscience et doivent agir les uns envers les autres dans un esprit de fraternite.',
  'ja': 'すべての人間は、生まれながらにして自由であり、かつ、尊厳と権利とについて平等である。人間は、理性と良心とを授けられており、互いに同胞の精神をもって行動しなければならない。',
  'ko': '모든 사람은 태어날 때부터 자유로우며 그 존엄과 권리에 있어 동등하다. 사람은 천부적으로 이성과 양심을 부여받았으며 서로 형제애의 정신으로 행동하여야 한다.',
  'zhHans': '人人生而自由，在尊严和权利上一律平等。他们赋有理性和良心，并应以兄弟关系的精神相对待。',
  'zhHant': '人人生而自由，在尊嚴和權利上一律平等。他們賦有理性和良心，並應以兄弟關係的精神相對待。',
  'ru':
      'Все люди рождаются свободными и равными в своем достоинстве и правах. Они наделены разумом и совестью и должны поступать в отношении друг друга в духе братства.',
  'uk':
      'Всі люди народжуються вільними і рівними у своїй гідності та правах. Вони наділені розумом і совістю і повинні діяти у відношенні один до одного в дусі братерства.',
  'de':
      'Alle Menschen sind frei und gleich an Würde und Rechten geboren. Sie sind mit Vernunft und Gewissen begabt und sollen einander im Geist der Brüderlichkeit begegnen.',
  'pt':
      'Todos os seres humanos nascem livres e iguais em dignidade e em direitos. Dotados de razão e de consciência, devem agir uns para com os outros em espírito de fraternidade.',
  'th': 'มนุษย์ทั้งหลายเกิดมามีอิสระและเสมอภาคกันในเกียรติศักดิ์และสิทธิ ต่างมีเหตุผลและมโนธรรม และควรปฏิบัติต่อกันด้วยเจตนารมณ์แห่งภราดรภาพ',
  'hi':
      'सभी मनुष्यों को गौरव और अधिकारों के मामले में जन्मजात स्वतन्त्रता और समानता प्राप्त है। उन्हें बुद्धि और अन्तरात्मा की देन प्राप्त है और परस्पर उन्हें भाईचारे के भाव से बर्ताव करना चाहिए।',
};

String u(String k) => udhr[k]!;

void main() {
  test("names the language for each of Cascade's own models", () {
    expect(translationLanguageFor([u('ja')]), 'ja');
    expect(translationLanguageFor([u('ko')]), 'ko');
    expect(translationLanguageFor([u('zhHans')]), 'zh-Hans');
    expect(translationLanguageFor([u('zhHant')]), 'zh-Hant');
    expect(translationLanguageFor([u('es')]), 'es');
  });

  test('names languages only Apple Translation takes', () {
    for (final k in ['fr', 'de', 'pt', 'th', 'hi', 'ru', 'uk']) {
      expect(translationLanguageFor([u(k)]), k);
    }
  });

  test('offers nothing for English or for text too thin to judge', () {
    expect(translationLanguageFor([u('en')]), isNull);
    expect(translationLanguageFor([]), isNull);
    expect(translationLanguageFor(['Ooh', 'Ahh']), isNull);
  });

  test('reads the whole sheet, not the first line', () {
    expect(translationLanguageFor(['Idol', u('ja')]), 'ja');
  });

  test('cyrillicLanguage tells Russian from Ukrainian by their own letters', () {
    expect(translationLanguageFor(['Я люблю гулять под дождём, когда улицы пустые вечером']), 'ru');
    expect(cyrillicLanguage('Їжак їсть яблука'), 'uk');
    expect(cyrillicLanguage('Съешь ещё этих мягких булок'), 'ru');
    expect(cyrillicLanguage('Мама мыла раму'), 'ru');
    expect(cyrillicLanguage('Мама'), isNull);
  });

  test('chineseScript follows the majority spelling, ties to Simplified', () {
    expect(chineseScript('我们这个'), 'zh-Hans');
    expect(chineseScript('我們這個'), 'zh-Hant');
    expect(chineseScript('人人生而自由'), 'zh-Hans');
    expect(chineseScript('们們'), 'zh-Hans');
  });

  test('the script tables stay aligned pair for pair', () {
    final s = simplifiedChars.runes.toList(), t = traditionalChars.runes.toList();
    expect(s.length, t.length);
    for (var i = 0; i < s.length; i++) {
      expect(s[i], isNot(t[i]), reason: 'pair $i is the same character');
    }
    expect(s.toSet().length, s.length);
    expect(t.toSet().length, t.length);
    expect(s.where(t.contains), isEmpty);
  });

  test('pickTranslationEngine prefers Apple only where it can actually run', () {
    TranslationEngine pick(bool apple, AppleLanguageStatus? status, bool chosen) =>
        pickTranslationEngine(appleEnabled: apple, appleStatus: status, hasModel: true, mozillaChosen: chosen);
    expect(pick(false, AppleLanguageStatus.installed, false), TranslationEngine.mozilla);
    expect(pick(true, null, false), TranslationEngine.mozilla);
    expect(pick(true, AppleLanguageStatus.installed, false), TranslationEngine.apple);
    expect(pick(true, AppleLanguageStatus.installed, true), TranslationEngine.apple);
    expect(pick(true, AppleLanguageStatus.supported, false), TranslationEngine.needsInstall);
    expect(pick(true, AppleLanguageStatus.supported, true), TranslationEngine.mozilla);
    expect(pick(true, AppleLanguageStatus.unsupported, false), TranslationEngine.mozilla);
  });

  test('pickTranslationEngine without a Cascade model: Apple or nothing', () {
    TranslationEngine pick(bool apple, AppleLanguageStatus? status, {bool chosen = false}) =>
        pickTranslationEngine(appleEnabled: apple, appleStatus: status, hasModel: false, mozillaChosen: chosen);
    expect(pick(true, AppleLanguageStatus.installed), TranslationEngine.apple);
    expect(pick(true, AppleLanguageStatus.supported), TranslationEngine.needsInstall);
    expect(pick(true, AppleLanguageStatus.supported, chosen: true), TranslationEngine.needsInstall);
    expect(pick(true, AppleLanguageStatus.unsupported), TranslationEngine.none);
    expect(pick(false, AppleLanguageStatus.installed), TranslationEngine.none);
    expect(pick(true, null), TranslationEngine.none);
  });

  test('a mostly English sheet with Japanese verses reads as Japanese', () {
    final english = u('en').split(RegExp(r'(?<=\.) '));
    final japanese = u('ja').split('。').where((s) => s.isNotEmpty).toList();
    final sheet = [...english, ...english, japanese[0], ...english, japanese[1], ...english, ...english];
    expect(translationLanguageFor(sheet), 'ja');
  });

  test('one stray CJK line does not flip an English sheet', () {
    final english = u('en').split(RegExp(r'(?<=\.) '));
    final sheet = [for (var i = 0; i < 6; i++) ...english, '作詞 TK'];
    expect(translationLanguageFor(sheet), isNull);
  });

  test('the built-in detector names the Latin languages it knows, and admits when it cannot', () {
    expect(guessLanguage(u('en')), 'eng');
    expect(guessLanguage(u('es')), 'spa');
    expect(guessLanguage(u('fr')), 'fra');
    expect(guessLanguage(u('de')), 'deu');
    expect(guessLanguage(u('pt')), 'por');
    expect(guessLanguage('zzz qqq xxx vvv'), 'und');
  });
}
