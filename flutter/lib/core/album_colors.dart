// The album-art background: a few vivid colors pulled out of a cover and
// drifted around as blobs, and the accent taken from them. Ported from
// desktop/src/core/album-colors.ts so both apps paint the same background;
// the reasoning behind every rule is written there. Pure: RGBA bytes and a
// clock in, numbers out. Decoding the cover and painting are the UI's.
//
// Not ported: the desktop's blobLook (its Background colors knobs, which the
// Flutter Style menu does not have) and the CSS string builder.
import 'dart:math';

/// Where a blob sits, in percent of the view, and how opaque it is.
typedef BlobSlot = ({double x, double y, double w, double h, double alpha});

/// tuning-defaults.json's albumColors section, checked.
class BlobTuning {
  final double clusters, iterations, minSeparation, minSampleL, maxSampleL, minShare, chromaPower;
  final double minL, maxL, minLLight, maxLLight, minChroma, lightAlphaScale, driftScale, frameMs, sampleSide;
  final List<BlobSlot> slots;

  BlobTuning._(Map<String, double> n, this.slots)
    : clusters = n['clusters']!,
      iterations = n['iterations']!,
      minSeparation = n['minSeparation']!,
      minSampleL = n['minSampleL']!,
      maxSampleL = n['maxSampleL']!,
      minShare = n['minShare']!,
      chromaPower = n['chromaPower']!,
      minL = n['minL']!,
      maxL = n['maxL']!,
      minLLight = n['minLLight']!,
      maxLLight = n['maxLLight']!,
      minChroma = n['minChroma']!,
      lightAlphaScale = n['lightAlphaScale']!,
      driftScale = n['driftScale']!,
      frameMs = n['frameMs']!,
      sampleSide = n['sampleSide']!;

  static const _keys = [
    'clusters', 'iterations', 'minSeparation', 'minSampleL', 'maxSampleL', 'minShare', 'chromaPower', //
    'minL', 'maxL', 'minLLight', 'maxLLight', 'minChroma', 'lightAlphaScale', 'driftScale', 'frameMs', 'sampleSide',
  ];

  /// From the resolved section. A missing or mistyped value throws rather than painting with NaN.
  factory BlobTuning.from(Map<String, Object?> section) {
    double number(String key, Object? v) {
      if (v is! num || !v.isFinite) throw FormatException('tuning-defaults.json: albumColors.$key must be a number');
      return v.toDouble();
    }

    final slots = section['slots'];
    if (slots is! List || slots.isEmpty) throw const FormatException('tuning-defaults.json: albumColors.slots must be a list');
    return BlobTuning._(
      {for (final k in _keys) k: number(k, section[k])},
      [
        for (final (i, s) in slots.indexed)
          if (s is Map)
            (
              x: number('slots[$i].x', s['x']),
              y: number('slots[$i].y', s['y']),
              w: number('slots[$i].w', s['w']),
              h: number('slots[$i].h', s['h']),
              alpha: number('slots[$i].alpha', s['alpha']),
            )
          else
            throw FormatException('tuning-defaults.json: albumColors.slots[$i] must be an object'),
      ],
    );
  }
}

/// A blob color: [hue] is the cluster's Oklab hue in degrees, [chroma] its colorfulness before it was lifted to minChroma.
class BlobColor {
  final int r, g, b;
  final double hue;
  final double? chroma;
  const BlobColor(this.r, this.g, this.b, {this.hue = 0, this.chroma});

  /// 0xFFRRGGBB.
  int get argb => 0xFF000000 | r << 16 | g << 8 | b;

  @override
  bool operator ==(Object other) => other is BlobColor && other.r == r && other.g == g && other.b == b && other.hue == hue && other.chroma == chroma;
  @override
  int get hashCode => Object.hash(r, g, b, hue, chroma);
  @override
  String toString() => 'rgb($r,$g,$b)';
}

// Oklab -----------------------------------------------------------------------

typedef Oklab = ({double L, double a, double b});

double _toLinear(num c) {
  final n = c / 255;
  return n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4).toDouble();
}

int _toSrgb(double c) {
  final n = c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055;
  return (n * 255).round().clamp(0, 255);
}

double _cbrt(double x) => x < 0 ? -pow(-x, 1 / 3).toDouble() : pow(x, 1 / 3).toDouble();

Oklab srgbToOklab(num r, num g, num b) {
  final lr = _toLinear(r), lg = _toLinear(g), lb = _toLinear(b);
  final l = _cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
  final m = _cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
  final s = _cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
  return (
    L: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  );
}

