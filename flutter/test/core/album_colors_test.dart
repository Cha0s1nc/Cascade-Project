// Ported from desktop/test/album-colors.test.ts (the CSS test is not: Flutter
// paints the blobs itself). Reads the same shared/tuning-defaults.json.
import 'dart:io';
import 'dart:math';

import 'package:cascade/core/album_colors.dart';
import 'package:cascade/core/tuning_defaults.dart';
import 'package:flutter_test/flutter_test.dart';

final t = BlobTuning.from(TuningDefaults(File('../shared/tuning-defaults.json').readAsStringSync()).section('albumColors'));

/// Packed RGBA from (count, r, g, b) runs.
List<int> cover(List<(int, int, int, int)> runs) => [
  for (final (n, r, g, b) in runs)
    for (var i = 0; i < n; i++) ...[r, g, b, 255],
];

double dist(BlobColor a, (int, int, int) b) => sqrt(pow(a.r - b.$1, 2) + pow(a.g - b.$2, 2) + pow(a.b - b.$3, 2));
double lum(BlobColor c) => srgbToOklab(c.r, c.g, c.b).L;
Oklab labOf(int argb) => srgbToOklab(argb >> 16 & 255, argb >> 8 & 255, argb & 255);
double hueDeg(Oklab c) => (atan2(c.b, c.a) * 180 / pi + 360) % 360;
double hueGap(double x, double y) => min((x - y).abs(), 360 - (x - y).abs());

