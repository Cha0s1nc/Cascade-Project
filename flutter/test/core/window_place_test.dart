// The same cases as desktop/test/window-state.test.ts, plus the first-launch default.
import 'dart:ui';

import 'package:cascade/core/window_place.dart';
import 'package:flutter_test/flutter_test.dart';

const least = Size(420, 520);
const laptop = Rect.fromLTWH(0, 25, 1440, 875);
const right = Rect.fromLTWH(1440, 0, 2560, 1415);

void main() {
  test('a first launch opens 1280 x 800 in the middle of the screen', () {
    expect(defaultWindowBounds(const Rect.fromLTWH(0, 25, 2560, 1415), least), const Rect.fromLTWH(640, 333, 1280, 800));
  });

  test('a first launch on a small screen leaves room around the window', () {
    final b = defaultWindowBounds(const Rect.fromLTWH(0, 0, 1280, 680), least);
    expect(b.width, 1152);
    expect(b.height, 612);
    expect(b.left, 64);
    expect(b.top, 34);
  });

  test('a first launch never goes under the minimum size', () {
    final b = defaultWindowBounds(const Rect.fromLTWH(0, 0, 400, 500), least);
    expect(b.size, least);
  });

  test('nothing saved, or something broken, uses the default', () {
    expect(windowBoundsToRestore(null, [laptop], least), isNull);
    expect(windowBoundsToRestore('x', [laptop], least), isNull);
    expect(windowBoundsToRestore({'x': 10, 'y': 10, 'width': double.nan, 'height': 700}, [laptop], least), isNull);
    expect(windowBoundsToRestore({'x': 10, 'y': 10, 'width': 0, 'height': 700}, [laptop], least), isNull);
  });

  test('a saved place on a connected screen is kept as it was', () {
    final r = windowBoundsToRestore(windowStateJson(const Rect.fromLTWH(1600, 100, 1300, 900), false), [laptop, right], least)!;
    expect(r.bounds, const Rect.fromLTWH(1600, 100, 1300, 900));
    expect(r.maximized, isFalse);
  });

  test('a maximized window says so', () {
    final r = windowBoundsToRestore(windowStateJson(const Rect.fromLTWH(100, 100, 1000, 700), true), [laptop], least)!;
    expect(r.maximized, isTrue);
  });

  test('a window left on a screen that is gone opens at the default', () {
    expect(windowBoundsToRestore(windowStateJson(const Rect.fromLTWH(1600, 100, 1300, 900), false), [laptop], least), isNull);
  });

  test('a window too big for its screen now is shrunk and kept on it', () {
    final r = windowBoundsToRestore(windowStateJson(const Rect.fromLTWH(100, 100, 2400, 1300), false), [laptop], least)!;
    expect(r.bounds, const Rect.fromLTWH(0, 25, 1440, 875));
  });

  test('a window hanging off the edge is moved back on', () {
    final r = windowBoundsToRestore(windowStateJson(const Rect.fromLTWH(1000, 400, 1200, 700), false), [laptop], least)!;
    expect(r.bounds, const Rect.fromLTWH(240, 200, 1200, 700));
  });

  test('a saved window under the minimum opens at the minimum', () {
    final r = windowBoundsToRestore(windowStateJson(const Rect.fromLTWH(100, 100, 300, 200), false), [laptop], least)!;
    expect(r.bounds.size, least);
  });
}
