// Where the main window opens. Until now each runner opened it at a size of
// its own and nothing remembered it: the Mac at 800 x 600 (under the 900 the
// full desktop layout needs, so every launch came up in Compact), Windows at
// 1280 x 780 jammed into the top left corner (and taller than a scaled laptop
// screen), Linux at 1280 x 780 wherever the window manager put it.
//
// Now the window opens where it last was, if that still fits the screens
// connected now, and otherwise at the default: 1280 x 800, smaller if the
// screen is, in the middle of the main screen. The same rules as the desktop's
// src/core/window-state.ts. Pure, so it is tested; ui/title_bar.dart reads the
// screens, applies the answer and saves the window as it moves.
import 'dart:math';
import 'dart:ui';

/// The size a first launch opens at, before it is shrunk to fit the screen.
const defaultWindowSize = Size(1280, 800);

/// At most this much of the screen on a first launch, so it never touches the edges.
const _screenShare = 0.9;

const _titleBar = 48.0;
// How much of the title bar must be on a screen to grab and move it.
const _minVisibleWidth = 120.0, _minVisibleHeight = 20.0;

/// The default window: [defaultWindowSize] shrunk to fit [area], never under
/// [least], in the middle of [area].
Rect defaultWindowBounds(Rect area, Size least) {
  final w = max(least.width, min(defaultWindowSize.width, area.width * _screenShare)).roundToDouble();
  final h = max(least.height, min(defaultWindowSize.height, area.height * _screenShare)).roundToDouble();
  return Rect.fromLTWH((area.left + (area.width - w) / 2).roundToDouble(), (area.top + (area.height - h) / 2).roundToDouble(), w, h);
}

/// The window's normal (not maximized) bounds and whether it was maximized,
/// as saved.
Map<String, Object> windowStateJson(Rect bounds, bool maximized) => {
  'x': bounds.left,
  'y': bounds.top,
  'width': bounds.width,
  'height': bounds.height,
  'maximized': maximized,
};

/// The saved bounds in [saved], or null when they are missing or broken.
Rect? savedWindowBounds(Object? saved) {
  if (saved is! Map) return null;
  final v = [saved['x'], saved['y'], saved['width'], saved['height']];
  if (v.any((n) => n is! num || !n.isFinite)) return null;
  final [x, y, w, h] = [for (final n in v) (n as num).toDouble()];
  return w > 0 && h > 0 ? Rect.fromLTWH(x, y, w, h) : null;
}

/// The bounds to reopen at and whether to maximize, or null for the default.
/// A screen unplugged or rearranged since the window closed must not reopen
/// it off screen, so the saved spot is kept only if enough of its title bar
/// lands on one of [areas], and its size is shrunk to fit that screen.
({Rect bounds, bool maximized})? windowBoundsToRestore(Object? saved, List<Rect> areas, Size least) {
  final s = savedWindowBounds(saved);
  if (s == null) return null;
  // At the width it will open at: never under the window's minimum.
  final titleBar = Rect.fromLTWH(s.left, s.top, max(s.width, least.width), _titleBar);
  Rect? area;
  for (final a in areas) {
    final o = titleBar.intersect(a);
    if (o.width >= _minVisibleWidth && o.height >= _minVisibleHeight) {
      area = a;
      break;
    }
  }
  if (area == null) return null;
  final w = min(max(s.width, least.width), area.width).roundToDouble();
  final h = min(max(s.height, least.height), area.height).roundToDouble();
  // Kept on its screen: shrinking can leave the far edge past it.
  final x = min(max(s.left, area.left), area.right - w).roundToDouble();
  final y = min(max(s.top, area.top), area.bottom - h).roundToDouble();
  return (bounds: Rect.fromLTWH(x, y, w, h), maximized: (saved as Map)['maximized'] == true);
}
