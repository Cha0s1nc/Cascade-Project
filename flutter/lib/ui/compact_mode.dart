// Compact mode: the main window made small, with the player on top and Lyrics,
// Up next and Library as cards that overlap under it, each a step of the
// cover's color. A click on a card's edge slides the ones below it down. The
// full window's screens stay built behind it, undrawn, so coming back lands on
// the same page at the same scroll. Where the cards sit and when the mode is
// offered are in core/compact.dart. Spec: specs/009-compact-mode.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui show ImageByteFormat;
import 'dart:ui' show PlatformDispatcher, PointerDeviceKind;

import 'package:flutter/gestures.dart' show GestureBinding, PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'package:cascade/core/album_colors.dart';
import 'package:cascade/core/compact.dart';
import 'package:cascade/core/data.dart' show Song;
import 'package:cascade/core/log.dart';
import 'package:cascade/core/nav.dart';
import 'package:cascade/core/tuning_defaults.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/platform/media_controls.dart' show videoSession;
import 'package:cascade/ui/compact_library.dart';
import 'package:cascade/ui/desktop.dart';
import 'package:cascade/ui/lyrics_view.dart' show tuningJson;
import 'package:cascade/ui/now_playing.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/title_bar.dart';
import 'package:cascade/ui/widgets.dart';

const _minSize = Size(compactMinWidth, 116), _noLimit = Size(30000, 30000);

/// [window] moved the least that puts all of it inside [area].
Rect keptInside(Rect window, Rect area) => Rect.fromLTWH(
  max(area.left, min(window.left, area.right - window.width)),
  max(area.top, min(window.top, area.bottom - window.height)),
  window.width,
  window.height,
);

final compactMode = ValueNotifier(false);

/// What the full window goes back to, and the shell's own page history and
/// Now Playing, which menus here open things in.
typedef _Return = ({Rect bounds, bool maximized, bool fullScreen, FocusNode? focus});
_Return? _before;
Nav? _nav;
NowPlaying? _np;
bool _switching = false;

/// The window is Compact mode's, or on its way in or out.
bool get compactShowing => compactMode.value || _switching;

/// The free part of the screen the pointer is on, or null when the system
/// will not say (Wayland).
Future<Rect?> _screen() async {
  try {
    final a = await calcWindowPosition(Size.zero, Alignment.topLeft), b = await calcWindowPosition(Size.zero, Alignment.bottomRight);
    final r = Rect.fromPoints(a, b);
    return r.width < _minSize.width || r.height < _minSize.height ? null : r;
  } catch (_) {
    return null;
  }
}

/// Whether the system holds the window at a screen edge. Only Linux's runner
/// answers (linux/runner/my_application.cc); Windows and the Mac never report
/// a snap as a drag, so there is nothing to ask there.
Future<bool> _snapped() async {
  try {
    return await const MethodChannel('cascade/window').invokeMethod<bool>('isTiled') ?? false;
  } on MissingPluginException {
    return false;
  }
}

