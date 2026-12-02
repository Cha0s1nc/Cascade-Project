import 'package:cascade/ui/lyrics_view.dart' show breakDotHop;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('each break dot hops once the fill passes its middle, then rests', () {
    const second = 10000000; // ticks
    const start = 0, end = 9 * second;
    // Dot 1's middle is at 4.5 s.
    expect(breakDotHop(4 * second, start, end, 1), 0, reason: 'not before the fill reaches it');
    expect(breakDotHop(46 * second ~/ 10, start, end, 1), greaterThan(0.3), reason: 'up just after');
    expect(breakDotHop(52 * second ~/ 10, start, end, 1), 0, reason: 'back on its line after 0.6 s');
    expect(breakDotHop(46 * second ~/ 10, start, end, 0), 0, reason: 'only the dot being passed');
    // The last dot hops before the dots fold away (the last 0.4 s).
    final last = [for (var t = 7 * second; t < end - 4 * second ~/ 10; t += second ~/ 100) breakDotHop(t, start, end, 2)];
    expect(last.any((h) => h > 0.3), isTrue);
  });
}
