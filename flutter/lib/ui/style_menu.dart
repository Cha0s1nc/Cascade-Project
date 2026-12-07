// The Style menu, as the Electron app's customization editor: opened from
// the brush in the title bar or Now Playing, or from the Style buttons in
// Settings. With a song playing it opens inside Now Playing, beside the live
// lyrics, so every change shows at once. With nothing playing it opens on
// its own and the look controls are off, since there would be nothing to see
// them change (the lyrics source and the interface size still work).
// Tabs: Appearance, Now Playing, Lyrics, Crossfade, Presets. Every control
// saves at once; "Reset this tab" puts that tab's shipped values back and
// "Undo changes since opening" puts back what was there when it opened.
import 'dart:io';

import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:cascade/core/font.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/lyric_style.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/presets.dart';
import 'package:cascade/core/server_style.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/tuning_defaults.dart';
import 'package:cascade/ui/controls.dart';
import 'package:cascade/ui/lyrics_view.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/widgets.dart';

/// The lyric knobs the Flutter lyrics draw with. ponytail: the background
/// color knobs come with the album-color background.
const lyricKnobsUsed = {
  'lyricWeight',
  'lyricLetterSpacing',
  'currentLinePosition',
  'lineGap',
  'pastScale',
  'pastOpacity',
  'pastBlur',
  'next1Opacity',
  'next1Blur',
  'next2Opacity',
  'next2Blur',
  'next3Opacity',
  'next3Blur',
  'farBlur',
  'browsingOpacity',
  'browsingBlur',
  'unsungOpacity',
  'wordLift',
  'heldFullSeconds',
  'heldMinStrength',
  'heldLift',
  'heldScale',
  'heldSettleSeconds',
  'backgroundVocalSize',
  'backgroundVocalOpacity',
  'fadeSeconds',
  'rippleSeconds',
  'lyricsDelay',
  'scrollLead',
  'tightScrollLead',
  'controlsIdleSeconds',
};

const styleTabs = [
  ('appearance', 'Appearance', null),
  ('nowplaying', 'Now Playing', null),
  ('lyrics', 'Lyrics', null),
  ('crossfade', 'Crossfade', null),
  ('presets', 'Presets', null),
];

/// Open the Style menu on [tab]: inside Now Playing when a song is
/// playing, on its own otherwise.
void openStyleMenu(BuildContext context, {String tab = 'appearance'}) {
  final p = PlayerScope.read(context);
  final np = NowPlayingScope.maybeRead(context);
  if (p.song != null && np != null && !narrow(context)) {
    // The brush again closes it.
    if (np.editing != null) return np.stopEditing();
    np.editStyle(tab);
    return;
  }
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: Motion.slow,
      reverseTransitionDuration: Motion.base,
      // The root navigator sits above the scopes, so bring the player along.
      pageBuilder: (_, _, _) => PlayerScope(
        player: p,
        child: _StandaloneStyle(tab: tab),
      ),
      transitionsBuilder: (_, a, _, child) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(begin: const Offset(-0.04, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: editorCurve)),
          child: child,
        ),
      ),
    ),
  );
}

class _StandaloneStyle extends StatelessWidget {
  const _StandaloneStyle({required this.tab});
  final String tab;

  @override
  Widget build(BuildContext context) => Material(
    color: K.root.withValues(alpha: 0.96),
    child: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          // On a phone there is no room beside the lyrics, so with a song
          // playing the look controls stay on and you check after closing.
          child: StyleMenu(tab: tab, live: narrow(context) && PlayerScope.read(context).song != null, onClose: () => Navigator.pop(context)),
        ),
      ),
    ),
  );
}

/// What the look was when the menu opened, for Undo.
class _Snapshot {
  _Snapshot(Settings s) : json = jsonEncode(_lookOf(s)), lyricStyle = {...s.lyricStyle};
  final String json;
  final Map<String, double> lyricStyle;
}

