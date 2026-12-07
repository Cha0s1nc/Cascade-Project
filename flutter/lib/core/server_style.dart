// The server style, a port of desktop/src/core/server-style.ts: a look an
// administrator sets in Cascade Server (the `server-style` capability,
// /CascadeServer/Style) for everyone on the server. "default" fills in what a
// person never set; "enforced" puts the server's colors and/or lyrics over
// their own. Light or dark mode and the font always stay theirs.
//
// Nothing here writes a person's settings: the server's look is layered over
// them each time they are read, so turning it off on the server gives
// everyone their own look back.
import 'dart:convert';

import 'lyric_style.dart';
import 'presets.dart';

class ServerStyle {
  const ServerStyle({required this.mode, required this.enforceTheme, required this.enforceLyrics, this.preset});
  final String mode; // 'off', 'default' or 'enforced'
  final bool enforceTheme, enforceLyrics;
  final Preset? preset;

  bool get on => mode != 'off';
}

const serverStyleOff = ServerStyle(mode: 'off', enforceTheme: false, enforceLyrics: false);

/// The plugin's reply, checked as any preset is. Anything unexpected is off.
ServerStyle parseServerStyle(Object? raw, LyricStyleTuning tuning) {
  if (raw is! Map || (raw['mode'] != 'default' && raw['mode'] != 'enforced') || raw['preset'] is! Map) return serverStyleOff;
  final r = parsePreset(jsonEncode(raw['preset']), tuning);
  if (r.preset == null) return serverStyleOff;
  final enforce = raw['enforce'] is Map ? raw['enforce'] as Map : const {};
  final enforced = raw['mode'] == 'enforced';
  return ServerStyle(
    mode: raw['mode'] as String,
    enforceTheme: enforced && enforce['theme'] == true,
    enforceLyrics: enforced && enforce['lyrics'] == true,
    preset: r.preset,
  );
}

/// How the server's look meets one part ('theme' or 'lyrics') of a person's
/// settings: 'none', 'fill' (what they never set) or 'force' (over their own).
String serverStylePart(ServerStyle s, String part) {
  final has = part == 'theme' ? s.preset?.theme != null : s.preset?.lyrics != null;
  if (!s.on || !has) return 'none';
  return (part == 'theme' ? s.enforceTheme : s.enforceLyrics) ? 'force' : 'fill';
}

/// The lyric knob changes to use: the person's with the server's under them
/// (fill) or instead of them (force).
Map<String, double> layeredLyricChanges(Map<String, double>? mine, ServerStyle s) {
  final own = mine ?? const <String, double>{};
  final server = s.preset?.lyrics?.style ?? const <String, double>{};
  return switch (serverStylePart(s, 'lyrics')) {
    'force' => {...server},
    'fill' => {...server, ...own},
    _ => {...own},
  };
}

/// The desktop's look values a server style can set.
typedef ThemeLook = ({String gradStart, String gradEnd, bool albumArt, double bgDim, bool bgBlend, double lyricScale});

/// Which of those the person stored themselves.
typedef LookSet = ({bool colors, bool bgDim, bool bgBlend, bool lyricScale});

/// The look to use; values not stored are the shipped defaults in [user].
ThemeLook layeredLook(ThemeLook user, LookSet set, ServerStyle s) {
  final t = s.preset?.theme, l = s.preset?.lyrics;
  final theme = serverStylePart(s, 'theme'), lyrics = serverStylePart(s, 'lyrics');
  bool over(String part, bool own) => part == 'force' || (part == 'fill' && !own);
  final colors = t != null && over(theme, set.colors);
  return (
    gradStart: colors ? t.gradStart : user.gradStart,
    gradEnd: colors ? t.gradEnd : user.gradEnd,
    albumArt: colors ? t.albumArt : user.albumArt,
    bgDim: t != null && over(theme, set.bgDim) ? t.bgDim : user.bgDim,
    bgBlend: t != null && over(theme, set.bgBlend) ? t.bgBlend : user.bgBlend,
    lyricScale: l != null && over(lyrics, set.lyricScale) ? l.lyricScale : user.lyricScale,
  );
}

/// What to save for one setting while a server style is on: a value that only
/// shows the server's look through is not the person's own, so what they had
/// stored (or nothing) stays.
T? ownValue<T>(T shown, T? server, T? stored, bool active) => active && server != null && shown == server ? stored : shown;
