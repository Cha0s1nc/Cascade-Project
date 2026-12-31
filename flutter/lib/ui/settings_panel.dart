// Settings, in one of two layouts over the same settings, switched at the top
// of every page: Simple (simple_settings.dart), a few plainly worded pages, and
// Advanced, all of it. A new setting goes here, in Advanced.
//
// Advanced is as the Electron app lays it out: six tabs in a pill track whose
// accent pill slides to the chosen one, panes that slide sideways as tabs
// change, and each tab's settings in grouped cards. The look of Now Playing
// and the lyrics is not here: it is in the Style menu, which the Style
// buttons open.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/accounts.dart';
import 'package:cascade/core/benchmark.dart';
import 'package:cascade/core/connection_headers.dart';
import 'package:cascade/core/custom_headers.dart';
import 'package:cascade/core/electron_import.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/core/log.dart';
import 'package:cascade/core/lyric_translation.dart';
import 'package:cascade/core/lyrics_fetch.dart';
import 'package:cascade/core/nav.dart';
import 'package:cascade/core/playback.dart';
import 'package:cascade/core/video_stream.dart' show videoQualitySteps;
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/spicy_lyrics.dart';
import 'package:cascade/core/switch_back.dart';
import 'package:cascade/core/translation_models.dart';
import 'package:cascade/core/updater.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/engine/translator.dart';
import 'package:cascade/platform/waterfall.dart' show waterfallDefaultRelay;
import 'package:cascade/platform/stream_control.dart';
import 'package:cascade/ui/audio_calibration.dart';
import 'package:cascade/ui/controls.dart';
import 'package:cascade/ui/eq_editor.dart';
import 'package:cascade/ui/local_mode.dart';
import 'package:cascade/ui/lyric_switches.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/sign_in.dart';
import 'package:cascade/ui/simple_settings.dart';
import 'package:cascade/ui/style_menu.dart';
import 'package:cascade/ui/update_dialog.dart';
import 'package:cascade/ui/widgets.dart';

const _tabs = [
  ('library', 'Library', Icons.library_music_outlined),
  ('playback', 'Playback', Icons.play_circle_outline_rounded),
  ('lyrics', 'Lyrics', Icons.lyrics_outlined),
  ('integrations', 'Integrations', Icons.extension_outlined),
  ('account', 'Account', Icons.person_outline_rounded),
  ('about', 'About', Icons.info_outline_rounded),
];

/// Set right before showing Settings to land on one of [_tabs]: that visit is
/// in Advanced, which has every setting, whatever layout is saved.
final settingsLink = ValueNotifier<String?>(null);

class SettingsPanel extends StatefulWidget {
  const SettingsPanel({super.key});

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  String _tab = 'library';

  /// Simple's page, and on a phone whether it is open over the list of pages.
  String _page = simplePages.first.id;
  bool _inPage = false;

  /// Advanced for this visit only: a link, or Simple's "See them".
  bool _visit = false;

  /// Simple shows the list or one page, not both (the width it was last given).
  bool _phone = false;
  Nav? _nav;

  @override
  void initState() {
    super.initState();
    settingsLink.addListener(_follow);
    _follow();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _nav = NavScope.maybeRead(context)?..settingsBack = _back;
  }

  @override
  void dispose() {
    settingsLink.removeListener(_follow);
    if (_nav?.settingsBack == _back) _nav!.settingsBack = null;
    super.dispose();
  }

  void _follow() {
    final tab = settingsLink.value;
    if (tab == null) return;
    settingsLink.value = null;
    _advanced(tab);
  }

  void _advanced(String tab) => setState(() {
    _tab = tab;
    _visit = true;
  });

  bool get _simple => !_visit && PlayerScope.read(context).settings.simpleLayout;

  /// A phone's Back: from a page to the list, then out of Settings.
  bool _back() {
    if (!_phone || !_inPage || !mounted || !_simple) return false;
    setState(() => _inPage = false);
    return true;
  }

  /// To the page nearest the one showing, so nothing jumps to the start.
  void _switch(Settings s, bool simple) {
    if (simple == _simple) return s.setSimpleLayout(simple);
    setState(() {
      _visit = false;
      if (simple) {
        _page = simplePageFor(_tab);
        _inPage = true;
      } else {
        _tab = simplePages.firstWhere((p) => p.id == _page).tab;
      }
    });
    s.setSimpleLayout(simple);
  }

