// Shareable looks, a port of desktop/src/core/presets.ts: the desktop's
// `cascade-preset` format, version 1, so a preset copied in either app pastes
// into the other. A preset is untrusted (it comes from someone else's
// computer): every value goes through the clamp its setting uses, and a
// missing or wrong value takes the shipped default, so applying one always
// lands on one known look.
//
// The theme part is the desktop's (mode, gradient, album-art accent,
// background dim and blend, font); this app has the mode and the font of it.
// The lyrics part (the knob changes and the text size) applies as it is.
import 'dart:convert';

import 'font.dart';
import 'lyric_style.dart';

const presetFormat = 'cascade-preset';
const presetVersion = 1;
const presetExtension = 'cascadepreset';

/// Two orders of magnitude over any real preset; refuses a pasted novel
/// before it is parsed.
const presetMaxBytes = 64 * 1024;
const _nameMax = 60;

/// The desktop's shipped gradient (THEME_PRESETS[0] in renderer.js).
const presetDefaultGradient = (start: '#7fcf6a', end: '#7cc4ff');

// np-tuning.ts's ranges and defaults.
const lyricScaleMin = 0.8, lyricScaleMax = 1.4, lyricScaleDefault = 1.0;
const desktopBgDimDefault = 0.16;

double _clampTo(Object? n, double min, double max, double fallback) => n is num && n.isFinite ? n.toDouble().clamp(min, max) : fallback;
double clampLyricScale(Object? n) => _clampTo(n, lyricScaleMin, lyricScaleMax, lyricScaleDefault);
double clampBgDim(Object? n) => _clampTo(n, 0, 1, desktopBgDimDefault);
bool clampBgBlend(Object? v) => v != false;

class PresetTheme {
  const PresetTheme({
    required this.mode,
    required this.gradStart,
    required this.gradEnd,
    required this.albumArt,
    required this.bgDim,
    required this.bgBlend,
    required this.fontPreset,
    required this.fontCustom,
  });
  final String mode, gradStart, gradEnd, fontPreset, fontCustom;
  final bool albumArt, bgBlend;
  final double bgDim;

  Map<String, Object?> toJson() => {
    'mode': mode,
    'gradStart': gradStart,
    'gradEnd': gradEnd,
    'albumArt': albumArt,
    'bgDim': bgDim,
    'bgBlend': bgBlend,
    'font': {'preset': fontPreset, 'custom': fontCustom},
  };
}

class PresetLyrics {
  const PresetLyrics(this.style, this.lyricScale);

  /// Only the knobs that differ from the defaults, as the store keeps them.
  final Map<String, double> style;
  final double lyricScale;

  Map<String, Object?> toJson() => {'style': style, 'lyricScale': lyricScale};
}

class Preset {
  const Preset({required this.name, this.theme, this.lyrics});
  final String name;
  final PresetTheme? theme;
  final PresetLyrics? lyrics;

  Map<String, Object?> toJson() => {
    'format': presetFormat,
    'version': presetVersion,
    'name': name,
    if (theme != null) 'theme': theme!.toJson(),
    if (lyrics != null) 'lyrics': lyrics!.toJson(),
  };
}

/// A parsed preset, or why it was refused.
typedef PresetResult = ({Preset? preset, String? error});

final _hex = RegExp(r'^#[0-9a-f]{6}$', caseSensitive: false);

/// Printable text only, trimmed and capped: a name shows in the app and names
/// a file.
String presetName(Object? v) {
  var s = v is String ? v.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), '').trim() : '';
  if (s.length > _nameMax) s = s.substring(0, _nameMax);
  return s.isEmpty ? 'Untitled' : s;
}

PresetTheme presetTheme(Object? v) {
  final t = v is Map ? v : const {};
  final font = t['font'] is Map ? t['font'] as Map : const {};
  final p = font['preset'];
  final preset = p == 'custom' || (p is String && fontPresets.containsKey(p)) ? p as String : 'system';
  String color(Object? c, String fallback) => c is String && _hex.hasMatch(c) ? c.toLowerCase() : fallback;
  return PresetTheme(
    mode: t['mode'] == 'light' ? 'light' : 'dark',
    gradStart: color(t['gradStart'], presetDefaultGradient.start),
    gradEnd: color(t['gradEnd'], presetDefaultGradient.end),
    albumArt: t['albumArt'] == true,
    bgDim: clampBgDim(t['bgDim']),
    bgBlend: clampBgBlend(t['bgBlend']),
    fontPreset: preset,
    fontCustom: preset == 'custom' ? sanitizeFontName(font['custom']) : '',
  );
}

PresetLyrics presetLyrics(Object? v, LyricStyleTuning tuning) {
  final l = v is Map ? v : const {};
  return PresetLyrics(tuning.lyricStyleChanges(tuning.lyricStyleFrom(l['style'])), clampLyricScale(l['lyricScale']));
}

/// A clean preset from the app's values, through the same checks as an
/// import, so an export can never write what an import would refuse. A part
/// left null is not in it.
Preset buildPreset({Object? name, Object? theme, Object? lyrics, required LyricStyleTuning tuning}) => Preset(
  name: presetName(name),
  theme: theme == null ? null : presetTheme(theme),
  lyrics: lyrics == null ? null : presetLyrics(lyrics, tuning),
);

String serializePreset(Preset p) => '${const JsonEncoder.withIndent('  ').convert(p.toJson())}\n';

/// Reads a preset file or pasted text. Never throws.
PresetResult parsePreset(Object? text, LyricStyleTuning tuning) {
  PresetResult no(String e) => (preset: null, error: e);
  if (text is! String || text.trim().isEmpty) return no('That is empty.');
  if (text.length > presetMaxBytes) return no('That is too large to be a Cascade preset.');
  Object? raw;
  try {
    raw = jsonDecode(text);
  } catch (_) {
    return no('That is not a Cascade preset (it is not valid JSON).');
  }
  if (raw is! Map || raw['format'] != presetFormat) return no('That is not a Cascade preset.');
  final v = raw['version'];
  if (v is! num || v != v.roundToDouble() || v < 1) return no('That preset has no valid version.');
  if (v > presetVersion) return no('That preset was made by a newer Cascade. Update Cascade to use it.');
  if (raw['theme'] is! Map && raw['lyrics'] is! Map) return no('That preset has no theme or lyrics settings in it.');
  return (
    preset: buildPreset(name: raw['name'], theme: raw['theme'] is Map ? raw['theme'] : null, lyrics: raw['lyrics'] is Map ? raw['lyrics'] : null, tuning: tuning),
    error: null,
  );
}

/// A file name for saving: the name with anything a file system might refuse
/// replaced.
String presetFileName(String name) {
  var base = presetName(name).replaceAll(RegExp(r'[\\/:*?"<>|]+'), '-').replaceFirst(RegExp(r'^\.+'), '').trim();
  if (base.isEmpty) base = 'Cascade preset';
  return '$base.$presetExtension';
}
