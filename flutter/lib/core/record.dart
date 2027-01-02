// The Vinyl style's record when someone pauses or resumes: how it turns under
// the hand, the scratch that makes, and the squiggles in its grooves that
// show it turning. Pure; ui/widgets.dart draws it and engine/scratch.dart
// plays it.
import 'dart:math';
import 'dart:typed_data';

import 'package:cascade/core/audio_delay.dart' show wav16;

/// How fast the record turns through a pause and a resume, as (seconds, times
/// its speed): a hand catches it, pulls it back and lets go of it still; then
/// back a little and pushed off. The scratch is made from these too, so what
/// is heard is the move that is seen.
const _stop = [(0.0, 1.0), (0.04, 0.3), (0.13, -3.0), (0.3, 0.0)];
const _start = [(0.0, 0.0), (0.08, -1.3), (0.15, 0.0), (0.25, 3.2), (0.42, 1.0)];

/// How long the move for a pause, or a resume ([play]), takes.
double handSeconds(bool play) => (play ? _start : _stop).last.$1;

/// The record's speed [t] seconds into it.
double handSpeed(bool play, double t) {
  final k = play ? _start : _stop;
  if (t <= 0) return k.first.$2;
  for (var i = 1; i < k.length; i++) {
    if (t >= k[i].$1) continue;
    final x = (t - k[i - 1].$1) / (k[i].$1 - k[i - 1].$1);
    return k[i - 1].$2 + (k[i].$2 - k[i - 1].$2) * x * x * (3 - 2 * x);
  }
  return k.last.$2;
}

/// The speed the record turns at (1 is its own), as playback stops and starts.
class Platter {
  Platter(this.playing) : _speed = playing ? 1 : 0;
  bool playing;
  double _speed;
  double _t = 0, _off = 0;
  bool _hand = false;

  double get speed => _speed;

  /// Stopped, and staying so: nothing to draw.
  bool get still => !playing && _speed == 0;

  /// Playback went on or stopped. By [hand], the record is caught or pushed
  /// off; otherwise (the queue ran out, a stream opened again after a seek)
  /// it only slows down or comes up to speed.
  void turn(bool on, {required bool hand}) {
    playing = on;
    _hand = hand;
    _t = 0;
    // A quick second press starts from the speed the first one left it at.
    _off = _speed - handSpeed(on, 0);
  }

  /// At its final speed at once, for a style that shows no record.
  void settle(bool on) {
    playing = on;
    _hand = false;
    _speed = on ? 1 : 0;
  }

  /// [dt] seconds on; the speed to turn at meanwhile.
  double advance(double dt) {
    final end = playing ? 1.0 : 0.0;
    if (_hand) {
      _t += dt;
      _speed = handSpeed(playing, _t) + _off * exp(-_t / 0.04);
      if (_t >= handSeconds(playing)) _hand = false;
    } else if (_speed != end) {
      _speed = end + (_speed - end) * exp(-dt / 0.15);
    }
    if (!_hand && (_speed - end).abs() < 0.01) _speed = end;
    return _speed;
  }
}

/// A little wavy line in the grooves: where it starts ([angle]) and how far
/// round it goes ([span], radians), and how far out, its height (shares of
/// the record's radius), how many waves it has and how bright it is (0 to 1).
typedef Squiggle = ({double angle, double span, double radius, double height, double waves, double phase, double light});

/// A record's squiggles, new ones for each [r]. Spread out rather than thrown
/// anywhere, since only the edge sticks out of the sleeve: some of them always
/// have to be there to see.
List<Squiggle> recordSquiggles(Random r) {
  double between(double a, double b) => a + (b - a) * r.nextDouble();
  List<Squiggle> ring(int n, double from, double to) {
    final turn = between(0, 2 * pi);
    return [
      for (var i = 0; i < n; i++)
        (
          angle: turn + (i + between(0, 0.5)) * 2 * pi / n,
          span: between(0.12, 0.42),
          radius: between(from, to),
          height: between(0.006, 0.018),
          waves: between(2, 5),
          phase: between(0, 2 * pi),
          light: between(0.45, 1),
        ),
    ];
  }

  return [...ring(11, 0.86, 0.96), ...ring(9, 0.76, 0.85), ...ring(7, 0.42, 0.62)];
}

/// The scratch for a pause or a resume, a 16-bit mono WAV: a made-up sound
/// "in the groove" (a rough voice and hiss) played at [handSpeed], backwards
/// while the record goes back, as a needle would. Each [r] sounds a little
/// different, as no two real ones are the same.
Uint8List scratchWav(bool play, Random r, {int rate = 44100}) {
  double near(double x) => x * (0.88 + 0.24 * r.nextDouble());
  final pitch = near(190), formants = [(near(720), 1.0), (near(1350), 0.8), (near(2700), 0.45)];
  // One period of the voice: its harmonics, loudest round the formants.
  const size = 2048;
  final voice = Float64List(size);
  for (var h = 1; h * pitch < 4500; h++) {
    var a = 0.0;
    for (final (f, g) in formants) {
      final d = (h * pitch - f) / (f * 0.22);
      a += g * exp(-d * d / 2);
    }
    final phase = 2 * pi * r.nextDouble();
    for (var i = 0; i < size; i++) {
      voice[i] += a * sin(2 * pi * h * i / size + phase);
    }
  }
  final top = voice.fold(0.0, (m, v) => max(m, v.abs()));
  final hiss = [for (var i = 0; i < 4096; i++) 2 * r.nextDouble() - 1];

  final seconds = handSeconds(play), n = (seconds * rate).round();
  final out = Int16List(n);
  var at = 0.0, low = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / rate, speed = handSpeed(play, t);
    at += speed / rate;
    final v = (at * pitch * size) % size, k = v.floor();
    final tone = (voice[k % size] + (voice[(k + 1) % size] - voice[k % size]) * (v - k)) / top;
    final w = (at * 9000) % 4096, j = w.floor();
    final noise = hiss[j % 4096] + (hiss[(j + 1) % 4096] - hiss[j % 4096]) * (w - j);
    // A needle hears speed: nothing while the record stands. Turning at its
    // own speed is left to the music.
    final push = (speed > 1 ? speed - 1 : (speed < 0 ? -speed : 1.5 * speed * (1 - speed))) / 2.2;
    final x = (0.72 * tone + 0.28 * noise) * min(push, 1.2);
    // Without the rumble a slow start leaves, and never a click at either end.
    low += (x - low) * 2 * pi * 140 / rate;
    final edge = min(1.0, min(t, seconds - t) / 0.006);
    out[i] = (_soft(1.5 * (x - low)) * edge * 0.7 * 32767).round();
  }
  return wav16(out, rate);
}

double _soft(double x) => x / (1 + x.abs());
