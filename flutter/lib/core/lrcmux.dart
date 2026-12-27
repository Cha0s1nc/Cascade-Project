// lrcmux (lrcmux.dev): one free, open source API in front of several lyrics
// services, no key. Asked for Deezer's word times only, so it can be said
// plainly whose lyrics they are. Pure; lyrics_fetch.dart does the asking.
import 'dart:math';

import 'lyric_match.dart' show LyricMatch, isIsrc, secondsOf, timingOf;
import 'lyric_sources.dart' show sameSong;
import 'lyrics.dart';
import 'spicy_lyrics.dart' show SpicyCredit;

/// Off until the person turns it on (settings.dart lrcmuxLyrics): the lyrics
/// are Deezer's, and lrcmux passes them on without its okay.
const lrcmuxSource = 'lrcmux';

/// Under its limit of 60 requests a minute.
const lrcmuxSpacing = Duration(milliseconds: 1100);

/// `strict`: a miss rather than another service's or line-timed lyrics.
Uri lrcmuxUrl(String title, String artist, String album, int seconds) => Uri.https('api.lrcmux.dev', '/get', {
  'title': title,
  'artist': artist,
  if (album.isNotEmpty) 'album': album,
  if (seconds > 0) 'duration': '$seconds',
  'sources': 'deezer',
  'level': 'word',
  'strict': 'true',
  'format': 'json',
});

/// How far the found track's length may be from the song's (2 s).
const _maxDiffSec = 2;

const _ticksPerMs = 10000;

/// A word shorter than this was not sung that fast: its end is only a mark (80 ms).
const _shortestWord = 80 * _ticksPerMs;

/// How long such a word is taken to last at most when the next one is far off (0.5 s).
const _markedWord = 500 * _ticksPerMs;

/// What an answer found, for picking it by hand, or null for a miss. The id is
/// the lookup that finds it again: its ISRC, or its own names and length.
LyricMatch? lrcmuxMatch(Object? json) {
  final t = json is Map && json['track'] is Map ? json['track'] as Map : const {};
  final title = '${t['title'] ?? ''}', artist = '${t['artist'] ?? ''}', seconds = secondsOf(t['duration']);
  final found = parseLrcmux(json, title, artist, seconds?.round() ?? 0);
  if (found == null) return null;
  return LyricMatch(
    pick: (
      source: lrcmuxSource,
      id: Uri(
        queryParameters: {
          'title': title,
          'artist': artist,
          if (isIsrc(t['isrc'])) 'isrc': '${t['isrc']}',
          if (seconds != null) 'duration': '${seconds.round()}',
        },
      ).query,
    ),
    title: title,
    artist: artist,
    album: t['album'] is String ? t['album'] as String : null,
    seconds: seconds,
    lines: found.lines,
    timing: timingOf(found.lines),
    held: found.held,
  );
}

/// The lookup in a pick's id.
Uri? lrcmuxPickUrl(String id) {
  final Map<String, String> q;
  try {
    q = Uri.splitQueryString(id);
  } catch (_) {
    return null;
  }
  if ((q['title'] ?? '').isEmpty || (q['artist'] ?? '').isEmpty) return null;
  final url = lrcmuxUrl(q['title']!, q['artist']!, '', int.tryParse(q['duration'] ?? '') ?? 0);
  return url.replace(queryParameters: {...url.queryParameters, if (isIsrc(q['isrc'])) 'isrc': q['isrc']!});
}

/// An answer's lines and credit, or null when it is not Deezer's word times
/// for this song. Some of Deezer's words end 12 ms after they start; left
/// alone, the hole after one would pass for a pause and turn the swells on
/// ([hasRealWordEnds]), so those run up to the next word.
({List<LyricLine> lines, SpicyCredit credit, bool held})? parseLrcmux(Object? json, String title, String artist, int seconds) {
  if (json case {'track': Map track, 'meta': {'level': 'word', 'source': {'id': 'deezer'}}, 'lines': List found}) {
    final length = track['duration'];
    if (!sameSong(title, artist, '${track['title'] ?? ''}', '${track['artist'] ?? ''}')) return null;
    if (seconds > 0 && length is num && length > 0 && (length - seconds).abs() > _maxDiffSec) return null;
    final lines = [
      for (final l in found)
        if (l case {'words': List words}) ?_line(l, words),
    ];
    if (!lines.any((l) => l.words != null) || (seconds > 0 && lines.last.start! > (seconds + _maxDiffSec) * 1000 * _ticksPerMs)) return null;
    return (
      lines: lines,
      held: hasRealWordEnds(lines),
      credit: (provider: 'Lyrics from Deezer, through lrcmux', url: 'https://lrcmux.dev', uploader: null, maker: null),
    );
  }
  return null;
}

/// One line. Words out of order leave it its line time only.
LyricLine? _line(Map line, List raw) {
  final words = [
    for (final w in raw)
      if (w case {'text': String text, 'start': num start, 'end': num end} when text.trim().isNotEmpty)
        LyricWord((start * _ticksPerMs).round(), (end * _ticksPerMs).round(), text.trim()),
  ];
  if (words.isEmpty) return null;
  for (final (i, w) in words.indexed) {
    final next = i + 1 < words.length ? words[i + 1].start : null;
    if (next != null && next < w.start) return LyricLine(words.first.start, null, '${line['text'] ?? words.map((w) => w.text).join(' ')}'.trim(), null);
    if (w.end! - w.start < _shortestWord) w.end = w.start + _markedWord;
    if (next != null) {
      w.end = max(w.start, min(w.end!, next));
      w.text += ' ';
    }
  }
  return LyricLine(words.first.start, words.last.end, words.map((w) => w.text).join(), words);
}
