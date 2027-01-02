// Now Playing on desktop: a layer over the window body that slides up from
// the player bar, with the art stack on the left and Lyrics or Queue on the
// right. It takes the whole window; the layout setting picks how: 'under'
// moves the controls under the art, 'focus' gives the lyrics the window and
// hides the controls until the mouse moves. (The desktop's third layout,
// 'bar', is not offered here: it reads as 'under'.)
import 'dart:math';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:cascade/core/album_colors.dart';
import 'package:cascade/core/data.dart';
import 'package:cascade/core/karaoke_mugen.dart' show isMugenCredit, mugenLicense;
import 'package:cascade/core/lyrics.dart';
import 'package:cascade/core/lyric_translation.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/nav.dart';
import 'package:cascade/core/playback.dart';
import 'package:cascade/core/queue.dart' show SkipDirection;
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/translation_models.dart' show modelBytes;
import 'package:cascade/core/tuning_defaults.dart';
import 'package:cascade/core/updater.dart' show openLink;
import 'package:cascade/core/spicy_lyrics.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/engine/translator.dart';
import 'package:cascade/ui/lyrics_editor.dart';
import 'package:cascade/ui/lyrics_view.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/controls.dart';
import 'package:cascade/ui/controls_fade.dart';
import 'package:cascade/ui/fix_match.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/settings_panel.dart' show sleepMinutes;
import 'package:cascade/ui/style_menu.dart';
import 'package:cascade/ui/tips.dart';
import 'package:cascade/ui/widgets.dart';

enum NpPanel { lyrics, queue }

/// Whether Now Playing is open, and which panel it shows.
class NowPlaying extends ChangeNotifier {
  bool open = false;

  /// On screen: open, or still sliding down after closing. What it covers
  /// (the player bar's cover and title) waits for this to clear.
  bool get showing => open || _leaving;
  bool _leaving = false;

  /// The layer has slid all the way down.
  void settled() {
    if (!_leaving) return;
    _leaving = false;
    notifyListeners();
  }

  NpPanel panel = NpPanel.lyrics;

  /// "Fix the match" is open (the top bar's button, or the phone's source
  /// menu); it fixes the lyrics, so it shows them.
  bool fixing = false;

  void setFixing(bool on) {
    fixing = on;
    if (on) panel = NpPanel.lyrics;
    notifyListeners();
  }

  /// The Style menu's tab while it is open beside the lyrics.
  String? editing;

  void editStyle(String tab) {
    editing = tab;
    fixing = false;
    open = true;
    notifyListeners();
  }

  void stopEditing() {
    editing = null;
    notifyListeners();
  }

  void toggle() => open ? close() : show(panel);

  /// Open on [p]; asking for the panel already showing closes it.
  void show(NpPanel p) {
    if (open && panel == p) return close();
    panel = p;
    open = true;
    notifyListeners();
  }

  void setPanel(NpPanel p) {
    panel = p;
    notifyListeners();
  }

  void close() {
    if (!open) return;
    open = false;
    _leaving = true;
    // In case no animation reports its end (nothing was showing): never
    // leave the bar waiting.
    Timer(const Duration(milliseconds: 900), settled);
    editing = null;
    fixing = false;
    notifyListeners();
  }
}

/// The window body with Now Playing over it. It slides up from the player
/// bar and back down, staying built until it is out of sight.
class NowPlayingLayer extends StatefulWidget {
  const NowPlayingLayer({super.key, required this.body});
  final Widget body;

  @override
  State<NowPlayingLayer> createState() => _NowPlayingLayerState();
}

class _NowPlayingLayerState extends State<NowPlayingLayer> {
  bool _built = false;

  @override
  Widget build(BuildContext context) {
    final np = NowPlayingScope.of(context);
    if (np.open) _built = true;
    return Stack(
      children: [
        // Paused under Now Playing, so a tip anchored on the page lets go.
        Positioned.fill(
          child: TickerMode(enabled: !np.open, child: widget.body),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !np.open,
            child: AnimatedSlide(
              // Reduce motion: it fades in place.
              offset: np.open || calm(context) ? Offset.zero : const Offset(0, 1),
              // The desktop's slide: 0.38 s on an ease in and out, both ways.
              // An ease-out put most of the rise in its first frames, which
              // also build the whole view, so it read as a fade, not a slide.
              duration: const Duration(milliseconds: 380),
              curve: const Cubic(.4, 0, .2, 1),
              onEnd: () {
                if (!np.open && _built) setState(() => _built = false);
                if (!np.open) np.settled();
              },
              // Only Reduce motion fades: otherwise it stays solid and slides.
              child: AnimatedOpacity(
                opacity: np.open || !calm(context) ? 1 : 0,
                // Reduce motion fades instead of sliding: this is what ends.
                onEnd: () {
                  if (!np.open) np.settled();
                },
                duration: np.open ? Motion.base : Motion.slow,
                child: _built ? const NowPlayingView() : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The cover, huge and blurred, dimmed under everything.
class ArtBackground extends StatelessWidget {
  const ArtBackground({super.key, required this.song, this.dim = 0.62, this.fade = const Duration(milliseconds: 700)});
  final Song? song;
  final double dim;

  /// How long the colors take to fade to the next song's.
  final Duration fade;

  // Clipped: the blur would otherwise spill over the title bar and player bar.
  @override
  Widget build(BuildContext context) => ClipRect(
    child: Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: K.root),
        AnimatedSwitcher(
          duration: fade,
          layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
          // Keyed on the theme too: light mode takes other colors from the cover.
          child: song == null ? const SizedBox.expand() : _AlbumBlobs(song!, key: ValueKey('${song!.id.isEmpty ? song!.title : song!.id}|${K.dark}')),
        ),
        ColoredBox(color: K.root.withValues(alpha: dim)),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [const Color(0x002B6CB0), K.root.withValues(alpha: 0.8)],
              stops: const [0.3, 1],
            ),
          ),
        ),
      ],
    ),
  );
}

BlobTuning? _tuning;
BlobTuning? get _blobTuning {
  if (_tuning != null || tuningJson == null) return _tuning;
  try {
    return _tuning = BlobTuning.from(TuningDefaults(tuningJson!).section('albumColors'));
  } catch (_) {
    return null;
  }
}

/// Which background set [K.art], so an older song's fading out does not clear the new one's.
Object? _accentOwner;

/// Electron's album color background (core/album_colors.dart): the cover's
/// top colors as soft blobs drifting on a near-black base, or multiplied on a
/// near-white one in light mode. They also give Now Playing its accent. A
/// song with no cover, or before the tuning file loads, keeps the blurred cover.
class _AlbumBlobs extends StatefulWidget {
  const _AlbumBlobs(this.song, {super.key});
  final Song song;

  @override
  State<_AlbumBlobs> createState() => _AlbumBlobsState();
}

class _AlbumBlobsState extends State<_AlbumBlobs> with SingleTickerProviderStateMixin {
  final _light = !K.dark;
  final _drift = randomizeDrift();
  final _t = ValueNotifier(DateTime.now().millisecondsSinceEpoch / 1000);
  late final Ticker _ticker = createTicker((_) {
    final now = DateTime.now().millisecondsSinceEpoch / 1000;
    // The drift takes tens of seconds a loop: ~15 frames a second is plenty.
    if ((now - _t.value) * 1000 >= (_blobTuning?.frameMs ?? 66)) _t.value = now;
  });
  List<BlobColor> _colors = const [];
  bool _started = false, _still = false;

