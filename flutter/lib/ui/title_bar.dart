// The in-line title bar on Windows and Linux, like Electron's
// titleBarOverlay: the OS title bar is hidden (window_manager) and Cascade's
// top bar is the title bar. Empty space drags the window, a double click
// maximizes it, and the window buttons are drawn here in the OS's style.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cascade/core/log.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/window_place.dart';
import 'package:cascade/ui/compact_mode.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'package:cascade/ui/widgets.dart';

/// Whether the window is ours to draw (desktop builds, not tests or Android).
bool inlineTitleBar = false;

/// Hide the OS title bar. Called once from main on Windows, Linux and macOS.
/// The Mac keeps its own traffic lights, over the left end of Cascade's bar
/// (Electron's titleBarStyle hidden); elsewhere Cascade draws the buttons.
Future<void> setUpWindow() async {
  if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
  await windowManager.ensureInitialized();
  await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: Platform.isMacOS);
  await windowManager.setMinimumSize(_minSize);
  inlineTitleBar = true;
  try {
    await _placeWindow();
  } catch (e) {
    log('window: placing it failed: $e');
  } finally {
    // The Mac's window starts hidden (MainFlutterWindow.swift) so it is never
    // seen at the runner's size first; Windows and Linux show on the first frame.
    if (Platform.isMacOS) await windowManager.show();
  }
  windowManager.addListener(_WindowKeeper());
}

const _windowStateKey = 'windowState';

/// The window's last normal (not maximized or full screen) bounds, kept so a
/// maximized window still saves where it goes back to.
Rect? _normalBounds;
Rect? get normalWindowBounds => _normalBounds;

/// The free part of each screen, or none when the system will not say.
Future<List<Rect>> _workAreas() async {
  final displays = await screenRetriever.getAllDisplays();
  return [
    for (final d in displays)
      if ((d.visibleSize ?? d.size) case final size when size.width > 0 && size.height > 0) (d.visiblePosition ?? Offset.zero) & size,
  ];
}

/// Opens the window where it last was ([windowBoundsToRestore]), or at the
/// default in the middle of the main screen.
Future<void> _placeWindow() async {
  final prefs = await SharedPreferences.getInstance();
  Object? saved;
  try {
    saved = jsonDecode(prefs.getString(_windowStateKey) ?? 'null');
  } catch (_) {}
  final areas = await _workAreas();
  final restore = windowBoundsToRestore(saved, areas, _minSize);
  if (restore != null) {
    _normalBounds = restore.bounds;
    await windowManager.setBounds(restore.bounds);
    if (restore.maximized) {
      // On Windows maximizing also shows the window, so it waits for the first
      // frame, or the window would show blank first.
      if (Platform.isWindows) {
        WidgetsBinding.instance.addPostFrameCallback((_) => windowManager.maximize().ignore());
      } else {
        await windowManager.maximize();
      }
    }
    return;
  }
  Rect? home;
  try {
    final p = await screenRetriever.getPrimaryDisplay();
    home = (p.visiblePosition ?? Offset.zero) & (p.visibleSize ?? p.size);
  } catch (_) {}
  home ??= areas.isEmpty ? null : areas.first;
  // No screen to go by (Wayland may not say): the default size wherever the
  // system puts it.
  if (home == null || home.isEmpty) {
    await windowManager.setSize(defaultWindowSize);
    return;
  }
  _normalBounds = defaultWindowBounds(home, _minSize);
  await windowManager.setBounds(_normalBounds);
}

/// Where the full window opens next time.
Future<void> keepWindowPlace(Rect normal, bool maximized) async {
  _normalBounds = normal;
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_windowStateKey, jsonEncode(windowStateJson(normal, maximized)));
}

/// Saves the full window's place as it moves, half a second after it stops,
/// never Compact mode's (which keeps its own, see compact_mode.dart).
class _WindowKeeper with WindowListener {
  Timer? _later;

  void _soon() {
    _later?.cancel();
    _later = Timer(const Duration(milliseconds: 500), () => _save().ignore());
  }

