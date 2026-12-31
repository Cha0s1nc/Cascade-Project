// URL actions: fallwater-cascade://next and the like, so BetterTouchTool,
// Shortcuts, Raycast, a Stream Deck or a desktop shortcut can drive Cascade by
// opening a link. This is only the reading of a link; platform/url_actions.dart
// receives them from the system and runs them.
//
// Any web page can open a link too, so the list is kept to what is harmless if
// a page opened it: playback, the volume, the like, and which screen shows.
// Nothing here signs in, hands over a token, changes a setting, deletes,
// downloads or plays an item by id.

/// The scheme the apps register: macos/Runner/Info.plist, the Windows
/// installer's registry keys (packaging/windows/cascade.iss) and the Linux
/// desktop files. Not plain cascade://, which another app may already have.
const urlScheme = 'fallwater-cascade';

enum UrlActionKind { playPause, play, pause, next, previous, seek, volume, like, shuffle, repeat, compact, show, nowPlaying, lyrics }

class UrlAction {
  const UrlAction(this.kind, {this.by, this.to});
  final UrlActionKind kind;

  /// seek: seconds forward (or back when negative). volume: percentage points.
  final double? by;

  /// seek: the second to go to. volume: the percentage to set.
  final double? to;

  @override
  bool operator ==(Object other) => other is UrlAction && other.kind == kind && other.by == by && other.to == to;
  @override
  int get hashCode => Object.hash(kind, by, to);
  @override
  String toString() => 'UrlAction(${kind.name}${by == null ? '' : ', by: $by'}${to == null ? '' : ', to: $to'})';
}

const _names = {
  'playpause': UrlActionKind.playPause,
  'play-pause': UrlActionKind.playPause,
  'play': UrlActionKind.play,
  'pause': UrlActionKind.pause,
  'next': UrlActionKind.next,
  'previous': UrlActionKind.previous,
  'prev': UrlActionKind.previous,
  'seek': UrlActionKind.seek,
  'volume': UrlActionKind.volume,
  'like': UrlActionKind.like,
  'shuffle': UrlActionKind.shuffle,
  'repeat': UrlActionKind.repeat,
  'compact': UrlActionKind.compact,
  'show': UrlActionKind.show,
  'now-playing': UrlActionKind.nowPlaying,
  'nowplaying': UrlActionKind.nowPlaying,
  'lyrics': UrlActionKind.lyrics,
};

/// Seeking further than this in one go is a typo, not a wish.
const _maxSeek = 24 * 3600.0;

/// The action [text] asks for, or null for anything that is not one of ours.
/// Takes `fallwater-cascade://next`, `fallwater-cascade:next` and `fallwater-cascade://next/`,
/// in any letter case. Seek takes `?by=15` (or -15) or `?to=90`, in seconds;
/// volume takes `?by=5` (or -5) or `?set=40`, in percent.
UrlAction? parseUrlAction(String text) {
  if (text.length > 512) return null;
  final uri = Uri.tryParse(text.trim());
  if (uri == null || uri.scheme.toLowerCase() != urlScheme) return null;
  // fallwater-cascade://next has the action as its host; fallwater-cascade:next as its path.
  var name = (uri.host.isNotEmpty ? uri.host : uri.path).toLowerCase();
  while (name.endsWith('/')) {
    name = name.substring(0, name.length - 1);
  }
  if (uri.host.isNotEmpty && uri.path.isNotEmpty && uri.path != '/') return null;
  final kind = _names[name];
  if (kind == null) return null;
  final q = uri.queryParameters;
  double? number(String key) {
    final v = q[key];
    if (v == null) return null;
    final n = double.tryParse(v.trim());
    return n != null && n.isFinite ? n : double.nan;
  }

  return checkedAction(kind, by: number('by'), to: number(kind == UrlActionKind.volume ? 'set' : 'to'));
}

/// The action itself, or null when seek or volume has no sensible amount: one
/// of [by] and [to], within range. The others ignore both.
UrlAction? checkedAction(UrlActionKind kind, {double? by, double? to}) {
  final most = switch (kind) {
    UrlActionKind.seek => _maxSeek,
    UrlActionKind.volume => 100.0,
    _ => null,
  };
  if (most == null) return UrlAction(kind);
  if ((by == null) == (to == null)) return null;
  if (by != null) return by.isNaN || by.abs() > most || by == 0 ? null : UrlAction(kind, by: by);
  return to!.isNaN || to < 0 || to > most ? null : UrlAction(kind, to: to);
}

/// The URL actions a launch was started with: Windows and Linux open a new
/// Cascade with the link as an argument when none is running yet.
List<UrlAction> urlActionsInArgs(List<String> args) => [
  for (final a in args)
    if (a.toLowerCase().startsWith('$urlScheme:')) ?parseUrlAction(a),
];

/// Where [action] leaves something that runs from [now] up to [length]
/// seconds: seek's target, clamped so a jump past either end lands on it.
double seekTarget(UrlAction action, double now, double length) {
  final want = action.to ?? now + (action.by ?? 0);
  final end = length > 0 ? length : want;
  return want.clamp(0, end < 0 ? 0 : end).toDouble();
}

/// The volume, 0 to 1, that [action] sets from [now].
double volumeTarget(UrlAction action, double now) {
  final want = action.to != null ? action.to! / 100 : now + (action.by ?? 0) / 100;
  return want.clamp(0, 1).toDouble();
}
