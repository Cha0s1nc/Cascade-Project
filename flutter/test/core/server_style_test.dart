// Ported from desktop/test/server-style.test.ts.
import 'dart:io';

import 'package:cascade/core/lyric_style.dart';
import 'package:cascade/core/server_style.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/tuning_defaults.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final tuning = LyricStyleTuning(TuningDefaults(File('../shared/tuning-defaults.json').readAsStringSync()));

const preset = {
  'format': 'cascade-preset', 'version': 1, 'name': 'House',
  'theme': {'mode': 'light', 'gradStart': '#111111', 'gradEnd': '#222222', 'albumArt': true, 'bgDim': 0.5, 'bgBlend': false, 'font': {'preset': 'serif', 'custom': ''}},
  'lyrics': {'style': {'pastBlur': 3}, 'lyricScale': 1.2},
};
const ThemeLook mine = (gradStart: '#aaaaaa', gradEnd: '#bbbbbb', albumArt: false, bgDim: 0.16, bgBlend: true, lyricScale: 1.0);
const LookSet none = (colors: false, bgDim: false, bgBlend: false, lyricScale: false);
const LookSet all = (colors: true, bgDim: true, bgBlend: true, lyricScale: true);

ServerStyle parse(Map raw) => parseServerStyle(raw, tuning);

void main() {
  test('anything unexpected from the server reads as off', () {
    for (final raw in <Object?>[null, 'x', {}, {'mode': 'off', 'preset': preset}, {'mode': 'default'}, {'mode': 'enforced', 'preset': {'format': 'nope'}}]) {
      expect(parseServerStyle(raw, tuning).mode, 'off', reason: '$raw');
    }
  });

  test('enforce flags count only in enforced mode', () {
    expect(serverStylePart(parse({'mode': 'default', 'enforce': {'theme': true, 'lyrics': true}, 'preset': preset}), 'theme'), 'fill');
    final e = parse({'mode': 'enforced', 'enforce': {'theme': true, 'lyrics': false}, 'preset': preset});
    expect(serverStylePart(e, 'theme'), 'force');
    expect(serverStylePart(e, 'lyrics'), 'fill');
  });

  test('default fills only what the person never set', () {
    final s = parse({'mode': 'default', 'preset': preset});
    expect(layeredLyricChanges({'pastBlur': 1, 'lineGap': 9}, s), {'pastBlur': 1, 'lineGap': 9});
    expect(layeredLyricChanges(null, s), {'pastBlur': 3});
    final fresh = layeredLook(mine, none, s);
    expect((fresh.gradStart, fresh.bgDim, fresh.lyricScale), ('#111111', 0.5, 1.2));
    expect(layeredLook(mine, all, s), mine);
  });

  test("enforced puts the server look over the person's own", () {
    final s = parse({'mode': 'enforced', 'enforce': {'theme': true, 'lyrics': true}, 'preset': preset});
    expect(layeredLyricChanges({'pastBlur': 1, 'lineGap': 9}, s), {'pastBlur': 3});
    final look = layeredLook(mine, all, s);
    expect((look.gradEnd, look.albumArt, look.bgBlend, look.lyricScale), ('#222222', true, false, 1.2));
  });

  test('off leaves everything as the person has it', () {
    expect(layeredLook(mine, none, serverStyleOff), mine);
    expect(layeredLyricChanges({'lineGap': 9}, serverStyleOff), {'lineGap': 9});
  });

  test("a value that only shows the server look through is not saved as the person's own", () {
    expect(ownValue('#111111', '#111111', null, true), isNull);
    expect(ownValue('#111111', '#111111', '#abcdef', true), '#abcdef');
    expect(ownValue('#999999', '#111111', '#abcdef', true), '#999999');
    expect(ownValue('#111111', '#111111', '#abcdef', false), '#111111');
  });

  test('tuning values fill one by one', () {
    final look = layeredLook(mine, (colors: true, bgDim: true, bgBlend: false, lyricScale: false), parse({'mode': 'default', 'preset': preset}));
    expect((look.bgDim, look.bgBlend, look.lyricScale), (0.16, false, 1.2));
  });

  test('the settings draw with the server look and never save it', () async {
    SharedPreferences.setMockInitialValues({});
    final s = await Settings.load();
    s.setLyricStyle({'pastBlur': 1});
    s.setServerStyle(parse({'mode': 'default', 'preset': preset}));
    expect((s.shownLyricStyle['pastBlur'], s.shownLyricScale), (1.0, 1.2), reason: 'offered: theirs where set, the server where not');
    s.setLyricScale(0.9);
    expect(s.shownLyricScale, 0.9);
    s.setServerStyle(parse({'mode': 'enforced', 'enforce': {'lyrics': true}, 'preset': preset}));
    expect((s.shownLyricStyle['pastBlur'], s.shownLyricScale), (3.0, 1.2), reason: 'enforced: the server over theirs');
    expect((s.lyricStyle['pastBlur'], s.lyricStyle.length, s.lyricScale), (1.0, 1, 0.9), reason: 'their own stays underneath');
    s.setServerStyle(serverStyleOff);
    expect((s.shownLyricStyle['pastBlur'], s.shownLyricScale), (1.0, 0.9));
  });
}
