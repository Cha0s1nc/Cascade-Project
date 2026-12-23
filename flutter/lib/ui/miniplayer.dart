// The miniplayer: the main window shrunk to a small player that stays on top,
// and put back where it was on the way out. The full window's screens stay
// built behind it, undrawn, so coming back lands on the same page at the same
// scroll. Which of its three layouts shows depends only on the window's height
// (the desktop's src/core/miniplayer.ts): a strip, the cover, or the cover
// with lyrics or Up Next under it.
// ponytail: one window, not a second one beside the main window as on the
// desktop; that can come with multi-window support.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show PlatformDispatcher, PointerDeviceKind;

import 'package:flutter/gestures.dart' show GestureBinding, PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'package:cascade/core/log.dart';
import 'package:cascade/core/nav.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/ui/desktop.dart';
import 'package:cascade/ui/now_playing.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/title_bar.dart';
import 'package:cascade/ui/widgets.dart';

const miniWidth = 320.0, miniMinHeight = 116.0, miniMaxHeight = 900.0, miniStripHeight = 120.0;
const _panelHeight = 340.0;

enum MiniSize { strip, cover, panel }

/// The layout a window this high shows. A little room under the cover still
/// counts as the cover, so a few pixels of drag change nothing.
MiniSize miniSizeOf(double height, double width) => height < 180
    ? MiniSize.strip
    : height < width + 60
    ? MiniSize.cover
    : MiniSize.panel;

/// The window height that fits [s].
double miniHeightFor(MiniSize s, double width) => switch (s) {
  MiniSize.strip => miniStripHeight,
  MiniSize.cover => width,
  MiniSize.panel => width + _panelHeight,
};

MiniSize nextMiniSize(double height, double width) => MiniSize.values[(miniSizeOf(height, width).index + 1) % 3];

/// [window] moved the least that puts all of it inside [area].
Rect keptInside(Rect window, Rect area) => Rect.fromLTWH(
  max(area.left, min(window.left, area.right - window.width)),
  max(area.top, min(window.top, area.bottom - window.height)),
  window.width,
  window.height,
);

final miniMode = ValueNotifier(false);

/// What the full window goes back to, and the shell's own page history and
/// Now Playing, which menus here open things in.
typedef _Return = ({Rect bounds, bool maximized, bool fullScreen, FocusNode? focus});
_Return? _before;
Nav? _nav;
NowPlaying? _np;
bool _switching = false;

/// The free part of the screen the pointer is on, or null when the system
/// will not say (Wayland).
Future<Rect?> _screen() async {
  try {
    final a = await calcWindowPosition(Size.zero, Alignment.topLeft), b = await calcWindowPosition(Size.zero, Alignment.bottomRight);
    final r = Rect.fromPoints(a, b);
    return r.width < miniWidth || r.height < miniMinHeight ? null : r;
  } catch (_) {
    return null;
  }
}