/// Into Compact mode. [backTo] is the size the full window returns to when it
/// was made small on the way here; otherwise the one it has now.
Future<void> openCompact(BuildContext context, {Size? backTo}) async {
  if (!inlineTitleBar || compactMode.value || _switching) return;
  _switching = true;
  _nav = NavScope.maybeRead(context);
  _np = NowPlayingScope.maybeRead(context);
  final pinned = PlayerScope.read(context).settings.compactPinned;
  final focus = FocusManager.instance.primaryFocus;
  try {
    final prefs = await SharedPreferences.getInstance();
    double kept(String key, double or, double least) => switch (prefs.get(key)) {
      final num v when v.isFinite => max(least, v.toDouble()),
      _ => or,
    };
    // The MiniPlayer's keys, so where it was left carries over.
    final size = Size(kept('compactWidth', compactMinWidth, compactMinWidth), kept('miniplayerHeight', 540, _minSize.height));
    final maximized = await windowManager.isMaximized(), fullScreen = await windowManager.isFullScreen();
    // First the look, then the window: the full screens never see it small.
    compactMode.value = true;
    if (fullScreen) {
      await windowManager.setFullScreen(false);
      for (var i = 0; i < 60 && await windowManager.isFullScreen(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    if (maximized) await windowManager.unmaximize();
    // Linux still answers with the maximized size right after unmaximizing, so
    // go by the size kept from before.
    final now = (maximized ? normalWindowBounds : null) ?? await windowManager.getBounds(), screen = await _screen();
    var back = backTo == null ? now : now.topLeft & backTo;
    if (backTo != null && screen != null) back = keptInside(back, screen);
    _before = (bounds: back, maximized: maximized, fullScreen: fullScreen, focus: focus);
    // Quitting from Compact mode opens the full window there next time.
    await keepWindowPlace(back, maximized);
    final x = prefs.getDouble('miniplayerX'), y = prefs.getDouble('miniplayerY');
    var to = Offset(x ?? now.right - size.width - 24, y ?? now.top + 24) & size;
    // ponytail: with more than one screen a kept place is trusted unless it is
    // partly on this one; only the pointer's screen can be asked about.
    if (screen != null && (x == null || PlatformDispatcher.instance.displays.length < 2 || to.overlaps(screen))) to = keptInside(to, screen);
    await windowManager.setPreventClose(true);
    await windowManager.setMinimumSize(_minSize);
    if (Platform.isLinux) {
      // GTK counts the shadow it draws around the window in its limits but not
      // in the size. A limit for a moment shows how wide the shadow is.
      await windowManager.setMaximumSize(size);
      await windowManager.setBounds(to);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final shadow = size.width - (await windowManager.getBounds()).width;
      await windowManager.setMaximumSize(_noLimit);
      if (shadow > 0 && shadow < 200) await windowManager.setMinimumSize(Size(_minSize.width + shadow, _minSize.height + shadow));
    }
    await windowManager.setBounds(to);
    await windowManager.setAlwaysOnTop(pinned);
    if (Platform.isMacOS) await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);
  } catch (e) {
    log('compact mode: $e');
  } finally {
    _switching = false;
  }
}

/// Whether the Lyrics card is in view, and the way to turn it over, for the
/// Mac's Touch Bar.
class CompactLyrics extends ValueNotifier<bool> {
  CompactLyrics() : super(false);
  VoidCallback? toggle;
}

final compactLyrics = CompactLyrics();

/// Back to the full window, as it was, or grown to [least] if it was smaller.
Future<void> closeCompact({Size? least}) async {
  if (!compactMode.value || _switching) return;
  _switching = true;
  var back = _before;
  try {
    await _keepPlace();
    if (back != null && least != null) {
      var to = back.bounds.topLeft & Size(max(back.bounds.width, least.width), max(back.bounds.height, least.height));
      if (await _screen() case final screen?) to = keptInside(to.topLeft & Size(min(to.width, screen.width), min(to.height, screen.height)), screen);
      back = (bounds: to, maximized: back.maximized, fullScreen: back.fullScreen, focus: back.focus);
    }
    if (Platform.isMacOS) await windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: true);
    await windowManager.setPreventClose(false);
    await windowManager.setAlwaysOnTop(false);
    await windowManager.setMinimumSize(fullMinimumSize);
    if (back != null) {
      await windowManager.setBounds(back.bounds);
      // The full screens come back once the window has their size, so nothing
      // is laid out small (which would lose the scroll position). Maximizing
      // waits for it too: Linux would otherwise unmaximize to the small size.
      for (var i = 0; i < 30; i++) {
        if ((_viewSize()?.width ?? double.infinity) >= back.bounds.width - 24) break;
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      if (back.maximized) await windowManager.maximize();
      if (back.fullScreen) await windowManager.setFullScreen(true);
    }
  } catch (e) {
    log('compact mode: $e');
  } finally {
    compactMode.value = false;
    _switching = false;
    final focus = back?.focus;
    WidgetsBinding.instance.addPostFrameCallback((_) => focus?.context != null ? focus!.requestFocus() : null);
  }
}

Future<void> _keepPlace() async {
  final b = await windowManager.getBounds(), prefs = await SharedPreferences.getInstance();
  await prefs.setInt('miniplayerHeight', b.height.round());
  await prefs.setDouble('compactWidth', b.width);
  await prefs.setDouble('miniplayerX', b.left);
  await prefs.setDouble('miniplayerY', b.top);
}

/// The window's inside, in the system's own points.
Size? _viewSize() {
  final v = WidgetsBinding.instance.platformDispatcher.implicitView;
  return v == null ? null : v.physicalSize / v.devicePixelRatio;
}

/// The app's screens, with Compact mode over them while it shows. They keep
/// the size they last had, undrawn and with their animations stopped.
class CompactHost extends StatefulWidget {
  const CompactHost({super.key, required this.child});
  final Widget child;

  @override
  State<CompactHost> createState() => _CompactHostState();
}

class _CompactHostState extends State<CompactHost> with WindowListener {
  MediaQueryData? _media;
  Size? _size;
  final _offer = CompactOffer();

  /// The full window's size when it was last roomy, to go back to.
  Size? _roomy;
  Timer? _rest;

  @override
  void initState() {
    super.initState();
    if (!inlineTitleBar) return;
    windowManager.addListener(this);
    compactMode.addListener(_switched);
    WidgetsBinding.instance.addPostFrameCallback((_) => _rested(blocked: true));
  }

  @override
  void dispose() {
    _rest?.cancel();
    windowManager.removeListener(this);
    compactMode.removeListener(_switched);
    super.dispose();
  }

  /// Back in the full window, at a size the app gave it: nothing to ask. A
  /// frame later, once the switch is over.
  void _switched() => compactMode.value ? null : WidgetsBinding.instance.addPostFrameCallback((_) => _rested(blocked: true));

  // The Mac and Windows say when a drag is over, and only then.
  @override
  void onWindowResized() => _rested();

  // ponytail: Linux never says a drag is over, so holding the edge still for
  // this long counts; the window manager would have to tell us to do better.
  @override
  void onWindowResize() {
    if (!Platform.isLinux) return;
    _rest?.cancel();
    _rest = Timer(const Duration(milliseconds: 600), _rested);
  }

  /// The window came to rest: remember a roomy size, and offer Compact mode
  /// for one that was just made small.
  Future<void> _rested({bool blocked = false}) async {
    if (!mounted || compactMode.value || _switching) return;
    final whole = await windowManager.isMaximized() || await windowManager.isFullScreen(), snapped = await _snapped();
    if (!mounted || compactMode.value || _switching) return;
    final view = _viewSize(), settings = PlayerScope.read(context).settings;
    if (view == null) return;
    final small = CompactOffer.small(view.width, settings.uiScale);
    final busy =
        blocked ||
        whole ||
        snapped ||
        !settings.compactPrompt ||
        videoSession.value != null ||
        !LibraryScope.read(context).signedIn ||
        // A dialog or a menu is open.
        ModalRoute.of(context)?.isCurrent == false;
    final ask = _offer.rested(small: small, blocked: busy);
    if (!small && !whole) _roomy = (await windowManager.getBounds()).size;
    if (!ask || !mounted) return;
    final (yes, never) = await showDialog<(bool, bool)>(context: context, builder: (_) => const _Offer()) ?? (false, false);
    if (never) settings.setCompactPrompt(false);
    if (!yes) return;
    // The question fades out first, not over the small window.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (mounted) await openCompact(_inShell() ?? context, backTo: _roomy);
  }

  /// Somewhere under the shell's page history and Now Playing, which Compact
  /// mode opens things in; the shell makes both, below this widget.
  BuildContext? _inShell() {
    BuildContext? found;
    void look(Element e) {
      if (found != null) return;
      NavScope.maybeRead(e) != null && NowPlayingScope.maybeRead(e) != null ? found = e : e.visitChildren(look);
    }

    (context as Element).visitChildren(look);
    return found;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: compactMode,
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
            if (mini) const CompactView(),
          ],
        );
      },
    ),
  );
}

