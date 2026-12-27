// Which language a lyric sheet would be translated from, by which engine, and
// what of each line to send. Ported from desktop/src/core/translation-models.ts
// and lyric-translation.ts; the tests are ported from theirs.
//
// Two engines, as on the desktop. Mozilla's Firefox Translations models
// (bergamot, here through dart:ffi, engine/translator.dart) are Cascade's own:
// one source language into English each, five languages, downloaded on first
// use (core/translation_models.dart). Apple's Translation framework (macOS 26+)
// is the other, through the Mac runner.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:cascade/core/language.dart';
import 'package:cascade/core/romanized.dart';

/// Languages Cascade has its own (Mozilla) model for.
const translationModelKeys = ['ja', 'ko', 'zh-Hans', 'zh-Hant', 'es'];

/// Languages Cascade asks Apple's Translation framework about, as the codes it
/// takes. macOS's answer per Mac decides what is actually offered.
const appleTranslationKeys = [
  'ar', 'de', 'es', 'fr', 'hi', 'id', 'it', 'ja', 'ko', 'nl', //
  'pl', 'pt', 'ru', 'th', 'tr', 'uk', 'vi', 'zh-Hans', 'zh-Hant',
];

bool isModelKey(String key) => translationModelKeys.contains(key);

const _languageNames = {
  'ar': 'Arabic', 'de': 'German', 'es': 'Spanish', 'fr': 'French', 'hi': 'Hindi', 'id': 'Indonesian', 'it': 'Italian', //
  'ja': 'Japanese', 'ko': 'Korean', 'nl': 'Dutch', 'pl': 'Polish', 'pt': 'Portuguese', 'ru': 'Russian', 'th': 'Thai', //
  'tr': 'Turkish', 'uk': 'Ukrainian', 'vi': 'Vietnamese', 'zh-Hans': 'Chinese (Simplified)', 'zh-Hant': 'Chinese (Traditional)',
};

/// A language key as the Translate bar and Settings say it.
String translationLanguageName(String key) => _languageNames[key] ?? key;

// Common characters written differently in the two Chinese scripts, paired by
// position. Only unambiguous ones: a simplified form that is also an ordinary
// traditional character (后, 里, 几 ...) is left out.
// ponytail: a frequency heuristic, not a converter. A misjudged sheet still
// translates, through the other script's model and somewhat less well.
const simplifiedChars = '们这个来时说会对爱让过还没为发边见听话难远梦离开关长风声忆红泪丽样从头动无与东车飞云灯岁记恋断线问间门场请谁该认识读语写买卖钱儿学实气热应经结给终当两吗伤亲轻转运进选连视觉观现谢严权赋';
const traditionalChars = '們這個來時說會對愛讓過還沒為發邊見聽話難遠夢離開關長風聲憶紅淚麗樣從頭動無與東車飛雲燈歲記戀斷線問間門場請誰該認識讀語寫買賣錢兒學實氣熱應經結給終當兩嗎傷親輕轉運進選連視覺觀現謝嚴權賦';

/// 'zh-Hans' or 'zh-Hant' by which spelling the text uses more; a tie, or no
/// evidence, goes to Simplified (far more lyrics are published in it).
String chineseScript(String text) {
  var s = 0, t = 0;
  for (final r in text.runes) {
    final c = String.fromCharCode(r);
    if (simplifiedChars.contains(c)) {
      s++;
    } else if (traditionalChars.contains(c)) {
      t++;
    }
  }
  return t > s ? 'zh-Hant' : 'zh-Hans';
}

const _ukrainianOnly = 'іїєґІЇЄҐ', _russianOnly = 'ыэъёЫЭЪЁ';

/// 'ru' or 'uk' by their distinctive letters, or null with no evidence.
String? cyrillicLanguage(String text) {
  var uk = 0, ru = 0;
  for (final r in text.runes) {
    final c = String.fromCharCode(r);
    if (_ukrainianOnly.contains(c)) {
      uk++;
    } else if (_russianOnly.contains(c)) {
      ru++;
    }
  }
  return uk > ru ? 'uk' : (ru > uk ? 'ru' : null);
}

// ── The detector language.dart takes ─────────────────────────────────────────
// The desktop uses franc's trigram tables. Dart has none bundled, and a lyric
// sheet only has to land on one of the languages the two engines take, so this
// goes by script first, then by common words for Latin-script text.
// ponytail: function words, not trigrams; it can only name the languages below.
// Swap in a trigram table if a Latin language starts coming back wrong.

