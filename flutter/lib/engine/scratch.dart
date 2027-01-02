// The scratch the Vinyl record makes when someone pauses or resumes
// (core/record.dart makes the sound). It has players of its own, apart from
// the music's decks: nothing here reaches the queue, the play counts or the
// system's media controls.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:media_kit/media_kit.dart' as mk;

import 'package:cascade/core/log.dart';
import 'package:cascade/core/record.dart';

/// How loud the scratch is beside the music, which it plays over.
const _level = 0.5;

class _Voice {
  _Voice(this.play);

  /// The resume's sound, or the pause's.
  final bool play;
  final p = mk.Player();
  bool ready = false, used = false;
  Timer? fresh;
}

class Scratch {
  final _random = Random();
  final _voices = <bool, _Voice>{};
  mk.AudioDevice? _device;
  int _presses = 0;

  /// Loads both sounds ahead on the music's [device], paused, so one starts the
  /// moment it is asked for. Called again when the device changes.
  void prepare(mk.AudioDevice device) {
    if (_voices.isNotEmpty) {
      if (device == _device) return;
      _device = device;
      for (final v in _voices.values) {
        v.p.setAudioDevice(device);
      }
      return;
    }
    _device = device;
    for (final play in [true, false]) {
      final v = _voices[play] = _Voice(play);
      // Heard to its end: a new sound for the next one, once the presses have
      // calmed down, as it cannot play while it loads.
      v.p.stream.completed.listen((done) {
        v.fresh?.cancel();
        if (done) v.fresh = Timer(const Duration(seconds: 1), () => _load(v));
      });
      _load(v, first: true);
    }
  }

  Future<void> _load(_Voice v, {bool first = false}) async {
    try {
      final native = v.p.platform;
      if (first && native is mk.NativePlayer) await native.setProperty('audio-client-name', 'Cascade');
      if (first) await v.p.setAudioDevice(_device!);
      final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}cascade-scratch-${v.play ? 'play' : 'pause'}.wav');
      // Should this fail, the sound already loaded stays.
      await file.writeAsBytes(scratchWav(v.play, _random));
      v.ready = false;
      await v.p.open(mk.Media(file.uri.toString()), play: false);
      v
        ..ready = true
        ..used = false;
    } catch (e) {
      log('scratch: $e');
    }
  }

  /// The sound for a pause, or a resume ([play]), at the music's [volume]. Cuts
  /// off the one before, so quick presses never pile up.
  Future<void> call(bool play, double volume) async {
    final v = _voices[play], other = _voices[!play], press = ++_presses;
    if (other != null && other.used) other.p.pause();
    if (v == null || !v.ready || volume <= 0) return;
    v.fresh?.cancel();
    final again = v.used;
    v.used = true;
    try {
      // mpv's volume is cubic (see Player._applyVolume).
      await v.p.setVolume(100 * pow(volume * _level, 1 / 3).toDouble());
      if (again) await v.p.seek(Duration.zero);
      if (press == _presses) await v.p.play();
    } catch (e) {
      log('scratch: $e');
    }
  }

  void dispose() {
    for (final v in _voices.values) {
      v.fresh?.cancel();
      v.p.dispose();
    }
    _voices.clear();
  }
}