  String get _key => '${widget.song.image}|$_light';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = calm(context);
    if (_still) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
    if (_started || widget.song.image == null || _blobTuning == null) return;
    _started = true;
    if (coverColors[_key] case final c?) return _show(c, now: true);
    final t = _blobTuning!, side = sqrt(t.sampleSide).round();
    final stream = ResizeImage(coverImage(context, widget.song.image!), width: side, height: side).resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) async {
      stream.removeListener(listener);
      final bytes = await info.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      info.dispose();
      if (bytes == null) return;
      final colors = extractTopColors(bytes.buffer.asUint8List(), t, light: _light);
      if (coverColors.length > 300) coverColors.clear();
      coverColors[_key] = colors;
      if (mounted) _show(colors);
    }, onError: (_, _) => stream.removeListener(listener));
    stream.addListener(listener);
  }

  /// Shows [colors] and takes Now Playing's accent from them. A cover with
  /// no color gets grey blobs at its own lightness and the theme's accent, as
  /// the desktop's.
  void _show(List<BlobColor> colors, {bool now = false}) {
    final pair = artAccent(colors);
    if (pair == null) {
      final top = colors.firstOrNull;
      final l = top == null ? 70 : ((max(top.r, max(top.g, top.b)) + min(top.r, min(top.g, top.b))) / 2).round();
      final hi = min(255, (l * 1.2).round()), lo = max(0, (l * 0.6).round());
      colors = [BlobColor(hi, hi, hi, hue: 0), BlobColor(lo, lo, lo, hue: 0)];
    }
    final a = pair == null ? null : nowPlayingAccent(pair, light: _light);
    K.art = a == null ? null : (accent: Color(a.accent), ink: Color(a.ink));
    _accentOwner = this;
    _colors = colors;
    // A cached cover arrives during the first build: the rest of the app catches up a frame later.
    if (now) {
      WidgetsBinding.instance.addPostFrameCallback((_) => rebuildAll());
    } else {
      rebuildAll();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    if (identical(_accentOwner, this)) {
      _accentOwner = null;
      K.art = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => rebuildAll());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tuning = _blobTuning;
    if (tuning == null || widget.song.image == null) return BlurredCover(widget.song.art, image: widget.song.image);
    return CustomPaint(
      size: Size.infinite,
      painter: _BlobPainter(_colors, _still ? const [] : _drift, _t, tuning, light: _light),
    );
  }
}

/// The desktop's blobBackgroundCss, painted: each blob an ellipse w% by h%
/// of the view at x%, y%, solid to 42% of its radius and fading out by the
/// edge, the first on top. Light mode multiplies them (theme.css), so where
/// two meet reads as a deeper mix rather than washing toward white.
class _BlobPainter extends CustomPainter {
  _BlobPainter(this.colors, this.drift, this.t, this.tuning, {required this.light}) : super(repaint: t);
  final List<BlobColor> colors;
  final List<DriftParams> drift;
  final ValueNotifier<double> t;
  final BlobTuning tuning;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(Color(light ? blobBaseLight : blobBase), BlendMode.src);
    for (final b in driftedBlobs(colors, drift, t.value, tuning, light: light).reversed) {
      final c = Color.fromARGB((b.alpha * 255).round(), b.color.r, b.color.g, b.color.b);
      canvas
        ..save()
        ..translate(b.x / 100 * size.width, b.y / 100 * size.height)
        ..scale(b.w / 100 * size.width, b.h / 100 * size.height)
        ..drawCircle(
          Offset.zero,
          1,
          Paint()
            ..blendMode = light ? BlendMode.multiply : BlendMode.srcOver
            ..shader = ui.Gradient.radial(Offset.zero, 1, [c, c, c.withAlpha(0)], const [0, 0.42, 1]),
        )
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_BlobPainter old) => old.colors != colors || old.light != light || old.drift != drift;
}

class NowPlayingView extends StatefulWidget {
  const NowPlayingView({super.key});

  @override
  State<NowPlayingView> createState() => _NowPlayingViewState();
}

class _NowPlayingViewState extends State<NowPlayingView> with ControlsFade {
  /// Focus hides its controls when nothing moves; the usual layout only while
  /// another window is the active one.
  @override
  bool get fadesWhenIdle => PlayerScope.read(context).settings.nowPlayingLayout == 'focus';

  /// The song Now Playing opened on: later songs' lyrics roll in.
  late final String _openedOn = PlayerScope.read(context).song?.id ?? '';

  /// Whether the last song change went back, judged as the cover does
  /// (ArtStack). The lyrics then roll the other way.
  final _direction = SkipDirection();
  bool get _back => _direction.back;

  @override
  Widget build(BuildContext context) {
    final p = PlayerScope.of(context);
    final np = NowPlayingScope.of(context);
    final song = p.song;
    final layout = p.settings.nowPlayingLayout;
    if (song == null) return ColoredBox(color: K.root);
    _direction.follow(song.id, p.upNext.firstOrNull?.id);
    // The Style menu and the usual view cross over as the menu opens and
    // closes, over the one background.
    return Stack(
      fit: StackFit.expand,
      children: [
        ArtBackground(song: song, dim: p.settings.bgDim, fade: _colorFade(p)),
        AnimatedSwitcher(
          duration: Motion.slow,
          reverseDuration: Motion.base,
          switchInCurve: editorCurve,
          switchOutCurve: editorCurve.flipped,
          layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
          transitionBuilder: (c, a) => FadeTransition(
            opacity: a,
            child: calm(context) ? c : ScaleTransition(scale: Tween(begin: 0.985, end: 1.0).animate(a), child: c),
          ),
          child: np.editing != null
              ? KeyedSubtree(key: const ValueKey('style'), child: _editor(context, p, np, song))
              : KeyedSubtree(key: const ValueKey('view'), child: _view(context, p, np, song, layout)),
        ),
      ],
    );
  }

  Widget _view(BuildContext context, Player p, NowPlaying np, Song song, String layout) {
    return layout == 'focus' ? _focus(context, p, song) : _split(context, p, np, song);
  }