  @override
  Widget build(BuildContext context) {
    final s = PlayerScope.of(context).settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final simple = _simple;
        return Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(narrow(context) ? 16 : 22, narrow(context) ? 12 : 18, narrow(context) ? 16 : 22, simple ? 12 : 4),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(child: Semantics(header: true, child: Text('Settings', style: ds(22)))),
                  Semantics(
                    container: true,
                    explicitChildNodes: true,
                    label: 'Settings layout',
                    child: RoomyRows(
                      child: Segmented<bool>(value: simple, items: const {true: 'Simple', false: 'Advanced'}, onChanged: (v) => _switch(s, v)),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: simple
                  ? LayoutBuilder(
                      builder: (context, box) {
                        _phone = box.maxWidth < 560;
                        return SimpleSettings(
                          page: _page,
                          list: _phone,
                          inPage: _inPage,
                          roomy: box.maxWidth >= 720,
                          onPage: (p) => setState(() {
                            _page = p;
                            _inPage = true;
                          }),
                          onBack: _back,
                          onAdvanced: _advanced,
                        );
                      },
                    )
                  : _advancedTabs(context),
            ),
          ],
        );
      },
    );
  }

  Widget _advancedTabs(BuildContext context) {
    final small = MediaQuery.sizeOf(context).width < 860;
    final index = _tabs.indexWhere((t) => t.$1 == _tab);
    // Captured: the pane sliding out keeps its own tab even if it rebuilds.
    final tab = _tab;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          // A phone scrolls the tabs; a desktop window shrinks them so none hide.
          child: Builder(
            builder: (context) {
              final tabs = PillTabs(tabs: _tabs, value: _tab, small: small, onChanged: (t) => setState(() => _tab = t));
              return narrow(context) ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: tabs) : FittedBox(fit: BoxFit.scaleDown, child: tabs);
            },
          ),
        ),
        Expanded(
          // A phone swipes between the tabs too (a slider still takes its own drag).
          child: GestureDetector(
            onHorizontalDragEnd: !narrow(context)
                ? null
                : (d) {
                    final v = d.primaryVelocity ?? 0;
                    final to = index + (v < -400 ? 1 : (v > 400 ? -1 : 0));
                    if (to != index && to >= 0 && to < _tabs.length) setState(() => _tab = _tabs[to].$1);
                  },
            child: SlidingPanes(
              index: index,
              child: ListenableBuilder(
                listenable: PlayerScope.of(context).settings,
                builder: (context, _) => ListView(
                  padding: EdgeInsets.fromLTRB(small ? 16 : 22, 6, small ? 16 : 22, 32),
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: switch (tab) {
                            'library' => _library(context),
                            'playback' => _playback(context),
                            'lyrics' => _lyrics(context),
                            'integrations' => _integrations(context),
                            'account' => _account(context),
                            _ => _about(context),
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _library(BuildContext context) {
    final lib = LibraryScope.of(context), s = PlayerScope.read(context).settings;
    return [
      if (lib.demo) const SettingsGroup('Libraries', [SettingRow('Sign in to choose libraries')]),
      if (lib.local case final l?) LocalFoldersGroup(lib: lib, local: l),
      if (lib.musicLibs.isNotEmpty)
        SettingsGroup('Music', [
          const SettingRow('Music libraries', subtitle: 'Albums, artists and songs come from these. At least one stays on.'),
          ...musicLibraryRows(lib, indent: 12),
        ]),
      if (lib.movieLibs.isNotEmpty || lib.showLibs.isNotEmpty)
        SettingsGroup('Movies and TV', [
          const SettingRow('Video libraries', subtitle: 'Turn them all off to hide Movies and TV Shows'),
          ...videoLibraryRows(lib, movies: 'Movies', shows: 'TV Shows', indent: 12),
        ]),
      if (!lib.demo && lib.local == null)
        SettingsGroup('Offline', [
          ToggleRow(
            'Offline Mode',
            lib.offline,
            lib.setOfflineMode,
            subtitle: lib.offlineState.name == 'unreachable'
                ? 'On by itself: your server is not answering, so you are listening to your downloads'
                : 'Only your downloads, and nothing goes to the server until you turn it off (plays and likes wait until then). The sidebar switches it too.',
          ),
          // The sidebar's Offline Mode row switches it, so the downloads
          // themselves are looked after from here.
          const DownloadsRow('Downloads', 'Play, check on or remove what is saved on this device'),
          StorageLimitRow('Storage limit', 'Downloads that would go past it wait. Nothing already here is removed.', s),
          if (lib.movieLibs.isNotEmpty || lib.showLibs.isNotEmpty) ...[
            ChoiceRow<String>(
              'Video download quality',
              subtitle: 'Original keeps the file as it is; a cap has the server make a smaller copy, which takes longer',
              value: s.videoDownloadQuality,
              items: videoDownloadChoices,
              onChanged: s.setVideoDownloadQuality,
              width: 160,
            ),
            RemoveWatchedRow('Remove watched episodes', 'A downloaded episode goes a day after you finish it. Movies stay.', s),
          ],
        ]),
      if (lib.local == null)
        SettingsGroup('Server', [
          ToggleRow(
            'Show Live TV as Radio',
            s.radioEnabled,
            s.setRadioEnabled,
            subtitle: lib.hasLiveTv ? 'Your server\'s channels, in a Radio view' : 'Your server has no Live TV channels',
          ),
          SettingRow(
            'Scan library on server',
            subtitle: lib.isAdmin ? 'Look for new and changed files now' : needsAdmin,
            trailing: ReasonPill(
              'Scan',
              !lib.isAdmin
                  ? null
                  : () async {
                      try {
                        await lib.scanServer();
                        if (context.mounted) toast(context, 'The server is scanning.');
                      } catch (e) {
                        if (context.mounted) toast(context, 'Could not start a scan: $e', error: true);
                      }
                    },
              reason: lib.isAdmin ? null : needsAdmin,
            ),
          ),
          SettingRow('Refresh app', subtitle: 'Load everything from the server again', trailing: ReasonPill('Refresh', lib.refresh)),
        ]),
      if (!lib.demo && lib.local == null && localModeAvailable) UseFoldersGroup(lib: lib),
    ];
  }

  List<Widget> _playback(BuildContext context) {
    final lib = LibraryScope.read(context), p = PlayerScope.of(context), s = p.settings;
    final steps = qualitySteps;
    final q = steps.indexWhere((x) => x.bitrate == s.maxStreamingBitrate);
    return [
      SettingsGroup('Sound', [
        SliderRow(
          'Streaming quality',
          subtitle: 'Songs above this are converted down by the server',
          value: (q < 0 ? 0 : q).toDouble(),
          min: 0,
          max: (steps.length - 1).toDouble(),
          step: 1,
          label: steps[q < 0 ? 0 : q].label,
          onChanged: (v) => s.setMaxBitrate(steps[v.round()].bitrate),
        ),
        ChoiceRow<int>(
          'Video streaming quality',
          subtitle: 'Movies and episodes above this are converted down by the server, from the next one you play',
          value: s.maxVideoBitrate,
          items: {...videoQualitySteps, if (!videoQualitySteps.containsKey(s.maxVideoBitrate)) s.maxVideoBitrate: '${s.maxVideoBitrate ~/ 1000} kbps'},
          onChanged: s.setMaxVideoBitrate,
          width: 160,
        ),
        ToggleRow(
          'Volume normalization',
          s.normalizationEnabled,
          (v) => s.setNormalization(enabled: v),
          subtitle: 'Evens out loudness with the server\'s measurements',
        ),
        if (s.normalizationEnabled)
          ChoiceRow<String>(
            'Normalize by',
            subtitle: 'Album keeps the loudness differences within an album',
            value: s.normalizationSource,
            items: const {'track': 'Track', 'album': 'Album'},
            onChanged: (v) => s.setNormalization(source: v),
          ),
        OutputDeviceRow('Output device', null, p),
        SettingRow(
          'Audio delay',
          subtitle: s.audioDelay == 0
              ? 'If lyrics run early or late, tap along to measure this device'
              : 'Sound reaches you ${(s.audioDelay * 1000).round()} ms late on this device; lyrics allow for it',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (s.audioDelay != 0) ...[Pill('Reset', primary: false, onTap: () => s.setAudioDelay(null)), const SizedBox(width: 8)],
              Pill('Calibrate', primary: false, onTap: () => showAudioCalibration(context)),
            ],
          ),
        ),
      ]),
      SettingsGroup('Queue', [
        ToggleRow('Auto-mix', s.autoMix, s.setAutoMix, subtitle: 'When the queue runs out, keep going with similar songs'),
        ToggleRow('Auto-skip intros and credits', s.autoSkipSegments, s.setAutoSkipSegments, subtitle: 'When the server marks them'),
        SettingRow('Sleep timer', subtitle: sleepLabel(p) ?? 'Pause after a while, or at the end of the song', trailing: const SleepTimerButton()),
      ]),
      SettingsGroup('Crossfade', [
        ToggleRow(
          'Crossfade',
          s.crossfadeEnabled,
          (v) => s.setCrossfade(enabled: v),
          subtitle: s.crossfadeEnabled ? 'Fade each song into the next' : 'Off: a ${gapMaskSecs.round()} s overlap still hides the gap between songs',
        ),
        if (s.crossfadeEnabled)
          SliderRow(
            'Crossfade length',
            value: s.crossfadeSeconds.toDouble(),
            min: 1,
            max: 15,
            step: 1,
            label: '${s.crossfadeSeconds} s',
            onChanged: (v) => s.setCrossfade(seconds: v.round()),
          ),
      ]),
      SettingsGroup('Equalizer', [
        ToggleRow('Equalizer', s.eqEnabled, s.setEqEnabled, subtitle: 'Off leaves every band at 0 dB, so turning it back on never clicks'),
        EqPanels(s),
      ]),
      const _StyleGroup(),
      if (!lib.demo)
        SettingsGroup('Testing', [
          ToggleRow(
            'Do not report playback',
            s.noReports,
            s.setNoReports,
            subtitle: 'The server is never told what plays, so history and resume points stay untouched',
          ),
        ]),
    ];
  }

  List<Widget> _lyrics(BuildContext context) {
    final s = PlayerScope.of(context).settings;
    return [
      SettingsGroup('Source', [
        ToggleRow(
          'Only from your server',
          s.serverOnlyLyrics,
          (on) => setServerOnly(context, s, on),
          subtitle: 'Ask only the Cascade Server plugin, so no lyrics site hears what you play',
        ),
        ChoiceRow<String>(
          'Lyrics source',
          subtitle: s.serverOnlyLyrics
              ? 'Best available takes SpicyLyrics through Cascade Server, then the plugin\'s karaoke or synced file'
              : 'Best available tries SpicyLyrics first, then Unison, Kugou, LRCLIB and your server',
          value: s.lyricsSource,
          items: {'auto': 'Best available', for (final x in s.serverOnlyLyrics ? serverLyricSources : forcedLyricSources(mugen: s.mugenLyrics, lrcRed: s.lrcRedLyrics, lrcmux: s.lrcmuxLyrics)) x: x},
          onChanged: s.setLyricsSource,
        ),
        for (final x in lyricSwitches(s))
          ToggleRow(x.title, x.on, x.set, subtitle: '${x.subtitle}${s.serverOnlyLyrics ? ' Not used while only your server is asked.' : ''}'),
      ]),
      const _StyleGroup(lyrics: true),
      if (lyricTranslator case final t?) _TranslationGroup(t),
    ];
  }

  /// Everything that reaches outside Cascade and Jellyfin: Discord, Spicy
  /// Lyrics (through Cascade Server) and Waterfall's relay, as the desktop app
  /// and the Mac app group them.
  List<Widget> _integrations(BuildContext context) {
    final s = PlayerScope.read(context).settings;
    final lib = LibraryScope.of(context);
    final (spicyTitle, spicyNote) = switch ((lib.cascadeServer, lib.spicy)) {
      (_, true) => (
        'On, through your server',
        'Word-synced lyrics with background vocals and duets come from Spicy Lyrics through Cascade Server, with the server\'s own key. Which source wins is under Lyrics.',
      ),
      (true, false) => (
        'Off on this server',
        'Cascade Server is there but has no Spicy Lyrics key. An admin adds one in Jellyfin\'s Dashboard, under Plugins, Cascade Server.',
      ),
      _ => ('Needs Cascade Server or your own key', 'This server does not have the Cascade Server plugin, so Spicy Lyrics needs a key of your own, below.'),
    };
    return [
      SettingsGroup('Discord', [ToggleRow('Discord Rich Presence', s.discordRpc, s.setDiscordRpc, subtitle: 'Show what you are listening to on Discord')]),
      if (streamControl case final c?)
        SettingsGroup('Cha0s Stream and Control', [
          ListenableBuilder(
            listenable: c,
            builder: (_, _) => ToggleRow(
              'Let other apps see and control playback',
              s.streamControl,
              s.setStreamControl,
              subtitle: switch (c.state) {
                StreamControlState.off => 'For Cha0s Stream and Cha0s Control on this computer: what is playing, play, skip, volume and likes.',
                StreamControlState.on => 'Running. Only programs on this computer can connect.',
                StreamControlState.failed => 'Not running. ${c.problem}',
              },
            ),
          ),
          if (s.streamControl)
            ToggleRow(
              'Let Cha0s Stream use your Jellyfin sign-in',
              s.streamSignIn,
              s.setStreamSignIn,
              subtitle: 'It needs that for song requests. While on, any program you run on this computer can use it.',
            ),
        ]),
      if (!lib.demo) SettingsGroup('Spicy Lyrics', [SettingRow(spicyTitle, subtitle: spicyNote), _SpicyKey(lib)]),
      const SettingsGroup('Waterfall', [_WaterfallRelay()]),
    ];
  }

  List<Widget> _account(BuildContext context) {
    final lib = LibraryScope.of(context);
    return [
      const AccountsGroup(),
      if (!lib.demo && lib.local == null) SettingsGroup('Quick Connect', [QuickConnectApprove(lib: lib)]),
      // Only when signed in with headers: then a rotated token can be put in
      // without signing out. Adding a proxy later means signing in again.
      if (!lib.demo && lib.local == null && connectionHeaders.isNotEmpty) const SettingsGroup('Reverse proxy', [_ProxyHeaders()]),
    ];
  }

  List<Widget> _about(BuildContext context) {
    final s = PlayerScope.of(context).settings;
    return _aboutGroups(context, s);
  }

  List<Widget> _aboutGroups(BuildContext context, Settings s) => [
    SettingsGroup('About', [
      const SettingRow('Cascade for Windows, macOS, Linux and Android', subtitle: 'Version $appVersion'),
      const SettingRow('Website', subtitle: 'cascade.chaosinc.xyz'),
      const SettingRow('Fonts', subtitle: 'Hanken Grotesk and Inter, under the SIL Open Font License'),
    ]),
    if (updateKind != null)
      SettingsGroup('Updates', [
        SettingRow(
          'Check for updates',
          subtitle: 'Cascade also looks once a day on its own',
          trailing: ReasonPill('Check now', () => maybeOfferUpdate(context, s, manual: true)),
        ),
        if (updateKind != UpdateKind.flatpak)
          ToggleRow('Beta updates', s.betaUpdates, s.setBetaUpdates, subtitle: 'Offer test versions before they are released'),
        if (canSwitchBack)
          SettingRow(
            'Switch back to the classic app',
            subtitle: 'Your settings and sign-in go with you. Until Cascade 3.0.',
            trailing: ReasonPill('Switch back', () => showSwitchBackDialog(context)),
          ),
      ]),
    SettingsGroup('Tips', [
      ToggleRow('Show tips', !s.tipsOff, (on) => s.setTipsOff(!on), subtitle: 'A short pointer the first time a feature comes up, like right-clicking a song'),
      SettingRow(
        'Show tips again',
        subtitle: 'Brings back every tip, including ones you already saw',
        trailing: ReasonPill('Reset tips', () {
          s.resetTips();
          toast(context, 'Tips will show again.');
        }),
      ),
    ]),
    SettingsGroup('Messages', [
      ToggleRow(
        'Show messages',
        !s.messagesOff,
        (on) => s.setMessagesOff(!on),
        subtitle: 'A short note at the bottom when you do something, like "Added to playlist". Errors and Undo always show.',
      ),
    ]),
    SettingsGroup('Help', [
      SettingRow(
        'Benchmark',
        subtitle: 'About a minute: idle on Home, then one silent song, kept out of your history. Stops what is playing.',
        trailing: ReasonPill('Run', () => _runBenchmark(context)),
      ),
      SettingRow(
        'Keyboard shortcuts',
        subtitle: 'Or press ? anywhere',
        trailing: Pill('Show', primary: false, onTap: () => showShortcuts(context)),
      ),
      SettingRow(
        'Log',
        subtitle: 'What playback and the server have been doing, for reporting a problem',
        trailing: ReasonPill(
          'Show',
          () => showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: K.panel,
              title: Text('Log', style: Txt.section()),
              content: SizedBox(
                width: 720,
                height: 460,
                child: SingleChildScrollView(
                  reverse: true,
                  child: SelectableText(recentLog.isEmpty ? 'Nothing logged yet.' : recentLog.join('\n'), style: ts(11, c: K.text2, h: 1.4)),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Clipboard.setData(ClipboardData(text: recentLog.join('\n'))),
                  child: const Text('Copy'),
                ),
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              ],
            ),
          ),
        ),
      ),
      if (electronConfigFile() case final f?)
        SettingRow(
          'Import from the desktop app',
          subtitle: 'Bring over the Cascade desktop app\'s settings (not its sign-in)',
          trailing: ReasonPill('Import', () async {
            try {
              final n = await importElectronSettings(f);
              if (context.mounted) toast(context, 'Brought over $n settings. Restart Cascade to use them.');
            } catch (e) {
              if (context.mounted) toast(context, 'Could not read the desktop app\'s settings: $e', error: true);
            }
          }),
        ),
    ]),
  ];
}

// What both layouts show, so a setting does the same in either. -----------------

/// Turning server-only on needs the plugin, as on the desktop: without it
/// there would be no lyrics at all, so say so instead.
Future<void> setServerOnly(BuildContext context, Settings s, bool on) async {
  final f = LibraryScope.read(context).lyrics;
  if (on && f != null && !(await f.plugin()).present) {
    if (context.mounted) toast(context, 'The Cascade Server plugin is not on this server, so lyrics can only come from elsewhere.', error: true);
    return;
  }
  s.setServerOnlyLyrics(on);
}

const videoDownloadChoices = {'original': 'Original', '1080p': '1080p', '720p': '720p'};

List<Widget> _libraryRows(List<Map> libs, List<String> on, void Function(List<String>) save, {String? subtitle, double indent = 0, bool keepOne = false}) => [
  for (final l in libs)
    ToggleRow(
      '${l['Name'] ?? ''}',
      on.contains(l['Id']),
      // The last one on cannot be turned off.
      keepOne && on.contains(l['Id']) && on.length == 1
          ? null
          : (v) {
              final ids = {...on};
              v ? ids.add(l['Id'] as String) : ids.remove(l['Id']);
              save(ids.toList());
            },
      subtitle: subtitle,
      indent: indent,
    ),
];

List<Widget> musicLibraryRows(Library lib, {String? subtitle, double indent = 0}) => _libraryRows(
  lib.musicLibs,
  lib.jf?.libraryIds ?? const [],
  (ids) => lib.setLibraries(music: ids),
  subtitle: subtitle,
  indent: indent,
  keepOne: true,
);

List<Widget> videoLibraryRows(Library lib, {required String movies, required String shows, double indent = 0}) => [
  ..._libraryRows(lib.movieLibs, lib.movieIds, (ids) => lib.setLibraries(movies: ids), subtitle: movies, indent: indent),
  ..._libraryRows(lib.showLibs, lib.showIds, (ids) => lib.setLibraries(shows: ids), subtitle: shows, indent: indent),
];

class DownloadsRow extends StatelessWidget {
  const DownloadsRow(this.title, this.subtitle, {super.key});
  final String title, subtitle;

  @override
  Widget build(BuildContext context) => SettingRow(
    title,
    subtitle: DownloadsScope.of(context).index.playsHeld ? 'Plays from while you were offline are waiting for you to decide' : subtitle,
    trailing: Pill('Manage', primary: false, onTap: () => NavScope.read(context).open(PageKind.view, ['downloads'])),
  );
}

class StorageLimitRow extends StatelessWidget {
  const StorageLimitRow(this.title, this.subtitle, this.s, {super.key});
  final String title, subtitle;
  final Settings s;

  @override
  Widget build(BuildContext context) => ChoiceRow<int>(
    title,
    subtitle: subtitle,
    value: s.downloadLimitGB,
    items: {
      for (final gb in {...Settings.downloadLimits, s.downloadLimitGB}) gb: gb == 0 ? 'No limit' : '$gb GB',
    },
    onChanged: (gb) {
      s.setDownloadLimitGB(gb);
      DownloadsScope.read(context).limitChanged();
    },
    width: 160,
  );
}

class RemoveWatchedRow extends StatelessWidget {
  const RemoveWatchedRow(this.title, this.subtitle, this.s, {super.key});
  final String title, subtitle;
  final Settings s;

  @override
  Widget build(BuildContext context) => ToggleRow(title, s.removeWatchedEpisodes, (on) {
    s.setRemoveWatchedEpisodes(on);
    if (on) DownloadsScope.read(context).sweepWatched();
  }, subtitle: subtitle);
}

class OutputDeviceRow extends StatelessWidget {
  const OutputDeviceRow(this.title, this.subtitle, this.p, {super.key, this.width = 260});
  final String title;
  final String? subtitle;
  final Player p;
  final double width;

  @override
  Widget build(BuildContext context) => ChoiceRow<String>(
    title,
    subtitle: subtitle,
    value: p.devices.any((d) => d.name == p.settings.outputDeviceId) ? p.settings.outputDeviceId : 'auto',
    items: {
      'auto': 'System default',
      for (final d in p.devices)
        if (d.name != 'auto') d.name: d.description.isEmpty ? d.name : d.description,
    },
    onChanged: p.settings.setOutputDevice,
    width: width,
  );
}

/// Who is signed in: every saved account (core/accounts.dart), where the active
/// one signs out, the others switch in one click, and Add signs in someone
/// else. [plain] words it for Simple, with [more] rows under it.
class AccountsGroup extends StatelessWidget {
  const AccountsGroup({super.key, this.plain = false, this.more = const []});
  final bool plain;
  final List<Widget> more;

  @override
  Widget build(BuildContext context) {
    final lib = LibraryScope.of(context), p = PlayerScope.read(context), accounts = lib.accounts;
    if (lib.demo || accounts == null) {
      return SettingsGroup(plain ? '' : 'Account', [
        SettingRow(
          lib.demo ? 'You are looking at the demo' : 'Signed in as ${lib.jf?.userName ?? '?'}',
          subtitle: lib.demo ? null : lib.jf?.server,
          trailing: Pill(
            lib.demo ? 'Leave the demo' : 'Sign out',
            primary: false,
            danger: !lib.demo,
            onTap: () async {
              await p.stop();
              await lib.signOut();
            },
          ),
        ),
        ...more,
      ]);
    }
    return ListenableBuilder(
      listenable: accounts,
      builder: (context, _) => SettingsGroup(plain ? '' : 'Accounts', [
        for (final a in accounts.list) _AccountRow(account: a, active: a.id == accounts.activeId, lib: lib),
        SettingRow(
          plain ? 'Add someone' : 'Add an account',
          subtitle: plain ? 'Another person, or another server' : 'Someone else, or another server. Each keeps its own downloads, queue and library choices.',
          trailing: Pill(
            'Add',
            primary: false,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SignIn(adding: true))),
          ),
        ),
        ...more,
      ]),
    );
  }
}

