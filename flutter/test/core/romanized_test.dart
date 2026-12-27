// Lyrics in Latin letters that are not a Latin-script language, on lines
// written for this test.
import 'package:cascade/core/lyric_translation.dart';
import 'package:cascade/core/romanized.dart';
import 'package:flutter_test/flutter_test.dart';

const romaji = [
  ['Kimi no koe ga kikoeru yoru ni', 'Mado wo akete kaze wo matsu', 'Boku wa mada koko ni iru yo', 'Hoshi ga hitotsu ochite kita', 'Ashita no asa made arukou'],
  ['Aoi sora no shita de futari', 'Nani mo iwazu ni waratta ne', 'Ano hi no namida wa mou nai', 'Zutto soba ni ite hoshii dake'],
  // With English mixed in, as J-pop does.
  ['Baby I want you to stay', 'Kitto kimi mo onaji kimochi', 'Dakara boku wa utau yo ima', 'Kono michi wo hashitte iku', 'Yume no naka de mata aou'],
];
const korean = [
  ['Neoui moksoriga deullyeowa', 'Naega yeogi isseo jigeum', 'Oneul bam haneul arae uri', 'Geudae maeum gateun byeol', 'Dasi hanbeon useojwo'],
];
const pinyin = [
  ['Wo zai chuang bian ting feng', 'Ni de xin hai zai ma', 'Women yiqi zou guo zhe tiao lu', 'Ye wan de xing xing hen liang'],
  ['Wǒ zài mén kǒu děng nǐ huí lái', 'Yuè liang zhào zhe wǒ de shǒu', 'Nǐ shuō míng tiān huì xià yǔ'],
];
// Latin-script languages must keep their own answer.
const others = {
  'es': [
    'Yo te espero en la ventana cada noche',
    'Como una vela que no se apaga',
    'Y si mañana no me llamas',
    'Todo lo que tengo es tu camino',
    'Dime una cosa de la luna',
  ],
  'pt': ['Eu não sei o que fazer com a noite', 'O vento passa e leva a minha voz', 'Você ficou no meio do caminho', 'E a lua não quer mais brilhar'],
  'it': ['Io ti aspetto sotto la pioggia', 'Come una nave che non ha il mare', 'La notte è lunga ma tu sei con me', 'Dimmi una parola sola'],
  'id': ['Aku menunggu di bawah hujan', 'Kau datang dengan lampu kecil', 'Dan malam ini tidak akan lama', 'Kita berjalan ke rumah itu'],
  'fr': ['Je marche seul dans la nuit', 'Et tu ne viens pas sur le pont', 'Les étoiles sont dans un seau', 'Je garde une lumière pour toi'],
  'de': ['Ich warte auf dich in der Nacht', 'Und das Licht ist noch an', 'Du kommst nicht mit dem Zug', 'Wir sind auch noch da'],
};

void main() {
  test('romaji, romanized Korean and pinyin are told from every other language', () {
    for (final s in romaji) {
      expect(romanizedLanguage(s.join(' ')), 'ja', reason: s.first);
    }
    for (final s in korean) {
      expect(romanizedLanguage(s.join(' ')), 'ko', reason: s.first);
    }
    for (final s in pinyin) {
      expect(romanizedLanguage(s.join(' ')), 'zh', reason: s.first);
    }
    for (final MapEntry(:key, :value) in others.entries) {
      expect(romanizedLanguage(value.join(' ')), isNull, reason: key);
      expect(translationLanguageFor(value), key);
    }
    expect(romanizedLanguage('We are walking home and the lights are on, so take my hand and do not go'), isNull);
    expect(romanizedLanguage('La la la, oh oh na na na, hey hey'), isNull);
  });

  test('romanized lyrics are never offered as another language', () {
    for (final s in [...romaji, ...korean, ...pinyin]) {
      expect(translationLanguageFor(s), isNull, reason: s.first);
    }
  });

  test('lines match by time, in order, or not at all', () {
    const s = 10000000;
    final other = [(start: 1 * s, text: 'a'), (start: 5 * s, text: 'b'), (start: 9 * s, text: 'c'), (start: 13 * s, text: 'd'), (start: 17 * s, text: 'e')];
    expect(matchByTime([1 * s, 5 * s + 4000000, 9 * s, 13 * s - 3000000, 17 * s], other), ['a', 'b', 'c', 'd', 'e']);
    expect(matchByTime([1 * s, 5 * s, 7 * s, 9 * s, 13 * s, 17 * s], other), ['a', 'b', '', 'c', 'd', 'e'], reason: 'one line the other does not have');
    expect(matchByTime([3 * s, 7 * s, 11 * s, 15 * s, 19 * s], other), isNull, reason: 'another version of the song');
    expect(matchByTime([1 * s, 5 * s, null, 13 * s], other), isNull);
  });
}