// Linear sRGB, unclamped: outside 0 to 1 means the color has no sRGB form.
List<double> _oklabToLinear(Oklab c) {
  final l_ = c.L + 0.3963377774 * c.a + 0.2158037573 * c.b;
  final m_ = c.L - 0.1055613458 * c.a - 0.0638541728 * c.b;
  final s_ = c.L - 0.0894841775 * c.a - 1.2914855480 * c.b;
  final l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_;
  return [
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
  ];
}

({int r, int g, int b}) oklabToSrgb(Oklab c) {
  final [r, g, b] = _oklabToLinear(c);
  return (r: _toSrgb(r), g: _toSrgb(g), b: _toSrgb(b));
}

double _chroma(Oklab c) => sqrt(c.a * c.a + c.b * c.b);

double _distance(Oklab p, Oklab q) => sqrt(pow(p.L - q.L, 2) + pow(p.a - q.a, 2) + pow(p.b - q.b, 2));

double _hueOf(Oklab c) {
  final deg = atan2(c.b, c.a) * 180 / pi;
  return deg < 0 ? deg + 360 : deg;
}

/// The dominant vivid colors of a cover, most prominent first. [rgba] is packed
/// RGBA bytes; [light] picks the light theme's lightness window. Deterministic.
List<BlobColor> extractTopColors(List<int> rgba, BlobTuning t, {int n = 3, bool light = false}) {
  if (rgba.length % 4 != 0) throw ArgumentError('extractTopColors: expected packed RGBA, got ${rgba.length} bytes');
  final samples = <Oklab>[];
  for (var i = 0; i < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    final c = srgbToOklab(rgba[i], rgba[i + 1], rgba[i + 2]);
    if (c.L < t.minSampleL || c.L > t.maxSampleL) continue;
    samples.add(c);
  }
  if (samples.isEmpty) return [];

  final centroids = _seedCentroids(samples, max(1, t.clusters.round()));
  final assignment = List.filled(samples.length, 0);
  for (var iter = 0; iter < t.iterations; iter++) {
    var moved = false;
    for (var i = 0; i < samples.length; i++) {
      var best = 0;
      var bestD = double.infinity;
      for (var k = 0; k < centroids.length; k++) {
        final d = _distance(samples[i], centroids[k]);
        if (d < bestD) (bestD, best) = (d, k);
      }
      if (assignment[i] != best) {
        assignment[i] = best;
        moved = true;
      }
    }
    final sums = [
      for (final _ in centroids) [0.0, 0.0, 0.0, 0.0],
    ];
    for (var i = 0; i < samples.length; i++) {
      final acc = sums[assignment[i]], s = samples[i];
      acc[0] += s.L;
      acc[1] += s.a;
      acc[2] += s.b;
      acc[3]++;
    }
    for (var k = 0; k < centroids.length; k++) {
      final acc = sums[k];
      if (acc[3] > 0) centroids[k] = (L: acc[0] / acc[3], a: acc[1] / acc[3], b: acc[2] / acc[3]);
    }
    if (!moved) break;
  }

  // Coverage times colorfulness: a small vivid accent beats a large dull field.
  final counts = List.filled(centroids.length, 0);
  for (final a in assignment) {
    counts[a]++;
  }
  final ranked = [
    for (var k = 0; k < centroids.length; k++)
      (c: centroids[k], share: counts[k] / samples.length, score: counts[k] / samples.length * pow(_chroma(centroids[k]) + 0.02, t.chromaPower)),
  ].where((x) => x.share > t.minShare).toList()..sort((a, b) => b.score.compareTo(a.score));

  final picked = <Oklab>[];
  for (final r in ranked) {
    if (picked.length >= n) break;
    if (picked.any((p) => _distance(p, r.c) < t.minSeparation)) continue;
    picked.add(r.c);
  }
  // A monochrome cover: backfill rather than return fewer blobs than the layout expects.
  for (final r in ranked) {
    if (picked.length >= n) break;
    if (!picked.contains(r.c)) picked.add(r.c);
  }
  return [for (final c in picked) _toBlobColor(c, t, light)];
}