Map<String, Object?> _lookOf(Settings s) => {
  'buttonStyle': s.buttonStyle,
  'themeMode': s.themeMode,
  'uiFont': {'preset': s.uiFont.preset, 'custom': s.uiFont.custom},
  'reduceMotion': s.reduceMotion,
  'uiScale': s.uiScale,
  'nowPlayingLayout': s.nowPlayingLayout,
  'showArtStack': s.showArtStack,
  'bgDim': s.bgDim,
  'colorFade': s.colorFade,
  'colorFadeSeconds': s.colorFadeSeconds,
  'lyricScale': s.lyricScale,
  'plainLyricScale': s.plainLyricScale,
  'lyricsForcedSource': s.lyricsSource,
  'coverAnim': s.coverAnim,
  'coverAnimSeconds': s.coverAnimSeconds,
  'lyricStyle': s.lyricStyle,
};

/// Apply a look (a preset or the Undo snapshot); only the keys it has.
void applyLook(Settings s, Map look) {
  T? get<T>(String k) => look[k] is T ? look[k] as T : null;
  if (get<String>('buttonStyle') case final v?) s.setButtonStyle(v);
  if (get<String>('themeMode') case final v?) s.setThemeMode(v);
  if (get<Map>('uiFont') case final v?) s.setUiFont(v['preset'] is String ? v['preset'] as String : 'system', sanitizeFontName(v['custom']));
  if (get<String>('reduceMotion') case final v?) s.setReduceMotion(v);
  if (get<num>('uiScale') case final v?) s.setUiScale(v.toDouble());
  if (get<String>('nowPlayingLayout') case final v?) s.setNowPlayingLayout(v);
  if (get<bool>('showArtStack') case final v?) s.setShowArtStack(v);
  if (get<num>('bgDim') case final v?) s.setBgDim(v.toDouble());
  if (get<bool>('colorFade') case final v?) s.setColorFade(v);
  if (get<num>('colorFadeSeconds') case final v?) s.setColorFadeSeconds(v.toDouble());
  if (get<num>('lyricScale') case final v?) s.setLyricScale(v.toDouble());
  if (get<num>('plainLyricScale') case final v?) s.setPlainLyricScale(v.toDouble());
  if (get<String>('lyricsForcedSource') case final v?) s.setLyricsSource(v);
  if (get<String>('coverAnim') case final v?) s.setCoverAnim(v);
  if (get<num>('coverAnimSeconds') case final v?) s.setCoverAnimSeconds(v.toDouble());
  if (get<Map>('lyricStyle') case final v?) {
    s.setLyricStyle({
      for (final MapEntry(:key, :value) in v.entries)
        if (value is num) '$key': value.toDouble(),
    });
  }
}

class StyleMenu extends StatefulWidget {
  const StyleMenu({super.key, required this.tab, required this.live, required this.onClose, this.onTab, this.showClose = true});
  final String tab;

  /// A song is playing beside it: the look controls are on.
  final bool live;
  final VoidCallback onClose;
  final ValueChanged<String>? onTab;

  /// Now Playing has its own close button in the art column.
  final bool showClose;

  @override
  State<StyleMenu> createState() => _StyleMenuState();
}

class _StyleMenuState extends State<StyleMenu> {
  late String _tab = widget.tab;
  late final _Snapshot _opened = _Snapshot(PlayerScope.read(context).settings);

  // Presets: which parts a shared look carries, and its name.
  bool _withTheme = true, _withLyrics = true, _publishing = false;
  final _presetName = TextEditingController();

  @override
  void dispose() {
    _presetName.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(StyleMenu old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab) _tab = widget.tab;
  }

  void _go(String t) {
    setState(() => _tab = t);
    widget.onTab?.call(t);
  }

