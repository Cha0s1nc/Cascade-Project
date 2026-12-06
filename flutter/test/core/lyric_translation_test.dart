// Ported from desktop/test/lyric-translation.test.ts, plus the model download
// states (data-model.md Translation model) against a fake server.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/lyric_translation.dart';
import 'package:cascade/core/translation_models.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('foreignRuns: the foreign stretches, spaces and joiners inside, Latin outside', () {
    expect(foreignRuns('Baby I love you 愛してる'), ['愛してる']);
    expect(foreignRuns('君のbabyになりたい'), ['君の', 'になりたい']);
    expect(foreignRuns('Say 사랑해 너를 tonight'), ['사랑해 너를']);
    expect(foreignRuns('「スーパーノヴァ」 yeah'), ['スーパーノヴァ']);
    expect(foreignRuns('Oh oh oh'), isEmpty);
  });

  test('foreignShare weighs a dense-script character as two Latin letters', () {
    expect(foreignShare('abc'), 0);
    expect(foreignShare('愛'), 1);
    expect(foreignShare('Baby I love you 愛してる'), closeTo(8 / 20, 1e-9));
    expect(foreignShare('...'), 0);
  });

  test('planLine: skip English, the phrase in a mostly-English line, the whole line otherwise', () {
    expect(planLine('Oh oh oh', 'ja').mode, PlanMode.skip);
    expect(planLine('   ', 'ja').mode, PlanMode.skip);
    expect(planLine('Baby I love you 愛してる', 'ja'), (mode: PlanMode.run, text: '愛してる'));
    expect(planLine('君のbabyになりたい', 'ja'), (mode: PlanMode.line, text: '君のbabyになりたい'));
    expect(planLine('夜に駆ける', 'ja'), (mode: PlanMode.line, text: '夜に駆ける'));
    expect(planLine('Я люблю тебя, baby', 'ru'), (mode: PlanMode.line, text: 'Я люблю тебя, baby'));
    expect(planLine('All I need is you, тебя', 'ru'), (mode: PlanMode.run, text: 'тебя'));
    expect(planLine('Hey 君 and you 僕 tonight we go', 'ja').mode, PlanMode.line);
  });

  test('planLine: a Latin-script language translates every line, as before', () {
    expect(planLine('Te quiero, baby', 'es'), (mode: PlanMode.line, text: 'Te quiero, baby'));
    expect(planLine('Oh oh oh', 'es'), (mode: PlanMode.line, text: 'Oh oh oh'));
    expect(isNonLatinLanguage('zh-Hant'), isTrue);
    expect(isNonLatinLanguage('fr'), isFalse);
    expect(isNonLatinLanguage(null), isFalse);
    expect(planSheet(['a', '愛'], 'ja'), hasLength(2));
  });

  test('latinView: a passed-through line has nothing, a foreign word gets its English under it', () {
    expect(latinView('Oh oh oh', 'Oh oh oh!').mode, LatinMode.none);
    const src = 'Nobody mess with my familia';
    final v = latinView(src, 'Nobody mess with my family');
    expect(v.mode, LatinMode.glosses);
    expect(v.glosses, [(from: src.indexOf('familia'), to: src.length, text: 'family')]);
    expect(latinView(src, 'Nobody messes with my family').glosses, v.glosses, reason: 'an English word the translator fixed is not a gloss');
    const mid = 'I want you mi amor tonight';
    final m = latinView(mid, 'I want you my love tonight');
    expect(m.mode, LatinMode.glosses);
    expect([for (final g in m.glosses) (mid.substring(g.from, g.to), g.text)], [('mi amor', 'my love')]);
  });

  test('latinView: a mostly changed line is shown row by row', () {
    expect(latinView("Y yo me vo' a morir leal y nunca como un traicionero", 'And I am going to die loyal and never like a traitor').mode, LatinMode.rows);
    expect(wordTokens("Y yo me vo' a").map((t) => t.norm), ['y', 'yo', 'me', "vo'", 'a']);
  });

  test('splitForRows: word breaks in proportion to the rows', () {
    const en = 'And I am going to die loyal and never like a traitor';
    expect(splitForRows(en, [27 / 53, 26 / 53]), ['And I am going to die loyal', 'and never like a traitor']);
    expect(splitForRows(en, [0.7, 0.3]), ['And I am going to die loyal and never', 'like a traitor']);
    expect(splitForRows(en, [1]), [en]);
    expect(splitForRows('Hi', [0.5, 0.5]), ['Hi']);
    final three = splitForRows('one two three', [0.9, 0.05, 0.05]);
    expect(three, hasLength(3));
    expect(three.every((r) => r.isNotEmpty), isTrue);
  });

  group('a model download', () {
    final files = {'lex.bin': 'lex bytes', 'model.intgemm.alphas.bin': 'model bytes', 'vocab.spm': 'vocab bytes'};
    String hex(String s) => sha256.convert(utf8.encode(s)).toString();
    TranslationManifest manifest({String? badHashFor}) => TranslationManifest.parse(
      jsonEncode({
        'github': 'https://gh.test/',
        'models': {
          'ja': {
            'name': 'Japanese',
            'files': {
              for (final (part, name) in [('lex', 'lex.bin'), ('model', 'model.intgemm.alphas.bin'), ('vocab', 'vocab.spm')])
                part: {
                  'file': name,
                  'size': files[name]!.length,
                  'sha256': name == badHashFor ? hex('other') : hex(files[name]!),
                  'mozilla': 'https://moz.test/$name',
                },
            },
          },
        },
      }),
    );
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('cascade-models-'));
    tearDown(() => dir.deleteSync(recursive: true));

    // GitHub has nothing; Mozilla's CDN has every file.
    final client = MockClient((req) async {
      if (req.url.host == 'moz.test') return http.Response(files[req.url.pathSegments.last]!, 200);
      return http.Response('', 404);
    });

    test('goes absent, downloading, verified, and its config points at the files', () async {
      final m = TranslationModels(dir, manifest(), client: client);
      expect(m.state('ja'), ModelState.absent);
      final done = m.download('ja');
      expect(m.state('ja'), ModelState.downloading);
      expect(m.download('ja'), same(done), reason: 'a second press joins the first');
      await done;
      expect(m.state('ja'), ModelState.verified);
      expect(Directory('${dir.path}/ja.partial').existsSync(), isFalse);
      final config = bergamotConfig(m.manifest.models['ja']!, m.folder('ja').path);
      expect(config, contains('model.intgemm.alphas.bin'));
      expect(config, contains('gemm-precision: int8shiftAlphaAll'));
      m.remove('ja');
      expect(m.state('ja'), ModelState.absent);
    });

    test('a file that fails its SHA-256 from every source leaves nothing behind', () async {
      final m = TranslationModels(dir, manifest(badHashFor: 'model.intgemm.alphas.bin'), client: client);
      await expectLater(m.download('ja'), throwsA(isA<StateError>()));
      expect(m.state('ja'), ModelState.absent);
      expect(dir.listSync(), isEmpty, reason: 'no partial folder, no stray file');
      expect(m.errors['ja'], contains('checksum mismatch'));
    });

    test('a file name that would leave the folder is refused', () {
      final bad = TranslationManifest.parse(
        jsonEncode({
          'github': 'https://gh.test/',
          'models': {
            'ja': {
              'files': {
                'model': {'file': '../evil.bin', 'size': 1, 'sha256': 'x', 'mozilla': 'https://moz.test/x'},
              },
            },
          },
        }),
      );
      expect(bad.models, isEmpty);
    });
  });

  test("the bundled manifest has all five of Cascade's models", () {
    final m = TranslationManifest.parse(File('assets/translation-models.json').readAsStringSync());
    expect(m.models.keys.toSet(), translationModelKeys.toSet());
    final hant = bergamotConfig(m.models['zh-Hant']!, '/m');
    // Traditional Chinese has separate source and target vocabularies.
    final vocabs = RegExp(r'vocabs: \[(.+)\]').firstMatch(hant)![1]!.split(', ');
    expect(vocabs, hasLength(2));
    expect(vocabs[0], isNot(vocabs[1]));
  });
}
