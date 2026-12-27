// The first-run wizard, after the first sign-in: the few choices worth making
// up front, as the desktop's (renderer.js FIRSTRUN_STEPS). A welcome slide
// that plays the desktop's launch splash inside the card, then libraries (only
// when there is a choice), crossfade, streaming quality, how Now Playing looks,
// and which lyrics sources to use. The desktop's button, translation and
// telemetry steps have nothing to set here yet. Bumping the revision shows only
// the steps added since, with no welcome slide.
//
// The look was tuned in docs/demos/wizard-tuning.html (2026-12-06): a 444 px
// card with 33 px padding, a light dim with a blur behind it, progress dots,
// an upright subtitle, and Back as a pill.
import 'dart:io' show Platform;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/electron_import.dart' show firstRunRevision, firstRunSeenKey;
import 'package:cascade/core/library.dart';
import 'package:cascade/core/playback.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/ui/lyric_switches.dart';
import 'package:cascade/ui/tips.dart';
import 'package:cascade/ui/title_bar.dart';
import 'package:cascade/ui/widgets.dart';

/// Shows the wizard once a signed-in library has loaded, unless seen. True
/// when it showed.
bool _showing = false;

Future<bool> maybeShowFirstRun(BuildContext context, Library lib, Settings s) async {
  if (lib.demo || lib.jf == null || _showing) return false;
  _showing = true;
  try {
    final prefs = await SharedPreferences.getInstance();
    final seen = prefs.getInt(firstRunSeenKey) ?? 0;
    if (seen >= firstRunRevision || !context.mounted) return false;
    final show = seen < 1 || _asksLyrics(lib, s);
    if (show) await showFirstRun(context, lib, s, seen: seen);
    await prefs.setInt(firstRunSeenKey, firstRunRevision);
    if (show) tipTourReady.value = true;
    return show;
  } finally {
    _showing = false;
  }
}

/// Whether there is a lyrics source to choose: not with only the server asked,
/// where they are its admin's to turn on.
bool _asksLyrics(Library lib, Settings s) => !s.serverOnlyLyrics || lib.local != null;

/// The wizard itself, seen or not: the steps added since revision [seen].
///
/// The barrier covers the window's own buttons on Windows and Linux, where
/// Cascade draws them, so a copy of the bar sits above it in the same place:
/// the window still moves, and its X still closes Cascade. Closing halfway
/// never reaches maybeShowFirstRun's "seen", so setup comes back next launch.
/// (The Mac's traffic lights are the system's and were never covered.)
Future<void> showFirstRun(BuildContext context, Library lib, Settings s, {int seen = 0}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  barrierColor: Colors.black.withValues(alpha: 0.22),
  // No clip above it, so the blur covers the whole window behind the card.
  builder: (context) {
    // Where main.dart's layout puts the bar: the desktop shell's 48 px top
    // bar, or the phone layout's 40 px BareTitleBar.
    final computer = !(Platform.isAndroid || Platform.isIOS);
    final desktop = MediaQuery.sizeOf(context).width >= 900 || (computer && s.narrowLayout == 'compact');
    return Stack(
      children: [
        Positioned.fill(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
            child: _FirstRun(lib: lib, s: s, seen: seen),
          ),
        ),
        Positioned(top: 0, left: 0, right: 0, child: BareTitleBar(height: desktop ? 48 : 40)),
      ],
    );
  },
);

class _FirstRun extends StatefulWidget {
  const _FirstRun({required this.lib, required this.s, required this.seen});
  final Library lib;
  final Settings s;
  final int seen;

  @override
  State<_FirstRun> createState() => _FirstRunState();
}

class _FirstRunState extends State<_FirstRun> with SingleTickerProviderStateMixin {
  /// 0 is the welcome slide, which only a first run has.
  late int _step = _first;
  int get _first => widget.seen < 1 ? 0 : 1;

  /// Which way the last step change went, for the slide: 1 on, -1 back.
  int _dir = 1;
  void _go(int d) => setState(() {
    _dir = d;
    _step += d;
  });

