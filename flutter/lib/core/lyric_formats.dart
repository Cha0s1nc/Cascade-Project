// The word-timed formats Unison (TTML) and LRCLIB (Lyricsfile) answer in, to
// Cascade's lyric lines. Pure. Ported from desktop/src/core/ttml-lyrics.ts and
// lyricsfile.ts, which say more about each format.
import 'dart:convert';
import 'dart:math';

import 'lyrics.dart';

const _ticksPerSec = 10000000;
const _ticksPerMs = 10000;

const _entities = {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"};
final _entity = RegExp(r'&(#x[0-9a-f]+|#\d+|\w+);', caseSensitive: false);

String _decode(String s) => s.replaceAllMapped(_entity, (m) {
  final name = m[1]!;
  if (!name.startsWith('#')) return _entities[name] ?? m[0]!;
  final code = name[1].toLowerCase() == 'x' ? int.tryParse(name.substring(2), radix: 16) : int.tryParse(name.substring(1));
  return code != null && code > 0 && code <= 0x10ffff ? String.fromCharCode(code) : '';
});

final _unitTime = RegExp(r'^(\d+(?:\.\d+)?)(ms|s)$');
final _clockTime = RegExp(r'^\d+(?::\d+){0,2}(?:\.\d+)?$');

/// A TTML time in ticks: hh:mm:ss.fff, mm:ss.fff, ss.fff, 1.5s or 1500ms.
int? ttmlTicks(String? value) {
  final v = (value ?? '').trim();
  if (_unitTime.firstMatch(v) case final m?) return (double.parse(m[1]!) * (m[2] == 'ms' ? _ticksPerMs : _ticksPerSec)).round();
  if (!_clockTime.hasMatch(v)) return null;
  return (v.split(':').fold(0.0, (sum, part) => sum * 60 + double.parse(part)) * _ticksPerSec).round();
}

final _attribute = RegExp(r'''([\w:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
Map<String, String> _attributes(String tag) => {for (final m in _attribute.allMatches(tag)) m[1]!: _decode(m[2] ?? m[3]!)};

class _Syllable {
  _Syllable(this.start, this.end, this.text, this.ends);
  final int start, end;
  final String text;

  /// The last syllable of its word.
  bool ends;
}

/// A span while it is open: its own text, and whether it only holds others.
class _Span {
  _Span(this.attrs, {required this.background, required this.skip});
  final Map<String, String> attrs;
  final bool background, skip;
  String text = '';
  bool holds = false;
}

class _Line {
  _Line(this.attrs);
  final Map<String, String> attrs;
  final lead = <_Syllable>[], background = <_Syllable>[];
  String text = '';
}

void _endWord(List<_Syllable> list) {
  if (list.isNotEmpty) list.last.ends = true;
}

List<LyricWord> _toWords(List<_Syllable> list) => [
  for (final (i, s) in list.indexed) LyricWord(s.start, s.end, s.text + (s.ends && i < list.length - 1 ? ' ' : '')),
];

final _token = RegExp(r'<!--[\s\S]*?-->|<[^>]*>|[^<]+');
final _tag = RegExp(r'^<(/?)(?:[\w.-]+:)?([\w.-]+)');
final _space = RegExp(r'\s');

/// The lines of a TTML document, or null when it holds none that are timed.
/// Whitespace between two spans ends a word; spans that touch are syllables of one.
List<LyricLine>? parseTtmlLyrics(String ttml) {
  final lines = <LyricLine>[];
  _Line? p;
  var spans = <_Span>[];

  void close(_Line p, _Span span) {
    final list = span.background ? p.background : p.lead;
    if (span.skip) return;
    if (span.holds) return _endWord(list);
    final start = ttmlTicks(span.attrs['begin']), text = span.text.trim();
    if (start == null || text.isEmpty) {
      if (span.text.isNotEmpty) _endWord(list);
      return;
    }
    if (span.text.startsWith(_space)) _endWord(list);
    list.add(_Syllable(start, max(start, ttmlTicks(span.attrs['end']) ?? start), text, span.text.trimRight().length != span.text.length));
  }

  void finish() {
    final line = p;
    p = null;
    spans = [];
    if (line == null) return;
    final agent = line.attrs['ttm:agent'], opposite = agent != null && agent != 'v1' && agent != 'v1000';
    final words = _toWords(line.lead.isNotEmpty ? line.lead : line.background);
    if (words.isNotEmpty) {
      final background = line.lead.isNotEmpty && line.background.isNotEmpty ? _toWords(line.background) : null;
      lines.add(LyricLine(words.first.start, words.last.end, words.map((w) => w.text).join(), words, background: background, opposite: opposite));
      return;
    }
    // Line timing: the text sits in the line itself, with no timed words.
    final start = ttmlTicks(line.attrs['begin']), text = line.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (start != null && text.isNotEmpty) lines.add(LyricLine(start, ttmlTicks(line.attrs['end']), text, null, opposite: opposite));
  }

  for (final m in _token.allMatches(ttml)) {
    final token = m[0]!, line = p, parent = spans.lastOrNull;
    List<_Syllable> listOf(_Span? s) => s?.background == true ? line!.background : line!.lead;
    if (!token.startsWith('<')) {
      if (line == null) continue;
      final text = _decode(token);
      if (parent == null) {
        line.text += text;
      } else if (!parent.holds) {
        parent.text += text;
      }
      if ((parent == null || parent.holds) && text.contains(_space)) _endWord(listOf(parent));
      continue;
    }
    final tag = _tag.firstMatch(token);
    if (tag == null) continue;
    final closing = tag[1]!.isNotEmpty, name = tag[2]!;
    if (name == 'p') {
      finish();
      if (!closing && !token.endsWith('/>')) p = _Line(_attributes(token));
    } else if (name == 'span' && line != null) {
      if (closing) {
        if (spans.isNotEmpty) close(line, spans.removeLast());
        continue;
      }
      if (token.endsWith('/>')) continue;
      if (parent != null) {
        parent.holds = true;
        if (parent.text.contains(_space)) _endWord(listOf(parent));
      }
      final attrs = _attributes(token), role = attrs['ttm:role'];
      // Any other role is a translation or romanization riding along: not sung.
      spans.add(_Span(attrs, background: role == 'x-bg' || parent?.background == true, skip: (role != null && role != 'x-bg') || parent?.skip == true));
    }
  }
  finish();
  return lines.isEmpty ? null : _byStart(lines);
}

/// Sorted by start, keeping the order of lines that start together (List.sort does not).
List<LyricLine> _byStart(List<LyricLine> lines) {
  final order = [for (final (i, l) in lines.indexed) (i, l)]
    ..sort((a, b) {
      final c = a.$2.start!.compareTo(b.$2.start!);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
  return [for (final (_, l) in order) l];
}

final _quoted = RegExp(r"^'(?:[^']|'')*'$");
final _notPlain = RegExp(r'^[|>&*!%@`\[{]');
final _topKey = RegExp(r'^([\w-]+):(.*)$');
final _key = RegExp(r'^([\w-]+):(?:\s(.*))?$');
final _number = RegExp(r'^\d+(\.\d+)?$');

/// A one-line YAML scalar, or null for one this does not read.
String? _scalar(String raw) {
  final v = raw.trim();
  if (v.startsWith("'")) return _quoted.hasMatch(v) && v.length > 1 ? v.substring(1, v.length - 1).replaceAll("''", "'") : null;
  if (v.startsWith('"')) {
    try {
      return '${jsonDecode(v)}';
    } catch (_) {
      return null;
    }
  }
  return _notPlain.hasMatch(v) ? null : v;
}

typedef _Entry = ({Map<String, String> entry, List<Map<String, String>> words});

({String version, List<_Entry> lines})? _readLyricsfile(String yaml) {
  var version = '', section = '', dash = -1;
  final lines = <_Entry>[];
  Map<String, String>? at;
  for (final raw in const LineSplitter().convert(yaml)) {
    var content = raw.trimLeft();
    if (content.isEmpty || content.startsWith('#')) continue;
    final indent = raw.length - content.length, item = content.startsWith('- ');
    if (indent == 0 && !content.startsWith('-')) {
      final m = _topKey.firstMatch(content);
      section = m?[1] ?? '';
      if (section == 'version') version = _scalar(m![2]!) ?? '';
      continue;
    }
    if (section != 'lines') continue;
    if (item) {
      if (dash < 0) dash = indent;
      at = {};
      if (indent == dash) {
        lines.add((entry: at, words: []));
      } else if (lines.isNotEmpty) {
        lines.last.words.add(at);
      }
      content = content.substring(2).trimLeft();
    }
    final m = _key.firstMatch(content);
    if (m == null || at == null) return null;
    // Back out of the words, a line's own later keys belong to the line.
    if (lines.isNotEmpty && indent <= dash + 2 && !item) at = lines.last.entry;
    final value = _scalar(m[2] ?? '');
    if (value == null) {
      if (m[1] == 'text') return null;
      continue;
    }
    at[m[1]!] = value;
  }
  return (version: version, lines: lines);
}

/// How far a line's words may sit from its own line time before they are taken as misplaced (2 s).
const _maxDriftTicks = 2000 * _ticksPerMs;

/// The word-timed lines of LRCLIB's `lyricsfile` (Lyricsfile 1.0, a small YAML
/// document), or null when it has no usable word times. [synced] is the same
/// record's `syncedLyrics`, parsed.
///
/// LRCLIB's word times look machine-made (they fall on a 20 ms grid) and go
/// wrong in patches: a whole chorus of ad-libs landing on one instant. A line
/// like that loses its words and keeps its line time, from [synced] where the
/// two sheets have the same lines. With less than half the lines left, the
/// sheet is not word-timed at all.
///
/// A word's end is its own when the file gives one, else the next word's start.
List<LyricLine>? parseLyricsfile(String yaml, [List<LyricLine> synced = const []]) {
  final doc = _readLyricsfile(yaml);
  if (doc == null || doc.version != '1.0') return null;
  int? ticks(String? v) => v != null && _number.hasMatch(v) ? (double.parse(v) * _ticksPerMs).round() : null;
  final entries = [
    for (final l in doc.lines)
      if (ticks(l.entry['start_ms']) != null && (l.entry['text'] ?? '').trim().isNotEmpty) l,
  ];
  final paired = synced.length == entries.length && entries.indexed.every((e) => e.$2.entry['text']!.trim() == synced[e.$1].text.trim());
  var timed = 0;
  final out = <LyricLine>[];
  for (final (i, l) in entries.indexed) {
    final end = ticks(l.entry['end_ms']), text = l.entry['text']!.trim();
    final next = i + 1 < entries.length ? ticks(entries[i + 1].entry['start_ms']) : null;
    final lineStart = paired ? synced[i].start! : ticks(l.entry['start_ms'])!;
    final words = [
      for (final w in l.words)
        if ((w['text'] ?? '').trim().isNotEmpty) (start: ticks(w['start_ms']), end: ticks(w['end_ms']), text: w['text']!),
    ];
    bool broken() {
      if (words.isEmpty || words.any((w) => w.start == null)) return true;
      for (var k = 1; k < words.length; k++) {
        if (words[k].start! < words[k - 1].start!) return true;
      }
      return (words.length > 2 && words.map((w) => w.start).toSet().length <= words.length / 2) || (words.first.start! - lineStart).abs() > _maxDriftTicks;
    }

    if (broken()) {
      out.add(LyricLine(lineStart, paired ? synced[i].end : null, text, null));
      continue;
    }
    // Words written without their spaces: put them back where the line has them.
    final spaced = words.map((w) => w.text).join().trim() != text && words.map((w) => w.text.trim()).join(' ') == text;
    timed++;
    final made = [
      for (final (k, w) in words.indexed)
        LyricWord(w.start!, switch (w.end ?? (k + 1 < words.length ? words[k + 1].start : null) ?? end ?? next) {
          final stop? => max(stop, w.start!),
          null => null,
        }, spaced && k < words.length - 1 ? '${w.text.trim()} ' : w.text),
    ];
    out.add(LyricLine(made.first.start, end, text, made));
  }
  return timed > 0 && timed * 2 >= out.length ? _byStart(out) : null;
}