Future<void> openMiniplayer(BuildContext context) async {
  if (!inlineTitleBar || miniMode.value || _switching) return;
  _switching = true;
  _nav = NavScope.maybeRead(context);
  _np = NowPlayingScope.maybeRead(context);
  final focus = FocusManager.instance.primaryFocus;
  try {
    final prefs = await SharedPreferences.getInstance();
    final kept = prefs.get('miniplayerHeight');
    final height = kept is num && kept >= 100 && kept <= miniMaxHeight ? max(miniMinHeight, kept.toDouble()) : miniStripHeight;
    final maximized = await windowManager.isMaximized(), fullScreen = await windowManager.isFullScreen();
    // First the look, then the window: the full screens never see it small.
    miniMode.value = true;
    if (fullScreen) {
      await windowManager.setFullScreen(false);
      for (var i = 0; i < 60 && await windowManager.isFullScreen(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    if (maximized) await windowManager.unmaximize();
    final now = await windowManager.getBounds();
    _before = (bounds: now, maximized: maximized, fullScreen: fullScreen, focus: focus);
    final x = prefs.getDouble('miniplayerX'), y = prefs.getDouble('miniplayerY'), screen = await _screen();
    var to = Rect.fromLTWH(x ?? now.right - miniWidth - 24, y ?? now.top + 24, miniWidth, height);
    // ponytail: with more than one screen a kept place is trusted unless it is
    // partly on this one; only the pointer's screen can be asked about.
    if (screen != null && (x == null || PlatformDispatcher.instance.displays.length < 2 || to.overlaps(screen))) to = keptInside(to, screen);
    await windowManager.setPreventClose(true);
    await windowManager.setMinimumSize(const Size(miniWidth, miniMinHeight));
    await windowManager.setMaximumSize(const Size(miniWidth, miniMaxHeight));
    await windowManager.setBounds(to);
    if (Platform.isLinux) {
      // GTK counts the shadow it draws around the window in these limits but
      // not in the size, so the window comes out narrower by the shadow.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final shadow = miniWidth - (await windowManager.getBounds()).width;
      if (shadow > 0 && shadow < 200) {
        await windowManager.setMaximumSize(Size(miniWidth + shadow, miniMaxHeight + shadow));
        await windowManager.setMinimumSize(Size(miniWidth + shadow, miniMinHeight + shadow));
        await windowManager.setBounds(to);
      }
    }
    await windowManager.setAlwaysOnTop(true);
    if (Platform.isMacOS) await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);
  } catch (e) {
    log('miniplayer: $e');
  } finally {
    _switching = false;
  }
}

Future<void> closeMiniplayer() async {
  if (!miniMode.value || _switching) return;
  _switching = true;
  final back = _before;
  try {
    await _keepPlace();
    if (Platform.isMacOS) await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: true);
    await windowManager.setPreventClose(false);
    await windowManager.setAlwaysOnTop(false);
    await windowManager.setMaximumSize(const Size(30000, 30000));
    await windowManager.setMinimumSize(fullMinimumSize);
    if (back != null) {
      await windowManager.setBounds(back.bounds);
      if (back.maximized) await windowManager.maximize();
      if (back.fullScreen) await windowManager.setFullScreen(true);
      // The full screens come back once the window has their size, so nothing
      // is laid out small (which would lose the scroll position).
      for (var i = 0; i < 30; i++) {
        final v = PlatformDispatcher.instance.implicitView;
        if (v == null || v.physicalSize.width / v.devicePixelRatio >= back.bounds.width - 24) break;
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
    }
  } catch (e) {
    log('miniplayer: $e');
  } finally {
    miniMode.value = false;
    _switching = false;
    final focus = back?.focus;
    WidgetsBinding.instance.addPostFrameCallback((_) => focus?.context != null ? focus!.requestFocus() : null);
  }
}

Future<void> _keepPlace() async {
  final b = await windowManager.getBounds(), prefs = await SharedPreferences.getInstance();
  if (b.width > miniWidth + 40) return; // not small yet, or no longer
  await prefs.setInt('miniplayerHeight', b.height.round());
  await prefs.setDouble('miniplayerX', b.left);
  await prefs.setDouble('miniplayerY', b.top);
}

/// The app's screens, with the miniplayer over them while it shows. They keep
/// the size they last had, undrawn and with their animations stopped.
class MiniplayerHost extends StatefulWidget {
  const MiniplayerHost({super.key, required this.child});
  final Widget child;

  @override
  State<MiniplayerHost> createState() => _MiniplayerHostState();
}

class _MiniplayerHostState extends State<MiniplayerHost> {
  MediaQueryData? _media;
  Size? _size;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: miniMode,
    child: widget.child,
    builder: (context, mini, child) => LayoutBuilder(
      builder: (context, box) {
        if (!mini || _size == null) {
          _media = MediaQuery.of(context);
          _size = box.biggest;
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: mini,
              child: TickerMode(
                enabled: !mini,
                child: ExcludeFocus(
                  excluding: mini,
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: _size!.width,
                    maxWidth: _size!.width,
                    minHeight: _size!.height,
                    maxHeight: _size!.height,
                    child: MediaQuery(data: _media!, child: child!),
                  ),
                ),
              ),
            ),
            if (mini) const MiniplayerView(),
          ],
        );
      },
    ),
  );
}

