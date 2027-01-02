import 'dart:math';
import 'dart:typed_data';

import 'package:cascade/core/record.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// How the record moves from [p] over [seconds], 60 frames a second.
  List<double> run(Platter p, double seconds) => [for (var i = 0; i < seconds * 60; i++) p.advance(1 / 60)];

  test('a pause by hand pulls the record back and leaves it still', () {
    final p = Platter(true)..turn(false, hand: true);
    final speeds = run(p, 0.5);
    expect(speeds.first, lessThan(1));
    expect(speeds.reduce(min), lessThan(-2));
    expect(p.still, isTrue);
  });

  test('a resume by hand ends at the record\'s own speed', () {
    final p = Platter(false)..turn(true, hand: true);
    final speeds = run(p, 0.5);
    expect(speeds.reduce(min), lessThan(-1));
    expect(speeds.reduce(max), greaterThan(2.5));
    expect(p.speed, 1);
    expect(p.still, isFalse);
  });

  test('a stop nobody pressed only slows down', () {
    final p = Platter(true)..turn(false, hand: false);
    final speeds = run(p, 1);
    for (var i = 1; i < speeds.length; i++) {
      expect(speeds[i], lessThanOrEqualTo(speeds[i - 1]));
    }
    expect(speeds.last, 0);
    expect(p.still, isTrue);
  });

  test('quick presses never jump the record, and it ends where the last one says', () {
    final p = Platter(true);
    var last = 1.0;
    for (final on in [false, true, false, true, false]) {
      p.turn(on, hand: true);
      for (var i = 0; i < 20; i++) {
        final v = p.advance(0.005);
        expect((v - last).abs(), lessThan(0.8));
        last = v;
      }
    }
    run(p, 0.6);
    expect(p.still, isTrue);
  });

  test('squiggles are new each time, and some are always out of the sleeve', () {
    var seen = 0, looks = 0;
    for (var seed = 0; seed < 300; seed++) {
      final s = recordSquiggles(Random(seed));
      // What sticks out is right of the sleeve's edge, 0.34 / 0.48 of the record's radius from its middle.
      for (var turn = 0.0; turn < 2 * pi; turn += 0.1) {
        final n = s.where((q) => q.radius * cos(q.angle + q.span / 2 + turn) > 0.34 / 0.48).length;
        expect(n, greaterThanOrEqualTo(1), reason: 'seed $seed at $turn');
        seen += n;
        looks++;
      }
    }
    expect(seen / looks, greaterThan(3));
    expect(recordSquiggles(Random(1)), isNot(recordSquiggles(Random(2))));
  });

  test('the scratch lasts as long as the move, starts and ends in silence and never clips', () {
    for (final play in [true, false]) {
      final wav = scratchWav(play, Random(3));
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      final pcm = Int16List.sublistView(wav, 44);
      expect(pcm.length / 44100, closeTo(handSeconds(play), 0.001));
      expect(pcm.first, 0);
      expect(pcm.last.abs(), lessThan(300));
      final peak = pcm.fold(0, (m, v) => max(m, v.abs()));
      expect(peak, inInclusiveRange(8000, 30000));
    }
  });
}
