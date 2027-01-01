// The OS's own media controls, mirroring the player: Windows' media overlay
// and the keyboard's media keys (SMTC), Linux's media widgets and keys
// (MPRIS), and Android's notification, lock screen and headset buttons (a
// media session in a foreground service, so playback keeps going in the
// background). A video open on the screen holds them in the music's place.
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:smtc_windows/smtc_windows.dart';

import 'package:cascade/core/log.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/ui/widgets.dart' show localArt;

/// A video holding the system's media controls while it is open, as in
/// Electron, whose one player plays both: it shows in Now Playing, Control
/// Center, the Windows overlay and MPRIS, and the system's own play, pause and
/// seek (AirPods taken out, headphones unplugged, media keys) go to it. The
/// music gets them back when it closes. The video player keeps it current.
class VideoSession extends ChangeNotifier {
  VideoSession({required this.play, required this.pause, required this.seek, required this.next, required this.prev, required this.setVolume});
  final Future<void> Function() play, pause;
  final Future<void> Function(double sec) seek;
  final void Function() next, prev;

  /// The video's own volume, 0 to 1 (linear, as its slider): the Touch Bar's
  /// while a video is open.
  final void Function(double volume) setVolume;
  String id = '', title = '', subtitle = '', album = '';
  String? image;
  double length = 0, position = 0, volume = 1;
  bool playing = false;
  void changed() => notifyListeners();
}

/// The open video's session, or null for the music's.
final videoSession = ValueNotifier<VideoSession?>(null);

@visibleForTesting
typedef NowShown = ({String id, String title, String artist, String album, String? albumArtist, String? image, double length, double position, bool playing});

/// What the system's controls show: the open video, else the song.
@visibleForTesting
NowShown? nowShown(Player p) {
  if (videoSession.value case final v?) {
    return (
      id: v.id,
      title: v.title,
      artist: v.subtitle,
      album: v.album,
      albumArtist: null,
      image: v.image,
      length: v.length,
      position: v.position,
      playing: v.playing,
    );
  }
  final s = p.song;
  if (s == null) return null;
  return (
    id: s.id,
    title: s.title,
    artist: s.artist,
    album: s.album,
    albumArtist: s.searchArtist,
    image: s.image,
    length: p.length,
    position: p.position,
    playing: p.playing,
  );
}

/// Calls [f] on any change to what the controls show: the player, a video
/// opening or closing, or the open video.
@visibleForTesting
void followControls(Player p, VoidCallback f) {
  p.addListener(f);
  VideoSession? on;
  videoSession.addListener(() {
    on?.removeListener(f);
    on = videoSession.value?..addListener(f);
    f();
  });
}

Future<void> _play(Player p) => videoSession.value?.play() ?? p.setPlaying(true);
Future<void> _pause(Player p) => videoSession.value?.pause() ?? p.setPlaying(false);
Future<void> _next(Player p) async => videoSession.value != null ? videoSession.value!.next() : await p.next();
Future<void> _prev(Player p) async => videoSession.value != null ? videoSession.value!.prev() : await p.prev();

/// The cover for audio_service (Linux, macOS, Android): the file on disk when
/// there is one (Local mode, a download), since it cannot read a local://
/// address or reach a server that is not there.
Uri? _art(String? image) {
  if (image == null) return null;
  final file = localArt?.call(image);
  return file != null ? Uri.file(file) : Uri.parse(image);
}

/// Windows' overlay takes a web address only (smtc_windows hands it to
/// RandomAccessStreamReference.CreateFromUri, which loads no file:// one), so
/// a song in Local mode shows there without its cover.
String? _webArt(String? image) => image != null && image.startsWith('http') ? image : null;

Future<void> attachMediaControls(Player p) async {
  try {
    if (Platform.isWindows) await _windows(p);
    // Linux: MPRIS through audio_service_mpris, the same handler as Android.
    // It names the player after the channel id, so Linux's reads "Cascade".
    // macOS: Now Playing, Control Center and the media keys, through
    // audio_service's own Darwin code.
    if (Platform.isAndroid || Platform.isLinux || Platform.isMacOS) {
      await AudioService.init(
        builder: () => _ServiceHandler(p),
        config: Platform.isLinux ? const AudioServiceConfig(androidNotificationChannelId: 'Cascade') : _androidConfig,
      );
    }
  } catch (e, st) {
    log('media controls unavailable: $e\n$st'); // playback still works without them
  }
}