class MiniplayerView extends StatefulWidget {
  const MiniplayerView({super.key});

  @override
  State<MiniplayerView> createState() => _MiniplayerViewState();
}

class _MiniplayerViewState extends State<MiniplayerView> with WindowListener {
  final Nav _pages = _nav ?? Nav();
  final NowPlaying _panels = _np ?? NowPlaying();
  late final bool _wasOpen = _panels.open;
  bool _hover = false, _queue = false, _showVolume = false;
  Timer? _keep, _volumeOff;

  @override
  void initState() {
    super.initState();
    _wasOpen;
    // Go to album and the like: the page opens in the full window.
    _pages.addListener(closeMiniplayer);
    _panels.addListener(_opened);
    if (inlineTitleBar) windowManager.addListener(this);
  }

  void _opened() => _panels.open && !_wasOpen ? closeMiniplayer() : null;

  @override
  void dispose() {
    _keep?.cancel();
    _volumeOff?.cancel();
    _pages.removeListener(closeMiniplayer);
    _panels.removeListener(_opened);
    if (inlineTitleBar) windowManager.removeListener(this);
    super.dispose();
  }

  void _place() {
    _keep?.cancel();
    _keep = Timer(const Duration(milliseconds: 400), () => _switching || !miniMode.value ? null : _keepPlace().ignore());
  }

  @override
  void onWindowResize() => _place();
  @override
  void onWindowMove() => _place();
  // The system's close button goes back rather than quitting.
  @override
  void onWindowClose() => closeMiniplayer();