  Future<void> _save() async {
    try {
      if (compactShowing || await windowManager.isFullScreen() || await windowManager.isMinimized()) return;
      final maximized = await windowManager.isMaximized();
      if (!maximized) {
        final b = await windowManager.getBounds();
        if (compactShowing) return; // it opened while we asked
        _normalBounds = b;
      }
      final normal = _normalBounds;
      if (normal == null) return;
      await keepWindowPlace(normal, maximized);
    } catch (e) {
      log('window: saving its place failed: $e');
    }
  }

  @override
  void onWindowResize() => _soon();
  @override
  void onWindowResized() => _soon();
  @override
  void onWindowMove() => _soon();
  @override
  void onWindowMoved() => _soon();
  @override
  void onWindowMaximize() => _soon();
  @override
  void onWindowUnmaximize() => _soon();
}

/// The narrowest the window may be, as last applied.
Size _minSize = const Size(420, 520);
Size get fullMinimumSize => _minSize;

/// The narrowest the window may be for [s]: the compact desktop layout stops
/// at 640 px of layout (so wider by the interface size), the phone layout at 420.
Size minimumWindowSize(Settings s) => Size(s.narrowLayout == 'compact' ? 640 * s.uiScale : 420, 520);

/// Applies [minimumWindowSize], widening the window if it is narrower now.
Future<void> applyMinimumSize(Settings s) async {
  final min = minimumWindowSize(s);
  if (min == _minSize) return;
  _minSize = min;
  if (!inlineTitleBar || compactMode.value) return;
  await windowManager.setMinimumSize(min);
  final size = await windowManager.getSize();
  if (size.width < min.width) await windowManager.setSize(Size(min.width, size.height));
}

/// The window's corner radius on Linux, matching GTK's frame (the runner's
/// CSS). Square when maximized or full screen; elsewhere the OS rounds.
const windowRadius = 12.0;

/// Clips the whole app to rounded corners on Linux, where the window itself
/// is see-through; anywhere else it is just [child].
class RoundedWindow extends StatefulWidget {
  const RoundedWindow({super.key, required this.child});
  final Widget child;

  @override
  State<RoundedWindow> createState() => _RoundedWindowState();
}

class _RoundedWindowState extends State<RoundedWindow> with WindowListener {
  bool _square = false;
  final _on = inlineTitleBar && Platform.isLinux;

  @override
  void initState() {
    super.initState();
    if (!_on) return;
    windowManager.addListener(this);
    _check();
  }

  @override
  void dispose() {
    if (_on) windowManager.removeListener(this);
    super.dispose();
  }

  Future<void> _check() async {
    final square = await windowManager.isMaximized() || await windowManager.isFullScreen();
    if (mounted && square != _square) setState(() => _square = square);
  }

  @override
  void onWindowMaximize() => _check();
  @override
  void onWindowUnmaximize() => _check();
  @override
  void onWindowEnterFullScreen() => _check();
  @override
  void onWindowLeaveFullScreen() => _check();

  @override
  Widget build(BuildContext context) => !_on || _square ? widget.child : ClipRRect(borderRadius: BorderRadius.circular(windowRadius), child: widget.child);
}

/// Width the window buttons take on the right of the bar.
double get windowButtonsWidth => !inlineTitleBar || Platform.isMacOS ? 0 : (Platform.isWindows ? 138 : 108);

/// Room at the left end of the bar for the Mac's traffic lights, as the desktop app's 80 px
/// padding there (Cascade's bar adds its own 12).
double get windowButtonsLeading => inlineTitleBar && Platform.isMacOS ? 78 : 0;