  /// The Style menu inside Now Playing, as the desktop's: the art and
  /// transport in a narrow column, the menu, then the live lyrics.
  Widget _editor(BuildContext context, Player p, NowPlaying np, Song song) => LayoutBuilder(
    builder: (context, c) => Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 72,
          child: Column(
            spacing: 14,
            children: [
              const SizedBox(height: 10),
              IconBtn(Icons.close_rounded, 'Close the Style menu', np.stopEditing),
              const Spacer(),
              Cover(song.art, image: song.image, size: 48, radius: 8),
              IconBtn(Icons.skip_previous_rounded, 'Previous', p.prev, color: K.text, size: 22),
              PlayCircle(playing: p.playing, onTap: p.toggle, size: 36),
              IconBtn(Icons.skip_next_rounded, 'Next', p.next, color: K.text, size: 22),
              const Spacer(),
            ],
          ),
        ),
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: Motion.long,
          curve: const Interval(0.22, 1, curve: editorCurve),
          builder: (_, t, child) => Opacity(
            opacity: t,
            child: Transform.translate(offset: Offset(calm(context) ? 0 : -32 * (1 - t), 0), child: child),
          ),
          child: Container(
            width: (c.maxWidth * 0.34).clamp(380.0, 460.0),
            decoration: BoxDecoration(
              color: K.panel.withValues(alpha: 0.78),
              border: Border.symmetric(vertical: BorderSide(color: K.line)),
            ),
            padding: const EdgeInsets.only(top: 12),
            child: StyleMenu(tab: np.editing!, live: true, onClose: np.stopEditing, onTab: np.editStyle, showClose: false),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(40, 56, 32, 24),
            // The Transitions tab shows the cover change instead.
            child: np.editing == 'crossfade'
                ? _CoverPreview(song: song, next: p.upNext)
                : lyricsRoll(
                    LyricsPanel(key: ValueKey(song.id), song: song, rollIn: song.id != _openedOn, rollBack: _back),
                    back: _back,
                  ),
          ),
        ),
      ],
    ),
  );

  Duration _colorFade(Player p) => p.settings.colorFade ? Duration(milliseconds: (p.settings.colorFadeSeconds * 1000).round()) : Duration.zero;

  Widget _split(BuildContext context, Player p, NowPlaying np, Song song) => LayoutBuilder(
    builder: (context, c) {
      final art = (c.maxHeight * 0.36).clamp(160.0, 340.0);
      final left = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              ArtStack(song, next: p.upNext, size: art, scratch: true),
              Positioned(
                left: 0,
                top: 0,
                width: art,
                height: art,
                child: _ArtActions(song: song),
              ),
            ],
          ),
          const SizedBox(height: 26),
          _Link(
            onTap: song.albumId == null ? null : () => openPage(context, PageKind.album, [song.albumId]),
            builder: (on) => Text(
              song.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Txt.title().copyWith(decoration: on ? TextDecoration.underline : null, decorationColor: K.text3),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Flexible(
                child: _Link(
                  onTap: song.artistId == null ? null : () => openPage(context, PageKind.artist, [song.artistId]),
                  builder: (on) => Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ts(14, c: on ? K.text : K.text2),
                  ),
                ),
              ),
              Text(' · ', style: ts(14, c: K.text3)),
              Flexible(
                child: _Link(
                  onTap: song.albumId == null ? null : () => openPage(context, PageKind.album, [song.albumId]),
                  builder: (on) => Text(
                    song.album,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ts(14, c: on ? K.text : K.text2),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Fades(
            hidden: controlsHidden,
            child: QualityPill(song: song),
          ),
          const SizedBox(height: 26),
          Fades(
            hidden: controlsHidden,
            child: SizedBox(
              width: max(art + 60, _underWidth),
              child: _UnderControls(p: p),
            ),
          ),
        ],
      );
      return Padding(
        padding: EdgeInsets.fromLTRB(c.maxWidth * 0.06, 16, c.maxWidth * 0.04, 24),
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 48),
                    // ponytail: a window too small for the column shrinks it whole
                    // rather than laying it out again; fine down to the 600 px minimum.
                    child: LayoutBuilder(
                      builder: (context, lc) => FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: SizedBox(width: max(lc.maxWidth, max(art + 60, _underWidth)), child: left),
                      ),
                    ),
                  ),
                  _FixDrawer(np: np, song: song, bleed: EdgeInsets.fromLTRB(c.maxWidth * 0.06, 16, 0, 24)),
                ],
              ),
            ),
            const SizedBox(width: 32),
            Expanded(
              flex: 7,
              // The switch sits over the panel it changes. Lyrics and Queue
              // slide a little, the way their tabs sit (Lyrics left, Queue
              // right); songs' lyrics roll (lyricsRoll).
              child: Column(
                children: [
                  Fades(
                    hidden: controlsHidden,
                    child: _PanelSwitch(np: np),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: Motion.slow,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
                      transitionBuilder: (c, a) => FadeTransition(
                        opacity: a,
                        child: calm(context)
                            ? c
                            : SlideTransition(
                                position: Tween(begin: Offset(c.key == const ValueKey('q') ? 0.08 : -0.08, 0), end: Offset.zero).animate(a),
                                child: c,
                              ),
                      ),
                      child: np.panel == NpPanel.queue
                          ? const QueuePanel(key: ValueKey('q'))
                          : KeyedSubtree(
                              key: const ValueKey('l'),
                              child: lyricsRoll(
                                LyricsPanel(key: ValueKey(song.id), song: song, showSource: !controlsHidden, rollIn: song.id != _openedOn, rollBack: _back),
                                back: _back,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _focus(BuildContext context, Player p, Song song) => Stack(
    fit: StackFit.expand,
    children: [
      Padding(
        // The credit under the lyrics always shows, so it stays above the
        // controls (which come and go over the rest).
        padding: const EdgeInsets.fromLTRB(80, 40, 80, 112),
        child: lyricsRoll(
          LyricsPanel(key: ValueKey(song.id), song: song, size: 54, center: true, showSource: !controlsHidden, rollIn: song.id != _openedOn, rollBack: _back),
          back: _back,
        ),
      ),
      Positioned(
        top: 20,
        left: 24,
        child: Row(
          children: [
            Cover(song.art, image: song.image, size: 44, radius: 8),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(song.title, style: ts(14, w: FontWeight.w600)),
                Text(song.artist, style: ts(12, c: K.text2)),
              ],
            ),
          ],
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: LinearProgressIndicator(
          value: p.length > 0 ? (p.position / p.length).clamp(0, 1) : 0,
          minHeight: 2,
          color: K.accent,
          backgroundColor: K.tint.withValues(alpha: 0.1),
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 12,
        child: Fades(
          hidden: controlsHidden,
          child: Center(
            child: SizedBox(width: 520, child: _UnderControls(p: p, compact: true)),
          ),
        ),
      ),
    ],
  );
}

/// The song's file format under its title, as a small pill; a click opens the
/// rest (bit depth, sample rate, bitrate) under it. When the server converts
/// the song it reads "FLAC → MP3", and the popup shows both. Asked of the
/// server once per song (lists leave the file details out to stay small).
class QualityPill extends StatefulWidget {
  const QualityPill({super.key, required this.song});
  final Song song;

  @override
  State<QualityPill> createState() => _QualityPillState();
}

class _QualityPillState extends State<QualityPill> {
  static final _cache = <String, Map?>{};
  Map? _item;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(QualityPill old) {
    super.didUpdateWidget(old);
    if (old.song.id != widget.song.id) _load();
  }

  Future<void> _load() async {
    final id = widget.song.id;
    if (_cache.containsKey(id)) return setState(() => _item = _cache[id]);
    final item = await LibraryScope.read(context).item(id).catchError((_) => null);
    if (_cache.length > 200) _cache.clear();
    _cache[id] = item;
    if (mounted && widget.song.id == id) setState(() => _item = item);
  }

  @override
  Widget build(BuildContext context) {
    final p = PlayerScope.read(context);
    final file = qualityOf(_item);
    final playing = p.converted ? qualityOf(_item, converted: true, maxBitrate: p.settings.maxStreamingBitrate) : file;
    String? format(List<(String, String)> q) => q.where((x) => x.$1 == 'Format').firstOrNull?.$2;
    final from = format(file), to = format(playing);
    final changed = p.converted && to != null;
    // A file whose format the server does not name still has its numbers.
    final label = changed ? '${from == null ? '' : '$from '}\u2192 $to' : to ?? 'File details';
    return SizedBox(
      // Kept while the details load, and for a song without any.
      height: 24,
      child: AnimatedSwitcher(
        duration: Motion.slow,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
        child: playing.isEmpty
            ? const SizedBox.shrink()
            : Builder(
                key: ValueKey(label),
                builder: (pill) => Tooltip(
                  message: 'File details',
                  waitDuration: const Duration(milliseconds: 500),
                  child: Hover(
                    radius: 99,
                    label: changed ? '${from == null ? 'Converted' : '$from, converted'} to $to' : label,
                    onTap: () => showMenu<void>(
                      context: pill,
                      position: _underPill(pill, _QualityDetails.width),
                      constraints: const BoxConstraints.tightFor(width: _QualityDetails.width),
                      semanticLabel: 'File details',
                      popUpAnimationStyle: Motion.menu,
                      items: [
                        _QualityDetails([
                          if (changed) ...[
                            ('Playing', playing.where((x) => x.$1 != 'From').toList()),
                            if (file.isNotEmpty) ('Original file', file),
                          ] else
                            ('File', file),
                        ]),
                      ],
                    ),
                    builder: (_, on) => ExcludeSemantics(
                      child: SmallPill(label: label, lit: true, on: on, trailing: Icons.expand_more_rounded),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// The popup's one entry: nothing in it to press, so the menu only closes, on
/// Escape or a click elsewhere.
class _QualityDetails extends PopupMenuEntry<Never> {
  const _QualityDetails(this.groups);
  final List<(String, List<(String, String)>)> groups;
  static const width = 200.0;

  /// Only used to line up with a chosen value, and there is none.
  @override
  double get height => 0;
  @override
  bool represents(void value) => false;

  @override
  State<_QualityDetails> createState() => _QualityDetailsState();
}

class _QualityDetailsState extends State<_QualityDetails> {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, (title, rows)) in widget.groups.indexed) ...[
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 12, bottom: 4),
            child: Text(title.toUpperCase(), semanticsLabel: title, style: Txt.caps()),
          ),
          for (final (label, value) in rows)
            MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(label, style: ts(12, c: K.text2)),
                    ),
                    Text(value, style: ts(12, w: FontWeight.w600)),
                  ],
                ),
              ),
            ),
        ],
      ],
    ),
  );
}

/// Where a menu [width] wide opens under [pill]: level with its left edge, or
/// [centered] on it. showMenu keeps it inside the window.
RelativeRect _underPill(BuildContext pill, double width, {bool centered = false, double gap = 6}) {
  final box = pill.findRenderObject()! as RenderBox;
  final overlay = Overlay.of(pill).context.findRenderObject()! as RenderBox;
  // Both corners, as a small window draws the art's column scaled down.
  final r = Rect.fromPoints(box.localToGlobal(Offset.zero, ancestor: overlay), box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay));
  return RelativeRect.fromRect(Rect.fromLTWH(centered ? r.center.dx - width / 2 : r.left, r.bottom + gap, width, 0), Offset.zero & overlay.size);
}

/// The transport, seek bar and extras when they leave the player bar.
/// The narrowest the controls under the art fit in.
const _underWidth = 300.0;

