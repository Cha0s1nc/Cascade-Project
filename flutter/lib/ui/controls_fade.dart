// Now Playing's and Compact mode's controls fading out: after a while with
// nothing moving (Focus and Compact), and once Cascade's window is not the
// active one (every layout). The song, its lyrics and their credit stay.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'package:cascade/core/settings.dart';
import 'package:cascade/ui/lyrics_view.dart' show styleDesktop;
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/title_bar.dart';
import 'package:cascade/ui/widgets.dart';

/// Whether Cascade's window is the active one. Always true where the window is
/// not ours (a phone).
ValueListenable<bool> get windowActive {
  if (inlineTitleBar && _watch == null) windowManager.addListener(_watch = _ActiveWatch());
  return _active;
}

final _active = ValueNotifier(true);
_ActiveWatch? _watch;

class _ActiveWatch with WindowListener {
  @override
  void onWindowFocus() => _active.value = true;
  @override
  void onWindowBlur() => _active.value = false;
}

/// How long until Focus and Compact mode hide their controls (the Style menu's
/// Hide after).
Duration controlsIdle(Settings s) => Duration(milliseconds: (({...styleDesktop, ...s.shownLyricStyle}['controlsIdleSeconds'] ?? 3) * 1000).round());

/// A switch away and straight back shows no flicker.
const inactiveGrace = Duration(milliseconds: 250);

/// Fades a view's controls: draw them in [Fades] with [controlsHidden]. Any
/// movement over the window brings them back, also while another window is the
/// active one. They still take clicks while hidden: a pointer resting on Pause
/// can press it.
mixin ControlsFade<T extends StatefulWidget> on State<T> {
  bool _hidden = false, _pressed = false, _tabbed = false;
  Timer? _timer;
  late final ValueListenable<bool> _window = windowActive;

  /// Whether they also hide in the active window, when nothing moves.
  bool get fadesWhenIdle;

  /// Told when they hide or come back.
  void controlsFaded(bool hidden) {}

  bool get controlsHidden => _hidden && (fadesWhenIdle || !_window.value);

  @override
  void initState() {
    super.initState();
    _window.addListener(_activeChanged);
    HardwareKeyboard.instance.addHandler(_key);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    wakeControls();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _window.removeListener(_activeChanged);
    HardwareKeyboard.instance.removeHandler(_key);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    super.dispose();
  }

  void _activeChanged() => _window.value ? wakeControls() : _hideAfter(inactiveGrace);

  /// Tab moves to a control, so they must be in sight. Watched here because a
  /// click on the seek bar focuses it too, and that must not keep them up.
  bool _key(KeyEvent e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.tab) {
      _tabbed = true;
      wakeControls();
    }
    return false;
  }

  void wakeControls() {
    if (_hidden) {
      setState(() => _hidden = false);
      controlsFaded(false);
    }
    _hideAfter(controlsIdle(PlayerScope.read(context).settings));
  }

  void _hideAfter(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, _hide);
  }

  void _hide() {
    if (!mounted || (_window.value && !fadesWhenIdle)) return;
    if (_held) return _hideAfter(const Duration(seconds: 1));
    setState(() => _hidden = true);
    controlsFaded(true);
  }

  /// In use: a press or a drag, an open menu, popup or dialog, or a control
  /// the keyboard is on. The last only in the active window; no key reaches
  /// another one, and Flutter takes the focus off it there.
  bool get _held => _pressed || ModalRoute.of(context)?.isCurrent == false || (_window.value && _keyboardOnControl);

  bool get _keyboardOnControl {
    final f = FocusManager.instance.primaryFocus;
    // One with others inside it is a group, not a control.
    if (!_tabbed || f == null || f.children.isNotEmpty) return false;
    var inside = false;
    f.context?.visitAncestorElements((e) => !(inside = e == context));
    return inside;
  }

  /// Every pointer event in the window, the title bar and open menus included.
  void _pointer(PointerEvent e) {
    if (e is PointerHoverEvent) {
      // Hovering means no button is down: a window drag never says it ended.
      _pressed = false;
      // Windows can repeat the last position as windows change places.
      if (e.delta == Offset.zero) return;
    } else if (e is PointerDownEvent) {
      _pressed = true;
      _tabbed = false;
    } else if (e is PointerUpEvent || e is PointerCancelEvent) {
      _pressed = false;
    } else if (e is! PointerMoveEvent && e is! PointerSignalEvent && e is! PointerPanZoomUpdateEvent) {
      return; // the pointer entering or leaving the window
    }
    wakeControls();
  }
}

/// Fades [child] in and out in place. Screen readers keep it.
class Fades extends StatelessWidget {
  const Fades({super.key, required this.hidden, required this.child});
  final bool hidden;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(opacity: hidden ? 0 : 1, duration: Motion.long, alwaysIncludeSemantics: true, child: child);
}
