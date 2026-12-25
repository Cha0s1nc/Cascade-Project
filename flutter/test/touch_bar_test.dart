// What the Mac's Touch Bar is told to show (TouchBar.swift reads these keys).
import 'package:cascade/core/data.dart';
import 'package:cascade/core/queue.dart';
import 'package:cascade/platform/touch_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _state({Song? song, String? coverFile, bool playing = true, bool liked = true, bool compact = false, double position = 83.7}) =>
    touchBarState(
      song: song,
      coverFile: coverFile,
      headers: const {'Authorization': 'MediaBrowser Token="t"'},
      playing: playing,
      position: position,
      length: 200,
      liked: liked,
      volume: 0.5,
      nowPlaying: false,
      compact: compact,
      lyrics: false,
      canBack: true,
      calm: false,
      accent: 0xFFFF2D55,
    );

void main() {
  const song = Song('Midnight Drive', 'Cascade', 'Night', 2026, 200, [Colors.red, Colors.blue], id: 's1', image: 'https://jf.example/Items/a1/Images/Primary');

  test('a song from the server: its cover with the session headers, position in whole seconds', () {
    final s = _state(song: song);
    expect(s['hasSong'], isTrue);
    expect(s['title'], 'Midnight Drive');
    expect(s['artist'], 'Cascade');
    expect(s['image'], song.image);
    expect(s['headers'], {'Authorization': 'MediaBrowser Token="t"'});
    expect(s.containsKey('file'), isFalse);
    expect(s['position'], 83.0, reason: 'one update a second, not one a frame');
  });

  test('a downloaded cover is read from disk, with no headers to leak', () {
    final s = _state(song: song, coverFile: '/covers/a1.jpg');
    expect(s['file'], '/covers/a1.jpg');
    expect(s.containsKey('image'), isFalse);
    expect(s.containsKey('headers'), isFalse);
  });

  test('nothing playing: not playing and not liked, whatever the player says', () {
    final s = _state();
    expect(s['hasSong'], isFalse);
    expect(s['playing'], isFalse);
    expect(s['liked'], isFalse);
    expect(s['title'], '');
  });

  test('Compact mode always has the Now Playing set', () {
    final s = _state(song: song, compact: true);
    expect(s['nowPlaying'], isTrue);
    expect(s['compact'], isTrue);
    expect(_state(song: song)['nowPlaying'], isFalse);
  });

  test('which way a skip went: back only when the song we left is up next again', () {
    final d = SkipDirection();
    expect(d.follow('a', 'b'), isFalse, reason: 'the first song has no direction');
    expect(d.follow('b', 'c'), isFalse, reason: 'next');
    expect(d.follow('a', 'b'), isTrue, reason: 'previous: b is up next again');
    expect(d.follow('a', 'x'), isTrue, reason: 'the same song with a changed queue keeps the direction');

    final loop = SkipDirection()..follow('a', 'b');
    expect(loop.follow('b', 'a'), isFalse, reason: 'forward in a two-song loop, though the song we left is next');
  });
}