/// "Would you like to go into Compact mode?" Goes away by itself when the
/// window is made roomy again. Pops (yes, don't ask again).
class _Offer extends StatefulWidget {
  const _Offer();

  @override
  State<_Offer> createState() => _OfferState();
}

class _OfferState extends State<_Offer> {
  bool _never = false, _gone = false;

  @override
  Widget build(BuildContext context) {
    // Already divided by the interface size here.
    if (MediaQuery.sizeOf(context).width >= CompactOffer.width && !_gone) {
      _gone = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? Navigator.pop(context) : null);
    }
    return AlertDialog(
      backgroundColor: K.panel,
      scrollable: true,
      title: Text('Would you like to go into Compact mode?', style: Txt.section()),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('This mode will hide some tabs, controls, and is more suitable for smaller display modes (like a MiniPlayer)', style: ts(13, c: K.text2)),
            const SizedBox(height: 12),
            // In line with the text above it.
            CheckboxTheme(
              data: const CheckboxThemeData(visualDensity: VisualDensity(horizontal: -4, vertical: -4)),
              child: CheckboxListTile(
                value: _never,
                onChanged: (v) => setState(() => _never = v ?? false),
                title: Text("Don't ask again", style: ts(13)),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                horizontalTitleGap: 14, // less 8 for the density
                visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
                dense: true,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, (false, _never)),
          child: Text('Not now', style: ts(13, c: K.text2)),
        ),
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, (true, _never)),
          child: Text(
            'Go compact',
            style: ts(13, w: FontWeight.w600, c: K.accent),
          ),
        ),
      ],
    );
  }
}

