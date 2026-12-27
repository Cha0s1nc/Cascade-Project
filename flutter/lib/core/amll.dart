// AMLL's lyric database (github.com/amll-dev/amll-ttml-db): word-timed TTML made
// by its community. Cascade Server finds the song in it and passes the file on,
// when its admin turned that on (server AmllPick.cs). Pure.
import 'lyric_formats.dart';
import 'lyrics.dart';
import 'spicy_lyrics.dart' show SpicyCredit;

const amllSource = 'AMLL';

final _file = RegExp(r'^[\w,-]+\.ttml$');
final _login = RegExp(r'^[A-Za-z0-9-]{1,39}$');

/// How far past the end of the song a sheet may run (1.5 s).
const _endToleranceTicks = 15000000;

/// The plugin's `amll` answer as lines, credited to AMLL and the submitter.
/// Null when only the lines are timed, or it runs past the song.
({List<LyricLine> lines, SpicyCredit credit, bool held})? parseAmll(Object? json, int seconds) {
  if (json case {'file': String file, 'ttml': String ttml} when _file.hasMatch(file)) {
    final lines = parseTtmlLyrics(ttml), by = json['by'];
    if (lines == null || !lines.any((l) => l.words?.isNotEmpty ?? false)) return null;
    if (seconds > 0 && lines.last.start! > seconds * 10000000 + _endToleranceTicks) return null;
    return (
      lines: lines,
      held: hasRealWordEnds(lines),
      credit: (
        provider: 'Lyrics from AMLL',
        url: 'https://github.com/amll-dev/amll-ttml-db/blob/main/raw-lyrics/$file',
        uploader: by is String && _login.hasMatch(by) ? (name: by, url: 'https://github.com/$by') : null,
        maker: null,
      ),
    );
  }
  return null;
}
