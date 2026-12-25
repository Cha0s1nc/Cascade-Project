// Now Playing's More, over the cover: the playing song's menu, without the
// Play rows that would swap the queue for one song.
import 'dart:ui' show PointerDeviceKind;

import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('More replaces View album: clear queue, sleep timer, stop', (tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();
    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.tap(find.byTooltip('Lyrics'));
    await settle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    final cover = tester.getCenter(find.byType(ArtStack).last);
    Future<void> more() async {
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      await mouse.moveTo(cover);
      await settle();
      await tester.tap(find.byTooltip('More').last);
      await settle();
    }

    await more();
    expect(find.byTooltip('View album'), findsNothing);
    expect(find.text('Play next'), findsNothing);
    expect(find.text('Go to album').evaluate().length, player.song!.albumId == null ? 0 : 1);
    expect(player.upNext, isNotEmpty);
    await tester.tap(find.text('Clear queue'));
    await settle();
    expect(player.upNext, isEmpty);
    expect(player.song, isNotNull);

    await more();
    expect(find.text('Clear queue'), findsNothing, reason: 'nothing left to clear');
    await tester.tap(find.text('Sleep timer'));
    await settle();
    await tester.tap(find.text('End of this track'));
    await settle();
    expect(player.sleepAtTrackEnd, isTrue);

    await more();
    await tester.tap(find.text('Stop playback'));
    await settle();
    expect(player.song, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