class CompactView extends StatefulWidget {
  const CompactView({super.key});

  @override
  State<CompactView> createState() => _CompactViewState();
}

class _CompactViewState extends State<CompactView> with WindowListener {
  final Nav _pages = _nav ?? Nav();
  final NowPlaying _panels = _np ?? NowPlaying();
  late final bool _wasOpen = _panels.open;
  bool _showVolume = false, _idle = false, _over = false;
  Timer? _keep, _volumeOff, _slid, _idleTimer;

  /// The card still sliding out of view, drawn until it is covered.
  CompactCard? _leaving;
  double? _openHeight, _lastHeight;

  /// The cover the shades are from, and the accent set for it (K.art) over
  /// whatever was there.
  String? _tinted;
  List<Color>? _shades;
  ({Color accent, Color ink})? _mine, _under;

  @override
  void initState() {
    super.initState();
    _wasOpen;
    // Go to album and the like: the page opens in the full window.
    _pages.addListener(closeCompact);
    _panels.addListener(_opened);
    if (inlineTitleBar) windowManager.addListener(this);
    compactLyrics.toggle = _turnLyrics;
    _wake();
  }

  /// The pills and controls fade out when nothing moves or is pressed for a
  /// while, as Focus's do. Nothing else moves, and they still take a click:
  /// a pointer resting on Pause can press it.
  void _wake() {
    if (_idle) {
      setState(() => _idle = false);
      if (_over) _lights(true);
    }
    _idleTimer?.cancel();
    _idleTimer = Timer(controlsIdle(PlayerScope.read(context).settings), () {
      if (!mounted) return;
      setState(() => _idle = true);
      _lights(false);
    });
  }

  Widget _fades(Widget child) => _Fades(hidden: _idle, child: child);

  void _opened() => _panels.open && !_wasOpen ? closeCompact() : null;

  @override
  void dispose() {
    _keep?.cancel();
    _volumeOff?.cancel();
    _slid?.cancel();
    _idleTimer?.cancel();
    compactLyrics.toggle = null;
    _pages.removeListener(closeCompact);
    _panels.removeListener(_opened);
    if (inlineTitleBar) windowManager.removeListener(this);
    if (_mine != null && K.art == _mine) {
      K.art = _under;
      WidgetsBinding.instance.addPostFrameCallback((_) => rebuildAll());
    }
    super.dispose();
  }

