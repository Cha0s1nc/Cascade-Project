// Local mode's lyrics: the song's own file answers where Jellyfin's would, a
// synced one ahead of the web, and no server plugin is ever asked.
import 'package:cascade/core/data.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _song = Song('Song', 'Artist', 'Album', 2020, 200, inRainbows, id: 's1');

void main() {
  ({LyricsFetcher f, List<Uri> asked}) fetcher(({String text, bool synced})? own) {
    final asked = <Uri>[];
    final client = MockClient((req) async {
      asked.add(req.url);
      return http.Response('', 404);
    });
    final jf = Jellyfin('local://library', 'local', token: 'local');
    return (f: LyricsFetcher(jf, client: client, local: (_) async => own)..serverOnly = true, asked: asked);
  }

  test("the song's own .lrc wins without asking the web", () async {
    final t = fetcher((text: '[00:01.00]Composed by: Someone\n[00:01.00]Hello\n[00:03.00]World', synced: true));
    final l = await t.f.fetch(_song);
    expect(l?.lines.map((x) => x.text), ['Hello', 'World'], reason: 'credits dropped, as from any source');
    expect(l?.source, 'Your file');
    expect(t.asked, isEmpty, reason: 'its own file comes first, and there is no server');
  });

  test('plain lyrics from the tags still let the web answer first', () async {
    final t = fetcher((text: 'Line one\n\nLine two', synced: false));
    expect((await t.f.fetch(_song))?.source, 'Your file (plain)', reason: 'the web had nothing');
    expect(t.asked.map((u) => u.host).toSet(), {'unison.betterlyrics.org', 'kara.moe', 'lyrics.kugou.com', 'lrclib.net'}, reason: 'never the server: there is none');
  });

  test('plain lyrics from the tags, and the slot forced', () async {
    final t = fetcher((text: 'Line one\n\nLine two', synced: false));
    expect((await t.f.fetch(_song, forced: 'Jellyfin'))?.lines.map((x) => x.text), ['Line one', 'Line two']);
    expect((await t.f.fetch(_song, forced: 'Jellyfin'))?.source, 'Your file (plain)');
    expect(await fetcher(null).f.fetch(_song), isNull);
  });
}
