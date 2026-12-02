import 'package:cascade/ui/lyrics_view.dart' show breakDotHop;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a hop runs across the break dots every 1.5 s, left to right', () {
    const second = 10000000; // ticks
    const start = 0, end = 20 * second;
    int at(double s) => (s * second).round();
    expect(breakDotHop(at(0.2), start, end, 0), 0, reason: 'not while the dots open');
    // First wave: dot 0 from 0.4 s, dot 1 from 0.55 s, dot 2 from 0.7 s, 0.45 s each.
    expect(breakDotHop(at(0.62), start, end, 0), greaterThan(0.5), reason: 'dot 0 at the top of its hop');
    expect(breakDotHop(at(0.5), start, end, 1), 0, reason: 'dot 1 not yet');
    expect(breakDotHop(at(0.77), start, end, 1), greaterThan(0.5), reason: 'then dot 1');
    expect(breakDotHop(at(0.92), start, end, 2), greaterThan(0.5), reason: 'then dot 2');
    expect(breakDotHop(at(1.3), start, end, 0), 0, reason: 'all three rest between waves');
    // The next wave, 1.5 s later.
    expect(breakDotHop(at(2.12), start, end, 0), greaterThan(0.5));
    expect(breakDotHop(at(2.42), start, end, 2), greaterThan(0.5));
  });
}