  void _place() {
    _keep?.cancel();
    _keep = Timer(const Duration(milliseconds: 400), () => _switching || !compactMode.value ? null : _keepPlace().ignore());
  }

  @override
  void onWindowResize() => _place();
  @override
  void onWindowMove() => _place();
  // The system's close button goes back rather than quitting.
  @override
  void onWindowClose() => closeCompact();

  void _pointer(bool over) {
    _over = over;
    if (over) _wake();
    _lights(over);
  }

  /// The Mac's window buttons.
  void _lights(bool over) {
    if (inlineTitleBar && Platform.isMacOS && !_switching) windowManager.setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: over).ignore();
  }

  void _volume(Player p, double by) {
    p.setVolume((p.volume + by).clamp(0, 1).toDouble());
    _volumeOff?.cancel();
    _volumeOff = Timer(const Duration(milliseconds: 1200), () => mounted ? setState(() => _showVolume = false) : null);
    setState(() => _showVolume = true);
  }

  void _pin(Player p) {
    final on = !p.settings.compactPinned;
    setState(() => p.settings.setCompactPinned(on));
    if (inlineTitleBar) windowManager.setAlwaysOnTop(on).ignore();
  }

  // The tint -----------------------------------------------------------------

  /// Takes the shades from the song's cover when it or the theme changed.
  /// ponytail: Now Playing's background reads covers the same way
  /// (now_playing.dart _AlbumBlobs) into the same cache; fold the two together.
  void _tint(Song? song) {
    final light = !K.dark, image = song?.image, key = '$image|$light';
    if (key == _tinted) return;
    _tinted = key;
    void show(List<BlobColor> colors) {
      if (!mounted || _tinted != key) return;
      final steps = compactShades(colors, light: light), pair = artAccent(colors);
      setState(() => _shades = steps?.map(Color.new).toList());
      if (K.art != _mine) _under = K.art;
      if (steps == null || pair == null) {
        K.art = _mine = null;
      } else {
        final a = nowPlayingAccent(pair, light: light);
        K.art = _mine = (accent: Color(light ? readableOn(a.accent, steps.last) : a.accent), ink: Color(a.ink));
      }
      rebuildAll();
    }

    final json = tuningJson;
    if (image == null || json == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => show(const []));
      return;
    }
    if (coverColors[key] case final c?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => show(c));
      return;
    }
    try {
      final t = BlobTuning.from(TuningDefaults(json).section('albumColors')), side = sqrt(t.sampleSide).round();
      final stream = ResizeImage(coverImage(context, image), width: side, height: side).resolve(createLocalImageConfiguration(context));
      late final ImageStreamListener listener;
      listener = ImageStreamListener((info, _) async {
        stream.removeListener(listener);
        final bytes = await info.image.toByteData(format: ui.ImageByteFormat.rawRgba);
        info.dispose();
        if (bytes == null) return;
        if (coverColors.length > 300) coverColors.clear();
        show(coverColors[key] = extractTopColors(bytes.buffer.asUint8List(), t, light: light));
      }, onError: (_, _) => stream.removeListener(listener));
      stream.addListener(listener);
    } catch (e) {
      log('compact mode colors: $e');
    }
  }

  /// The player's background, then each card's: the cover's, or the theme's.
  List<Color> get _steps =>
      _shades ??
      (K.dark
          ? [K.panel, K.surface, Color.lerp(K.surface, K.surface2, 0.5)!, K.surface2]
          : [K.panel, Color.lerp(K.panel, K.root, 0.5)!, K.root, Color.lerp(K.root, K.surface2, 0.6)!]);

  // The cards ----------------------------------------------------------------

  static const _slide = Duration(milliseconds: 250);

  CompactCard _open(Player p) => CompactCard.values.byName(p.settings.compactCard);

  void _bring(Player p, CompactCard card, double height, bool still) {
    final was = _open(p);
    if (was != card) {
      _slid?.cancel();
      _slid = Timer(_slide, () => mounted ? setState(() => _leaving = null) : null);
      setState(() {
        _leaving = still ? null : was;
        p.settings.setCompactCard(card.name);
      });
    }
    if (height < compactOpenHeight) _resize(compactGrown(height, _openHeight), still);
  }

  /// The Touch Bar's Lyrics button: the card forward, or Up next over it.
  void _turnLyrics() =>
      _bring(PlayerScope.read(context), compactLyrics.value ? CompactCard.queue : CompactCard.lyrics, _viewSize()?.height ?? 0, calm(context));

  /// The cards button: down to the strip, or back to the height they had.
  void _fold(double height, bool still) {
    if (height >= compactOpenHeight) {
      _openHeight = height;
      _resize(compactStrip, still);
    } else {
      _resize(compactGrown(height, _openHeight), still);
    }
  }

  Future<void> _resize(double height, bool still) async {
    if (!inlineTitleBar) return;
    final b = await windowManager.getBounds(), screen = await _screen(), inside = _viewSize();
    // The system's own frame, where it counts one.
    final frame = inside == null ? 0.0 : (b.height - inside.height).clamp(0, 60).toDouble();
    var to = Rect.fromLTWH(b.left, b.top, b.width, height + frame);
    if (screen != null && to.overlaps(screen)) to = keptInside(to, screen);
    await windowManager.setBounds(to, animate: !still);
  }

  @override
  Widget build(BuildContext context) {
    final p = PlayerScope.of(context);
    final still = calm(context);
    _tint(p.song);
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
              bindings: {const SingleActivator(LogicalKeyboardKey.escape): closeCompact, ...playbackShortcuts(p)},
              child: Focus(
                autofocus: true,
                onKeyEvent: (_, _) {
                  _wake();
                  return KeyEventResult.ignored;
                },
                child: Listener(
                  onPointerDown: (_) => _wake(),
                  onPointerMove: (_) => _wake(),
                  onPointerSignal: (_) => _wake(),
                  onPointerPanZoomUpdate: (_) => _wake(),
                  child: MouseRegion(
                    onEnter: (_) => _pointer(true),
                    onHover: (_) => _wake(),
                    onExit: (_) => _pointer(false),
                    child: Scaffold(
                      backgroundColor: _steps.first,
                      body: LayoutBuilder(builder: (context, box) => _cascade(p, box.maxHeight, still)),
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

  Widget _cascade(Player p, double height, bool still) {
    final open = _open(p), at = compactLayout(height, open), steps = _steps;
    final lyrics = open == CompactCard.lyrics && height >= compactOpenHeight;
    // Not while building: the Touch Bar's owner listens.
    if (lyrics != compactLyrics.value) WidgetsBinding.instance.addPostFrameCallback((_) => compactLyrics.value = lyrics);
    // Cards slide when one is picked and follow the window's edge at once.
    final slide = still || height != _lastHeight ? Duration.zero : _slide;
    _lastHeight = height;
    final fade = still || !p.settings.colorFade ? Duration.zero : Duration(milliseconds: (p.settings.colorFadeSeconds * 1000).round());
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          // Under the first card's rounded corners too.
          height: min(height, at.player + 16),
          child: AnimatedContainer(duration: fade, color: steps.first),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: min(height, at.player),
          child: _wheel(
            p,
            _Player(p: p, idle: _idle, open: at.body > 0, pinned: p.settings.compactPinned, onPin: () => _pin(p), onFold: () => _fold(height, still)),
          ),
        ),
        for (final c in CompactCard.values)
          if (at.tops[c.index] case final top?)
            AnimatedPositioned(
              key: ValueKey(c),
              duration: slide,
              curve: Curves.easeOutCubic,
              left: 0,
              right: 0,
              top: top,
              // The same for every card, so sliding never lays one out again.
              height: height - at.player,
              child: AnimatedContainer(
                duration: fade,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: steps[c.index + 1],
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _edge(p, c, c == open && at.body > 0, () => _bring(p, c, height, still)),
                    if (at.body > 0 && (c == open || c == _leaving))
                      SizedBox(
                        height: at.body,
                        child: ExcludeFocus(
                          excluding: c != open,
                          child: Padding(padding: const EdgeInsets.fromLTRB(12, 2, 12, 6), child: _inside(p, c)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  static String _name(CompactCard c) => switch (c) {
    CompactCard.lyrics => 'Lyrics',
    CompactCard.queue => 'Up next',
    CompactCard.library => 'Library',
  };

  /// A card's visible top: its name, and what is worth knowing while closed.
  Widget _edge(Player p, CompactCard c, bool open, VoidCallback onTap) {
    final next = p.upNext.firstOrNull;
    return SizedBox(
      height: compactEdge,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              selected: open,
              child: Hover(
                onTap: onTap,
                radius: 14,
                label: open ? _name(c) : 'Open ${_name(c)}',
                builder: (_, on) => Container(
                  height: compactEdge,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      Text(
                        _name(c),
                        style: ts(13, w: FontWeight.w600, c: open || on ? K.text : K.text2),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: c == CompactCard.queue && !open && next != null
                            ? Text(
                                next.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: ts(12, c: K.text3),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (c == CompactCard.queue && open) ...[
            _fades(
              Row(
                children: [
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
              ),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _inside(Player p, CompactCard c) {
    final song = p.song;
    return switch (c) {
      CompactCard.lyrics =>
        song == null || song.live
            ? Center(
                child: Text(song == null ? 'Nothing playing' : 'No lyrics for this one.', style: ts(13, c: K.text2)),
              )
            : LyricsPanel(key: ValueKey(song.id), song: song, size: 21, showSource: !_idle),
      CompactCard.queue => const QueuePanel(heading: false),
      CompactCard.library => const CompactLibrary(),
    };
  }

  /// The wheel, or two fingers, over the player changes the volume; over a
  /// card it scrolls. Dragging the player moves the window.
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
}

/// Controls that fade out in place when [hidden].
class _Fades extends StatelessWidget {
  const _Fades({required this.hidden, required this.child});
  final bool hidden;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(opacity: hidden ? 0 : 1, duration: Motion.long, alwaysIncludeSemantics: true, child: child);
}

/// The song, the transport and the seek bar, on top of the cascade or alone as
/// the strip.
class _Player extends StatelessWidget {
  const _Player({required this.p, required this.idle, required this.open, required this.pinned, required this.onPin, required this.onFold});
  final Player p;

  /// A card is open under it, which leaves room for a bigger cover.
  final bool open, pinned;

  /// Its buttons are faded out; the song and its progress stay.
  final bool idle;
  final VoidCallback onPin, onFold;

  @override
  Widget build(BuildContext context) {
    final song = p.song;
    Widget back(Widget child) => GestureDetector(
      onTap: closeCompact,
      child: MouseRegion(cursor: SystemMouseCursors.click, child: child),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Semantics(
                button: true,
                label: 'Back to the full window',
                child: back(Cover(song?.art ?? [K.surface2, K.surface], image: song?.image, size: open ? 64 : 42, radius: 8)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: back(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Marquee(song?.title ?? 'Nothing playing', style: ts(open ? 15 : 13, w: FontWeight.w600)),
                      if ((p.error ?? song?.artist ?? '').isNotEmpty) FullText(p.error ?? song!.artist, style: ts(12, c: p.error == null ? K.text2 : K.error)),
                    ],
                  ),
                ),
              ),
              _Fades(
                hidden: idle,
                child: Row(
                  children: [
                    IconBtn(
                      pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                      pinned ? 'Unpin from above other windows' : 'Keep above other windows',
                      onPin,
                      color: pinned ? K.accent : K.text2,
                      size: 15,
                    ),
                    IconBtn(open ? Icons.unfold_less_rounded : Icons.unfold_more_rounded, open ? 'Shrink to a strip' : 'Show the cards', onFold, size: 16),
                    IconBtn(Icons.open_in_full_rounded, 'Back to the full window', closeCompact, size: 14),
                  ],
                ),
              ),
            ],
          ),
          _Fades(
            hidden: idle,
            child: SizedBox(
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