final _scripts = <String, RegExp>{
  'kana': RegExp(r'[\p{Script=Hiragana}\p{Script=Katakana}]', unicode: true),
  'han': RegExp(r'\p{Script=Han}', unicode: true),
  'kor': RegExp(r'\p{Script=Hangul}', unicode: true),
  'tha': RegExp(r'\p{Script=Thai}', unicode: true),
  'hin': RegExp(r'\p{Script=Devanagari}', unicode: true),
  'arb': RegExp(r'\p{Script=Arabic}', unicode: true),
  'rus': RegExp(r'\p{Script=Cyrillic}', unicode: true),
  'heb': RegExp(r'\p{Script=Hebrew}', unicode: true),
  'ell': RegExp(r'\p{Script=Greek}', unicode: true),
  'latin': RegExp(r'\p{Script=Latin}', unicode: true),
};

const _commonWords = <String, String>{
  'eng': 'the and of to a in is you i it that my me are be with for on all your we they this was not but so do no just like',
  'spa': 'el la los las y en de que con como por para una un del es se no lo mi tu te me yo pero mas cuando quiero estas esta',
  'fra': 'le la les et des du un une est dans pour que qui je tu il ils nous vous pas ne sur avec mon ma au en de ce mais',
  'deu': 'und der die das ich du nicht ist mit sie sind ein eine zu im den dem des auf mein dich mich es wir sich auch noch',
  'por': 'os as o a e em de que com para uma um do da dos das não é se no na eu você meu minha uns ao mas',
  'ita': 'il lo la gli le e di che con per una un del della non è si mi ti io tu sono come ma nel alla',
  'nld': 'de het een en van ik je niet is dat op met voor zijn maar ook wat mijn jij wij zo',
  'pol': 'i w nie na się to że z do jest jak mnie ja ty co mi tak po ale czy od',
  'tur': 'bir ve bu da de ne ben sen için ile çok gibi daha var yok mi ama o',
  'vie': 'và của là có không tôi em anh một những người trong cho với được này đã',
  'ind': 'yang dan di ini itu aku kau tidak dengan untuk ada ke dari akan kita kamu',
};

final _wordSets = {for (final e in _commonWords.entries) e.key: e.value.split(' ').toSet()};
final _word = RegExp(r"[\p{L}\p{M}]+", unicode: true);

/// Best guess as ISO 639-3, or 'und'. Plugged into [detectLanguage].
String guessLanguage(String text) {
  final counts = {for (final k in _scripts.keys) k: 0};
  for (final r in text.runes) {
    final c = String.fromCharCode(r);
    for (final e in _scripts.entries) {
      if (e.value.hasMatch(c)) {
        counts[e.key] = counts[e.key]! + 1;
        break;
      }
    }
  }
  // CJK counts as one script: Japanese is mostly kanji with some kana.
  final cjk = counts['kana']! + counts['han']!;
  final ranked = {...counts, 'cjk': cjk}..removeWhere((k, _) => k == 'kana' || k == 'han');
  final top = ranked.entries.reduce((a, b) => b.value > a.value ? b : a);
  if (top.value == 0) return 'und';
  switch (top.key) {
    case 'cjk':
      return counts['kana']! > 0 ? 'jpn' : 'cmn';
    case 'rus':
      return cyrillicLanguage(text) == 'uk' ? 'ukr' : 'rus';
    case 'latin':
      break;
    default:
      return top.key;
  }
  // Romaji scores as Portuguese below; it is none of these (romanized.dart).
  if (romanizedLanguage(text) != null) return 'und';
  final words = _word.allMatches(text.toLowerCase()).map((m) => m[0]!).toList();
  if (words.isEmpty) return 'und';
  final scores = {for (final e in _wordSets.entries) e.key: words.where(e.value.contains).length};
  final best = scores.entries.reduce((a, b) => b.value > a.value ? b : a);
  // Too little to go on: no idea, never a guess.
  if (best.value < 2 || best.value < words.length * 0.12) return 'und';
  return best.key;
}

/// A sheet's mark, to know it again by: nothing of its words can be read back.
String sheetMark(List<String> lines) => sha1.convert(utf8.encode(sheetSample(lines))).toString().substring(0, 16);

/// What a sheet is written in, for saying so: a translation key, 'en', another
/// language's code, or null for no idea.
String? sheetLanguage(List<String> lines) {
  final key = translationLanguageFor(lines);
  if (key != null) return key;
  final lang = detectLanguage(sheetSample(lines), guessLanguage);
  return lang == '' ? null : lang;
}