// Deterministic seeding: the most colorful sample, then the one furthest from everything chosen.
List<Oklab> _seedCentroids(List<Oklab> samples, int k) {
  var first = samples.first;
  var best = -1.0;
  for (final s in samples) {
    final c = _chroma(s);
    if (c > best) (best, first) = (c, s);
  }
  final centroids = [first];
  while (centroids.length < k && centroids.length < samples.length) {
    var far = samples.first;
    var farD = -1.0;
    for (final s in samples) {
      var nearest = double.infinity;
      for (final c in centroids) {
        nearest = min(nearest, _distance(s, c));
      }
      if (nearest > farD) (farD, far) = (nearest, s);
    }
    centroids.add(far);
  }
  return centroids;
}

// Only nudged into the theme's usable lightness window and lifted to minChroma; hue is never touched.
BlobColor _toBlobColor(Oklab c, BlobTuning t, bool light) {
  final L = c.L.clamp(light ? t.minLLight : t.minL, light ? t.maxLLight : t.maxL).toDouble();
  var a = c.a, b = c.b;
  final ch = sqrt(a * a + b * b);
  if (ch > 0 && ch < t.minChroma) {
    final scale = t.minChroma / ch;
    a *= scale;
    b *= scale;
  }
  final rgb = oklabToSrgb((L: L, a: a, b: b));
  return BlobColor(rgb.r, rgb.g, rgb.b, hue: _hueOf(c), chroma: ch);
}

// The accent ---------------------------------------------------------------------
// Mirrored from album-colors.ts and AlbumColors.swift; keep the numbers in step.

const _accentColorful = 0.025, _accentFaint = 0.012;
const _accentStartL = 0.80, _accentEndL = 0.56;
const _accentChromaScale = 1.6, _accentMinChroma = 0.05, _accentMaxChroma = 0.16;

// The color at Oklab L, chroma c and hue h (radians), chroma reduced until it fits sRGB.
int _lch(double L, double c, double h) {
  var k = c;
  bool fits() => _oklabToLinear((L: L, a: k * cos(h), b: k * sin(h))).every((v) => v >= -0.001 && v <= 1.001);
  while (k > 0 && !fits()) {
    k = max(0, k - 0.005);
  }
  final rgb = oklabToSrgb((L: L, a: k * cos(h), b: k * sin(h)));
  return 0xFF000000 | rgb.r << 16 | rgb.g << 8 | rgb.b;
}

/// The accent gradient (0xFFRRGGBB stops) for a cover's blobs, or null when the cover has no color to take one from.
({int start, int end})? artAccent(List<BlobColor> colors) {
  final pick = _accentPick(colors);
  if (pick == null) return null;
  final h = pick.hue * pi / 180;
  final c = ((pick.chroma ?? 0) * _accentChromaScale).clamp(_accentMinChroma, _accentMaxChroma).toDouble();
  return (start: _lch(_accentStartL, c, h), end: _lch(_accentEndL, c * 1.05, h));
}

BlobColor? _accentPick(List<BlobColor> colors) {
  double raw(BlobColor? c) => c?.chroma ?? 0;
  return colors.where((c) => raw(c) >= _accentColorful).firstOrNull ?? (raw(colors.firstOrNull) >= _accentFaint ? colors.first : null);
}

/// Compact mode's four backgrounds from a cover, the player's first and then
/// each card's, or null when the cover has no color. Darkest first on dark and
/// lightest first on light, kept near the ends so every text color in the
/// theme still reads at 4.5:1 on all four.
List<int>? compactShades(List<BlobColor> colors, {required bool light}) {
  final pick = _accentPick(colors);
  if (pick == null) return null;
  final h = pick.hue * pi / 180;
  final c = (pick.chroma ?? 0).clamp(light ? 0.012 : 0.03, light ? 0.03 : 0.06).toDouble();
  return [
    for (final l in light ? const [0.985, 0.97, 0.955, 0.945] : const [0.165, 0.195, 0.225, 0.254]) _lch(l, c, h),
  ];
}

/// [argb] darkened until it reads at 4.5:1 on [on] (an accent on the darkest
/// of a light theme's shades).
int readableOn(int argb, int on) {
  var c = argb;
  var lab = srgbToOklab(c >> 16 & 255, c >> 8 & 255, c & 255);
  while (contrast(c, on) < 4.5 && lab.L > 0) {
    lab = (L: lab.L - 0.01, a: lab.a, b: lab.b);
    final rgb = oklabToSrgb(lab);
    c = 0xFF000000 | rgb.r << 16 | rgb.g << 8 | rgb.b;
  }
  return c;
}

// Drift ---------------------------------------------------------------------------

/// Two incommensurate sin/cos pairs per axis, so a blob traces a slow figure that does not visibly repeat.
typedef DriftParams = ({
  double xF1,
  double xP1,
  double xA1,
  double xF2,
  double xP2,
  double xA2,
  double yF1,
  double yP1,
  double yA1,
  double yF2,
  double yP2,
  double yA2,
});