/// Settings > About > Benchmark: runs it from Home, then shows the result over
/// whatever page is up (the root navigator outlives this panel).
Future<void> _runBenchmark(BuildContext context) async {
  final player = PlayerScope.read(context), nav = NavScope.maybeRead(context);
  final root = Navigator.of(context, rootNavigator: true);
  toast(context, 'Running the benchmark, about a minute. Leave Cascade on screen.', always: true);
  Map<String, Object?> r = const {};
  String? path;
  Object? err;
  try {
    r = await runBenchmark(player, goHome: () => nav?.show('home'));
    path = await saveBenchmark(r);
  } catch (e) {
    err = e;
  }
  if (!root.mounted) return;
  await showDialog<void>(
    context: root.context,
    builder: (ctx) => AlertDialog(
      backgroundColor: K.panel,
      title: Text('Benchmark', style: Txt.section()),
      content: SelectableText(err != null ? 'Stopped: $err' : '${benchmarkSummary(r)}\n\nSaved to $path', style: ts(12, c: K.text2, h: 1.4)),
      actions: [
        if (err == null)
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent('  ').convert(r))),
            child: const Text('Copy report'),
          ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
      ],
    ),
  );
}

/// Lyric translation: the switch, Apple Translation on a Mac that has it,
/// and each of Cascade's models with Download and Remove (the desktop's rows).
class _TranslationGroup extends StatelessWidget {
  const _TranslationGroup(this.t);
  final LyricTranslator t;

