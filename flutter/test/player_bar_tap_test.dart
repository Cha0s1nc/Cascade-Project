// A click on the player bar's bare background opens Now Playing; a near miss
// on one of its buttons does nothing.
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/main.dart';
import 'package:cascade/ui/desktop.dart' show PlayerBar;
import 'package:cascade/ui/scopes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the bare bar opens Now Playing, near a button it does not', (tester) async {
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    final player = Player(audio: false, settings: await Settings.load())..playing = false;
    await tester.pumpWidget(CascadeApp(player: player, demo: true));
    await tester.pumpAndSettle();

    final np = NowPlayingScope.of(tester.element(find.byType(PlayerBar)));
    final bar = tester.getRect(find.byType(PlayerBar));
    final next = tester.getRect(find.byTooltip('Next'));
    final song = player.song;
    expect(song, isNotNull);

    // Just right of Next, inside the dead zone.
    await tester.tapAt(Offset(next.right + 4, next.center.dy));
    await tester.pumpAndSettle();
    expect(np.open, isFalse, reason: 'a near miss on Next does nothing');
    expect(player.song, same(song), reason: 'nor does it skip');

    // The empty strip between the transport and the right-hand buttons.
    final lyrics = tester.getRect(find.byTooltip('Lyrics').first);
    await tester.tapAt(Offset((next.right + lyrics.left) / 2, bar.top + 6));
    // Not pumpAndSettle: the open Now Playing's blobs drift for good.
    await tester.pump(const Duration(seconds: 1));
    expect(np.open, isTrue, reason: 'the bare bar opens Now Playing');

    await tester.pumpWidget(const SizedBox());
  });
}