  /// The welcome slide's opening, played once; Back to it shows the end.
  late final _intro = AnimationController(vsync: this, duration: _Intro.length);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      calm(context) ? _intro.value = 1 : _intro.forward();
    });
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  List<(String, String, Widget Function())> get _steps => [
    if (widget.seen < 1) ..._firstSteps,
    if (_asksLyrics(widget.lib, widget.s)) ('Lyrics', 'Cascade looks in a few places for lyrics. These ones are up to you.', _lyrics),
  ];

  List<(String, String, Widget Function())> get _firstSteps => [
    if (widget.lib.musicLibs.length > 1 || widget.lib.movieLibs.isNotEmpty || widget.lib.showLibs.isNotEmpty)
      ('Your libraries', 'Pick what Cascade shows. You can change this in Settings.', _libraries),
    ('Crossfade', 'Fade each song into the next, or play them back to back.', _crossfade),
    // Local mode plays the files as they are: there is no server to convert them.
    if (widget.lib.local == null) ('Streaming quality', 'Above this, the server converts files down. Original plays them as they are.', _quality),
    ('Now Playing', 'Where the controls go, and whether what is next peeks out behind the cover.', _look),
  ];

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    final welcome = _step == 0;
    final last = _step == steps.length;
    final actions = Row(
      mainAxisAlignment: MainAxisAlignment.end,
      spacing: 8,
      children: [
        if (_step > _first) Pill('Back', primary: false, onTap: () => _go(-1)),
        Pill(last ? (_first == 0 ? 'Start listening' : 'Done') : 'Next', onTap: () => last ? Navigator.pop(context) : _go(1)),
      ],
    );
    return ListenableBuilder(
      listenable: Listenable.merge([widget.s, widget.lib]),
      builder: (context, _) => Dialog(
        backgroundColor: K.panel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: SizedBox(
          width: 444,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(33),
            // The card's height follows each page, and the pages slide past:
            // the old one out, the new one in, the other way going Back.
            child: AnimatedSize(
              duration: Motion.slow,
              curve: Curves.easeInOutCubic,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Not part of a page, so only the dash moves between steps.
                  AnimatedSize(
                    duration: Motion.slow,
                    curve: Curves.easeInOutCubic,
                    child: welcome || steps.length == 1
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _Dots(count: steps.length, at: _step - 1),
                          ),
                  ),
                  AnimatedSwitcher(
                    duration: Motion.long,
                    // One after the other, never both at once: the old page
                    // is gone in the first 40%, the new one comes in after.
                    switchInCurve: const Interval(0.4, 1, curve: Curves.easeOutCubic),
                    switchOutCurve: const Interval(0.6, 1, curve: Curves.easeInCubic),
                    // The old page takes no room, so the card goes straight
                    // for the new page's height.
                    layoutBuilder: (current, previous) => Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (final p in previous) Positioned(left: 0, right: 0, top: 0, child: p),
                        ?current,
                      ],
                    ),
                    transitionBuilder: (child, anim) => _slide(child, anim, calm(context)),
                    child: KeyedSubtree(
                      key: ValueKey(_step),
                      child: welcome ? _Intro(anim: _intro, actions: actions) : _page(steps, actions),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The new page comes in from the side the wizard is heading and the old
  /// one leaves by the other; with reduce motion they only fade.
  Widget _slide(Widget child, Animation<double> anim, bool calm) {
    final incoming = child.key == ValueKey(_step);
    return AnimatedBuilder(
      animation: anim,
      child: child,
      builder: (context, child) => Opacity(
        opacity: anim.value.clamp(0, 1),
        child: Transform.translate(
          offset: Offset(calm ? 0 : (incoming ? 1 : -1) * _dir * 40 * (1 - anim.value), 0),
          child: IgnorePointer(ignoring: !incoming, child: child),
        ),
      ),
    );
  }

  Widget _page(List<(String, String, Widget Function())> steps, Widget actions) {
    final (title, voice, body) = steps[_step - 1];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Txt.title()),
        const SizedBox(height: 10),
        Text(voice, style: _voice),
        const SizedBox(height: 22),
        body(),
        const SizedBox(height: 24),
        actions,
      ],
    );
  }

  Widget _check(String label, bool on, ValueChanged<bool> set) => CheckboxListTile(
    value: on,
    onChanged: (v) => set(v ?? false),
    dense: true,
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    activeColor: K.accent,
    checkColor: K.ink,
    title: Text(label, style: ts(14)),
  );

  Widget _libraries() {
    final lib = widget.lib;
    final music = lib.jf?.libraryIds ?? const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 7,
      children: [
        for (final l in lib.musicLibs)
          _check('${l['Name']}', music.contains(l['Id']), (on) {
            final ids = {...music};
            on ? ids.add(l['Id'] as String) : ids.remove(l['Id']);
            if (ids.isNotEmpty) lib.setLibraries(music: ids.toList());
          }),
        for (final l in lib.movieLibs)
          _check('${l['Name']} (movies)', lib.movieIds.contains(l['Id']), (on) {
            final ids = {...lib.movieIds};
            on ? ids.add(l['Id'] as String) : ids.remove(l['Id']);
            lib.setLibraries(movies: ids.toList());
          }),
        for (final l in lib.showLibs)
          _check('${l['Name']} (shows)', lib.showIds.contains(l['Id']), (on) {
            final ids = {...lib.showIds};
            on ? ids.add(l['Id'] as String) : ids.remove(l['Id']);
            lib.setLibraries(shows: ids.toList());
          }),
      ],
    );
  }

  Widget _crossfade() {
    final s = widget.s;
    return Column(
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Crossfade', style: ts(14)),
          value: s.crossfadeEnabled,
          onChanged: (v) => s.setCrossfade(enabled: v),
        ),
        if (s.crossfadeEnabled)
          Row(
            children: [
              Expanded(
                child: safeSlider(
                  Slider(
                    value: s.crossfadeSeconds.toDouble(),
                    min: 1,
                    max: 15,
                    divisions: 14,
                    onChanged: (v) => s.setCrossfade(seconds: v.round()),
                  ),
                ),
              ),
              Text('${s.crossfadeSeconds} s', style: ts(13, c: K.text2)),
            ],
          ),
      ],
    );
  }

  Widget _quality() => RadioGroup<int>(
    groupValue: widget.s.maxStreamingBitrate,
    onChanged: (v) => v == null ? null : widget.s.setMaxBitrate(v),
    child: Column(
      spacing: 7,
      children: [
        for (final q in qualitySteps)
          RadioListTile<int>(
            value: q.bitrate,
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(q.label, style: ts(14)),
          ),
      ],
    ),
  );

  Widget _look() {
    final s = widget.s;
    return RadioGroup<String>(
      groupValue: s.nowPlayingLayout,
      onChanged: (v) => v == null ? null : s.setNowPlayingLayout(v),
      child: Column(
        spacing: 7,
        children: [
          for (final (v, label, sub) in [
            ('under', 'Controls under the art', 'Now Playing takes the window, with the controls under the cover.'),
            ('focus', 'Focus', 'The lyrics take the window; the controls hide until the mouse moves.'),
          ])
            RadioListTile<String>(
              value: v,
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(label, style: ts(14, w: FontWeight.w500)),
              subtitle: Text(sub, style: ts(13, c: K.text3)),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text("Show what's next behind the art", style: ts(14)),
            value: s.showArtStack,
            onChanged: s.setShowArtStack,
          ),
        ],
      ),
    );
  }

  Widget _lyrics() => Column(
    spacing: 7,
    children: [
      for (final x in lyricSwitches(widget.s))
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(x.title, style: ts(14, w: FontWeight.w500)),
          subtitle: Text(x.subtitle, style: ts(13, c: K.text3)),
          value: x.on,
          onChanged: x.set,
        ),
    ],
  );
}