  void _pointer(bool over) {
    setState(() => _hover = over);
    if (inlineTitleBar && Platform.isMacOS && !_switching) windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: over).ignore();
  }

  void _volume(Player p, double by) {
    p.setVolume((p.volume + by).clamp(0, 1).toDouble());
    _volumeOff?.cancel();
    _volumeOff = Timer(const Duration(milliseconds: 1200), () => mounted ? setState(() => _showVolume = false) : null);
    setState(() => _showVolume = true);
  }

  /// The size button: strip, cover, cover with a panel, and around again.
  Future<void> _step(bool still) async {
    if (!inlineTitleBar) return;
    final b = await windowManager.getBounds(), screen = await _screen();
    var to = Rect.fromLTWH(b.left, b.top, b.width, miniHeightFor(nextMiniSize(b.height, b.width), b.width));
    if (screen != null && to.overlaps(screen)) to = keptInside(to, screen);
    await windowManager.setBounds(to, animate: !still);
  }

  @override
  Widget build(BuildContext context) {
    final p = PlayerScope.of(context);
    final still = calm(context);
    // A small window is not a phone: controls keep a mouse's sizes, which go by
    // the width.
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(size: Size(1200, media.size.height)),
      child: NavScope(
        nav: _pages,
        child: NowPlayingScope(
          np: _panels,
          // Its own messages (Undo, say); the app's wait for the full window.
          child: ScaffoldMessenger(
            child: CallbackShortcuts(
              bindings: {const SingleActivator(LogicalKeyboardKey.escape): closeMiniplayer, ...playbackShortcuts(p)},
              child: Focus(
                autofocus: true,
                child: MouseRegion(
                  onEnter: (_) => _pointer(true),
                  onExit: (_) => _pointer(false),
                  child: Scaffold(
                    backgroundColor: K.panel,
                    body: LayoutBuilder(
                      builder: (context, box) {
                        final size = miniSizeOf(box.maxHeight, box.maxWidth);
                        final controls = _Controls(p: p, onSize: () => _step(still), size: size);
                        return Column(
                          children: [
                            SizedBox(
                              height: size == MiniSize.panel ? box.maxWidth : box.maxHeight,
                              child: _wheel(p, size == MiniSize.strip ? controls : _cover(p, controls)),
                            ),
                            if (size == MiniSize.panel) Expanded(child: _panel(p)),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The wheel, or two fingers, over the player changes the volume; over the
  /// lyrics or the queue it scrolls them. Dragging it moves the window.
  Widget _wheel(Player p, Widget child) => Listener(
    onPointerSignal: (e) {
      if (e is! PointerScrollEvent || e.scrollDelta.dy == 0) return;
      GestureBinding.instance.pointerSignalResolver.register(e, (_) => _volume(p, e.scrollDelta.dy > 0 ? -0.04 : 0.04));
    },
    onPointerPanZoomUpdate: (e) => e.panDelta.dy == 0 ? null : _volume(p, e.panDelta.dy / 400),
    child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      supportedDevices: const {PointerDeviceKind.mouse, PointerDeviceKind.touch, PointerDeviceKind.stylus},
      onPanStart: (_) => inlineTitleBar ? windowManager.startDragging().ignore() : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          if (_showVolume)
            Center(
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(color: K.surface, borderRadius: BorderRadius.circular(99)),
                  child: RollingText(volumeLabel(p.volume), style: ts(14, w: FontWeight.w600, tab: true)),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _cover(Player p, Widget controls) {
    final song = p.song;
    final show = _hover || !p.playing || p.error != null || _showVolume;
    return Stack(
      fit: StackFit.expand,
      children: [
        Semantics(
          button: true,
          label: 'Back to the full window',
          child: GestureDetector(
            onTap: closeMiniplayer,
            child: Cover(song?.art ?? [K.surface2, K.surface], image: song?.image, radius: 0),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: AnimatedOpacity(
            opacity: show ? 1 : 0,
            alwaysIncludeSemantics: true,
            duration: Motion.fast,
            child: Container(
              padding: const EdgeInsets.only(top: 24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [K.panel.withValues(alpha: 0), K.panel.withValues(alpha: 0.88), K.panel.withValues(alpha: 0.96)],
                  stops: const [0, 0.35, 1],
                ),
              ),
              child: SizedBox(height: miniStripHeight, child: controls),
            ),
          ),
        ),
      ],
    );
  }

  Widget _panel(Player p) {
    final song = p.song;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      for (final (label, queue) in [('Lyrics', false), ('Up next', true)])
                        Semantics(
                          selected: _queue == queue,
                          child: Hover(
                            onTap: () => setState(() => _queue = queue),
                            builder: (_, on) => Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              child: Text(
                                label,
                                style: ts(13, w: FontWeight.w600, c: _queue == queue ? K.accent : (on ? K.text : K.text2)),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_queue) ...[
                IconBtn(Icons.shuffle_rounded, 'Shuffle', p.toggleShuffle, color: p.shuffle ? K.accent : K.text2, size: 16),
                IconBtn(
                  p.repeat == Repeat.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                  'Repeat',
                  p.toggleRepeat,
                  color: p.repeat == Repeat.off ? K.text2 : K.accent,
                  size: 16,
                ),
                IconBtn(
                  Icons.all_inclusive_rounded,
                  p.settings.autoMix ? 'Turn off Auto-mix' : 'Turn on Auto-mix',
                  () => setState(() => p.settings.setAutoMix(!p.settings.autoMix)),
                  color: p.settings.autoMix ? K.accent : K.text2,
                  size: 16,
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: _queue
                ? const QueuePanel()
                : song == null || song.live
                ? Center(
                    child: Text('No lyrics for this one.', style: ts(13, c: K.text2)),
                  )
                : LyricsPanel(key: ValueKey(song.id), song: song, size: 21),
          ),
        ],
      ),
    );
  }
}

/// The song, the transport and the seek bar: the strip, and over the cover.
class _Controls extends StatelessWidget {
  const _Controls({required this.p, required this.onSize, required this.size});
  final Player p;
  final VoidCallback onSize;
  final MiniSize size;

  @override
  Widget build(BuildContext context) {
    final song = p.song, strip = size == MiniSize.strip;
    Widget back(Widget child) => GestureDetector(
      onTap: closeMiniplayer,
      child: MouseRegion(cursor: SystemMouseCursors.click, child: child),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 8, 4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              if (strip) ...[
                back(Cover(song?.art ?? [K.surface2, K.surface], image: song?.image, size: 42, radius: 8)),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: back(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Marquee(song?.title ?? 'Nothing playing', style: ts(13, w: FontWeight.w600)),
                      if ((p.error ?? song?.artist ?? '').isNotEmpty) FullText(p.error ?? song!.artist, style: ts(12, c: p.error == null ? K.text2 : K.error)),
                    ],
                  ),
                ),
              ),
              IconBtn(
                size == MiniSize.panel ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
                switch (size) {
                  MiniSize.strip => 'Show the cover',
                  MiniSize.cover => 'Show lyrics and up next',
                  MiniSize.panel => 'Shrink to a strip',
                },
                onSize,
                size: 16,
              ),
              IconBtn(Icons.open_in_full_rounded, 'Back to the full window', closeMiniplayer, size: 14),
            ],
          ),
          SizedBox(
            height: 34,
            child: Row(
              children: [
                if (song != null) LikeButton(p: p, size: 16) else const SizedBox(width: 28),
                const Spacer(),
                IconBtn(Icons.skip_previous_rounded, 'Previous', p.prev, color: K.text, size: 20),
                const SizedBox(width: 4),
                PlayCircle(playing: p.playing, onTap: p.toggle, size: 30),
                const SizedBox(width: 4),
                IconBtn(Icons.skip_next_rounded, 'Next', p.next, color: K.text, size: 20),
                const Spacer(),
                VolumeControl(p: p, width: 60),
              ],
            ),
          ),
          SizedBox(height: 22, child: song?.live == true ? _live() : _seek()),
        ],
      ),
    );
  }

  Widget _live() => Center(child: Text('LIVE', style: Txt.caps(K.accent)));

  Widget _seek() {
    final length = p.length, style = ts(11, w: FontWeight.w500, c: K.text3, tab: true);
    return Row(
      children: [
        SizedBox(
          width: 38,
          child: RollingText(fmt(p.position), textAlign: TextAlign.right, style: style),
        ),
        Expanded(
          child: ThinBar(value: length > 0 ? p.position / length : 0, onChanged: length > 0 ? (v) => p.seek(v * length) : null),
        ),
        SizedBox(width: 42, child: RollingText(length > 0 ? '-${fmt(max(0, length - p.position))}' : '', style: style)),
      ],
    );
  }
}

/// One line that slides to its end and back when it does not fit, or is cut
/// with a tooltip when motion is reduced.
class Marquee extends StatefulWidget {
  const Marquee(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;

  @override
  State<Marquee> createState() => _MarqueeState();
}

class _MarqueeState extends State<Marquee> with SingleTickerProviderStateMixin {
  // Made here, not when first used: that could be in dispose, too late to.
  late final AnimationController _c;
  double _over = 0;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _run(double over) {
    if (over == _over) return;
    _over = over;
    _c.stop();
    _c.value = 0;
    // 30 px a second, resting at both ends (the intervals below).
    if (over > 0) _c.repeat(reverse: true, period: Duration(milliseconds: (over / 30 * 1000 / 0.6).round() + 1500));
  }

  @override
  Widget build(BuildContext context) {
    if (calm(context)) {
      _run(0);
      return FullText(widget.text, style: widget.style);
    }
    return LayoutBuilder(
      builder: (context, box) {
        final t = TextPainter(
          text: TextSpan(text: widget.text, style: widget.style),
          maxLines: 1,
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final over = max(0.0, t.width - box.maxWidth);
        final height = t.height;
        t.dispose();
        _run(over.ceilToDouble());
        if (over == 0) return Text(widget.text, maxLines: 1, softWrap: false, style: widget.style);
        return ClipRect(
          child: SizedBox(
            height: height,
            width: box.maxWidth,
            child: AnimatedBuilder(
              animation: _c,
              builder: (_, child) => Transform.translate(
                offset: Offset(-_over * const Interval(0.2, 0.8, curve: Curves.easeInOut).transform(_c.value), 0),
                child: child,
              ),
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                maxWidth: double.infinity,
                child: Text(widget.text, maxLines: 1, softWrap: false, style: widget.style),
              ),
            ),
          ),
        );
      },
    );
  }
}
