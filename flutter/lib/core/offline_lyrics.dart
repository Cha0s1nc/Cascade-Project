// Lyrics for downloaded songs: found the way playback finds them and kept in
// the downloads catalog, so they show in Offline Mode. SpicyLyrics' and Unison's may only
// be kept so long (offline_index.dart spicyLyricsDays); past that they stop
// showing, and are asked for again or dropped.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/downloads.dart';
import 'package:cascade/core/log.dart';
import 'package:cascade/core/lyrics.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/offline_index.dart';

/// The lyrics saved with [id], as a fetch would have given them.
Lyrics? savedLyrics(OfflineIndex index, String id, DateTime now) {
  final l = lyricsOf(index, id, now);
  if (l == null) return null;
  // The catalog has no untimed lines (the desktop app writes 0), so they are
  // marked for the whole sheet instead.
  final lines = l.synced ? l.lines : [for (final x in l.lines) LyricLine(null, null, x.text, null)];
  return Lyrics(lines, lyricsSourceLabel(l), credit: l.credit, held: l.held ?? l.source == 'spicy');
}

/// Put [found] in the catalog, without writing it to disk. False when [id]
/// is no download.
bool storeLyrics(OfflineIndex index, String id, Lyrics found, DateTime now) {
  if (!index.tracks.containsKey(id) || found.lines.isEmpty) return false;
  setLyrics(
    index,
    id,
    now,
    source: lyricsSourceKey(found.source, found.credit != null),
    synced: found.synced,
    lines: found.synced ? found.lines : [for (final l in found.lines) LyricLine(0, null, l.text, null)],
    credit: found.credit,
    held: found.held,
  );
  return true;
}

Timer? _save;

/// Lyrics found while playing or looking ahead: kept if the song is
/// downloaded, so an edit made on the server reaches the saved copy too.
void keepLyrics(Downloads d, String id, Lyrics found) {
  if (!storeLyrics(d.index, id, found, DateTime.now())) return;
  // Written once things settle: the catalog is one file, and a big one.
  _save?.cancel();
  _save = Timer(const Duration(seconds: 5), () => d.save().ignore());
}

class OfflineLyricsFill {
  OfflineLyricsFill(this.downloads);
  final Downloads downloads;

  /// How long a song nobody had lyrics for is left alone.
  static const askAgain = Duration(days: 7);

  bool _busy = false;

  File get _askedFile => File('${downloads.path}/lyrics-asked.json');

  /// Fills in what is missing or expired, two songs at a time, stopping when
  /// the server goes away or the account changes. [find] is the lookup, and
  /// [unsure] whether it found nothing only because a source did not answer.
  Future<void> run(
    Future<Lyrics?> Function(Song s) find, {
    required Song Function(Map<String, dynamic>) song,
    required bool Function() offline,
    bool Function(String id)? unsure,
  }) async {
    if (_busy || offline()) return;
    _busy = true;
    final index = downloads.index, file = _askedFile, now = DateTime.now();
    bool stop() => offline() || !identical(downloads.index, index);
    try {
      final asked = <String, int>{};
      try {
        (jsonDecode(await file.readAsString()) as Map).forEach((k, v) => v is int ? asked['$k'] = v : null);
      } catch (_) {}
      asked.removeWhere((id, at) => !index.tracks.containsKey(id) || now.millisecondsSinceEpoch - at > askAgain.inMilliseconds);
      final todo = [
        for (final e in index.tracks.entries)
          if (e.value.file != null && !isVideoItem(e.value.item) && lyricsOf(index, e.key, now) == null && !asked.containsKey(e.key)) e.key,
      ];
      if (todo.isEmpty || stop()) return;
      var since = 0;
      Future<void> worker() async {
        while (todo.isNotEmpty && !stop()) {
          final id = todo.removeAt(0), item = index.tracks[id]?.item;
          if (item == null) continue;
          final found = await find(song(item)).catchError((Object _) => null);
          if (stop()) return;
          if (found == null || !storeLyrics(index, id, found, DateTime.now())) {
            // An expired copy goes: it may not be kept any longer.
            dropLyrics(index, id);
            if (!(unsure?.call(id) ?? false)) asked[id] = DateTime.now().millisecondsSinceEpoch;
          }
          if (++since % 25 == 0) await downloads.save();
        }
      }

      await Future.wait([worker(), worker()]);
      if (!identical(downloads.index, index)) return;
      await downloads.save();
      await file.writeAsString(jsonEncode(asked));
    } catch (e) {
      log('offline lyrics: $e');
    } finally {
      _busy = false;
    }
  }
}