/// The language a sheet would be translated from, or null when neither engine
/// could take it. Reads the whole sheet (a Japanese song opening on an English
/// title line is still Japanese). Whether Apple can take it on this Mac is
/// [pickTranslationEngine]'s call.
String? translationLanguageFor(List<String> lines, {String Function(String)? detect}) {
  final text = sheetSample(lines);
  final lang = detectLanguage(text, detect ?? guessLanguage);
  if (lang == 'zh') return chineseScript(text);
  final key = lang == 'ru' || lang == 'uk' ? (cyrillicLanguage(text) ?? lang) : lang;
  return isModelKey(key) || appleTranslationKeys.contains(key) ? key : null;
}

/// What Apple's Translation framework says about one language into English.
enum AppleLanguageStatus { installed, supported, unsupported }

/// 'needsInstall': Apple could do it once the language is installed in macOS,
/// and the person has not picked Cascade's model for it. 'none': nothing here
/// can translate it, so there is no button.
enum TranslationEngine { apple, mozilla, needsInstall, none }

/// Which engine translates a sheet. [appleEnabled] is the setting and this Mac
/// being able to use it; [appleStatus] is null whenever Apple is not in play;
/// [hasModel] is Cascade having a model for the language AND being able to run
/// it here; [mozillaChosen] only matters while the language is not installed in
/// macOS, so installing it later switches back to Apple with nothing to undo.
TranslationEngine pickTranslationEngine({required bool appleEnabled, AppleLanguageStatus? appleStatus, required bool hasModel, required bool mozillaChosen}) {
  final fallback = hasModel ? TranslationEngine.mozilla : TranslationEngine.none;
  if (!appleEnabled || appleStatus == null) return fallback;
  if (appleStatus == AppleLanguageStatus.installed) return TranslationEngine.apple;
  if (appleStatus == AppleLanguageStatus.unsupported) return fallback;
  return mozillaChosen && hasModel ? TranslationEngine.mozilla : TranslationEngine.needsInstall;
}

// ── What to translate in each line ────────────────────────────────────────────
// For a non-Latin-script language mixing in English, per line: skip (no
// foreign letters), line (mostly foreign, or foreign in several places: the
// whole line), run (mostly English with one foreign phrase: just that phrase).
// Latin-script languages get the whole line everywhere.

enum PlanMode { skip, line, run }

typedef LinePlan = ({PlanMode mode, String text});

final _foreign = RegExp(
  r'[\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Han}\p{Script=Hangul}\p{Script=Cyrillic}\p{Script=Arabic}\p{Script=Hebrew}\p{Script=Greek}\p{Script=Thai}\p{Script=Devanagari}]',
  unicode: true,
);
final _dense = RegExp(r'[\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Han}\p{Script=Hangul}]', unicode: true);
final _latin = RegExp(r'\p{Script=Latin}', unicode: true);
final _joiner = RegExp(r'[ー々〜・]', unicode: true);
const _nonLatinLangs = {'ja', 'zh', 'ko', 'ru', 'uk', 'be', 'bg', 'sr', 'mk', 'ar', 'fa', 'he', 'el', 'th', 'hi'};

/// Whether [lang] (a key such as 'ja' or 'zh-Hans') is written in a non-Latin script.
bool isNonLatinLanguage(String? lang) => lang != null && lang.length >= 2 && _nonLatinLangs.contains(lang.substring(0, 2).toLowerCase());

/// The foreign phrases in [text]: maximal stretches from a foreign letter (or
/// joiner) to a foreign letter with no Latin letter in them.
List<String> foreignRuns(String text) {
  final chars = [for (final r in text.runes) String.fromCharCode(r)];
  final runs = <String>[];
  var start = -1, last = -1;
  void close() {
    if (start >= 0) runs.add(chars.sublist(start, last + 1).join());
    start = last = -1;
  }

  for (var i = 0; i < chars.length; i++) {
    final c = chars[i];
    if (_foreign.hasMatch(c) || (start >= 0 && _joiner.hasMatch(c))) {
      if (start < 0) start = i;
      last = i;
    } else if (_latin.hasMatch(c)) {
      close();
    }
  }
  close();
  return runs;
}

/// How much of a line is foreign, 0 to 1, a dense-script character weighing two Latin letters.
double foreignShare(String text) {
  var foreign = 0, latin = 0;
  for (final r in text.runes) {
    final c = String.fromCharCode(r);
    if (_foreign.hasMatch(c)) {
      foreign += _dense.hasMatch(c) ? 2 : 1;
    } else if (_latin.hasMatch(c)) {
      latin++;
    }
  }
  return foreign + latin == 0 ? 0 : foreign / (foreign + latin);
}

