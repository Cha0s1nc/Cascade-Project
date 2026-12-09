// A video holds the system's media controls while it is open, and the music
// gets them back when it closes (platform/media_controls.dart).
import 'package:cascade/core/settings.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/platform/media_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the controls follow a video in and out', () async {
    SharedPreferences.setMockInitialValues({});
    final p = Player(audio: false, settings: await Settings.load());
    var calls = 0;
    followControls(p, () => calls++);
    final song = nowShown(p)?.title;
    expect(song, isNotNull, reason: 'the song, with no video open');

    Future<void> none() async {}
    final film = VideoSession(play: none, pause: none, seek: (_) => none(), next: () {}, prev: () {}, setVolume: (_) {})
      ..id = 'v1'
      ..title = 'Pilot'
      ..playing = true;
    videoSession.value = film;
    expect(calls, 1);
    expect(nowShown(p)?.title, 'Pilot');
    film.changed();
    expect(calls, 2, reason: 'the open video moving on shows');

    videoSession.value = null;
    expect(calls, 3);
    expect(nowShown(p)?.title, song, reason: 'back to the music');
    film.changed();
    expect(calls, 3, reason: 'a closed video is no longer followed');
    film.dispose();
  });
}