class _UnderControls extends StatelessWidget {
  const _UnderControls({required this.p, this.compact = false});
  final Player p;
  final bool compact;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          SizedBox(
            width: 40,
            child: RollingText(fmt(p.position), style: ts(11, c: K.text3, tab: true)),
          ),
          Expanded(
            child: ThinBar(value: p.length > 0 ? p.position / p.length : 0, onChanged: p.length > 0 ? (v) => p.seek(v * p.length) : null),
          ),
          SizedBox(
            width: 40,
            child: RollingText(
              fmt(p.length),
              textAlign: TextAlign.right,
              style: ts(11, c: K.text3, tab: true),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 20,
        children: [
          IconBtn(Icons.shuffle_rounded, 'Shuffle', p.toggleShuffle, color: p.shuffle ? K.accent : K.text2, size: 20),
          IconBtn(Icons.skip_previous_rounded, 'Previous', p.prev, color: K.text, size: 30),
          PlayCircle(playing: p.playing, onTap: p.toggle, size: compact ? 48 : 60),
          IconBtn(Icons.skip_next_rounded, 'Next', p.next, color: K.text, size: 30),
          IconBtn(
            p.repeat == Repeat.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
            'Repeat',
            p.toggleRepeat,
            color: p.repeat == Repeat.off ? K.text2 : K.accent,
            size: 20,
          ),
        ],
      ),
      if (!compact) ...[
        const SizedBox(height: 10),
        Row(
          children: [
            IconBtn(p.isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded, 'Like', p.toggleLike, color: p.isLiked ? K.like : K.text2),
            const Spacer(),
            IconBtn(p.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, 'Mute', () => p.setVolume(p.volume == 0 ? 0.7 : 0)),
            SizedBox(
              width: 110,
              child: ThinBar(value: p.volume, onChanged: p.setVolume, color: K.text2, label: volumeLabel),
            ),
          ],
        ),
      ],
    ],
  );
}

/// Lyrics or Queue, over the panel it changes (the player bar, which has
/// them too, is hidden under Now Playing). Closing is the title bar's Now
/// Playing title, Esc or Back.
class _PanelSwitch extends StatelessWidget {
  const _PanelSwitch({required this.np});
  final NowPlaying np;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: K.surface.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(10)),
        child: Row(
          children: [
            for (final (panel, label, icon) in [(NpPanel.lyrics, 'Lyrics', Icons.lyrics_outlined), (NpPanel.queue, 'Queue', Icons.queue_music_rounded)])
              Hover(
                onTap: () => np.setPanel(panel),
                builder: (_, on) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(color: np.panel == panel ? K.accentTint : Colors.transparent, borderRadius: BorderRadius.circular(8)),
                  child: Row(
                    children: [
                      Icon(icon, size: 15, color: np.panel == panel ? K.accent : K.text2),
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: ts(12, w: FontWeight.w500, c: np.panel == panel ? K.accent : K.text2),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

/// One song's lyrics giving way to the next's: the old sheet glides up and
/// fades, moving with the new one (rollIn), which springs up from half a
/// panel below.
Widget lyricsRoll(Widget child, {bool back = false}) => Builder(builder: (context) => _lyricsRoll(context, child, back));

Widget _lyricsRoll(BuildContext context, Widget child, bool back) => AnimatedSwitcher(
  duration: const Duration(milliseconds: 550),
  reverseDuration: const Duration(milliseconds: 650),
  // The first 100 ms wait: the cover leads a song change, the lyrics follow.
  switchInCurve: const Interval(0.18, 1, curve: Curves.easeOut),
  // Mirrored, so the old sheet starts moving at once and eases to a stop,
  // as the new one's spring does.
  switchOutCurve: Curves.easeOutCubic.flipped,
  layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
  // One shape for both sheets: the old one switching shape as it left was
  // rebuilt from scratch mid-transition. Only the old sheet moves; forward it
  // glides up, back, down.
  transitionBuilder: (c, a) => FadeTransition(
    opacity: a,
    child: SlideTransition(
      position: Tween(begin: c.key == child.key || calm(context) ? Offset.zero : Offset(0, back ? 0.5 : -0.5), end: Offset.zero).animate(a),
      child: c,
    ),
  ),
  child: child,
);

/// The song's lyrics: fetched when it changes, with the source pill to force
/// another source.
class LyricsPanel extends StatefulWidget {
  const LyricsPanel({
    super.key,
    required this.song,
    this.size,
    this.center = false,
    this.phone = false,
    this.showSource = true,
    this.rollIn = false,
    this.rollBack = false,
  });
  final Song song;

  /// Null takes the desktop's size, from the window.
  final double? size;
  final bool center, phone;

  /// The sheet rolls up from below (playback moved on by itself).
  final bool rollIn;

  /// Rolling in from above, after going back a song.
  final bool rollBack;

  /// The source pill hides with the view's other controls (ControlsFade).
  final bool showSource;

  @override
  State<LyricsPanel> createState() => _LyricsPanelState();
}

/// The credit of each source that brings none of its own, by [Lyrics.source]
/// (less its " (plain)"). A source that names people or links to the song's
/// own page fills [Lyrics.credit] instead. One in neither shows no credit
/// rather than a guess.
final _sourceCredits = <String, ({String name, String? url})>{
  'LRCLIB': (name: 'Lyrics from LRCLIB', url: 'https://lrclib.net'),
  'Kugou': (name: 'Lyrics from Kugou', url: 'https://www.kugou.com'),
  'Jellyfin': (name: 'Lyrics from your Jellyfin server', url: null),
  'Your file': (name: 'Lyrics from your own file', url: null),
  'Your lyrics': (name: 'Your own lyrics', url: null),
  // The plugin does not say where a file it serves was first found, so this
  // names the server and no more.
  for (final s in ['Cascade', ...serverLyricSources]) s: (name: 'Lyrics from Cascade Server', url: null),
};

/// Who the lyrics are from, under them. SpicyLyrics' terms want the provider,
/// and a community sync's uploader and maker, on screen wherever its lyrics
/// show, Unison's the submitter, both linked, and Karaoke Mugen's the makers
/// and the licence, so this stays when the controls hide.
List<({String role, String name, String? url})> lyricsCreditParts(Lyrics? l) {
  if (l?.credit case final c?) {
    return [
      (role: '', name: c.provider, url: c.url),
      if (c.uploader case final u?) (role: 'Uploaded by ', name: u.name, url: u.url),
      if (c.maker case final m?) (role: 'Synced by ', name: m.name, url: m.url),
      if (isMugenCredit(c)) (role: '', name: mugenLicense.name, url: mugenLicense.url),
    ];
  }
  if (l == null || l.lines.isEmpty) return const [];
  final from = _sourceCredits[l.source.replaceFirst(' (plain)', '')];
  return [if (from != null) (role: '', name: from.name, url: from.url)];
}

String? lyricsCredit(Lyrics? l) {
  final parts = lyricsCreditParts(l);
  return parts.isEmpty ? null : parts.map((p) => '${p.role}${p.name}').join(' · ');
}

/// The credit line, its names opening their pages.
class LyricsCredit extends StatelessWidget {
  const LyricsCredit(this.lyrics, {super.key, this.center = false, this.open = openLink});
  final Lyrics? lyrics;
  final bool center;
  final void Function(String url) open;

  @override
  Widget build(BuildContext context) {
    final style = ts(11, c: K.text3);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          for (final (i, p) in lyricsCreditParts(lyrics).indexed) ...[
            TextSpan(text: '${i > 0 ? ' · ' : ''}${p.role}'),
            // safeCreditUrl: only an https link is ever handed to the OS.
            if (safeCreditUrl(p.url) case final url?)
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: Semantics(
                  link: true,
                  child: Hover(
                    radius: 4,
                    onTap: () => open(url),
                    builder: (_, on) => Text(
                      p.name,
                      style: style.copyWith(color: on ? K.text : K.text2, decoration: TextDecoration.underline, decorationColor: K.text3),
                    ),
                  ),
                ),
              )
            else
              TextSpan(text: p.name),
          ],
        ],
      ),
      textAlign: center ? TextAlign.center : TextAlign.start,
    );
  }
}

/// How Now Playing's small pills look. The ones over the lyrics are clear with
/// a faint label at rest, and fill in while the pointer is over the lyrics;
/// the file format's is always filled in. Jon's pick; change it here.
abstract final class PillLook {
  static const double restFill = 0, hoverFill = 0.7;
  static const double hoverLabel = 1;

  /// Fainter in dark mode: a dark label on a light page needs more to be read.
  static double get restLabel => K.dark ? 0.25 : 0.45;
  static const double text = 11, icon = 13;
  static const padding = EdgeInsets.symmetric(horizontal: 9, vertical: 4);
  static const fade = Motion.long;

  /// The pill's menu keeps its own width, as the pill is narrower than its rows.
  static const double menuWidth = 236;

  /// How far the Translate pill fades at rest, 1 being not at all: it has to be
  /// found when it applies, and seen to be on.
  static const double translateOff = 0.45, translateOn = 0.7;

  /// Clear room above and below that still takes a tap, for a finger.
  static const double touchRoom = 8;
}

/// One small pill: [lit] when filled in (over the lyrics, while the pointer is
/// there), [on] while the pointer is over the pill itself or the keyboard is on
/// it, which lights it too. [active] is a switch that is on, filled in the accent.
class SmallPill extends StatelessWidget {
  const SmallPill({
    super.key,
    required this.label,
    required this.lit,
    required this.on,
    this.icon,
    this.trailing,
    this.active = false,
    this.phone = false,
    this.rest = 0,
  });
  final String label;
  final IconData? icon, trailing;
  final bool lit, on, active, phone;

  /// How much of the lit look stays at rest.
  final double rest;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: lit || on ? 1 : rest),
    duration: calm(context) ? Duration.zero : PillLook.fade,
    curve: Curves.easeOut,
    builder: (_, t, _) {
      // Faded by color, never Opacity: a screen reader still reads it at rest.
      final ink = (on || active ? K.text : K.text2).withValues(alpha: ui.lerpDouble(PillLook.restLabel, PillLook.hoverLabel, t));
      final fill = active ? (on ? 0.32 : 0.22) : PillLook.hoverFill;
      return Padding(
        padding: EdgeInsets.symmetric(vertical: phone ? PillLook.touchRoom : 0),
        child: Container(
          padding: PillLook.padding,
          decoration: BoxDecoration(
            color: (active ? K.accent : K.surface).withValues(alpha: ui.lerpDouble(PillLook.restFill, fill, t)),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: PillLook.icon, color: ink), const SizedBox(width: 5)],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ts(PillLook.text, c: ink),
                ),
              ),
              if (trailing != null) Icon(trailing, size: PillLook.icon, color: ink),
            ],
          ),
        ),
      );
    },
  );
}