  static String _mb(int bytes) => '${(bytes / 1e6).round()} MB';

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: t.apple?.supported ?? Future.value(false),
    builder: (context, snap) => ListenableBuilder(
      listenable: Listenable.merge([t, t.models, t.settings]),
      builder: (context, _) {
        final s = t.settings, on = s.lyricsTranslationEnabled, apple = snap.data ?? false, models = t.mozillaAvailable;
        return SettingsGroup('Translation', [
          ToggleRow(
            'Lyric translation',
            on,
            t.setEnabled,
            subtitle: models
                ? "Translates Japanese, Korean, Chinese and Spanish lyrics into English on this computer. Each language's model (about 35-70 MB, from Mozilla's Firefox Translations) downloads the first time it's needed, from Cascade's GitHub or Mozilla's servers. Your lyrics never leave your computer."
                : 'Translates lyrics into English on this Mac with the translation built into macOS. Your lyrics never leave your computer.',
          ),
          if (apple) ...[
            ToggleRow(
              'Use Apple Translation',
              s.appleTranslationEnabled,
              on ? t.setAppleEnabled : null,
              subtitle:
                  "Recommended on this Mac. Translates with the translation built into macOS${models ? " instead of Cascade's downloadable models: more accurate, and nothing downloads through Cascade, though it is a little slower" : ''}. Each language needs to be installed in macOS first, under Translation Languages in Language & Region.",
            ),
            SettingRow(
              'Languages in macOS',
              subtitle: _appleLanguages(s),
              enabled: s.appleTranslationEnabled,
              trailing: Wrap(
                spacing: 8,
                children: [
                  if (s.appleMozillaChosen.isNotEmpty) ReasonPill('Ask again', () => t.resetMozillaChosen().ignore()),
                  ReasonPill('Language & Region', () => t.apple!.openSettings().ignore()),
                ],
              ),
            ),
          ],
          if (models)
            for (final m in t.models.manifest.models.values) _model(m, on),
        ]);
      },
    ),
  );

  String _appleLanguages(Settings s) {
    final status = t.appleStatus;
    if (status.isEmpty) return 'Could not check which languages are installed in macOS.';
    List<String> names(AppleLanguageStatus want) => [
      for (final k in appleTranslationKeys)
        if (status[k] == want) k,
    ];
    String list(List<String> keys) => (keys.map(translationLanguageName).toList()..sort()).join(', ');
    final installed = names(AppleLanguageStatus.installed), missing = names(AppleLanguageStatus.supported);
    return [
      if (installed.isNotEmpty) 'Installed in macOS (${installed.length}): ${list(installed)}.',
      if (missing.isNotEmpty)
        'Not installed: ${[for (final k in missing) translationLanguageName(k) + (s.appleMozillaChosen.contains(k) ? " (using Cascade's model)" : '')].join(', ')}.',
    ].join(' ');
  }

  Widget _model(ModelInfo m, bool on) {
    final state = t.models.state(m.key), bytes = modelBytes(m), error = t.models.errors[m.key];
    Future<void> download() async {
      try {
        await t.models.download(m.key);
      } catch (_) {} // shown from models.errors
    }

    return SettingRow(
      m.name,
      error: state == ModelState.absent && error != null,
      subtitle: switch (state) {
        ModelState.verified => 'Downloaded · ${_mb(bytes)}',
        ModelState.downloading =>
          'Downloading ${(t.models.progress(m.key) * 100).round()}% · ${_mb((t.models.progress(m.key) * bytes).round())} of ${_mb(bytes)}',
        ModelState.absent when error != null => 'Download failed: $error',
        ModelState.absent => 'Not downloaded · ${_mb(bytes)}',
      },
      // Remove works with translation off, to free the space; fetching does not.
      trailing: switch (state) {
        ModelState.verified => ReasonPill('Remove', () => t.removeModel(m.key).ignore()),
        ModelState.downloading => const ReasonPill('Downloading…', null),
        ModelState.absent => ReasonPill('Download', on ? () => download().ignore() : null, reason: on ? null : 'Lyric translation is off'),
      },
    );
  }
}