/// Fresh drift, one set per blob; [rand] is only for tests.
List<DriftParams> randomizeDrift([int count = 3, double Function()? rand]) {
  final r = rand ?? Random().nextDouble;
  return [
    for (var i = 0; i < count; i++)
      (
        xF1: 0.11 + r() * 0.13,
        xP1: r() * pi * 2,
        xA1: 10 + r() * 10,
        xF2: 0.04 + r() * 0.09,
        xP2: r() * pi * 2,
        xA2: 3 + r() * 6,
        yF1: 0.10 + r() * 0.13,
        yP1: r() * pi * 2,
        yA1: 10 + r() * 10,
        yF2: 0.04 + r() * 0.09,
        yP2: r() * pi * 2,
        yA2: 3 + r() * 6,
      ),
  ];
}

/// A blob placed on screen, in percent of the view.
typedef Blob = ({double x, double y, double w, double h, double alpha, BlobColor color});

/// Where the blobs are at [t] seconds. Pure, so a clock or a test can drive it.
List<Blob> driftedBlobs(List<BlobColor> colors, List<DriftParams> drift, double t, BlobTuning tuning, {bool light = false}) {
  final slots = tuning.slots, d = tuning.driftScale;
  return [
    for (final (i, color) in colors.indexed)
      () {
        final s = i < slots.length ? slots[i] : slots.last;
        final alpha = min(1.0, s.alpha * (light ? tuning.lightAlphaScale : 1));
        final p = i < drift.length ? drift[i] : drift.firstOrNull;
        if (p == null) return (x: s.x, y: s.y, w: s.w, h: s.h, alpha: alpha, color: color);
        return (
          x: s.x + (sin(t * p.xF1 + p.xP1) * p.xA1 + sin(t * p.xF2 + p.xP2) * p.xA2) * d,
          y: s.y + (cos(t * p.yF1 + p.yP1) * p.yA1 + cos(t * p.yF2 + p.yP2) * p.yA2) * d,
          w: s.w,
          h: s.h,
          alpha: alpha,
          color: color,
        );
      }(),
  ];
}

/// The base the blobs sit on: the desktop overlay's, dark and light.
const blobBase = 0xFF0D0D0F, blobBaseLight = 0xFFF2F2F7;

double _lum(int r, int g, int b) => 0.2126 * _toLinear(r) + 0.7152 * _toLinear(g) + 0.0722 * _toLinear(b);

/// [argb] darkened in Oklab lightness, hue and chroma kept, until it reads at
/// 4.5:1 on the light base, since the accent is text too. A dark enough one is unchanged.
int readableOnLight(int argb) {
  var c = (r: argb >> 16 & 255, g: argb >> 8 & 255, b: argb & 255);
  final base = _lum(0xF2, 0xF2, 0xF7);
  var lab = srgbToOklab(c.r, c.g, c.b);
  while ((base + 0.05) / (_lum(c.r, c.g, c.b) + 0.05) < 4.5 && lab.L > 0) {
    lab = (L: lab.L - 0.01, a: lab.a, b: lab.b);
    c = oklabToSrgb(lab);
  }
  return 0xFF000000 | c.r << 16 | c.g << 8 | c.b;
}

double _lumOf(int argb) => _lum(argb >> 16 & 255, argb >> 8 & 255, argb & 255);

/// WCAG contrast between two 0xFFRRGGBB colors.
double contrast(int a, int b) {
  final x = _lumOf(a), y = _lumOf(b);
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

/// Now Playing's accent from [artAccent]'s pair, and the ink that goes on it
/// (the play button's icon). On dark, the light stop, as light as the theme's
/// own blue; on light, the dark stop made readable ([readableOnLight]), as the
/// desktop's applyGradient does. Either way it is 4.5:1 or better as text.
({int accent, int ink}) nowPlayingAccent(({int start, int end}) pair, {required bool light}) {
  final accent = light ? readableOnLight(pair.end) : pair.start;
  const dark = 0xFF0A0E13, white = 0xFFFFFFFF;
  return (accent: accent, ink: contrast(accent, dark) >= contrast(accent, white) ? dark : white);
}

/// Colors already taken from a cover, by `'image|light'`, so going back to a
/// song is instant. Now Playing fills it; the vinyl record's label reads it.
final coverColors = <String, List<BlobColor>>{};