  @override
  Widget build(BuildContext context) {
    final s = PlayerScope.of(context).settings;
    final changed = jsonEncode(_lookOf(s)) != _opened.json;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: Center(
                    // Shrinks rather than scrolls when the menu is narrow.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: PillTabs(tabs: styleTabs, value: _tab, small: true, onChanged: _go),
                    ),
                  ),
                ),
                if (widget.showClose) IconBtn(Icons.close_rounded, 'Close', widget.onClose),
              ],
            ),
          ),
          if (!widget.live)
            Padding(
              padding: const EdgeInsets.fromLTRB(26, 0, 26, 8),
              child: Text('Play something to change how it looks: the lyrics and Now Playing need a song to show the change.', style: ts(12, c: K.text3)),
            ),
          Expanded(
            child: SlidingPanes(
              index: styleTabs.indexWhere((t) => t.$1 == _tab),
              vertical: true,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(26, 6, 26, 26),
                children: [
                  ...switch (_tab) {
                    'appearance' => _appearance(s),
                    'nowplaying' => _nowPlaying(s),
                    'lyrics' => _lyrics(s),
                    'crossfade' => _crossfade(s),
                    _ => _presets(s),
                  },
                  const SizedBox(height: 12),
                  Center(
                    child: Hover(
                      onTap: () => _reset(s),
                      builder: (_, on) => Text(
                        'Reset this tab',
                        style: ts(12, w: FontWeight.w500, c: on ? K.text : K.text2).copyWith(decoration: TextDecoration.underline, decorationColor: K.text3),
                      ),
                    ),
                  ),
                  if (changed) ...[
                    const SizedBox(height: 12),
                    Center(
                      child: Pill(
                        'Undo changes since opening',
                        primary: false,
                        onTap: () {
                          applyLook(s, jsonDecode(_opened.json) as Map);
                          s.setLyricStyle(_opened.lyricStyle);
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(String title, List<Widget> rows) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: ts(15, w: FontWeight.w600, ls: -0.15)),
        const SizedBox(height: 4),
        ...rows,
      ],
    ),
  );

  // Rows here are frameless, 9px apart, controls 196 wide (the editor's look).
  Widget _row(String title, Widget trailing, {String? subtitle, bool visual = true, bool locked = false}) => Opacity(
    opacity: locked || (visual && !widget.live) ? 0.45 : 1,
    child: IgnorePointer(
      ignoring: locked || (visual && !widget.live),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        // Too narrow for the control beside its name (a compact window at a
        // large interface size): the control goes under it.
        child: LayoutBuilder(
          builder: (context, c) {
            final label = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: ts(13, w: FontWeight.w500)),
                if (subtitle != null) Text(subtitle, style: ts(11.5, c: K.text3, h: 1.35)),
              ],
            );
            if (c.maxWidth < 380) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [label, trailing]);
            }
            return Row(
              children: [
                Expanded(child: label),
                const SizedBox(width: 14),
                trailing,
              ],
            );
          },
        ),
      ),
    ),
  );

  Widget _slider(double value, double min, double max, double step, String label, ValueChanged<double> onChanged, {VoidCallback? onReset}) => SizedBox(
    width: 196 + 22,
    child: Row(
      children: [
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              activeTrackColor: K.accent,
              inactiveTrackColor: K.line,
              thumbColor: K.text,
              thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: RoundSliderOverlayShape(overlayRadius: 12),
            ),
            child: safeSlider(
              Slider(value: value.clamp(min, max), min: min, max: max, divisions: ((max - min) / step).round().clamp(1, 2000), onChanged: onChanged),
            ),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            label,
            textAlign: TextAlign.right,
            style: ts(11, c: K.text3),
          ),
        ),
        SizedBox(width: 22, child: onReset == null ? null : IconBtn(Icons.restart_alt_rounded, 'Back to the shipped value', onReset, size: 14)),
      ],
    ),
  );

  Widget _menu<T>(T value, Map<T, String> items, ValueChanged<T> onChanged) => SelectBox<T>(value: value, items: items, onChanged: onChanged, width: 196);

  String _pct(double v) => '${(v * 100).round()}%';

  List<Widget> _appearance(Settings s) => [
    _section('Interface', [
      _row(
        'Mode',
        Segmented<String>(value: s.themeMode, items: const {'dark': 'Dark', 'light': 'Light', 'system': 'System'}, onChanged: s.setThemeMode),
        subtitle: 'System follows your computer\'s light or dark setting',
        visual: false,
      ),
      _row(
        'Font',
        _menu<String>(
          s.uiFont.preset == 'custom' || fontPresets.containsKey(s.uiFont.preset) ? s.uiFont.preset : 'system',
          const {'system': 'Default', 'sans': 'Helvetica', 'serif': 'Georgia', 'mono': 'Monospace', 'custom': 'Custom…'},
          (v) => s.setUiFont(v, v == 'custom' ? s.uiFont.custom : ''),
        ),
        subtitle: 'For the whole app, lyrics included. A font this computer lacks falls back to the default.',
        visual: false,
      ),
      if (s.uiFont.preset == 'custom') _row('Font name', _FontName(s), subtitle: 'A font installed on this computer', visual: false),
      _row(
        'Interface size',
        _slider(s.uiScale, 0.8, 1.5, 0.05, _pct(s.uiScale), s.setUiScale, onReset: s.uiScale == 1 ? null : () => s.setUiScale(1)),
        subtitle: 'Everything, bigger or smaller. Ctrl + and Ctrl - too.',
        visual: false,
      ),
      if (!(Platform.isAndroid || Platform.isIOS))
        _row(
          'Narrow windows',
          Segmented<String>(value: s.narrowLayout, items: const {'compact': 'Compact', 'phone': 'Phone layout'}, onChanged: s.setNarrowLayout),
          subtitle: 'Below 900 px wide: the desktop layout, slimmed (the window stops at 640 px), or the phone layout',
          visual: false,
        ),
      _row(
        'Buttons',
        Segmented<String>(value: s.buttonStyle, items: const {'overlay': 'Overlay', 'push': 'Push', 'labeled': 'Labeled'}, onChanged: s.setButtonStyle),
        subtitle: 'How page buttons show their names: over their neighbors, making room, or always',
        visual: false,
      ),
      _row(
        'Reduce motion',
        Segmented<String>(value: s.reduceMotion, items: const {'auto': 'Auto', 'on': 'On', 'off': 'Off'}, onChanged: s.setReduceMotion),
        subtitle: 'Fades instead of slides, swipes and springs. Auto follows your system setting.',
        visual: false,
      ),
    ]),
  ];

  List<Widget> _nowPlaying(Settings s) => [
    _section('Layout', [
      _row(
        'Layout',
        _menu<String>(s.nowPlayingLayout, const {'under': 'Controls under the art', 'focus': 'Focus'}, s.setNowPlayingLayout),
        subtitle: 'Where the controls go while Now Playing is open',
      ),
      _row(
        "Show what's next behind the art",
        Toggle(value: s.showArtStack, onChanged: s.setShowArtStack),
        subtitle: 'The queue\'s next songs stepped behind the cover',
      ),
    ]),
    _section('Background', [_row('Background dim', _slider(s.bgDim, 0, 1, 0.01, _pct(s.bgDim), s.setBgDim))]),
    _section('Between songs', [
      _row('Fade background colors between songs', Toggle(value: s.colorFade, onChanged: s.setColorFade)),
      if (s.colorFade) _row('Fade on skip', _slider(s.colorFadeSeconds, 0.2, 2, 0.1, '${s.colorFadeSeconds.toStringAsFixed(1)} s', s.setColorFadeSeconds)),
    ]),
  ];

  /// Turning server-only on needs the plugin, as on the desktop: without it
  /// there would be no lyrics at all, so say so instead.
  Future<void> _setServerOnly(Settings s, bool on) async {
    final f = LibraryScope.read(context).lyrics;
    if (on && f != null && !(await f.plugin()).present) {
      if (mounted) toast(context, 'The Cascade Server plugin is not on this server, so lyrics can only come from elsewhere.', error: true);
      return;
    }
    s.setServerOnlyLyrics(on);
  }

  List<Widget> _lyrics(Settings s) {
    final json = tuningJson;
    final tuning = json == null ? null : LyricStyleTuning(TuningDefaults(json, platform: narrow(context) ? 'ios' : 'desktop'));
    // A server style (core/server_style.dart): enforced locks these; offered
    // shows the server's values where this person set none, and a change
    // saves only the knob moved, so the rest keep following the server.
    final part = serverStylePart(s.serverStyle, 'lyrics');
    final locked = part == 'force';
    final style = tuning?.lyricStyleFrom(s.shownLyricStyle) ?? const <String, double>{};
    void set(String key, double v) => s.setLyricStyle(part == 'fill' ? {...s.lyricStyle, key: v} : tuning!.lyricStyleChanges({...style, key: v}));
    final sections = <String, List<LyricKnob>>{};
    for (final k in tuning?.knobs ?? const <LyricKnob>[]) {
      if (lyricKnobsUsed.contains(k.key)) sections.putIfAbsent(k.section, () => []).add(k);
    }
    return [
      _section('Source', [
        _row(
          'Only from your server',
          Toggle(value: s.serverOnlyLyrics, onChanged: (on) => _setServerOnly(s, on)),
          subtitle: 'Ask only the Cascade Server plugin, so no lyrics site hears what you play',
          visual: false,
        ),
        _row(
          'Lyrics source',
          _menu<String>(s.lyricsSource, {
            'auto': 'Best available',
            for (final x in s.serverOnlyLyrics ? serverLyricSources : lyricSources) x: x,
          }, s.setLyricsSource),
          subtitle: s.serverOnlyLyrics
              ? 'Best available takes SpicyLyrics through Cascade Server, then the plugin\'s karaoke or synced file'
              : 'Best available tries SpicyLyrics through Cascade Server first, then Kugou, LRCLIB and your server',
          visual: false,
        ),
      ]),
      _section('Size', [
        if (locked) Text('Your server sets the lyrics look for everyone.', style: ts(12, c: K.text2, h: 1.4)),
        _row(
          'Text size',
          _slider(s.shownLyricScale, 0.8, 1.4, 0.05, _pct(s.shownLyricScale), s.setLyricScale, onReset: s.shownLyricScale == 1 ? null : () => s.setLyricScale(1)),
          locked: locked,
        ),
        _row(
          'Plain lyrics size',
          _slider(
            s.plainLyricScale,
            0.3,
            1.4,
            0.05,
            _pct(s.plainLyricScale),
            s.setPlainLyricScale,
            onReset: s.plainLyricScale == 0.55 ? null : () => s.setPlainLyricScale(0.55),
          ),
        ),
      ]),
      for (final MapEntry(key: name, value: knobs) in sections.entries)
        _section(name, [
          for (final k in knobs)
            _row(
              k.label,
              _slider(
                style[k.key]!,
                k.min,
                k.max,
                k.step,
                '${style[k.key]!.toStringAsFixed(k.step >= 1 ? 0 : (k.step < 0.01 ? 3 : (k.step < 0.1 ? 2 : 1)))}${k.unit == 'px'
                    ? 'px'
                    : k.unit == 's'
                    ? 's'
                    : ''}',
                (v) => set(k.key, v),
                onReset: (style[k.key]! - k.value).abs() > 1e-9 ? () => set(k.key, k.value) : null,
              ),
              locked: locked,
            ),
        ]),
    ];
  }

  List<Widget> _crossfade(Settings s) => [
    _section('Crossfade', [
      _row(
        'Crossfade length',
        Text(s.crossfadeEnabled ? '${s.crossfadeSeconds} s' : 'Off', style: ts(12, c: K.text2)),
        subtitle: 'Change in Settings > Playback',
        visual: false,
      ),
    ]),
    _section('Cover animation', [
      _row(
        'Style',
        _menu<String>(s.coverAnim, const {'swipe': 'Toss', 'push': 'Push', 'fade': 'Fade', 'none': 'None'}, s.setCoverAnim),
        subtitle: 'How the cover changes to the next song',
      ),
      if (s.coverAnim != 'none') _row('Length', _slider(s.coverAnimSeconds, 0.2, 2, 0.02, '${s.coverAnimSeconds.toStringAsFixed(2)} s', s.setCoverAnimSeconds)),
    ]),
  ];

  // The desktop's own lyric defaults, which presets and the server style are
  // written against.
  LyricStyleTuning? get _desktopTuning => tuningJson == null ? null : LyricStyleTuning(TuningDefaults(tuningJson!, platform: 'desktop'));

  /// This look as a desktop preset. The theme part carries the mode and the
  /// font; this app has no colors of its own yet, so the desktop's shipped
  /// ones go in with them.
  Preset _preset(Settings s, LyricStyleTuning tuning, {bool theme = true, bool lyrics = true}) => buildPreset(
    name: _presetName.text.trim().isEmpty ? 'My look' : _presetName.text,
    theme: theme
        ? {
            'mode': s.themeMode == 'system' ? MediaQuery.platformBrightnessOf(context).name : s.themeMode,
            'font': {'preset': s.uiFont.preset, 'custom': s.uiFont.custom},
          }
        : null,
    lyrics: lyrics ? {'style': s.lyricStyle, 'lyricScale': s.lyricScale} : null,
    tuning: tuning,
  );

  void _applyPreset(Settings s, Preset p) {
    if (p.theme case final t?) {
      s.setThemeMode(t.mode);
      s.setUiFont(t.fontPreset, t.fontCustom);
    }
    if (p.lyrics case final l?) {
      s.setLyricStyle(l.style);
      s.setLyricScale(l.lyricScale);
    }
  }

  Future<void> _paste(Settings s) async => _importText(s, (await Clipboard.getData('text/plain'))?.text ?? '');

  // The desktop's dialogs (main.js preset-save, preset-open): its filter, its
  // size cap, Documents first.
  static const _presetFiles = [XTypeGroup(label: 'Cascade preset', extensions: [presetExtension, 'json'])];

  Future<void> _export(Settings s) async {
    final tuning = _desktopTuning;
    if (tuning == null) return;
    final p = _preset(s, tuning, theme: _withTheme, lyrics: _withLyrics);
    try {
      final at = await getSaveLocation(acceptedTypeGroups: _presetFiles, suggestedName: presetFileName(p.name), confirmButtonText: 'Export');
      if (at == null) return;
      await File(at.path).writeAsString(serializePreset(p));
      if (mounted) toast(context, 'Exported "${p.name}".');
    } catch (e) {
      if (mounted) toast(context, 'Could not save the preset: $e', error: true);
    }
  }

  Future<void> _import(Settings s) async {
    try {
      final f = await openFile(acceptedTypeGroups: _presetFiles, confirmButtonText: 'Import');
      if (f == null) return;
      // Capped before reading, since a file picked here could be anything.
      if (await f.length() > presetMaxBytes) {
        if (mounted) toast(context, 'That file is too large to be a Cascade preset.', error: true);
        return;
      }
      await _importText(s, await f.readAsString());
    } catch (e) {
      if (mounted) toast(context, 'Could not open the preset: $e', error: true);
    }
  }

  Future<void> _importText(Settings s, String t) async {
    final tuning = _desktopTuning;
    if (tuning == null) return;
    final r = parsePreset(t, tuning);
    if (r.preset case final p?) {
      _applyPreset(s, p);
      if (mounted) toast(context, 'Applied "${p.name}".');
      return;
    }
    // A look copied from this app before it took the desktop's format.
    try {
      final m = jsonDecode(t);
      if (m is Map && m['cascadeLook'] != null) {
        applyLook(s, m);
        if (mounted) toast(context, 'Look applied.');
        return;
      }
    } catch (_) {}
    if (mounted) toast(context, r.error!, error: true);
  }

  Future<void> _publish(Settings s, String? mode) async {
    final lib = LibraryScope.read(context), tuning = _desktopTuning;
    if (tuning == null) return;
    if (mode == 'enforced' &&
        !await confirm(
          context,
          'Enforce for everyone?',
          'Everyone on this server gets this lyrics look over their own, and cannot change it until you turn it off. Light or dark mode and the font stay theirs.',
          'Enforce',
        )) {
      return;
    }
    setState(() => _publishing = true);
    try {
      // ponytail: the lyrics part only. This app has no colors to offer, and
      // the desktop's defaults would land over everyone's own.
      await lib.publishServerStyle(
        mode == null
            ? null
            : {
                'mode': mode,
                'enforce': {'theme': false, 'lyrics': mode == 'enforced'},
                'preset': _preset(s, tuning, theme: false).toJson(),
              },
      );
    } on JellyfinError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } catch (_) {
      if (mounted) toast(context, 'The server did not take it.', error: true);
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  List<Widget> _presets(Settings s) {
    final lib = LibraryScope.of(context);
    final ss = s.serverStyle;
    final name = ss.preset?.name ?? '';
    final status = switch (ss.mode) {
      'default' => 'Offered: "$name" is the look for anything people have not changed.',
      'enforced' => 'Enforced: "$name" is over everyone\'s own lyrics.',
      _ => 'Off. Everyone uses their own look.',
    };
    final reason = !lib.isAdmin
        ? needsAdmin
        : !_withLyrics
        ? 'Switch on Lyrics style under Include'
        : null;
    final busy = _publishing || reason != null;
    return [
      _section('Include', [
        _row('Mode and font', Toggle(value: _withTheme, onChanged: (v) => setState(() => _withTheme = v)), subtitle: 'Light or dark, and the interface font', visual: false),
        _row('Lyrics style', Toggle(value: _withLyrics, onChanged: (v) => setState(() => _withLyrics = v)), subtitle: 'The lyric knobs and the text size', visual: false),
      ]),
      _section('Share a look', [
        _row(
          'Name',
          SizedBox(
            width: 196,
            child: TextField(
              controller: _presetName,
              maxLength: 60,
              style: ts(13),
              cursorColor: K.accent,
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                filled: true,
                fillColor: K.surface2,
                hintText: 'My look',
                hintStyle: ts(13, c: K.text3),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
              ),
            ),
          ),
          visual: false,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            // ponytail: Android has no save dialog in file_selector; Copy as text covers it there.
            if (!Platform.isAndroid)
              Pill(
                'Export file…',
                icon: Icons.file_download_outlined,
                primary: false,
                onTap: !_withTheme && !_withLyrics || _desktopTuning == null ? null : () => _export(s),
              ),
            Pill(
              'Copy as text',
              icon: Icons.copy_rounded,
              primary: false,
              onTap: !_withTheme && !_withLyrics || _desktopTuning == null
                  ? null
                  : () {
                      Clipboard.setData(ClipboardData(text: serializePreset(_preset(s, _desktopTuning!, theme: _withTheme, lyrics: _withLyrics))));
                      toast(context, 'Copied your look.');
                    },
            ),
            Pill('Import file…', icon: Icons.file_open_outlined, primary: false, onTap: () => _import(s)),
            Pill('Paste text', icon: Icons.paste_rounded, primary: false, onTap: () => _paste(s)),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'Importing replaces only the parts the preset includes. It pastes into the classic app too; its colors there stay as they are in a look from here.',
          style: ts(11.5, c: K.text3, h: 1.35),
        ),
      ]),
      if (lib.serverStyleCap)
        _section('Server style', [
          Text(status, style: ts(12, c: K.text2, h: 1.4)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ReasonPill('Offer to everyone', busy ? null : () => _publish(s, 'default'), reason: reason),
              ReasonPill('Enforce for everyone', busy ? null : () => _publish(s, 'enforced'), reason: reason),
              ReasonPill(
                'Turn off server style',
                _publishing || !lib.isAdmin || !ss.on ? null : () => _publish(s, null),
                reason: lib.isAdmin ? null : needsAdmin,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Offered fills in whatever people have not changed. Enforced is over their own. From here it sets the lyrics look; colors are set from the classic app.',
            style: ts(11.5, c: K.text3, h: 1.35),
          ),
        ]),
    ];
  }

  void _reset(Settings s) {
    switch (_tab) {
      case 'appearance':
        applyLook(s, {'uiScale': 1, 'buttonStyle': 'overlay', 'reduceMotion': 'auto', 'themeMode': 'dark', 'uiFont': {'preset': 'system', 'custom': ''}});
      case 'nowplaying':
        applyLook(s, {'nowPlayingLayout': 'under', 'showArtStack': true, 'bgDim': 0.62, 'colorFade': true, 'colorFadeSeconds': 0.7});
      case 'lyrics':
        s.setLyricStyle({});
        applyLook(s, {'lyricScale': 1, 'plainLyricScale': 0.55, 'lyricsForcedSource': 'auto'});
      case 'crossfade':
        applyLook(s, {'coverAnim': 'swipe', 'coverAnimSeconds': 0.46});
    }
  }
}

/// The custom font's family name, saved when typing ends (Return or leaving
/// the field): each save redraws the whole app.
class _FontName extends StatefulWidget {
  const _FontName(this.s);
  final Settings s;

  @override
  State<_FontName> createState() => _FontNameState();
}

class _FontNameState extends State<_FontName> {
  late final _text = TextEditingController(text: widget.s.uiFont.custom);

  void _save() {
    final name = sanitizeFontName(_text.text);
    if (name != _text.text) _text.text = name;
    if (name != widget.s.uiFont.custom) widget.s.setUiFont('custom', name);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 196,
    child: Focus(
      onFocusChange: (on) => on ? null : _save(),
      child: TextField(
        controller: _text,
        maxLength: 60,
        onSubmitted: (_) => _save(),
        style: ts(13),
        cursorColor: K.accent,
        decoration: InputDecoration(
          isDense: true,
          counterText: '',
          filled: true,
          fillColor: K.surface2,
          hintText: 'Font family name',
          hintStyle: ts(13, c: K.text3),
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
        ),
      ),
    ),
  );
}