/// The person's own SpicyLyrics key, for a server without Cascade Server
/// (core/spicy_client.dart): kept in the secret store, one per computer, and
/// never shown again once saved.
class _SpicyKey extends StatefulWidget {
  const _SpicyKey(this.lib);
  final Library lib;

  @override
  State<_SpicyKey> createState() => _SpicyKeyState();
}

class _SpicyKeyState extends State<_SpicyKey> {
  final _text = TextEditingController();
  bool _saved = false;
  String? _message;
  bool _error = false;

  TokenStore? get _store => widget.lib.accounts?.tokens;

  @override
  void initState() {
    super.initState();
    _store?.read(spicyKeySlot).then((k) {
      if (mounted) setState(() => _saved = k != null);
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _fail(String message) => setState(() {
    _message = message;
    _error = true;
  });

  Future<void> _save(String? key) async {
    final store = _store;
    if (store == null) return;
    if (key != null) {
      if (spicyKeyProblem(key) case final problem?) return _fail(problem);
    }
    try {
      key == null ? await store.delete(spicyKeySlot) : await store.write(spicyKeySlot, key.trim());
    } catch (_) {
      return _fail('Could not save the key.');
    }
    // What was found without it (or with it) is stale now.
    widget.lib.lyrics?.clear();
    _text.clear();
    if (mounted) {
      setState(() {
        _saved = key != null;
        _error = false;
        _message = _saved ? 'Saved. Songs you play now ask Spicy Lyrics first.' : 'Key removed.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => SettingRow(
    'Spicy Lyrics key',
    error: _error,
    subtitle:
        'For a server without Cascade Server (with it, the server\'s key is used). Make an app in the Spicy Lyrics dashboard and paste its secret key (sl_sk_…). It stays on this computer. For the song playing only, its title, artist and album go to ListenBrainz to find it on Spotify, and that Spotify id to Spicy Lyrics.\n${_message ?? (_saved ? 'A key is saved on this computer.' : 'No key saved.')}',
    trailing: Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        SizedBox(
          width: 220,
          child: TextField(
            controller: _text,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (v) => v.trim().isEmpty ? null : _save(v),
            style: ts(13),
            cursorColor: K.accent,
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: K.surface2,
              hintText: 'sl_sk_…',
              hintStyle: ts(13, c: K.text3),
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
            ),
          ),
        ),
        Wrap(
          spacing: 6,
          children: [
            ReasonPill('Docs', () => openLink('https://developers.spicylyrics.org/docs')),
            if (_saved) ReasonPill('Remove', () => _save(null)),
            ReasonPill('Save key', () => _text.text.trim().isEmpty ? null : _save(_text.text)),
          ],
        ),
      ],
    ),
  );
}

/// Where the look settings went: a group that says so and opens Style.
class _StyleGroup extends StatelessWidget {
  const _StyleGroup({this.lyrics = false});
  final bool lyrics;

  @override
  Widget build(BuildContext context) => SettingsGroup(lyrics ? 'Lyrics' : 'Now Playing', [
    SettingRow(
      lyrics ? 'Size and motion' : 'Layout, background and lyrics',
      subtitle: lyrics
          ? 'How lyrics look and move is in the Style menu.'
          : 'How Now Playing looks, what is behind the art, and the lyrics are in the Style menu.',
      trailing: Pill(
        'Style',
        icon: Icons.brush_outlined,
        onTap: () => openStyleMenu(context, tab: lyrics ? 'lyrics' : 'nowplaying'),
      ),
    ),
  ]);
}

/// Headers a proxy in front of the server wants (Cloudflare Access, Authelia).
/// Saved in place and used from the next request; the server and the account
/// change through Sign out, as on the desktop.
/// Waterfall's relay: the small server that hands out room codes and passes
/// sync messages between listeners (never audio). Empty is Cascade's own.
class _WaterfallRelay extends StatefulWidget {
  const _WaterfallRelay();

  @override
  State<_WaterfallRelay> createState() => _WaterfallRelayState();
}

class _WaterfallRelayState extends State<_WaterfallRelay> {
  final _text = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) _text.text = p.getString('waterfallRelay') ?? '';
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final v = _text.text.trim().replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(v);
    if (v.isNotEmpty && (uri == null || !uri.hasAuthority || !(uri.scheme == 'https' || uri.scheme == 'http'))) {
      return setState(() => _error = 'That is not a web address (https://...).');
    }
    setState(() => _error = null);
    final p = await SharedPreferences.getInstance();
    v.isEmpty ? await p.remove('waterfallRelay') : await p.setString('waterfallRelay', v);
    if (mounted) toast(context, v.isEmpty ? 'Waterfall uses Cascade\'s relay.' : 'Relay saved. It applies to the next room.');
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Relay server', style: ts(14, w: FontWeight.w500)),
        const SizedBox(height: 2),
        Text(
          'Hands out room codes and keeps listeners in sync. It only carries small control messages, never audio. Leave it empty for Cascade\'s own.',
          style: ts(12, c: K.text3),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _text,
          autocorrect: false,
          enableSuggestions: false,
          style: ts(13),
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            hintText: waterfallDefaultRelay,
            filled: true,
            fillColor: K.surface,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(_error!, style: ts(12, c: K.error)),
          ),
        ],
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: Pill('Save relay', primary: false, onTap: _save),
        ),
      ],
    ),
  );
}