/// Drags the window from empty space; double click maximizes.
class TitleBarDrag extends StatelessWidget {
  const TitleBarDrag({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => inlineTitleBar ? DragToMoveArea(child: child) : child;
}

/// Minimize, maximize and close: Windows caption buttons flush right, or
/// GNOME's round ones. ponytail: always on the right in this order; reading
/// gtk-decoration-layout for left-side buttons can come when someone needs it.
class WindowButtons extends StatefulWidget {
  const WindowButtons({super.key});

  @override
  State<WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<WindowButtons> with WindowListener {
  bool _max = false;

  @override
  void initState() {
    super.initState();
    if (!inlineTitleBar) return;
    windowManager.addListener(this);
    windowManager.isMaximized().then((m) => mounted ? setState(() => _max = m) : null);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _max = true);
  @override
  void onWindowUnmaximize() => setState(() => _max = false);

  void _toggleMax() => _max ? windowManager.unmaximize() : windowManager.maximize();

  @override
  Widget build(BuildContext context) {
    // The Mac draws its own, at the other end of the bar (windowButtonsLeading).
    if (!inlineTitleBar || Platform.isMacOS) return const SizedBox.shrink();
    if (Platform.isWindows) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Caption(Icons.remove_rounded, 'Minimize', windowManager.minimize),
          _Caption(_max ? Icons.filter_none_rounded : Icons.crop_square_rounded, _max ? 'Restore' : 'Maximize', _toggleMax, iconSize: _max ? 13 : 15),
          _CloseTip(child: _Caption(Icons.close_rounded, 'Close', windowManager.close, close: true)),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          _Round(Icons.remove_rounded, 'Minimize', windowManager.minimize),
          _Round(_max ? Icons.filter_none_rounded : Icons.crop_square_rounded, _max ? 'Restore' : 'Maximize', _toggleMax),
          _CloseTip(child: _Round(Icons.close_rounded, 'Close', windowManager.close)),
        ],
      ),
    );
  }
}

/// The window's close button, which closes Cascade. The first time it is
/// hovered while Now Playing is open, it says so and points to the title in
/// the middle of the bar, which closes Now Playing; never again after that.
class _CloseTip extends StatefulWidget {
  const _CloseTip({required this.child});
  final Widget child;

  @override
  State<_CloseTip> createState() => _CloseTipState();
}

class _CloseTipState extends State<_CloseTip> {
  static const _key = 'npCloseTipShown';
  // Shown until the saved answer says otherwise, so it cannot show twice.
  bool _shown = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _shown = p.getBool(_key) ?? false);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final np = context.dependOnInheritedWidgetOfExactType<NowPlayingScope>()?.notifier;
    final tip = !_shown && (np?.open ?? false);
    // Seen once the pointer leaves after it showed (onTriggered fires for
    // taps and long presses only, not hover).
    return MouseRegion(
      onExit: tip
          ? (_) {
              setState(() => _shown = true);
              SharedPreferences.getInstance().then((p) => p.setBool(_key, true), onError: (_) => false);
            }
          : null,
      child: Tooltip(
        message: tip ? 'This closes Cascade. To close Now Playing, click Now Playing in the middle of this bar.' : 'Close',
        waitDuration: tip ? Duration.zero : const Duration(milliseconds: 500),
        showDuration: tip ? const Duration(seconds: 6) : const Duration(milliseconds: 1500),
        child: widget.child,
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption(this.icon, this.tip, this.onTap, {this.close = false, this.iconSize = 16});
  final IconData icon;
  final String tip;
  final VoidCallback onTap;
  final bool close;
  final double iconSize;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tip,
    child: Hover(
      onTap: onTap,
      builder: (_, on) => Container(
        width: 46,
        height: 48,
        color: on ? (close ? const Color(0xFFC42B1C) : K.tint.withValues(alpha: 0.08)) : Colors.transparent,
        child: Icon(icon, size: iconSize, color: on && close ? Colors.white : K.text2),
      ),
    ),
  );
}

class _Round extends StatelessWidget {
  const _Round(this.icon, this.tip, this.onTap);
  final IconData icon;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tip,
    child: Hover(
      onTap: onTap,
      builder: (_, on) => Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(color: on ? K.surface2 : K.surface, shape: BoxShape.circle),
        child: Icon(icon, size: 14, color: K.text),
      ),
    ),
  );
}

/// Just a drag strip and the window buttons, for screens without Cascade's
/// top bar (sign-in, and the phone layout in a narrow window). [height] 48
/// matches the desktop layout's top bar, for a copy drawn above a modal
/// barrier so the window can still be moved and closed (the first-run wizard).
class BareTitleBar extends StatelessWidget {
  const BareTitleBar({super.key, this.height = 40});
  final double height;

  @override
  Widget build(BuildContext context) => !inlineTitleBar
      ? const SizedBox.shrink()
      : SizedBox(
          height: height,
          child: const Stack(
            children: [
              Positioned.fill(child: TitleBarDrag(child: SizedBox.expand())),
              Align(alignment: Alignment.centerRight, child: WindowButtons()),
            ],
          ),
        );
}
