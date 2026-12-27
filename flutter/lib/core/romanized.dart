// Japanese, Korean or Chinese lyrics written in Latin letters ("kimi no koe").
// The engines translate the languages' own scripts, and to the word lists in
// lyric_translation.dart romaji looks like Portuguese, so it is told apart here
// and never sent as another language. Its English can still come from the same
// song in its own script, matched line by line by time ([matchByTime]).

final _word = RegExp(r"[\p{L}\p{M}]+", unicode: true);

/// A whole word made of Japanese syllables: vowels, consonant and vowel, a
/// doubled consonant, a closing n; long vowels with or without their bar.
final _morae = RegExp(
  r'^(?:(?:n(?![aeiouyāīūēō])|(?:kk|ss|tt|pp|tch|ssh|gg|dd)(?=[a-zāīūēō])|)?(?:(?:[kgsztdnhbpmrfjwy]|[kgnhbpmr]y|sh|ch|ts|j)?[aeiouāīūēō]|(?<=[a-zāīūēō])n))+$',
);

/// Words that carry a Japanese sentence and are rare in the languages the word
/// lists name; 'no', 'de', 'mi', 'to' and 'o' are too common elsewhere to count.
final _ja = _set(
  'wa ga wo ni mo kara made desu masu nai nakute datte zutto itsu itsuka itsumo kokoro yume mirai sekai namida hitori futari ima '
  'demo dake mada motto suki kimi boku bokura watashi anata kono sono ano konna sonna dare doko nani naze hikari sora kaze hana '
  'yoru asa hi te koe mune kotoba omoi aishiteru ikou yukou iru aru naru shite kitto mou sou nante you ne yo kedo soshite tada',
);

final _ko = _set(
  'naega nega neoreul nareul saranghae sarang geudae geudaeui uri naui neoui neoneun naneun nan neon oneul jigeum gateun gati eopseo '
  'eopneun isseo inneun haneul maeum neowa hamkke cheoreom hajiman dasi geureon hajima uriga eodi wae anya mianhae gieok kkum sigan '
  'eonjena sesang haru modeun byeol bam nunmul ijen neol nal geu jeo nae ne eul reul neun eun deo',
);

final _zh = _set(
  'wo ni ta de shi bu zai you wei xin ai hen yao xiang zhe na ge le men women nimen shuo kan ting guo qing meiyou yi xie dou hai jiu '
  'neng hui rang ba ma wen shenme zenme yiqi yongyuan xihuan mei tian ye meng feng yu',
);

/// A pinyin syllable run: an initial and a final, as many as a word joins.
final _pinyin = RegExp(
  r'^(?:(?:zh|ch|sh|[bpmfdtnlgkhjqxrzcsyw])?(?:iang|iong|uang|ang|eng|ing|ong|ian|iao|uai|uan|van|ai|ei|ao|ou|an|en|in|un|vn|ia|ie|iu|ua|uo|ui|ue|ve|er|a|o|e|i|u|v|ü))+$',
);
final _tones = RegExp('[ǎǐǒǔěǚǜǘǖ]');
const _toned = 'āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜ', _toneless = 'aaaaeeeeiiiioooouuuuüüüü';
String _withoutTones(String w) => w.split('').map((c) => _toned.contains(c) ? _toneless[_toned.indexOf(c)] : c).join();

Set<String> _set(String words) => words.split(' ').toSet();

/// 'ja', 'ko' or 'zh' when [text] is that language in Latin letters, else null.
// ponytail: word lists and syllable shapes, not a model. It looks only for
// these three, and leans to null: a miss is a language to pick by hand.
String? romanizedLanguage(String text) {
  final words = [for (final m in _word.allMatches(text.toLowerCase())) m[0]!];
  if (words.length < 6) return null;
  double share(bool Function(String) test) => words.where(test).length / words.length;
  final ja = share(_ja.contains), ko = share(_ko.contains), zh = share(_zh.contains);
  if (ja >= 0.18 && share(_morae.hasMatch) >= 0.7 && ja > zh) return 'ja';
  // Hangul's eo and eu have no neighbour in the other lists' languages at this rate.
  if (ko >= 0.12 && share((w) => w.contains('eo') || w.contains('eu') || w.contains('ae')) >= 0.15) return 'ko';
  // ǎ and its like are pinyin's (Vietnamese writes its tones otherwise).
  if (_tones.hasMatch(text) && share((w) => _pinyin.hasMatch(_withoutTones(w))) >= 0.85) return 'zh';
  if (zh >= 0.35 && share(_pinyin.hasMatch) >= 0.85) return 'zh';
  return null;
}

/// How far apart two sources may time the same line (0.8 s).
const matchToleranceTicks = 8000000;

/// For each line starting at [starts], the text of the [other] sheet's line
/// that starts with it, or '' for one without. Null when the sheets do not line
/// up: fewer than four lines in five match, or lines have no times.
List<String>? matchByTime(List<int?> starts, List<({int? start, String text})> other) {
  if (starts.length < 4 || starts.any((s) => s == null) || other.any((o) => o.start == null)) return null;
  final out = List.filled(starts.length, '');
  var from = 0, matched = 0;
  for (var i = 0; i < starts.length; i++) {
    var best = -1;
    for (var j = from; j < other.length; j++) {
      final off = other[j].start! - starts[i]!;
      if (off > matchToleranceTicks) break;
      if (off.abs() <= matchToleranceTicks && (best < 0 || off.abs() < (other[best].start! - starts[i]!).abs())) best = j;
    }
    if (best < 0) continue;
    out[i] = other[best].text;
    from = best + 1; // in order, and each line once
    matched++;
  }
  return matched >= starts.length * 0.8 ? out : null;
}
