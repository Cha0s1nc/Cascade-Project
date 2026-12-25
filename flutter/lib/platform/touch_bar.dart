// The Mac's Touch Bar, drawn natively by macos/Runner/TouchBar.swift: browsing
// controls, and playback controls in Now Playing and Compact mode. This side tells
// it what to show and runs its taps through the same actions as the app's own
// buttons. Only the desktop layout has it; the phone layout on a Mac does not.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:cascade/core/data.dart';
import 'package:cascade/core/log.dart';

/// What the Touch Bar shows, in the keys TouchBar.swift reads. Position is in
/// whole seconds, so a playing song sends one update a second, not a frame's worth.
Map<String, Object?> touchBarState({
  required Song? song,
  bool back = false,
  String? coverFile,
  Map<String, String>? headers,
  required bool playing,
  required double position,
  required double length,
  required bool liked,
  required double volume,
  required bool nowPlaying,
  bool compact = false,
  required bool lyrics,
  required bool canBack,
  required bool calm,
  required int accent,
}) => {
  'hasSong': song != null,
  'songId': song?.id ?? '',
  // Which way the song card slides on a change: back when the last skip went back.
  'back': back,
  'title': song?.title ?? '',
  'artist': song?.artist ?? '',
  // A downloaded cover is read from disk; the server's needs the session's headers.
  if (coverFile != null) 'file': coverFile else if (song?.image != null) ...{'image': song!.image, 'headers': headers ?? const {}},
  'playing': song != null && playing,
  'position': position.floorToDouble(),
  'length': length,
  'liked': song != null && liked,
  'volume': volume,
  // Compact mode is a player and nothing else, so it always has the Now
  // Playing set; its down arrow opens the full window.
  'nowPlaying': nowPlaying || compact,
  'compact': compact,
  'lyrics': lyrics,
  'canBack': canBack,
  'calm': calm,
  'accent': accent,
};

/// A tap on the Touch Bar, as the action the app runs for it.
typedef TouchBarActions = ({
  void Function() back,
  void Function() search,
  void Function() prev,
  void Function() playPause,
  void Function() next,
  void Function() open,
  void Function() lyrics,
  void Function() like,
  void Function(double seconds) seek,
  void Function(double volume) volume,
});

class TouchBar {
  TouchBar._(this._state, this._actions);

  static const _channel = MethodChannel('cascade/touchbar');
  final Map<String, Object?> Function() _state;
  final TouchBarActions _actions;
  String? _sent;

  /// The Touch Bar on a Mac, null elsewhere. Call [update] whenever anything
  /// [state] reads may have changed; only real changes go across.
  static TouchBar? attach(Map<String, Object?> Function() state, TouchBarActions actions) {
    if (!Platform.isMacOS) return null;
    final bar = TouchBar._(state, actions);
    _channel.setMethodCallHandler(bar._tap);
    bar.update();
    return bar;
  }

  Future<void> _tap(MethodCall call) async {
    final a = _actions;
    switch (call.method) {
      case 'seek':
        a.seek((call.arguments as num).toDouble());
      case 'volume':
        a.volume((call.arguments as num).toDouble());
      case 'tap':
        switch (call.arguments) {
          case 'back':
            a.back();
          case 'search':
            a.search();
          case 'prev':
            a.prev();
          case 'playPause':
            a.playPause();
          case 'next':
            a.next();
          case 'open':
            a.open();
          case 'lyrics':
            a.lyrics();
          case 'like':
            a.like();
        }
    }
  }

  void update() {
    final state = _state();
    final json = jsonEncode(state);
    if (json == _sent) return;
    _sent = json;
    _channel.invokeMethod('state', state).catchError((Object e) => log('touch bar: $e'));
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
    _channel.invokeMethod('clear').catchError((Object e) => log('touch bar: $e'));
  }
}
