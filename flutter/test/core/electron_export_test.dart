import 'package:cascade/core/electron_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('switching back keeps the desktop file\'s own types and keys', () async {
    SharedPreferences.setMockInitialValues({
      'crossfadeEnabled': true,
      'volume': 0.4,
      'libraryIds': ['a', 'b'],
      'repeatMode': 'all',
      'server': 'https://jf.example',
      'token': 'tok',
      'userId': 'u1',
      'userName': 'me',
      'deviceId': 'd1',
      'shuffle': true,
    });
    final p = await SharedPreferences.getInstance();
    final config = {'crossfadeEnabled': 'false', 'volume': 1.0, 'libraryIds': '["x"]', 'theme': {'mode': 'dark'}, 'windowState': 1};
    final out = electronExport(p, config);
    expect(out['crossfadeEnabled'], 'true'); // the desktop kept it as a string
    expect(out['volume'], 0.4);
    expect(out['libraryIds'], '["a","b"]'); // and this as JSON text
    expect(out.containsKey('repeatMode'), isFalse); // not in the file: the desktop's default stays
    expect(out.containsKey('shuffle'), isFalse);
    expect(out['theme'], {'mode': 'dark'});
    expect(out['windowState'], 1);
    expect([out['serverUrl'], out['token'], out['userId'], out['username'], out['deviceId']], ['https://jf.example', 'tok', 'u1', 'me', 'd1']);
  });

  test("Local mode's keys go back even when the desktop file never had them", () async {
    SharedPreferences.setMockInitialValues({
      'libraryMode': 'local',
      'localLibraryRoots': ['/Users/me/Music'],
      'localSingleLibraryMode': false,
      'localLastQueue': '{"ids":[]}',
      'repeatMode': 'all',
    });
    final out = electronExport(await SharedPreferences.getInstance(), {'localLibraryIds': '["x"]'});
    expect(out['libraryMode'], 'local');
    expect(out['localLibraryRoots'], ['/Users/me/Music']);
    expect(out['localSingleLibraryMode'], false);
    expect(out['localLastQueue'], '{"ids":[]}');
    expect(out['localLibraryIds'], '["x"]', reason: 'not set here: the desktop keeps its own');
    expect(out.containsKey('repeatMode'), isFalse, reason: 'the rest still only where the desktop file has it');
  });

  test("2.5's lyric look and translation switches go back even when the desktop never stored them", () async {
    SharedPreferences.setMockInitialValues({
      'lyricStyle': '{"pastBlur":2}',
      'lyricsTranslationEnabled': false,
      'lyricsTranslateOn': true,
      'appleTranslationEnabled': false,
      'appleTranslationMozillaChosen': ['ja'],
    });
    final out = electronExport(await SharedPreferences.getInstance(), {}, lyricRevision: 3);
    expect(out['lyricStyle'], '{"pastBlur":2}', reason: 'JSON text, as the desktop keeps it');
    // Real booleans: the desktop compares them with ===.
    expect([out['lyricsTranslationEnabled'], out['lyricsTranslateOn'], out['appleTranslationEnabled']], [false, true, false]);
    expect(out['appleTranslationMozillaChosen'], ['ja']);
    expect(out['lyricStyleDefaultsSeen'], 3, reason: 'the knobs were set against these defaults, so the desktop does not ask');
  });

  test('the SpicyLyrics key goes back only when the desktop has none', () async {
    SharedPreferences.setMockInitialValues({});
    final p = await SharedPreferences.getInstance();
    expect(electronExport(p, {}, spicyKey: ' sl_sk_abcdefgh123 ')['spicyLyricsKey'], 'sl_sk_abcdefgh123');
    expect(electronExport(p, {'spicyLyricsKey': 'sl_sk_theirs1234'}, spicyKey: 'sl_sk_abcdefgh123')['spicyLyricsKey'], 'sl_sk_theirs1234');
    expect(electronExport(p, {}).containsKey('spicyLyricsKey'), isFalse);
    expect(electronExport(p, {}, lyricRevision: 3).containsKey('lyricStyleDefaultsSeen'), isFalse, reason: 'no look set here: the desktop keeps its own');
  });
  test('setup done here tells the desktop app it was done, only when it has no word of its own (T104)', () async {
    SharedPreferences.setMockInitialValues({firstRunSeenKey: firstRunRevision});
    final p = await SharedPreferences.getInstance();
    expect(electronExport(p, {})['firstRunWizardSeen'], true);
    final kept = electronExport(p, {'wizardSeenRevision': 5});
    expect(kept['wizardSeenRevision'], 5);
    expect(kept.containsKey('firstRunWizardSeen'), isFalse);
    expect(electronExport(p, {'firstRunWizardSeen': false})['firstRunWizardSeen'], false, reason: 'its own answer stands');

    SharedPreferences.setMockInitialValues({});
    expect(electronExport(await SharedPreferences.getInstance(), {}).containsKey('firstRunWizardSeen'), isFalse, reason: 'not seen here either');
  });
}
