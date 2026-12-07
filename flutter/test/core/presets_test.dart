// Ported from desktop/test/presets.test.ts, against the same
// shared/tuning-defaults.json, so a preset reads the same in both apps.
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/lyric_style.dart';
import 'package:cascade/core/presets.dart';
import 'package:cascade/core/tuning_defaults.dart';
import 'package:flutter_test/flutter_test.dart';

final tuning = LyricStyleTuning(TuningDefaults(File('../shared/tuning-defaults.json').readAsStringSync()));

const theme = {
  'mode': 'light', 'gradStart': '#F97316', 'gradEnd': '#ec4899', 'albumArt': true,
  'bgDim': 0.4, 'bgBlend': false, 'font': {'preset': 'custom', 'custom': 'Inter'},
};
const lyrics = {'style': {'pastBlur': 1.5, 'currentLinePosition': 0.12}, 'lyricScale': 1.2};

void main() {
  test('a preset survives export and import unchanged', () {
    final built = buildPreset(name: 'Sunset', theme: theme, lyrics: lyrics, tuning: tuning);
    final parsed = parsePreset(serializePreset(built), tuning);
    expect(parsed.error, isNull);
    expect(jsonEncode(parsed.preset!.toJson()), jsonEncode(built.toJson()));
    expect(built.theme!.gradStart, '#f97316');
    expect((built.theme!.fontPreset, built.theme!.fontCustom), ('custom', 'Inter'));
    expect(built.lyrics!.style, {'pastBlur': 1.5, 'currentLinePosition': 0.12});
    expect(built.lyrics!.lyricScale, 1.2);
  });

  test('a lyrics-only or theme-only preset carries only that part', () {
    final l = parsePreset(serializePreset(buildPreset(name: 'L', lyrics: lyrics, tuning: tuning)), tuning).preset!;
    expect((l.theme, l.lyrics != null), (null, true));
    final t = parsePreset(serializePreset(buildPreset(name: 'T', theme: theme, tuning: tuning)), tuning).preset!;
    expect((t.lyrics, t.theme != null), (null, true));
  });

  test('bad values take the shipped default', () {
    final r = parsePreset(
      jsonEncode({
        'format': 'cascade-preset', 'version': 1, 'name': 'Bad',
        'theme': {
          'mode': 'neon', 'gradStart': 'red; background: url(x)', 'gradEnd': '#12345', 'albumArt': 'yes',
          'bgDim': 'NaN', 'bgBlend': 'no', 'font': {'preset': 'custom', 'custom': 'Evil"; } body { x'},
        },
        'lyrics': {'style': {'pastBlur': 9999, 'lineGap': 'wide', 'notAKnob': 3}, 'lyricScale': 'huge'},
      }),
      tuning,
    );
    final t = r.preset!.theme!;
    expect(t.mode, 'dark');
    expect((t.gradStart, t.gradEnd), (presetDefaultGradient.start, presetDefaultGradient.end));
    expect(t.albumArt, false);
    expect(t.bgDim, desktopBgDimDefault);
    expect(t.bgBlend, true);
    expect(t.fontCustom, 'Evil  body  x');
    expect(r.preset!.lyrics!.style, {'pastBlur': tuning.knob('pastBlur')!.max});
    expect(r.preset!.lyrics!.lyricScale, lyricScaleDefault);
  });

  test('out-of-range numbers are clamped, not dropped', () {
    final r = parsePreset(jsonEncode({'format': 'cascade-preset', 'version': 1, 'lyrics': {'lyricScale': 99}}), tuning);
    expect(r.preset!.lyrics!.lyricScale, lyricScaleMax);
  });

  test('an unknown font preset falls back to System', () {
    final r = parsePreset(jsonEncode({'format': 'cascade-preset', 'version': 1, 'theme': {'font': {'preset': 'comic', 'custom': 'x'}}}), tuning);
    expect((r.preset!.theme!.fontPreset, r.preset!.theme!.fontCustom), ('system', ''));
  });

  test('anything that is not a preset is refused with a reason', () {
    final cases = <Object?>[
      '', '   ', 42, null, 'not json', '[]', '{}',
      jsonEncode({'format': 'something-else', 'version': 1, 'theme': {}}),
      jsonEncode({'format': 'cascade-preset', 'theme': {}}),
      jsonEncode({'format': 'cascade-preset', 'version': 1.5, 'theme': {}}),
      jsonEncode({'format': 'cascade-preset', 'version': 1}),
      jsonEncode({'format': 'cascade-preset', 'version': 1, 'theme': 'dark'}),
    ];
    for (final c in cases) {
      final r = parsePreset(c, tuning);
      expect(r.preset, isNull, reason: 'accepted $c');
      expect(r.error, isNotEmpty);
    }
  });

  test('a preset from a newer Cascade says to update', () {
    expect(parsePreset(jsonEncode({'format': 'cascade-preset', 'version': 2, 'theme': {}}), tuning).error, contains('newer Cascade'));
  });

  test('oversized input is refused before it is parsed', () {
    expect(parsePreset('${' ' * (presetMaxBytes + 1)}{}', tuning).error, contains('too large'));
  });

  test('names are cleaned, and file names are safe', () {
    final r = parsePreset(jsonEncode({'format': 'cascade-preset', 'version': 1, 'name': '  My\u0007 look  ', 'theme': {}}), tuning);
    expect(r.preset!.name, 'My look');
    expect(buildPreset(name: 42, theme: {}, tuning: tuning).name, 'Untitled');
    expect(presetFileName('a/b:c*?'), 'a-b-c-.cascadepreset');
    expect(presetFileName('...'), 'Cascade preset.cascadepreset');
  });

  test('a preset the desktop wrote reads here', () {
    // The desktop's export of the same input (key order aside).
    const desktop = '{"format":"cascade-preset","version":1,"name":"Sunset","theme":{"mode":"light","gradStart":"#f97316","gradEnd":"#ec4899","albumArt":true,"bgDim":0.4,"bgBlend":false,"font":{"preset":"custom","custom":"Inter"}},"lyrics":{"style":{"pastBlur":1.5,"currentLinePosition":0.12},"lyricScale":1.2}}';
    expect(jsonDecode(jsonEncode(parsePreset(desktop, tuning).preset!.toJson())), jsonDecode(desktop));
  });
}