void main() {
  test('rejects a buffer that is not packed RGBA, and an empty cover has no colors', () {
    expect(() => extractTopColors(List.filled(7, 0), t), throwsArgumentError);
    expect(extractTopColors(const [], t), isEmpty);
    expect(extractTopColors(List.filled(40, 0), t), isEmpty);
  });

  test('finds the colors that are actually present', () {
    final got = extractTopColors(cover([(200, 200, 30, 60), (200, 40, 70, 200)]), t, n: 2);
    expect(got, hasLength(2));
    expect(got.where((c) => dist(c, (200, 30, 60)) < dist(c, (40, 70, 200))), hasLength(1));
  });

  test('a small vivid accent beats a large dull field', () {
    final top = extractTopColors(cover([(900, 190, 180, 165), (100, 230, 20, 180)]), t, n: 1).single;
    expect(dist(top, (230, 20, 180)), lessThan(dist(top, (190, 180, 165))));
  });

  test('keeps a pastel cover lighter than a deep one', () {
    final pastel = extractTopColors(cover([(400, 240, 200, 215)]), t, n: 1).single;
    final deep = extractTopColors(cover([(400, 120, 20, 55)]), t, n: 1).single;
    expect(lum(pastel), greaterThan(lum(deep) + 0.1));
  });

  test('the same cover always yields the same colors, never three of one shade', () {
    final px = cover([(300, 30, 140, 90), (300, 210, 60, 30), (200, 60, 60, 190)]);
    expect(extractTopColors(px, t), extractTopColors(px, t));
    final shades = extractTopColors(cover([(300, 200, 40, 40), (300, 170, 34, 34), (300, 220, 55, 55)]), t);
    for (var i = 0; i < shades.length; i++) {
      for (var j = i + 1; j < shades.length; j++) {
        expect(dist(shades[i], (shades[j].r, shades[j].g, shades[j].b)), greaterThan(1));
      }
    }
  });

  test('oklab survives a round trip', () {
    for (final (r, g, b) in [(0, 0, 0), (255, 255, 255), (200, 30, 60), (40, 70, 200), (128, 128, 128)]) {
      final back = oklabToSrgb(srgbToOklab(r, g, b));
      expect([(back.r - r).abs(), (back.g - g).abs(), (back.b - b).abs()].every((d) => d <= 1), isTrue, reason: 'rgb($r,$g,$b)');
    }
  });

  test('drift moves the blobs but keeps them on screen, and light mode keeps the layout', () {
    final colors = extractTopColors(cover([(300, 200, 30, 60), (300, 40, 70, 200)]), t);
    final drift = randomizeDrift(3, () => 0.5);
    expect(driftedBlobs(colors, drift, 0, t).map((b) => b.x), isNot(driftedBlobs(colors, drift, 9, t).map((b) => b.x)));
    for (final s in [0.0, 3.0, 7.0, 21.0, 60.0]) {
      for (final b in driftedBlobs(colors, drift, s, t)) {
        expect(b.x, inExclusiveRange(-20, 120));
        expect(b.y, inExclusiveRange(-20, 120));
      }
    }
    final dark = driftedBlobs(colors, drift, 5, t), light = driftedBlobs(colors, drift, 5, t, light: true);
    for (var i = 0; i < dark.length; i++) {
      expect((light[i].x, light[i].y, light[i].w, light[i].h), (dark[i].x, dark[i].y, dark[i].w, dark[i].h));
    }
  });

  test('each theme clamps blob lightness into its own window', () {
    expect((t.minL, t.maxL), isNot((t.minLLight, t.maxLLight)));
    for (final light in [false, true]) {
      final L = lum(extractTopColors(cover([(400, 140, 20, 30)]), t, n: 1, light: light).single);
      // sRGB is lossy at the gamut edge, so a clamped deep color reads back a little lighter.
      expect(L, inInclusiveRange((light ? t.minLLight : t.minL) - 0.06, (light ? t.maxLLight : t.maxL) + 0.06));
    }
  });

  test('readableOnLight darkens a pale accent to 4.5:1 and leaves a dark one alone', () {
    expect(readableOnLight(0xFF7CC4FF), 0xFF2973A9);
    expect(readableOnLight(0xFF7C3AED), 0xFF7C3AED);
    expect(readableOnLight(0xFFFFFFFF), 0xFF6F6F6F);
  });

  test('a black-and-white cover gets no accent, even with JPEG noise', () {
    expect(artAccent(extractTopColors(cover([(600, 120, 118, 116), (400, 60, 59, 58)]), t)), isNull);
    expect(artAccent(const []), isNull);
  });

  test("the accent keeps the cover's hue at a fixed lightness, muted for a muted cover", () {
    for (final (r, g, b) in [(200, 30, 60), (40, 70, 200), (230, 200, 40), (60, 160, 90)]) {
      final accent = artAccent(extractTopColors(cover([(1000, r, g, b)]), t))!;
      final want = hueDeg(srgbToOklab(r, g, b));
      for (final (stop, L) in [(accent.start, 0.80), (accent.end, 0.56)]) {
        expect(hueGap(hueDeg(labOf(stop)), want), lessThan(6), reason: 'rgb($r,$g,$b)');
        expect((labOf(stop).L - L).abs(), lessThan(0.02));
      }
    }
    double chroma(int c) => sqrt(pow(labOf(c).a, 2) + pow(labOf(c).b, 2));
    final muted = artAccent(extractTopColors(cover([(1000, 110, 125, 150)]), t))!;
    final vivid = artAccent(extractTopColors(cover([(1000, 40, 70, 230)]), t))!;
    expect(chroma(muted.start), lessThan(chroma(vivid.start) * 0.7));
  });

  test("Now Playing's accent reads at 4.5:1 as text on either theme, and so does its ink", () {
    const darkRoot = 0xFF0A0E13, lightRoot = 0xFFF2F2F7;
    for (var hue = 0; hue < 360; hue += 15) {
      for (final chroma in [0.03, 0.08, 0.15]) {
        final pair = artAccent([BlobColor(128, 128, 128, hue: hue.toDouble(), chroma: chroma)])!;
        for (final (light, root) in [(false, darkRoot), (true, lightRoot)]) {
          final a = nowPlayingAccent(pair, light: light);
          expect(contrast(a.accent, root), greaterThanOrEqualTo(4.5), reason: 'hue $hue chroma $chroma light $light');
          expect(contrast(a.accent, a.ink), greaterThanOrEqualTo(4.5), reason: 'ink, hue $hue chroma $chroma light $light');
        }
      }
    }
  });

  test('a grey field ranked first does not hide the color beside it', () {
    final accent = artAccent(const [BlobColor(120, 120, 118, hue: 90, chroma: 0.004), BlobColor(120, 150, 90, hue: 130, chroma: 0.06)])!;
    expect(hueGap(hueDeg(labOf(accent.start)), 130), lessThan(6));
  });
}