class _ProxyHeaders extends StatefulWidget {
  const _ProxyHeaders();

  @override
  State<_ProxyHeaders> createState() => _ProxyHeadersState();
}

class _ProxyHeadersState extends State<_ProxyHeaders> {
  late final _text = TextEditingController(text: formatHeaderLines(connectionHeaders));
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final parsed = parseHeaderLines(_text.text);
    setState(() => _error = parsed.errors.isEmpty ? null : parsed.errors.join(' '));
    if (parsed.errors.isNotEmpty) return;
    await saveConnectionHeaders(parsed.headers);
    if (mounted) toast(context, parsed.headers.isEmpty ? 'No proxy headers now.' : 'Proxy headers saved.');
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Headers', style: ts(14, w: FontWeight.w500)),
        const SizedBox(height: 2),
        Text('Only if a proxy in front of Jellyfin asks for them. One Name: Value per line, sent to your server only.', style: ts(12, c: K.text3)),
        const SizedBox(height: 10),
        TextField(
          controller: _text,
          minLines: 2,
          maxLines: 6,
          autocorrect: false,
          enableSuggestions: false,
          style: ts(13),
          decoration: InputDecoration(
            hintText: 'CF-Access-Client-Id: ...\nCF-Access-Client-Secret: ...',
            filled: true,
            fillColor: K.surface,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(_error!, style: ts(12, c: K.error)),
          ),
        ],
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: Pill('Save headers', primary: false, onTap: _save),
        ),
      ],
    ),
  );
}

