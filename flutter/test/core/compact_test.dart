import 'package:cascade/core/album_colors.dart';
import 'package:cascade/core/compact.dart';
import 'package:cascade/ui/widgets.dart' show Palette, darkPalette, lightPalette;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('edges below the open card slide down, the ones above stay', () {
    const h = 600.0, body = h - compactPlayer - 3 * compactEdge;
    const p = compactPlayer, e = compactEdge;
    expect(compactLayout(h, CompactCard.lyrics).tops, [p, p + e + body, p + 2 * e + body]);
    expect(compactLayout(h, CompactCard.queue).tops, [p, p + e, p + 2 * e + body]);
    expect(compactLayout(h, CompactCard.library).tops, [p, p + e, p + 2 * e]);
    expect(compactLayout(h, CompactCard.library).body, body);
  });

  test('a shorter window closes the card, then tucks them one at a time, the chosen one last', () {
    int shown(double h, CompactCard c) => compactLayout(h, c).tops.nonNulls.length;
    expect(compactLayout(compactOpenHeight, CompactCard.queue).body, compactMinBody);
    expect(compactLayout(compactOpenHeight - 1, CompactCard.queue).body, 0);
    expect([for (var n = 3; n >= 0; n--) shown(compactStrip + n * compactEdge, CompactCard.queue)], [3, 2, 1, 0]);
    expect(compactLayout(compactStrip + compactEdge, CompactCard.queue).tops, [null, compactStrip, null]);
    expect(shown(60, CompactCard.lyrics), 0);
  });

  test('it asks once per shrink, and not for a window that started small', () {
    final o = CompactOffer();
    expect(o.rested(small: true), isFalse, reason: 'started small');
    expect(o.rested(small: false), isFalse);
    expect(o.rested(small: true), isTrue);
    expect(o.rested(small: true), isFalse, reason: 'already asked');
    o.rested(small: false);
    expect(o.rested(small: true, blocked: true), isFalse);
    expect(o.rested(small: true), isFalse, reason: 'that shrink has passed');
    o.rested(small: false);
    expect(o.rested(small: true), isTrue);
    expect(CompactOffer.small(800, 1.2), isTrue);
    expect(CompactOffer.small(800, 1), isFalse);
  });

  test('every text color reads on every shade, whatever the cover', () {
    void check(Palette t, bool light) {
      for (var hue = 0; hue < 360; hue += 10) {
        for (final chroma in [0.013, 0.05, 0.2]) {
          final shades = compactShades([BlobColor(0, 0, 0, hue: hue.toDouble(), chroma: chroma)], light: light)!;
          expect(shades.toSet().length, 4, reason: 'four different steps');
          for (final s in shades) {
            for (final c in [t.text, t.text2, t.text3, t.accent, t.error]) {
              expect(contrast(c.toARGB32(), s), greaterThanOrEqualTo(4.5), reason: 'light $light, hue $hue, chroma $chroma, $c on ${s.toRadixString(16)}');
            }
          }
        }
      }
    }

    check(darkPalette, false);
    check(lightPalette, true);
    expect(compactShades(const [BlobColor(90, 90, 90, chroma: 0)], light: false), isNull);
    expect(contrast(readableOn(0xFF7CC4FF, 0xFFE8E8ED), 0xFFE8E8ED), greaterThanOrEqualTo(4.5));
  });
}
