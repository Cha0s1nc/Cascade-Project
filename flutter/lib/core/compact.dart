// Compact mode's rules: where the cascade's cards sit for a window height, and
// when making the window small offers the mode.
import 'dart:math';

const compactMinWidth = 320.0, compactStrip = 120.0, compactPlayer = 148.0;

/// A card's visible edge, and the least room its inside is worth showing in.
const compactEdge = 38.0, compactMinBody = 140.0;

/// The shortest window with a card open.
const compactOpenHeight = compactPlayer + 3 * compactEdge + compactMinBody;

enum CompactCard { lyrics, queue, library }

/// The cascade in a window [height] tall with [open] in front: the player's
/// height, each card's top (null when tucked under the player), and the room
/// inside the open card (0 when it is too short to open one).
///
/// As the window gets shorter the open card closes first, then the cards tuck
/// away from the player down, the chosen one last, until the strip is left.
({double player, List<double?> tops, double body}) compactLayout(double height, CompactCard open) {
  final opens = height >= compactOpenHeight;
  final player = opens ? compactPlayer : compactStrip;
  final shown = CompactCard.values.toList();
  final fit = ((height - player) / compactEdge).floor().clamp(0, 3);
  while (shown.length > fit) {
    shown.remove(shown.firstWhere((c) => c != open, orElse: () => open));
  }
  final body = opens ? height - player - 3 * compactEdge : 0.0;
  final tops = List<double?>.filled(3, null);
  var y = player;
  for (final c in shown) {
    tops[c.index] = y;
    y += compactEdge + (c == open ? body : 0);
  }
  return (player: player, tops: tops, body: body);
}

/// The window height to open a card at from [height]: the one it had when it
/// was last open, or enough to read a few lines.
double compactGrown(double height, double? last) => max(height, max(last ?? 0, compactOpenHeight + 100));

/// Whether to offer Compact mode, fed the window's width each time it comes to
/// rest. It asks once per shrink: only after the window has been roomy, so a
/// window that starts small is left alone.
class CompactOffer {
  /// Narrower than this (times the interface size) is small.
  static const width = 720.0;
  bool _armed = false;

  static bool small(double windowWidth, double uiScale) => windowWidth < width * uiScale;

  /// The window came to rest [small] or not. True when it is time to ask.
  /// While [blocked] (a dialog, a video) a shrink passes without asking.
  bool rested({required bool small, bool blocked = false}) {
    final ask = small && _armed && !blocked;
    _armed = !small;
    return ask;
  }
}
