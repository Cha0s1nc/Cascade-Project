// The Vinyl cover style (T085): the tuned poses at the start, the hold and
// near the end of a held crossfade, and the change played in the app.
import 'dart:math';

import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const start = (x: 0.12, scale: 0.9, dim: 0.55, opacity: 1.0);
  const near = 0.005;

  test('Vinyl is the default, and a picked Toss stays', () async {
    SharedPreferences.setMockInitialValues({});
    expect((await Settings.load()).coverAnim, 'vinyl');
    SharedPreferences.setMockInitialValues({'coverAnim': 'swipe'});
    expect((await Settings.load()).coverAnim, 'swipe');
  });

  test('at the start: playing sleeve in front, record peeking; the next one waiting, record in', () {
    final v = vinylPoses(0, start: start);
    expect(v.gone.x, 0);
    expect(v.gone.record, closeTo(0.16, near));
    expect(v.gone.spin, 1);
    expect(v.rising.x, closeTo(0.12, near));
    expect(v.rising.scale, closeTo(0.9, near));
    expect(v.rising.dim, closeTo(0.55, near));
    expect(v.rising.record, 0);
    expect(v.toss, 0);
  });

  test('held at half: both sleeves side by side, both records half out, the old one stopped', () {
    final v = vinylPoses(0.5, start: start);
    expect(v.gone.x, closeTo(-0.6, near));
    expect(v.gone.record, closeTo(0.42, near));
    expect(v.gone.spin, 0);
    expect(v.gone.turn, 0);
    expect(v.rising.x, closeTo(0.72, near));
    expect(v.rising.scale, closeTo(1, near));
    expect(v.rising.dim, closeTo(1, near));
    expect(v.rising.record, closeTo(0.42, near));
    expect(v.rising.spin, closeTo(1, near));
  });

  test('at 0.93: the old record is away and its sleeve tossed off tilting; the new one nearly home', () {
    final v = vinylPoses(0.93, start: start);
    expect(v.gone.record, closeTo(0, 1e-9));
    expect(v.gone.x, lessThan(-1.2));
    expect(v.gone.turn, closeTo(-31 * pi / 180, 0.01));
    expect(v.gone.opacity, lessThan(0.02));
    expect(v.rising.x, closeTo(0, 0.01));
    expect(v.rising.record, closeTo(0.16, 0.01));
  });

  test('settled is the resting pose', () {
    final v = vinylPoses(1, start: start).rising;
    expect([v.x, v.scale, v.turn, v.opacity, v.dim], [0, 1, 0, 1, 1]);
    expect(v.record, closeTo(0.16, 1e-9));
  });

  test('a skip starts and settles as the crossfade does, so the resting pose never jumps', () {
    for (final p in [0.0, 1.0]) {
      final skip = vinylSkipPoses(p, start: start).rising, fade = vinylPoses(p, start: start).rising;
      expect(skip.x, closeTo(fade.x, 1e-9));
      expect(skip.scale, closeTo(fade.scale, 1e-9));
      expect(skip.dim, closeTo(fade.dim, 1e-9));
      expect(skip.record, closeTo(fade.record, 1e-9));
    }
    expect(vinylSkipPoses(0, start: start).gone, vinylPoses(0, start: start).gone);
  });

  test('mid skip: the old sleeve is gone with its record still peeking, the new one never slides out to the side', () {
    final v = vinylSkipPoses(0.6, start: start);
    expect(v.gone.opacity, 0);
    expect(v.gone.record, closeTo(0.16, 1e-9));
    expect(v.rising.record, inExclusiveRange(0, 0.16));
    for (var p = 0.0; p <= 1; p += 0.05) {
      expect(vinylSkipPoses(p, start: start).rising.x, inInclusiveRange(0, 0.12));
    }
  });

  test('the record turns once a bar, folded into 25 to 45 rpm (T106)', () {
    expect(rpmForTempo(null), closeTo(33.33, 0.01));
    expect(rpmForTempo(0), closeTo(33.33, 0.01));
    expect(rpmForTempo(120), 30);
    expect(rpmForTempo(128), 32);
    expect(rpmForTempo(174), 43.5);
    expect(rpmForTempo(60), 30, reason: 'half of 120 turns the same');
    expect(rpmForTempo(240), 30, reason: 'double of 120 too');
    expect(rpmForTempo(200), 25);
    expect(rpmForTempo(90), 45, reason: 'a 22.5 bar a minute doubles past 45 and stays at 45');
    for (var bpm = 40.0; bpm <= 250; bpm += 0.5) {
      expect(rpmForTempo(bpm), inInclusiveRange(25, 45));
    }
  });

  testWidgets('a held crossfade shows both records, then settles on one', (tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'coverAnim': 'vinyl'});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Lyrics'));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final stack = find.byType(ArtStack).last;
    int records() => find.descendant(of: stack, matching: find.byKey(const ValueKey('record'))).evaluate().length;
    Future<void> wait(int ms) async {
      for (var i = 0; i < ms ~/ 50; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    expect(records(), 1, reason: 'resting: the playing record peeks');
    player.playing = true;
    player.debugCrossfade(const Duration(seconds: 6));
    await player.next();
    await tester.pump();
    await wait(3500);
    expect(records(), 2, reason: 'held: both records out');
    await wait(4000);
    expect(records(), 1, reason: 'the crossfade over: one record again');

    // The side by side pose of a crossfade puts the new sleeve far right; a skip never does.
    final rest = tester.getTopLeft(stack).dx, width = tester.widget<ArtStack>(stack).size;
    double rightmost() => find
        .descendant(of: stack, matching: find.byWidgetPredicate((w) => w is Cover && w.size == width))
        .evaluate()
        .map((e) => tester.getTopLeft(find.byWidget(e.widget)).dx)
        .reduce(max);
    player.debugCrossfade(Duration.zero);
    await player.next();
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      expect(rightmost() - rest, lessThan(width * 0.6), reason: 'a skip never lays the sleeves side by side');
    }
    await wait(500);
    expect(records(), 1, reason: 'the skip over: one record');
    player.playing = false;
    await tester.pumpWidget(const SizedBox());
  });
}