class _LyricsPanelState extends State<LyricsPanel> {
  /// The pointer is over the panel, or the source menu is open (which takes
  /// the pointer): the pills light up. A listenable, so the lyrics under it
  /// are not rebuilt for it.
  final _over = ValueNotifier(false), _menuOpen = ValueNotifier(false);

  /// A phone has no pointer to light them with, so there they always are.
  bool get _lit => widget.phone || _over.value || _menuOpen.value;

  Future<Lyrics?>? _lyrics;
  String? _forced;
  Timer? _retry;

  /// This song's picked match, to ask again when Fix the match changes it.
  (String?, LyricPick?) _pin = (null, null);
  (String?, LyricPick?) _pinned() {
    final o = _settings!.spicyOverrides[widget.song.id];
    return (o?.spicyId, o?.pick);
  }

  // The fetched lyrics with this song's timing fix applied, kept until either changes.
  Lyrics? _raw, _shifted;
  int _shiftMs = 0;
  Lyrics? _withFix(Lyrics? l) {
    final ms = _settings?.spicyOverrides[widget.song.id]?.offsetMs ?? 0;
    if (!identical(l, _raw) || ms != _shiftMs) {
      _raw = l;
      _shiftMs = ms;
      _shifted = l == null || ms == 0 || !l.synced
          ? l
          : Lyrics(shiftLyrics(l.lines, ms), l.source, credit: l.credit, instrumental: l.instrumental, held: l.held);
    }
    return _shifted;
  }