/// One line's plan; [lang] is the sheet's translation language.
LinePlan planLine(String text, String? lang) {
  final clean = text.trim();
  if (clean.isEmpty) return (mode: PlanMode.skip, text: '');
  if (!isNonLatinLanguage(lang)) return (mode: PlanMode.line, text: clean);
  final runs = foreignRuns(clean);
  if (runs.isEmpty) return (mode: PlanMode.skip, text: '');
  if (runs.length == 1 && foreignShare(clean) < 0.5) return (mode: PlanMode.run, text: runs.single);
  return (mode: PlanMode.line, text: clean);
}

List<LinePlan> planSheet(List<String> lines, String? lang) => [for (final l in lines) planLine(l, lang)];

// ── Latin-script sheets: which words the translator changed ─────────────────
// A Latin-script line is translated whole and compared word by word with the
// original: mostly passed through means English with a foreign phrase or two
// (each changed stretch gets its English under it); mostly changed means the
// line is foreign, shown row by row under the line's rows (splitForRows).

typedef Gloss = ({int from, int to, String text});

enum LatinMode { none, glosses, rows }

typedef LatinView = ({LatinMode mode, List<Gloss> glosses});

typedef WordToken = ({String norm, int start, int end});

final _wordToken = RegExp(r"[\p{L}\p{M}\p{N}]+(?:['’][\p{L}\p{M}\p{N}]*)*", unicode: true);

/// Words with where they are; apostrophes inside a word stay in it.
List<WordToken> wordTokens(String text) => [
  for (final m in _wordToken.allMatches(text)) (norm: m[0]!.toLowerCase().replaceAll('’', "'"), start: m.start, end: m.end),
];

final _ending = RegExp(r"^(?:s|es|d|ed|ing|'s)$");

bool _sameWord(String a, String b) {
  if (a == b) return true;
  final (short, long) = a.length <= b.length ? (a, b) : (b, a);
  return long.startsWith(short) && _ending.hasMatch(long.substring(short.length));
}

/// Matched token index pairs, in order (a longest common subsequence).
List<(int, int)> _matchTokens(List<WordToken> a, List<WordToken> b) {
  final n = a.length, m = b.length;
  final len = List.generate(n + 1, (_) => List.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      len[i][j] = _sameWord(a[i].norm, b[j].norm) ? len[i + 1][j + 1] + 1 : (len[i + 1][j] > len[i][j + 1] ? len[i + 1][j] : len[i][j + 1]);
    }
  }
  final pairs = <(int, int)>[];
  for (var i = 0, j = 0; i < n && j < m;) {
    if (_sameWord(a[i].norm, b[j].norm)) {
      pairs.add((i, j));
      i++;
      j++;
    } else if (len[i + 1][j] >= len[i][j + 1]) {
      i++;
    } else {
      j++;
    }
  }
  return pairs;
}

/// How a Latin-script line and its English relate.
LatinView latinView(String source, String english) {
  const none = (mode: LatinMode.none, glosses: <Gloss>[]);
  final a = wordTokens(source), b = wordTokens(english);
  if (a.isEmpty || b.isEmpty) return none;
  final pairs = _matchTokens(a, b);
  if (pairs.length == a.length) return none;
  if (pairs.length / a.length < 0.5) return (mode: LatinMode.rows, glosses: const []);
  final glosses = <Gloss>[];
  final anchors = [(-1, -1), ...pairs, (a.length, b.length)];
  for (var k = 0; k + 1 < anchors.length; k++) {
    final (i0, j0) = anchors[k];
    final (i1, j1) = anchors[k + 1];
    if (i1 - i0 > 1 && j1 - j0 > 1) {
      glosses.add((from: a[i0 + 1].start, to: a[i1 - 1].end, text: english.substring(b[j0 + 1].start, b[j1 - 1].end)));
    }
  }
  return glosses.isEmpty ? none : (mode: LatinMode.glosses, glosses: glosses);
}

/// [english] cut into one piece per row of the source line, at word breaks,
/// in proportion to each row's share of the line ([shares] sum to 1).
List<String> splitForRows(String english, List<double> shares) {
  final words = english.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (shares.length <= 1 || words.length <= 1) return [words.join(' ')];
  final total = words.fold(-1, (n, w) => n + w.length + 1);
  final out = <String>[];
  var w = 0, used = 0;
  var share = 0.0;
  for (var r = 0; r < shares.length; r++) {
    share += shares[r];
    final goal = r == shares.length - 1 ? double.infinity : share * total;
    final row = <String>[];
    while (w < words.length) {
      final next = used + (used > 0 ? 1 : 0) + words[w].length;
      if (row.isNotEmpty && (next - goal).abs() > (used - goal).abs()) break;
      if (row.isNotEmpty && words.length - w <= shares.length - 1 - r) break;
      row.add(words[w]);
      used = next;
      w++;
    }
    out.add(row.join(' '));
  }
  return out;
}