/// The subtitle under each title: upright, smaller than [Txt.voice].
TextStyle get _voice => ds(15, w: FontWeight.w400, c: K.text2, h: 1.3);

/// Where the wizard is, one dot per setup step; the current one is a dash.
class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.at});
  final int count, at;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Step ${at + 1} of $count',
    child: Row(
      spacing: 6,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: Motion.base,
            width: i == at ? 18 : 6,
            height: 6,
            decoration: BoxDecoration(color: i == at ? K.accent : K.surface2, borderRadius: BorderRadius.circular(3)),
          ),
      ],
    ),
  );
}

/// The welcome slide. The desktop's launch splash (desktop/styles/splash.css)
/// plays inside the card: the logo pops in and clicks, "Cascade" slides out
/// to its left. Then the logo moves into the card's top left corner while the
/// name drops out, and the welcome text and Next come in. A click skips it.
class _Intro extends StatelessWidget {
  const _Intro({required this.anim, required this.actions});
  final AnimationController anim;
  final Widget actions;

  static const length = Duration(milliseconds: 2400);
  static const _big = 96.0, _small = 56.0, _gap = 18.0;
  static double _at(double ms) => ms / length.inMilliseconds;

  // The splash's own timings: in 0-350 ms, click 450-700, name 650-1150.
  static const _popIn = Interval(0, 350 / 2400, curve: Cubic(0.2, 0.9, 0.3, 1.2));
  static final _click = TweenSequence([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.88), weight: 40),
    TweenSequenceItem(tween: Tween(begin: 0.88, end: 1.04), weight: 35),
    TweenSequenceItem(tween: Tween(begin: 1.04, end: 1.0), weight: 25),
  ]);
  static const _nameOut = Interval(650 / 2400, 1150 / 2400, curve: Cubic(0.2, 0.8, 0.2, 1));
  // Then into the corner, and the text in.
  static const _move = Interval(1400 / 2400, 2000 / 2400, curve: Curves.easeInOutCubic);
  // The name is mostly gone before the logo crosses where it was.
  static const _drop = Interval(1250 / 2400, 1600 / 2400, curve: Curves.easeInOut);
  static const _textIn = Interval(1800 / 2400, 1, curve: Curves.easeOutCubic);

  @override
  Widget build(BuildContext context) {
    final name = TextPainter(
      text: TextSpan(text: 'Cascade', style: _nameStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    final nameW = name.width;
    name.dispose();
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => anim.isAnimating ? anim.value = 1 : null,
      child: AnimatedBuilder(
        animation: anim,
        builder: (context, _) {
          final t = anim.value;
          final text = _textIn.transform(t);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              // The slide as it ends; it sets the card's size from the start,
              // so the card never jumps.
              Opacity(
                opacity: text,
                child: Transform.translate(
                  offset: Offset(0, 12 * (1 - text)),
                  child: IgnorePointer(
                    ignoring: text < 1,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: _small),
                        const SizedBox(height: 18),
                        Text('Welcome to Cascade', style: Txt.title()),
                        const SizedBox(height: 10),
                        Text('This will guide you along the process of setting up Cascade for your experience. Click "Next" to continue.', style: _voice),
                        const SizedBox(height: 24),
                        actions,
                      ],
                    ),
                  ),
                ),
              ),
              Positioned.fill(child: LayoutBuilder(builder: (context, box) => _mark(box, t, nameW))),
            ],
          );
        },
      ),
    );
  }

  TextStyle get _nameStyle => ds(44, w: FontWeight.w700, c: K.text, h: 1);

  /// The logo and the name, laid out across the whole card.
  Widget _mark(BoxConstraints box, double t, double nameW) {
    final grow = _nameOut.transform(t), move = _move.transform(t), drop = _drop.transform(t);
    // As in the splash, the pair stays centered while the name grows out.
    final shown = (nameW + _gap) * grow;
    final startLeft = (box.maxWidth - shown - _big) / 2 + shown, startTop = (box.maxHeight - _big) / 2;
    final size = _big + (_small - _big) * move;
    final pop = _popIn.transform(t);
    final clickT = ((t - _at(450)) / _at(250)).clamp(0.0, 1.0);
    final scale = (0.8 + 0.2 * pop) * _click.transform(clickT);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (drop < 1)
          Positioned(
            left: (box.maxWidth - shown - _big) / 2,
            top: startTop + (_big - 44) / 2,
            child: Opacity(
              // Fades late, so the slide down shows.
              opacity: (grow * (1 - drop * drop)).clamp(0, 1),
              child: Transform.translate(
                offset: Offset(60 * (1 - grow), 48 * drop),
                child: ClipRect(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    widthFactor: grow,
                    child: Text('Cascade', style: _nameStyle, maxLines: 1, softWrap: false),
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          left: startLeft * (1 - move),
          top: startTop * (1 - move),
          width: size,
          height: size,
          child: Opacity(
            opacity: pop.clamp(0, 1),
            child: Transform.scale(
              scale: scale,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(size * 22 / 96),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.45), blurRadius: 40 * size / 96, offset: Offset(0, 10 * size / 96))],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(size * 22 / 96),
                  child: Image.asset('assets/icon.png', width: size, height: size),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