/// Approve another device's Quick Connect code from anywhere: the title
/// bar's button opens this, the same field Settings > Account has.
Future<void> showQuickConnectApprove(BuildContext context) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    backgroundColor: K.panel,
    title: Text('Quick Connect', style: Txt.section()),
    content: SizedBox(width: 340, child: QuickConnectApprove(lib: LibraryScope.read(context), compact: true)),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done'))],
  ),
);

/// The six-digit code field that signs another device in as you.
class QuickConnectApprove extends StatefulWidget {
  const QuickConnectApprove({super.key, required this.lib, this.compact = false});

  /// In its own small dialog: the words above the field, nothing stretched.
  final bool compact;
  final Library lib;

  @override
  State<QuickConnectApprove> createState() => _QuickConnectApproveState();
}

class _QuickConnectApproveState extends State<QuickConnectApprove> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _code.addListener(() => setState(() => _error = null));
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  // Quick Connect codes are six digits.
  bool get _ready => _code.text.length == 6 && !_busy;

  Future<void> _approve() async {
    if (!_ready) return;
    setState(() => _busy = true);
    try {
      await widget.lib.approveQuickConnect(_code.text);
      if (!mounted) return;
      _code.clear();
      toast(context, 'Approved. That device is signed in as you.');
    } catch (_) {
      if (mounted) setState(() => _error = 'That code did not work. Check it on the other device, or get a new one there.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = _error ?? 'Type the six-digit code another device shows to sign it in as you';
    final field = SizedBox(
      width: widget.compact ? double.infinity : 260,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              label: 'Quick Connect code',
              child: TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                onSubmitted: (_) => _approve(),
                autofocus: widget.compact,
                style: ts(14, w: FontWeight.w600, ls: 2, tab: true),
                cursorColor: K.accent,
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: K.surface2,
                  hintText: '000000',
                  hintStyle: ts(14, c: K.text3, ls: 2, tab: true),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: _error == null ? BorderSide.none : BorderSide(color: K.error),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: _error == null ? K.accent : K.error),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Pill(_busy ? 'Approving' : 'Approve', primary: false, onTap: _ready ? _approve : null),
        ],
      ),
    );
    if (!widget.compact) return SettingRow('Approve a device', subtitle: words, error: _error != null, trailing: field);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          liveRegion: _error != null,
          child: Text(words, style: ts(13, c: _error != null ? K.error : K.text2, h: 1.45)),
        ),
        const SizedBox(height: 14),
        field,
      ],
    );
  }
}