Future<void> _windows(Player p) async {
  await SMTCWindows.initialize();
  final smtc = SMTCWindows(enabled: false);
  log('SMTC ready');
  // These calls are fire-and-forget; a failure should still show in the log.
  void check(Future<void> call, String what) => call.catchError((Object e) => log('SMTC $what failed: $e'));
  smtc.buttonPressStream.listen((b) {
    log('SMTC button $b');
    switch (b) {
      case PressedButton.play:
        _play(p);
      case PressedButton.pause:
        _pause(p);
      case PressedButton.next:
        _next(p);
      case PressedButton.previous:
        _prev(p);
      default:
    }
  });
  String? shown;
  bool? wasPlaying;
  var second = -1;
  followControls(p, () {
    final s = nowShown(p);
    if (s == null) {
      if (shown != null) check(smtc.disableSmtc(), 'disable');
      shown = null;
      return;
    }
    if (shown != s.id) {
      if (shown == null) check(smtc.enableSmtc(), 'enable');
      shown = s.id;
      check(
        smtc.updateMetadata(MusicMetadata(title: s.title, artist: s.artist, album: s.album, albumArtist: s.albumArtist, thumbnail: _webArt(s.image))),
        'metadata',
      );
    }
    if (wasPlaying != s.playing) {
      wasPlaying = s.playing;
      check(smtc.setPlaybackStatus(s.playing ? PlaybackStatus.playing : PlaybackStatus.paused), 'status');
    }
    if (second != s.position.floor()) {
      second = s.position.floor();
      final end = (s.length * 1000).round();
      check(smtc.updateTimeline(PlaybackTimeline(startTimeMs: 0, endTimeMs: end, positionMs: second * 1000, minSeekTimeMs: 0, maxSeekTimeMs: end)), 'timeline');
    }
  });
}

const _androidConfig = AudioServiceConfig(
  androidNotificationChannelId: 'dev.fallwater.cascade.playback',
  androidNotificationChannelName: 'Playback',
  androidNotificationOngoing: true,
  androidStopForegroundOnPause: true,
);

class _ServiceHandler extends BaseAudioHandler with SeekHandler {
  _ServiceHandler(this.p) {
    followControls(p, _sync);
  }

  final Player p;
  String? _shown;
  bool? _wasPlaying;
  double _expected = 0;

  @override
  Future<void> play() => _play(p);
  @override
  Future<void> pause() => _pause(p);
  @override
  Future<void> stop() => _pause(p);
  @override
  Future<void> skipToNext() => _next(p);
  @override
  Future<void> skipToPrevious() => _prev(p);
  @override
  Future<void> seek(Duration position) => videoSession.value?.seek(position.inMilliseconds / 1000) ?? p.seek(position.inMilliseconds / 1000);

  // Android runs the notification's clock itself from the last state, so only
  // send a new state on a change of song, play/pause, or a jump.
  void _sync() {
    final s = nowShown(p);
    if (s == null) return;
    final jumped = (s.position - _expected).abs() > 2;
    _expected = s.position + 1;
    if (_shown != s.id) {
      _shown = s.id;
      mediaItem.add(
        MediaItem(
          id: s.id,
          title: s.title,
          artist: s.artist,
          album: s.album,
          duration: Duration(milliseconds: (s.length * 1000).round()),
          artUri: _art(s.image),
          artHeaders: p.jf?.headers,
        ),
      );
    } else if (_wasPlaying == s.playing && !jumped) {
      return;
    }
    _wasPlaying = s.playing;
    playbackState.add(
      PlaybackState(
        controls: [MediaControl.skipToPrevious, s.playing ? MediaControl.pause : MediaControl.play, MediaControl.skipToNext],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        processingState: AudioProcessingState.ready,
        playing: s.playing,
        updatePosition: Duration(milliseconds: (s.position * 1000).round()),
      ),
    );
  }
}