  Settings? _settings;
  String? _saved;
  bool _serverOnly = false, _mugen = true, _lrcRed = false, _lrcmux = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lyrics == null) {
      _settings = PlayerScope.read(context).settings..addListener(_settingsChanged);
      lyricsEdited.addListener(_edited);
      _saved = _settings!.lyricsSource;
      _serverOnly = _settings!.serverOnlyLyrics;
      _mugen = _settings!.mugenLyrics;
      _lrcRed = _settings!.lrcRedLyrics;
      _lrcmux = _settings!.lrcmuxLyrics;
      _pin = _pinned();
      _forced = _forceable(_saved);
      _lyrics = _fetch();
      lyricTranslator?.inOwnScript = _inOwnScript;
    }
  }

  @override
  void dispose() {
    _settings?.removeListener(_settingsChanged);
    lyricsEdited.removeListener(_edited);
    _retry?.cancel();
    _over.dispose();
    _menuOpen.dispose();
    super.dispose();
  }

  /// A saved source, or null for one that cannot be forced now.
  String? _forceable(String? s) => _forceChoices.contains(s) || serverLyricSources.contains(s) ? s : null;
  List<String> get _forceChoices => forcedLyricSources(mugen: _mugen, lrcRed: _lrcRed, lrcmux: _lrcmux);

  /// The lyrics editor closed on this song: ask again, for what was saved.
  void _edited() {
    if (lyricsEdited.value == widget.song.id && mounted) _force(_forced);
  }

  /// The Style menu changed the source or the sizes: follow it live.
  void _settingsChanged() {
    final saved = _settings!.lyricsSource, only = _settings!.serverOnlyLyrics, red = _settings!.lrcRedLyrics, mux = _settings!.lrcmuxLyrics;
    final mugen = _settings!.mugenLyrics;
    if (saved != _saved || only != _serverOnly || mugen != _mugen || red != _lrcRed || mux != _lrcmux) {
      _saved = saved;
      _serverOnly = only;
      _mugen = mugen;
      _lrcRed = red;
      _lrcmux = mux;
      return _force(_forceable(saved));
    }
    final pin = _pinned();
    if (pin != _pin) {
      _pin = pin;
      LibraryScope.read(context).lyrics?.forget(widget.song.id);
      return _force(_forced);
    }
    setState(() {});
  }

  Future<Lyrics?> _fetch() async {
    final f = LibraryScope.read(context).lyrics;
    if (f == null) return _demo;
    f.serverOnly = _settings?.serverOnlyLyrics ?? false;
    f.mugen = _settings?.mugenLyrics ?? true;
    f.lrcRed = _settings?.lrcRedLyrics ?? false;
    f.lrcmux = _settings?.lrcmuxLyrics ?? false;
    final fixes = _settings?.spicyOverrides ?? const {};
    final found = await f.fetch(widget.song, forced: _forced, pin: fixes[widget.song.id]?.spicyId, pick: fixes[widget.song.id]?.pick);
    // The next song's too, so its sheet is there the moment it starts.
    final next = mounted ? PlayerScope.read(context).upNext.firstOrNull : null;
    if (next != null && !next.live && !f.has(next.id)) f.fetch(next, pin: fixes[next.id]?.spicyId, pick: fixes[next.id]?.pick, lookAhead: true).ignore();
    // Nothing found because a source did not answer: once more later, while this shows.
    _retry?.cancel();
    if (found == null && _forced == null && mounted) {
      if (f.retryIn(widget.song.id) case final wait?) _retry = Timer(wait, _askAgain);
    }
    return found;
  }

  /// Shown only if it finds some, so "No lyrics" does not blink.
  Future<void> _askAgain() async {
    final found = await _fetch();
    if (found == null || !mounted || _forced != null) return;
    setState(() {
      _lyrics = Future.value(found);
    });
  }

  void _force(String? source) => setState(() {
    _forced = source;
    _lyrics = _fetch();
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<Lyrics?>(
    future: _lyrics,
    // Fetched ahead (the next song's): drawn on the first frame, no wait.
    initialData: _forced == null ? LibraryScope.read(context).lyrics?.cached(widget.song.id) : null,
    builder: (context, snap) {
      final p = PlayerScope.read(context);
      final l = _withFix(snap.data);
      Widget body;
      if (l == null && snap.connectionState != ConnectionState.done) {
        body = const SizedBox.shrink(); // usually a moment; a spinner would flash between songs
      } else if (l == null || l.lines.isEmpty) {
        body = Center(
          child: Text(l?.instrumental == true ? 'Instrumental' : 'No lyrics for this one.', style: widget.phone ? ds(22, c: K.text2) : Txt.section(K.text2)),
        );
      } else {
        body = LyricsView(
          player: p,
          lyrics: l,
          size: widget.size,
          scale: l.synced ? p.settings.shownLyricScale : p.settings.plainLyricScale,
          center: widget.center,
          phone: widget.phone,
          rollIn: widget.rollIn,
          rollBack: widget.rollBack,
        );
      }
      return MouseRegion(
        // Translucent: notices the pointer over the gaps too, and leaves
        // clicks and hovers to whatever they went to before.
        hitTestBehavior: HitTestBehavior.translucent,
        onEnter: (_) => _over.value = true,
        onExit: (_) => _over.value = false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.center || l != null)
              Fades(
                hidden: !widget.showSource,
                child: Align(
                  alignment: widget.center ? Alignment.center : Alignment.centerLeft,
                  child: Padding(
                    // A phone's pills carry their own room (touchRoom).
                    padding: EdgeInsets.only(bottom: widget.phone ? 0 : 8),
                    // Rebuilt as a translation moves along (the pill's label).
                    child: ListenableBuilder(
                      listenable: Listenable.merge([lyricTranslator, _over, _menuOpen]),
                      builder: (context, _) => Wrap(
                        spacing: 8,
                        runSpacing: widget.phone ? 0 : 8,
                        alignment: widget.center ? WrapAlignment.center : WrapAlignment.start,
                        children: [_sourcePill(context, l), ?_translatePill(l)],
                      ),
                    ),
                  ),
                ),
              ),
            // A computer's opens over the art instead (_FixDrawer).
            if (widget.phone && NowPlayingScope.of(context).fixing)
              FixMatch(key: ValueKey(widget.song.id), song: widget.song, settings: _settings!, onClose: () => NowPlayingScope.read(context).setFixing(false)),
            Expanded(child: body),
            if (lyricsCredit(l) != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: LyricsCredit(l, center: widget.center),
              ),
          ],
        ),
      );
    },
  );

  /// The source pill, its menu under it. On a computer, Fix the match and
  /// Edit lyrics are the top bar's buttons; a phone has Fix the match here.
  Widget _sourcePill(BuildContext context, Lyrics? l) => Builder(
    builder: (pill) => Tooltip(
      message: 'Lyrics source',
      waitDuration: const Duration(milliseconds: 500),
      child: Hover(
        radius: 99,
        onTap: () => _sourceMenu(pill, l),
        builder: (_, on) => SmallPill(
          label: l == null || l.lines.isEmpty
              ? 'Lyrics: ${_forced ?? 'none found'}'
              : l.karaoke
              ? 'Karaoke'
              : l.synced
              ? 'Synced'
              : 'Plain',
          lit: _lit,
          on: on,
          phone: widget.phone,
        ),
      ),
    ),
  );

  /// Translate, for a sheet something here can translate, and while translations
  /// are on, what became of this one: translated, its progress, or what stands
  /// in the way (pressed, the way past it). Not for English lyrics.
  Widget? _translatePill(Lyrics? l) {
    final t = lyricTranslator;
    if (t == null || l == null || l.lines.isEmpty) return null;
    final lines = [for (final x in l.lines) x.text];
    final on = t.settings.lyricsTranslateOn, trouble = t.troubleWith(lines), busy = on && t.status.isNotEmpty;
    if (!busy && trouble == null && t.languageFor(lines) == null) return null;
    final name = translationLanguageName(t.languageOf(lines) ?? '');
    final (label, icon, says) = switch (trouble) {
      _ when busy => (t.status, Icons.translate_rounded, 'Translating: ${t.status}'),
      TranslationTrouble.failed => ('Try again', Icons.refresh_rounded, 'Translation failed. Try again'),
      TranslationTrouble.partly => ('Try again', Icons.refresh_rounded, 'Some lines would not translate. Try again'),
      TranslationTrouble.needsInstall => ('Install $name…', Icons.translate_rounded, 'Install $name in macOS'),
      TranslationTrouble.unknown => ('Pick a language', Icons.translate_rounded, 'Pick the language to translate from'),
      TranslationTrouble.noEngine || TranslationTrouble.romanized => ("Can't translate", Icons.info_outline_rounded, 'Why these lyrics are not translated'),
      null when on => ('Translated', Icons.check_rounded, 'Translating every song. Show the original'),
      null => ('Translate', Icons.translate_rounded, 'Translate lyrics'),
    };
    return TipTarget(
      tip: 'translate',
      text:
          'Translate adds an English translation under each line, and stays on for the next songs. The first time, a translation model for this language may need to download.',
      child: Builder(
        builder: (pill) => Tooltip(
          message: t.whyNot(lines) ?? (on && !busy ? 'On for every song. Click to show the original.' : ''),
          waitDuration: const Duration(milliseconds: 500),
          child: Hover(
            radius: 99,
            label: says,
            onTap: () async {
              t.settings.markTipSeen('translate');
              switch (trouble) {
                // With Cascade's own model on offer, its size is said first.
                case TranslationTrouble.failed when t.modelOffer(lines) != null:
                  return _pillMenu(pill, _translateItems(lines), lines);
                case TranslationTrouble.failed || TranslationTrouble.partly:
                  return t.retry().ignore();
                case TranslationTrouble.needsInstall:
                  return _installPrompt(t, t.pendingInstall!);
                case TranslationTrouble.unknown:
                  return _languageMenu(pill, lines);
                case TranslationTrouble.noEngine || TranslationTrouble.romanized:
                  return _pillMenu(pill, _translateItems(lines), lines);
                case null:
                  return _translate(t, !on);
              }
            },
            builder: (_, hover) => ExcludeSemantics(
              child: SmallPill(
                label: label,
                icon: icon,
                lit: _lit || busy || trouble != null,
                on: hover,
                active: on,
                phone: widget.phone,
                rest: on ? PillLook.translateOn : PillLook.translateOff,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Translations on or off for every song. Only this asks to install a
  /// language; a song change never opens a dialog.
  Future<void> _translate(LyricTranslator t, bool on) async {
    await t.setOn(on);
    if (t.pendingInstall case final key? when mounted && t.settings.lyricsTranslateOn) await _installPrompt(t, key);
  }

  /// The translation rows of the lyrics menu: always there, so translation can
  /// be reached on any song, whatever its language was taken for.
  List<PopupMenuEntry<String>> _translateItems(List<String> lines) {
    final t = lyricTranslator;
    if (t == null || lines.isEmpty) return const [];
    final on = t.settings.lyricsTranslationEnabled && t.settings.lyricsTranslateOn, trouble = t.troubleWith(lines);
    final code = t.languageOf(lines), name = code == 'en' ? 'English' : translationLanguageName(code ?? '');
    // One it has no name for is one it has nothing for either.
    final lang = name == code || name.isEmpty ? null : name;
    return [
      _menuItem('translate', on ? Icons.check_rounded : null, 'Translate to English', note: 'Stays on for every song', accent: true),
      if (t.whyNot(lines) case final why?)
        PopupMenuItem(
          enabled: false,
          height: 0,
          padding: const EdgeInsets.fromLTRB(38, 2, 16, 6),
          child: Text(why, style: ts(12, c: K.text2, h: 1.4)),
        ),
      if (trouble == TranslationTrouble.failed || trouble == TranslationTrouble.partly || trouble == TranslationTrouble.noEngine)
        _menuItem('retry', Icons.refresh_rounded, 'Try again'),
      if (t.modelOffer(lines) case final offer?)
        _menuItem('model', Icons.download_rounded, "Use Cascade's own model", note: '${(offer.bytes / 1e6).round()} MB to download, once'),
      if (trouble == TranslationTrouble.needsInstall) _menuItem('install', Icons.download_rounded, 'Install $lang…'),
      if (t.choices.isNotEmpty) _menuItem('language', Icons.language_rounded, lang == null ? 'Pick the language…' : 'Language: $lang…'),
    ];
  }

  PopupMenuItem<String> _menuItem(String v, IconData? icon, String label, {String? note, bool accent = false}) => PopupMenuItem(
    value: v,
    height: note == null ? 34 : 46,
    child: Row(
      children: [
        SizedBox(width: 22, child: icon == null ? null : Icon(icon, size: 16, color: accent ? K.accent : K.text2)),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(13)),
              if (note != null)
                Text(
                  note,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ts(11, c: K.text3),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  /// Opens [items] under [pill] and does what was picked; a source is any value
  /// that is not one of the named rows.
  Future<void> _pillMenu(BuildContext pill, List<PopupMenuEntry<String>> items, List<String> lines) async {
    final w = max(PillLook.menuWidth, pill.size!.width);
    _menuOpen.value = true;
    final v = await showMenu<String>(
      context: pill,
      position: _underPill(pill, w, centered: widget.center, gap: widget.phone ? 6 - PillLook.touchRoom : 6),
      constraints: BoxConstraints.tightFor(width: w),
      popUpAnimationStyle: Motion.menu,
      items: items,
    );
    if (!mounted) return;
    _menuOpen.value = false;
    final t = lyricTranslator;
    switch (v) {
      case null:
        return;
      case 'fix':
        return NowPlayingScope.read(context).setFixing(true);
      case 'translate' when t != null:
        return _translate(t, !(t.settings.lyricsTranslationEnabled && t.settings.lyricsTranslateOn));
      case 'retry' when t != null:
        return t.retry();
      case 'model' when t != null:
        return t.useOwnModel();
      case 'install' when t?.pendingInstall != null:
        return _installPrompt(t!, t.pendingInstall!);
      case 'language' when pill.mounted:
        return _languageMenu(pill, lines);
      case 'auto':
        return _force(null);
      case final source:
        return _force(source);
    }
  }

  /// Which language [lines] are in, for a guess that is wrong or missing. Kept
  /// for this sheet; picking one also translates it.
  Future<void> _languageMenu(BuildContext pill, List<String> lines) async {
    final t = lyricTranslator!, picked = t.pickedFor(lines);
    final w = max(PillLook.menuWidth, pill.size!.width);
    _menuOpen.value = true;
    final v = await showMenu<String>(
      context: pill,
      position: _underPill(pill, w, centered: widget.center, gap: widget.phone ? 6 - PillLook.touchRoom : 6),
      constraints: BoxConstraints(minWidth: w, maxWidth: w, maxHeight: 360),
      semanticLabel: 'Language of these lyrics',
      popUpAnimationStyle: Motion.menu,
      items: [
        _menuItem('auto', picked == null ? Icons.check_rounded : null, 'Work it out for me', accent: true),
        for (final k in t.choices) _menuItem(k, picked == k ? Icons.check_rounded : null, translationLanguageName(k), accent: true),
      ],
    );
    if (!mounted) return;
    _menuOpen.value = false;
    if (v == null) return;
    await t.pickLanguage(lines, v == 'auto' ? null : v);
    if (v != 'auto' && mounted && !(t.settings.lyricsTranslationEnabled && t.settings.lyricsTranslateOn)) await _translate(t, true);
  }

  /// The desktop's install prompt: Apple Translation can take this language
  /// once macOS has it; or Cascade's own model, where there is one.
  Future<void> _installPrompt(LyricTranslator t, String key) async {
    final name = translationLanguageName(key);
    final model = t.mozillaAvailable ? t.models.manifest.models[key] : null;
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: K.panel,
        title: Text('Install $name in macOS?', style: Txt.section()),
        content: SizedBox(
          width: 400,
          child: Text(
            'Apple Translation is recommended: it is more accurate, runs on this Mac, and downloads nothing through Cascade. '
            '$name just needs to be installed in macOS first.\n\n'
            'In System Settings, click Translation Languages in Language & Region and download it, then press Translate again.'
            '${model != null ? " Or use Cascade's own model for it, which downloads now." : ''}',
            style: ts(13, c: K.text2, h: 1.5),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          if (model != null)
            TextButton(onPressed: () => Navigator.pop(ctx, 'mozilla'), child: Text("Use Cascade's model (${(modelBytes(model) / 1e6).round()} MB)")),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'open'), child: const Text('Open System Settings')),
        ],
      ),
    );
    if (v == 'mozilla') return t.chooseMozilla(key);
    if (v == 'open') t.apple?.openSettings().ignore();
    t.dismissInstall();
  }

  Future<void> _sourceMenu(BuildContext pill, Lyrics? l) {
    final lines = [for (final x in l?.lines ?? const <LyricLine>[]) x.text];
    final translate = _translateItems(lines);
    return _pillMenu(pill, [
      for (final (v, label) in [('auto', 'Best available'), for (final s in _forceChoices) (s, s)])
        _menuItem(v, (_forced ?? 'auto') == v ? Icons.check_rounded : null, label, accent: true),
      if (widget.phone && canFixMatch(context, widget.song)) ...[const PopupMenuDivider(), _menuItem('fix', Icons.tune_rounded, 'Fix the match…')],
      if (translate.isNotEmpty) ...[const PopupMenuDivider(), ...translate],
    ], lines);
  }

  /// The song from the first source that has it in [lang]'s own script, for
  /// putting English under a romanized sheet. Asks no more than the usual
  /// search does, and never outside the server when only that may be asked.
  Future<List<({int? start, String text})>?> _inOwnScript(String lang) async {
    final f = LibraryScope.read(context).lyrics;
    if (f == null || f.serverOnly) return null;
    for (final source in const ['LRCLIB', 'Kugou', 'Unison', 'Jellyfin']) {
      final l = await f.fetch(widget.song, forced: source);
      if (l == null || !l.synced) continue;
      final found = translationLanguageFor([for (final x in l.lines) x.text]);
      if (found?.split('-').first == lang.split('-').first) return [for (final x in l.lines) (start: x.start, text: x.text)];
    }
    return null;
  }
}

/// Fix the match on a computer: it slides left out from beside the lyrics
/// over the art, and the rest of the column dims, darkest at its edge.
/// A click on the dimmed part closes it.
class _FixDrawer extends StatelessWidget {
  const _FixDrawer({required this.np, required this.song, required this.bleed});
  final NowPlaying np;
  final Song song;

  /// The page padding round the column: the dim reaches the window's edge.
  final EdgeInsets bleed;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: np.fixing ? 1 : 0),
    duration: Motion.slow,
    curve: Curves.easeOutCubic,
    builder: (context, t, _) => t == 0
        ? const SizedBox.shrink()
        : LayoutBuilder(
            builder: (context, c) {
              final w = min(c.maxWidth, (c.maxWidth * 0.75).clamp(360.0, 460.0));
              // Darkest behind the panel, easing to a light grey at the window's edge.
              final edge = w / (c.maxWidth + bleed.left);
              return Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: -bleed.left,
                    top: -bleed.top,
                    right: 0,
                    bottom: -bleed.bottom,
                    child: GestureDetector(
                      onTap: () => np.setFixing(false),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.centerRight,
                            end: Alignment.centerLeft,
                            colors: [
                              Colors.black.withValues(alpha: 0.5 * t),
                              Colors.black.withValues(alpha: 0.45 * t),
                              Colors.black.withValues(alpha: 0.15 * t),
                            ],
                            stops: [0, edge, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: 0,
                    width: w,
                    child: Opacity(
                      opacity: t,
                      child: Transform.translate(
                        offset: Offset(calm(context) ? 0 : (1 - t) * 48, 0),
                        child: FixMatch(
                          key: ValueKey(song.id),
                          song: song,
                          settings: PlayerScope.read(context).settings,
                          onClose: () => np.setFixing(false),
                          tall: true,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
  );
}

/// Whether Fix the match is offered for [song]: a real song, signed in.
bool canFixMatch(BuildContext context, Song song) => !song.live && !LibraryScope.read(context).demo && LibraryScope.read(context).lyrics != null;

/// The demo's lyrics, timed against the demo song.
final _demo = Lyrics([
  for (final (i, t) in [
    'I followed the river down past the mill',
    'Counting the stones that it carried for me',
    'Every bend was a song I already knew',
    'And the water kept moving the way that it does',
    'Nothing stays still if you give it the time',
    'So I let it go under and out to the sea',
  ].indexed)
    LyricLine((120 + i * 6) * 10000000, null, t, null),
], 'Demo');

/// The queue: what plays now, then up next, which can be reordered,
/// trimmed, cleared, or saved as a playlist.
class QueuePanel extends StatelessWidget {
  const QueuePanel({super.key, this.phone = false, this.heading = true});
  final bool phone;

  /// Its own "Up next" and the song playing, which Compact mode already shows.
  final bool heading;

  @override
  Widget build(BuildContext context) {
    final p = PlayerScope.of(context);
    final next = p.upNext;
    final song = p.song;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: heading ? Text('Up next', style: Txt.section()) : const SizedBox.shrink()),
            if (!LibraryScope.read(context).demo && song != null)
              TextButton(
                onPressed: () => addToPlaylistDialog(context, [song, ...next]),
                child: Text('Save as a playlist', style: ts(13, c: K.accent)),
              ),
            if (next.isNotEmpty)
              TextButton(
                onPressed: () => _clearUpNext(context, p),
                child: Text('Clear', style: ts(13, c: K.text2)),
              ),
          ],
        ),
        if (heading && song != null) ...[
          const SizedBox(height: 6),
          Text('NOW PLAYING${p.source == null ? '' : ' FROM ${p.source!.toUpperCase()}'}', style: Txt.caps()),
          const SizedBox(height: 6),
          _QueueRow(song: song, current: true, onTap: p.toggle),
          const SizedBox(height: 14),
        ],
        Expanded(
          child: next.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(p.settings.autoMix ? 'Auto-mix keeps it going after this.' : 'Nothing after this.', style: ts(13, c: K.text3)),
                      // The way to keep it going.
                      if (!p.settings.autoMix && !LibraryScope.read(context).demo) ...[
                        const SizedBox(height: 12),
                        Pill('Turn on Auto-mix', icon: Icons.all_inclusive_rounded, primary: false, onTap: () => p.settings.setAutoMix(true)),
                      ],
                    ],
                  ),
                )
              : ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  itemCount: next.length,
                  onReorderItem: p.moveUpNext,
                  itemBuilder: (context, i) => Row(
                    key: ValueKey('${next[i].id}#$i'),
                    children: [
                      ReorderableDragStartListener(
                        index: i,
                        child: Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(Icons.drag_indicator_rounded, size: 18, color: K.text3),
                        ),
                      ),
                      Expanded(
                        // Moving without a drag: the menu, or Alt+Up and Alt+Down.
                        child: _QueueRow(
                          song: next[i],
                          onTap: () => p.jumpUpNext(i),
                          extra: [
                            if (i > 0) ('Move up', Icons.arrow_upward_rounded, () => p.moveUpNext(i, i - 1)),
                            if (i < next.length - 1) ('Move down', Icons.arrow_downward_rounded, () => p.moveUpNext(i, i + 1)),
                            ('Remove from queue', Icons.close_rounded, () => _remove(context, p, i)),
                          ],
                          keys: {
                            const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () => p.moveUpNext(i, i - 1),
                            const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true): () => p.moveUpNext(i, i + 1),
                            const SingleActivator(LogicalKeyboardKey.delete): () => _remove(context, p, i),
                          },
                        ),
                      ),
                      IconBtn(Icons.close_rounded, 'Remove', () => _remove(context, p, i), size: 16),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

/// Take the [i]th song out of up next, with an Undo.
void _remove(BuildContext context, Player p, int i) {
  final before = p.orderSnapshot, song = p.upNext[i];
  p.removeUpNext(i);
  toast(context, 'Removed ${song.title}', action: ('Undo', () => p.restoreOrder(before)));
}

void _clearUpNext(BuildContext context, Player p) {
  final before = p.orderSnapshot;
  p.clearUpNext();
  toast(context, 'Cleared up next', action: ('Undo', () => p.restoreOrder(before)));
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({required this.song, required this.onTap, this.current = false, this.extra = const [], this.keys = const {}});
  final Song song;
  final VoidCallback onTap;
  final bool current;

  /// Its own menu entries and keys (moving it in the queue).
  final List<(String, IconData, VoidCallback)?> extra;
  final Map<ShortcutActivator, VoidCallback> keys;

  // Up next's rows only, not the song playing.
  @override
  Widget build(BuildContext context) => current
      ? _row(context)
      : TipTarget(
          tip: 'queue-row',
          text: 'In the queue, one click plays a song. Drag songs to reorder them, and right-click for more.',
          onHover: true,
          child: _row(context),
        );

  Widget _row(BuildContext context) => MenuKeys(
    open: (at) => songMenu(context, song, at, extra: extra),
    also: keys,
    child: GestureDetector(
      onSecondaryTapUp: (d) => songMenu(context, song, d.globalPosition, extra: extra),
      onLongPressStart: (d) => songMenu(context, song, d.globalPosition, extra: extra),
      child: Hover(
        onTap: onTap,
        builder: (_, on) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: current
                ? K.surface.withValues(alpha: 0.8)
                : on
                ? K.line
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Cover(song.art, image: song.image, size: 40, radius: 6),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(13, w: FontWeight.w500, c: current ? K.accent : K.text),
                    ),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(12, c: K.text3),
                    ),
                  ],
                ),
              ),
              Text(song.seconds > 0 ? fmt(song.seconds) : '', style: ts(12, c: K.text3)),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The Style menu's Crossfade tab: the cover change, played on Replay.
class _CoverPreview extends StatefulWidget {
  const _CoverPreview({required this.song, required this.next});
  final Song song;
  final List<Song> next;

  @override
  State<_CoverPreview> createState() => _CoverPreviewState();
}

class _CoverPreviewState extends State<_CoverPreview> {
  bool _swapped = false;

  @override
  Widget build(BuildContext context) {
    final a = widget.song;
    // Nothing queued: the same cover stands in, as another song.
    final b = widget.next.firstOrNull ?? Song(a.title, a.artist, a.album, a.year, a.seconds, a.art, id: '${a.id}#preview', image: a.image);
    // Always forward: each one's next is the other.
    final (shown, then) = _swapped ? (b, a) : (a, b);
    // 260 px of cover, less in a short or narrow space (a compact window).
    return LayoutBuilder(
      builder: (context, c) {
        final size = min(260.0, min(c.maxHeight - 28 - 44, c.maxWidth * 0.62)).clamp(80.0, 260.0);
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 28,
            children: [
              ArtStack(shown, next: [then, shown], size: size),
              Pill('Replay', icon: Icons.replay_rounded, primary: false, onTap: () => setState(() => _swapped = !_swapped)),
            ],
          ),
        );
      },
    );
  }
}

/// Text that opens a page, underlined or brightened on hover.
class _Link extends StatelessWidget {
  const _Link({required this.onTap, required this.builder});
  final VoidCallback? onTap;
  final Widget Function(bool hovered) builder;

  @override
  Widget build(BuildContext context) => onTap == null ? builder(false) : Hover(onTap: onTap, builder: (_, on) => builder(on));
}

/// Over the cover on hover, as the desktop's: the art dims and Favorite,
/// Add to playlist and More appear.
class _ArtActions extends StatefulWidget {
  const _ArtActions({required this.song});
  final Song song;

  @override
  State<_ArtActions> createState() => _ArtActionsState();
}

class _ArtActionsState extends State<_ArtActions> {
  bool _on = false;

  /// The desktop's More: what is playing, then the song's own entries.
  void _more(Offset at) {
    final p = PlayerScope.read(context);
    songMenu(
      context,
      widget.song,
      at,
      playing: true,
      extra: [
        (
          'Stop playback',
          Icons.stop_rounded,
          () {
            NowPlayingScope.read(context).close();
            p.stop();
          },
        ),
        if (p.upNext.isNotEmpty) ('Clear queue', Icons.clear_all_rounded, () => _clearUpNext(context, p)),
        ('Sleep timer', Icons.bedtime_outlined, () => _sleep(at)),
      ],
    );
  }

  void _sleep(Offset at) {
    final p = PlayerScope.read(context);
    showItemMenu(context, at, [
      for (final m in sleepMinutes) ('$m minutes', Icons.bedtime_outlined, () => p.setSleepTimer(Duration(minutes: m))),
      ('End of this track', Icons.music_note_outlined, () => p.setSleepTimer(null, atTrackEnd: true)),
      if (p.sleepAt != null || p.sleepAtTrackEnd) ('Turn off', Icons.bedtime_off_outlined, () => p.setSleepTimer(null)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final p = PlayerScope.of(context);
    final song = widget.song;
    Widget btn(IconData icon, String tip, VoidCallback? onTap, {Color color = Colors.white}) => Tooltip(
      message: tip,
      child: Hover(
        onTap: onTap,
        builder: (_, on) => AnimatedScale(
          scale: on ? 1.06 : 1,
          duration: Motion.fast,
          child: AnimatedContainer(
            duration: Motion.fast,
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: on ? 0.28 : 0.16),
            ),
            child: Icon(icon, size: 22, color: color),
          ),
        ),
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _on = true),
      onExit: (_) => setState(() => _on = false),
      child: AnimatedOpacity(
        opacity: _on ? 1 : 0,
        duration: Motion.base,
        child: IgnorePointer(
          ignoring: !_on,
          child: DecoratedBox(
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(10)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 14,
              children: [
                btn(
                  p.isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  p.isLiked ? 'Unfavorite' : 'Favorite',
                  p.toggleLike,
                  color: p.isLiked ? K.like : Colors.white,
                ),
                if (!LibraryScope.read(context).demo) btn(Icons.add_rounded, 'Add to playlist', () => addToPlaylistDialog(context, [song])),
                Builder(
                  builder: (b) => btn(Icons.more_horiz_rounded, 'More', () {
                    final box = b.findRenderObject() as RenderBox;
                    _more(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                  }),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