String? sleepLabel(Player p) {
  if (p.sleepAtTrackEnd) return 'Pausing at the end of this track';
  final at = p.sleepAt;
  if (at == null) return null;
  final left = at.difference(DateTime.now()).inMinutes + 1;
  return 'Pausing in about $left min';
}

/// The sleep timer's lengths, in minutes.
const sleepMinutes = [15, 30, 45, 60, 90];

/// The moon: a menu of sleep timer lengths. Lit while one is set.
class SleepTimerButton extends StatelessWidget {
  const SleepTimerButton({super.key});

  @override
  Widget build(BuildContext context) {
    final p = PlayerScope.of(context);
    final on = p.sleepAt != null || p.sleepAtTrackEnd;
    return PopupMenuButton<int>(
      popUpAnimationStyle: Motion.menu,
      tooltip: 'Sleep timer',
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(),
      style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap, minimumSize: WidgetStatePropertyAll(Size(30, 30))),
      icon: Icon(on ? Icons.bedtime_rounded : Icons.bedtime_outlined, size: 18, color: on ? K.accent : K.text2),
      onSelected: (m) => switch (m) {
        0 => p.setSleepTimer(null),
        -1 => p.setSleepTimer(null, atTrackEnd: true),
        _ => p.setSleepTimer(Duration(minutes: m)),
      },
      itemBuilder: (_) => [
        for (final m in sleepMinutes) PopupMenuItem(value: m, child: Text('$m minutes')),
        const PopupMenuItem(value: -1, child: Text('End of this track')),
        if (on) const PopupMenuItem(value: 0, child: Text('Turn off')),
      ],
    );
  }
}

/// One saved account: who and where, and what can be done with it from here.
class _AccountRow extends StatelessWidget {
  const _AccountRow({required this.account, required this.active, required this.lib});
  final Account account;
  final bool active;
  final Library lib;

  @override
  Widget build(BuildContext context) {
    final host = Uri.tryParse(account.server)?.host ?? account.server;
    final state = active ? (account.signedOut ? 'Signed out' : 'Signed in now') : (account.signedOut ? 'Signed out' : 'Ready to switch to');
    return SettingRow(
      account.userName.isEmpty ? host : account.userName,
      subtitle: '$host · $state${active && lib.isAdmin ? ' · Administrator' : ''}',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          if (active && !account.signedOut)
            Pill(
              'Sign out',
              primary: false,
              danger: true,
              onTap: () async {
                if (!await confirm(
                  context,
                  'Sign out of ${account.userName}?',
                  'Playback stops. The account stays in this list with its downloads; signing back in takes a Quick Connect code or the password.',
                  'Sign out',
                )) {
                  return;
                }
                await lib.signOutActive?.call();
              },
            )
          else
            Pill(account.signedOut ? 'Sign in' : 'Switch', primary: false, onTap: () => lib.switchTo?.call(account)),
          if (!active)
            IconBtn(Icons.delete_outline_rounded, 'Remove ${account.userName} from this computer', () async {
              if (!await confirm(
                context,
                'Remove ${account.userName}?',
                'Signs it out and deletes its downloads and settings from this computer. Nothing changes on the server.',
                'Remove',
              )) {
                return;
              }
              await lib.accounts?.remove(account);
            }),
        ],
      ),
    );
  }
}
