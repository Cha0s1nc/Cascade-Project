// Receives URL actions (core/url_actions.dart) and runs them. The Mac hands
// links to the running app itself (AppDelegate.swift). On Windows and Linux a
// link starts a second Cascade, which passes it to the running one and quits
// (windows/runner/main.cpp, linux/runner/my_application.cc); when none is
// running, the link is simply an argument of this launch.
//
// Playback goes through the same calls as the Touch Bar and the media keys, so
// an open video takes the transport and a Waterfall room still decides.
// Compact mode, Now Playing and lyrics need the desktop layout, which hands
// over its own handler while it shows.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'package:cascade/core/log.dart';
import 'package:cascade/core/url_actions.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/platform/media_controls.dart' show videoSession;

/// What the desktop layout does for the actions only it can: Compact mode,
/// Now Playing and lyrics. True when it took the action.
typedef UrlScreenActions = bool Function(UrlAction action);

class UrlActions {
  UrlActions._();

  static const _channel = MethodChannel('cascade/url');
  static Player? _player;
  static UrlScreenActions? _screen;
  static final _waiting = <UrlAction>[];
  static Timer? _late;
  static bool _started = false;

  /// From main, once the player exists. [args] are this launch's.
  static Future<void> start(Player player, List<String> args) async {
    if (_started || !(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) return;
    _started = true;
    _player = player;
    _channel.setMethodCallHandler(_call);
    if (Platform.environment['HOME'] case final home? when Platform.isLinux && !Platform.environment.containsKey('FLATPAK_ID')) {
      claimLinkType(home).ignore();
    }
    _waiting.addAll(urlActionsInArgs(args));
    // The Mac may have been handed links before Dart was listening.
    if (Platform.isMacOS) {
      try {
        final sent = await _channel.invokeListMethod<String>('ready');
        for (final url in sent ?? const <String>[]) {
          if (parseUrlAction(url) case final action?) _waiting.add(action);
        }
      } catch (e) {
        log('url actions: $e');
      }
    }
    // Until the screens are up (the saved queue restored, the layout drawn),
    // links wait. A layout that never takes them (the phone layout on a
    // computer, or signed out) still gets playback after a moment.
    if (_waiting.isNotEmpty) _late = Timer(const Duration(seconds: 4), _flush);
  }

  /// A menu entry written before links existed (the classic app's switch to
  /// this one writes it, see desktop/main.js) gets the line that sends
  /// fallwater-cascade:// links here. The system only reads that line from its own
  /// list, so [refresh] brings the list up to date when this app is not in it.
  /// Not in Flatpak, whose entry is the package's.
  @visibleForTesting
  static Future<void> claimLinkType(String home, {Future<void> Function(String apps) refresh = _refreshLinkTypes}) async {
    const id = 'xyz.chaosinc.cascade.desktop', type = 'x-scheme-handler/$urlScheme';
    final apps = '$home/.local/share/applications', entry = File('$apps/$id'), list = File('$apps/mimeinfo.cache');
    try {
      if (!await entry.exists()) return;
      final text = await entry.readAsString();
      if (!text.startsWith('[Desktop Entry]')) return;
      if (!text.contains('\nMimeType=')) {
        await entry.writeAsString('${text.endsWith('\n') ? text : '$text\n'}MimeType=$type;\n');
        log('url actions: added the link type to the menu entry');
      } else if (!text.contains(type)) {
        return; // someone's own MimeType line is theirs to keep
      }
      final known = await list.exists() ? await list.readAsLines() : const <String>[];
      if (known.any((l) => l.startsWith('$type=') && l.contains(id))) return;
      await refresh(apps);
      log('url actions: told the system about the link type');
    } catch (e) {
      log('url actions: menu entry not changed: $e');
    }
  }

  static Future<void> _refreshLinkTypes(String apps) async {
    final r = await Process.run('update-desktop-database', [apps]);
    if (r.exitCode != 0) throw ProcessException('update-desktop-database', [apps], '${r.stderr}'.trim(), r.exitCode);
  }

  /// The player [run] drives, without [start]'s channel and menu entry.
  @visibleForTesting
  static void usePlayer(Player? player) => _player = player;

  /// The desktop layout's handler, while it shows; null as it goes.
  static void screen(UrlScreenActions? actions) {
    _screen = actions;
    // A moment for the saved queue to come back, so a cold start's next skips
    // the song it restores rather than an empty queue.
    if (actions != null && _late != null) {
      _late!.cancel();
      _late = Timer(const Duration(milliseconds: 800), _flush);
    }
  }

  static Future<Object?> _call(MethodCall call) async {
    if (call.method == 'open' && call.arguments is String) _take(call.arguments as String);
    return null;
  }

  static void _take(String url) {
    final action = parseUrlAction(url);
    if (action == null) {
      log('url actions: not one Cascade knows');
      return;
    }
    if (_late != null) {
      _waiting.add(action);
      return;
    }
    run(action);
  }

  static void _flush() {
    _late?.cancel();
    _late = null;
    final now = [..._waiting];
    _waiting.clear();
    for (final a in now) {
      run(a);
    }
  }

  /// Runs [action]: from the system, or from a test.
  static void run(UrlAction action) {
    final p = _player;
    if (p == null) return;
    log('url action: ${action.kind.name}');
    final work = switch (action.kind) {
      UrlActionKind.show => bringForward(),
      // Shown first, so what it opens is seen; without the desktop layout,
      // showing the window is all there is to do.
      UrlActionKind.compact || UrlActionKind.nowPlaying || UrlActionKind.lyrics => bringForward().then((_) => _screen?.call(action)),
      _ => runPlayback(p, action),
    };
    work?.catchError((Object e) => log('url action ${action.kind.name}: $e'));
  }

  /// The window in front, out of the Dock or taskbar if it was minimized.
  static Future<void> bringForward() async {
    try {
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
    } catch (e) {
      log('url actions: could not bring the window forward: $e');
    }
  }
}

/// Runs a playback action on [p], or on the open video: a link's, and the
/// control server's (platform/stream_control.dart). The ones that open a screen
/// are not playback, and do nothing here.
Future<void>? runPlayback(Player p, UrlAction action) {
  final video = videoSession.value;
  Future<void>? work;
  switch (action.kind) {
    case UrlActionKind.playPause:
      work = video != null ? (video.playing ? video.pause() : video.play()) : p.toggle();
    case UrlActionKind.play:
      work = video != null ? video.play() : p.setPlaying(true);
    case UrlActionKind.pause:
      work = video != null ? video.pause() : p.setPlaying(false);
    case UrlActionKind.next:
      if (video != null) {
        video.next();
      } else {
        work = p.next();
      }
    case UrlActionKind.previous:
      if (video != null) {
        video.prev();
      } else {
        work = p.prev();
      }
    case UrlActionKind.seek:
      if (video != null) {
        work = video.seek(seekTarget(action, video.position, video.length));
      } else if (p.song != null) {
        work = p.seek(seekTarget(action, p.position, p.length));
      }
    case UrlActionKind.volume:
      if (video != null) {
        video.setVolume(volumeTarget(action, video.volume));
      } else {
        work = p.setVolume(volumeTarget(action, p.volume));
      }
    case UrlActionKind.like:
      // A video has no like: the heart is not for the paused song behind it.
      if (video == null) p.toggleLike();
    case UrlActionKind.shuffle:
      work = p.toggleShuffle();
    case UrlActionKind.repeat:
      p.toggleRepeat();
    default:
  }
  return work;
}
