// Settings in the Simple layout (specs/007): seven plainly worded pages of the
// settings most people touch. It keeps nothing of its own: every row reads and
// writes what Advanced does, through the same rows where a change does more than
// store a value. A setting left out here is counted by [hiddenChanges], so
// nobody hunts for why something acts differently.
import 'package:flutter/material.dart';

import 'package:cascade/core/library.dart';
import 'package:cascade/core/playback.dart' show defaultMaxBitrate;
import 'package:cascade/core/server_style.dart' show serverStylePart;
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/switch_back.dart';
import 'package:cascade/core/updater.dart';
import 'package:cascade/engine/translator.dart';
import 'package:cascade/platform/stream_control.dart';
import 'package:cascade/ui/controls.dart';
import 'package:cascade/ui/local_mode.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/settings_panel.dart';
import 'package:cascade/ui/style_menu.dart';
import 'package:cascade/ui/update_dialog.dart';
import 'package:cascade/ui/widgets.dart';

/// [tab] is the Advanced tab with the same settings.
typedef SimplePage = ({String id, String name, String about, IconData icon, String tab});

const simplePages = <SimplePage>[
  (id: 'music', name: 'Your music', about: 'What shows up in Cascade.', icon: Icons.library_music_outlined, tab: 'library'),
  (id: 'sound', name: 'Sound', about: 'How things sound and how much data they use.', icon: Icons.volume_up_outlined, tab: 'playback'),
  (id: 'look', name: 'Look', about: 'Colors, sizes and movement.', icon: Icons.palette_outlined, tab: 'playback'),
  (id: 'lyrics', name: 'Lyrics', about: 'The words to your songs.', icon: Icons.lyrics_outlined, tab: 'lyrics'),
  (id: 'downloads', name: 'Downloads', about: 'Listening without internet.', icon: Icons.download_outlined, tab: 'library'),
  (id: 'account', name: 'Account', about: 'Who is using Cascade.', icon: Icons.person_outline_rounded, tab: 'account'),
  (id: 'help', name: 'Help', about: 'Updates and finding your way.', icon: Icons.help_outline_rounded, tab: 'about'),
];

String simplePageFor(String tab) => switch (tab) {
  'playback' => 'sound',
  'lyrics' => 'lyrics',
  'integrations' || 'account' => 'account',
  'about' => 'help',
  _ => 'music',
};

/// What is set away from its default and has no place in Simple: its name in
/// Advanced, and the tab it is on. The SpicyLyrics key and proxy headers are
/// not here: they get things working, and nothing acts oddly because of them.
List<(String tab, String name)> hiddenChanges(Settings s, {bool server = true, bool apple = false}) => [
  if (server && s.radioEnabled) ('library', 'Show Live TV as Radio'),
  if (s.normalizationEnabled && s.normalizationSource != 'track') ('playback', 'Normalize by'),
  if (s.audioDelay != 0) ('playback', 'Audio delay'),
  if (s.autoMix) ('playback', 'Auto-mix'),
  if (s.autoSkipSegments) ('playback', 'Auto-skip intros and credits'),
  if (s.crossfadeEnabled && s.crossfadeSeconds != 6) ('playback', 'Crossfade length'),
  if (s.eqEnabled) ('playback', 'Equalizer'),
  if (server && s.noReports) ('playback', 'Do not report playback'),
  if (s.lyricsSource != 'auto') ('lyrics', 'Lyrics source'),
  if (apple && !s.appleTranslationEnabled) ('lyrics', 'Use Apple Translation'),
  if (streamControl != null && s.streamControl) ('integrations', 'Let other apps see and control playback'),
  if (s.ownRelay) ('integrations', 'Relay server'),
  if (updateKind != null && updateKind != UpdateKind.flatpak && s.betaUpdates != Settings.memory().betaUpdates) ('about', 'Beta updates'),
  if (s.messagesOff) ('about', 'Show messages'),
];

class SimpleSettings extends StatelessWidget {
  const SimpleSettings({
    super.key,
    required this.page,
    required this.list,
    required this.inPage,
    required this.roomy,
    required this.onPage,
    required this.onBack,
    required this.onAdvanced,
  });
  final String page;

  /// One thing at a time, as on a phone: the pages, or ([inPage]) one of them.
  final bool list, inPage;

  /// Wide enough for a row of choices beside its name.
  final bool roomy;
  final ValueChanged<String> onPage;
  final VoidCallback onBack;

  /// Opens a tab of Advanced for this visit.
  final ValueChanged<String> onAdvanced;

  @override
  Widget build(BuildContext context) {
    final lib = LibraryScope.of(context);
    // Local mode and the demo have no server to download from.
    final pages = [
      for (final p in simplePages)
        if (p.id != 'downloads' || (!lib.demo && lib.local == null)) p,
    ];
    final at = pages.indexWhere((p) => p.id == page), i = at < 0 ? 0 : at;
    return RoomyRows(
      child: list
          ? SlidingPanes(index: inPage ? 1 : 0, child: inPage ? _page(context, pages[i]) : _list(pages, null))
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 210, child: _list(pages, pages[i].id)),
                Expanded(
                  child: SlidingPanes(index: i, vertical: true, child: _page(context, pages[i])),
                ),
              ],
            ),
    );
  }

  Widget _list(List<SimplePage> pages, String? current) => ListView(
    padding: EdgeInsets.fromLTRB(16, 2, list ? 16 : 6, 24),
    children: [
      for (final p in pages)
        Semantics(
          selected: p.id == current,
          child: Hover(
            onTap: () => onPage(p.id),
            radius: 10,
            builder: (_, on) {
              final here = p.id == current, c = here ? K.accent : (on || list ? K.text : K.text2);
              return Container(
                margin: const EdgeInsets.only(bottom: 2),
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: list ? 13 : 10),
                decoration: BoxDecoration(
                  color: here ? K.accentTint : (on ? K.surface2 : Colors.transparent),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  spacing: 12,
                  children: [
                    Icon(p.icon, size: 20, color: list ? K.accent : c),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p.name, style: ts(list ? 15 : 14, w: FontWeight.w500, c: c)),
                          if (list) Text(p.about, style: ts(13, c: K.text2)),
                        ],
                      ),
                    ),
                    if (list) Icon(Icons.chevron_right_rounded, size: 20, color: K.text3),
                  ],
                ),
              );
            },
          ),
        ),
    ],
  );

  Widget _page(BuildContext context, SimplePage p) {
    final s = PlayerScope.of(context).settings, lib = LibraryScope.of(context);
    final hidden = hiddenChanges(s, server: !lib.demo && lib.local == null, apple: lyricTranslator?.apple != null);
    return ListView(
      key: ValueKey(p.id),
      padding: EdgeInsets.fromLTRB(list ? 16 : 14, 2, list ? 16 : 22, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (list)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Pill('All settings', icon: Icons.chevron_left_rounded, primary: false, onTap: onBack),
                    ),
                  ),
                Semantics(header: true, child: Text(p.name, style: ds(24))),
                const SizedBox(height: 2),
                Text(p.about, style: ts(14, c: K.text2)),
                const SizedBox(height: 16),
                ...switch (p.id) {
                  'music' => _music(lib),
                  'sound' => _sound(context, lib),
                  'look' => _look(s),
                  'lyrics' => _lyrics(context, lib, s),
                  'downloads' => _downloads(lib, s),
                  'account' => _account(s),
                  _ => _help(context, s),
                },
                if (p.id == 'look')
                  _note(
                    'Everything else about how Cascade looks is in Style.',
                    action: Pill('Style', icon: Icons.brush_outlined, primary: false, onTap: () => openStyleMenu(context)),
                  ),
                if (hidden.isNotEmpty)
                  _note(
                    'Some advanced settings are changed: ${hidden.take(3).map((h) => h.$2).join(', ')}${hidden.length > 3 ? ' and ${hidden.length - 3} more' : ''}.',
                    action: Pill('See them', primary: false, onTap: () => onAdvanced(hidden.first.$1)),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _note(String text, {Widget? action}) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(color: K.accentTint, borderRadius: BorderRadius.circular(12)),
    child: Row(
      spacing: 12,
      children: [
        Expanded(child: Text(text, style: ts(13, h: 1.4))),
        ?action,
      ],
    ),
  );

  /// Plain choices over one or more settings. When what is set fits none of
  /// them (it was set in Advanced), Custom shows as chosen and changes nothing.
  Widget _plain(String title, String subtitle, List<(String name, bool now, VoidCallback pick)> choices, {bool enabled = true}) {
    final at = choices.indexWhere((c) => c.$2);
    final buttons = Segmented<int>(
      value: at,
      items: {for (final (i, c) in choices.indexed) i: c.$1, if (at < 0) -1: 'Custom'},
      onChanged: enabled ? (i) => i < 0 ? null : choices[i].$3() : null,
    );
    return SettingRow(
      title,
      subtitle: subtitle,
      stacked: !roomy,
      enabled: enabled,
      trailing: Semantics(
        container: true,
        explicitChildNodes: true,
        label: title,
        // Four of them, or a wide font, shrink to fit a small phone.
        child: roomy ? buttons : FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: buttons),
      ),
    );
  }

  List<Widget> _music(Library lib) => [
    if (lib.local case final l?)
      LocalFoldersGroup(lib: lib, local: l)
    else
      SettingsGroup('', [
        if (lib.demo) const SettingRow('Sign in to choose libraries'),
        ...musicLibraryRows(lib, subtitle: 'Show this library'),
        ...videoLibraryRows(lib, movies: 'Show this library', shows: 'Show this library'),
        SettingRow('Something missing?', subtitle: 'Look at your server again', trailing: ReasonPill('Refresh', lib.refresh)),
        if (!lib.demo && localModeAvailable)
          SettingRow(
            'Music on this computer',
            subtitle: 'Play your own folders, without a server',
            trailing: Pill('Use folders', primary: false, onTap: () => useFoldersInstead(lib)),
          ),
      ]),
  ];

  List<Widget> _sound(BuildContext context, Library lib) {
    final p = PlayerScope.of(context), s = p.settings;
    final video = lib.movieLibs.isNotEmpty || lib.showLibs.isNotEmpty;
    // Steps of qualitySteps and videoQualitySteps, so Advanced shows them too.
    (String, bool, VoidCallback) quality(String name, int song, int film) => (
      name,
      s.maxStreamingBitrate == song && (!video || s.maxVideoBitrate == film),
      () {
        s.setMaxBitrate(song);
        s.setMaxVideoBitrate(film);
      },
    );
    return [
      SettingsGroup('', [
        // Local mode plays the files as they are.
        if (lib.local == null)
          _plain('Streaming quality', 'Lower uses less data. ${video ? 'Songs and videos' : 'Songs'} you play from your server.', [
            quality('Best', defaultMaxBitrate, defaultMaxBitrate),
            quality('Balanced', 192000, 10000000),
            quality('Save data', 128000, 1500000),
          ]),
        ToggleRow(
          'Even out the volume',
          s.normalizationEnabled,
          (on) => s.setNormalization(enabled: on),
          subtitle: 'Quiet and loud songs play about as loud as each other',
        ),
        ToggleRow('Blend songs together', s.crossfadeEnabled, (on) => s.setCrossfade(enabled: on), subtitle: 'Each song fades into the next'),
        OutputDeviceRow('Play through', 'Your speakers, headphones or TV', p, width: roomy ? 220 : 150),
        SettingRow('Sleep timer', subtitle: sleepLabel(p) ?? 'Stop the music after a while', trailing: const SleepTimerButton()),
      ]),
    ];
  }

  List<Widget> _look(Settings s) {
    // A server style over everyone's own lyrics (the Style menu locks it too).
    final locked = serverStylePart(s.serverStyle, 'lyrics') == 'force';
    (String, bool, VoidCallback) theme(String name, String v) => (name, s.themeMode == v, () => s.setThemeMode(v));
    (String, bool, VoidCallback) motion(String name, String v) => (name, s.reduceMotion == v, () => s.setReduceMotion(v));
    (String, bool, VoidCallback) size(String name, double now, double v, ValueChanged<double> set) => (name, (now - v).abs() < 0.005, () => set(v));
    return [
      SettingsGroup('', [
        _plain('Colors', 'Light, dark, or the same as your computer', [theme('Light', 'light'), theme('Dark', 'dark'), theme('Auto', 'system')]),
        _plain('Size of everything', 'Text, buttons and pictures together', [
          size('Small', s.uiScale, 0.9, s.setUiScale),
          size('Normal', s.uiScale, 1, s.setUiScale),
          size('Large', s.uiScale, 1.2, s.setUiScale),
        ]),
        _plain('Lyrics text size', locked ? 'Your server sets the lyrics look for everyone.' : 'How big the words are while you listen', [
          size('Small', s.lyricScale, 0.8, s.setLyricScale),
          size('Normal', s.lyricScale, 1, s.setLyricScale),
          size('Large', s.lyricScale, 1.3, s.setLyricScale),
        ], enabled: !locked),
        _plain('Less movement', 'Turn off sliding and fading', [motion('Auto', 'auto'), motion('On', 'on'), motion('Off', 'off')]),
      ]),
    ];
  }

  List<Widget> _lyrics(BuildContext context, Library lib, Settings s) => [
    SettingsGroup('', [
      if (lyricTranslator case final t?)
        ToggleRow(
          'Translate to English',
          s.lyricsTranslationEnabled && s.lyricsTranslateOn,
          (on) {
            // The Translate button in Now Playing, and Advanced's switch for
            // having it at all, which only ever needs turning on from here.
            if (on == s.lyricsTranslateOn) return t.setEnabled(true);
            if (on && !s.lyricsTranslationEnabled) t.setEnabled(true);
            t.toggle().ignore();
          },
          subtitle:
              'Adds English under Japanese, Korean, Chinese and Spanish lyrics${t.mozillaAvailable && t.apple == null ? '. Each language downloads once, about 35 to 70 MB.' : ''}',
        ),
      if (lib.local == null)
        ToggleRow(
          'Keep lyrics private',
          s.serverOnlyLyrics,
          (on) => setServerOnly(context, s, on),
          subtitle: 'Only ask your own server, never a lyrics website',
        ),
    ]),
  ];

  List<Widget> _downloads(Library lib, Settings s) => [
    SettingsGroup('', [
      ToggleRow(
        'Offline Mode',
        lib.offline,
        lib.setOfflineMode,
        subtitle: lib.offlineState.name == 'unreachable' ? 'On by itself: your server is not answering' : 'Use only what is downloaded',
      ),
      const DownloadsRow('Your downloads', 'See or remove what is saved here'),
      StorageLimitRow('Space for downloads', 'New downloads wait when this is full', s),
      if (lib.movieLibs.isNotEmpty || lib.showLibs.isNotEmpty) ...[
        ChoiceRow<String>(
          'Movie and episode size',
          subtitle: 'Smaller takes less space but looks less sharp',
          value: s.videoDownloadQuality,
          items: videoDownloadChoices,
          onChanged: s.setVideoDownloadQuality,
          width: 160,
        ),
        RemoveWatchedRow('Tidy up watched episodes', 'Remove a downloaded episode the day after you finish it', s),
      ],
    ]),
  ];

  List<Widget> _account(Settings s) => [
    AccountsGroup(
      plain: true,
      more: [ToggleRow('Show on Discord', s.discordRpc, s.setDiscordRpc, subtitle: 'Friends see what you are listening to')],
    ),
  ];

  List<Widget> _help(BuildContext context, Settings s) => [
    SettingsGroup('', [
      if (updateKind != null)
        SettingRow(
          'Updates',
          subtitle: 'Cascade checks once a day by itself',
          trailing: ReasonPill('Check now', () => maybeOfferUpdate(context, s, manual: true)),
        ),
      SettingRow(
        'Keyboard shortcuts',
        subtitle: 'Do things faster from the keyboard',
        trailing: Pill('Show', primary: false, onTap: () => showShortcuts(context)),
      ),
      ToggleRow('Tips', !s.tipsOff, (on) => s.setTipsOff(!on), subtitle: 'A short pointer the first time you meet something new'),
      if (canSwitchBack)
        SettingRow(
          'Go back to the older Cascade',
          subtitle: 'Your settings and sign-in go with you',
          trailing: ReasonPill('Switch back', () => showSwitchBackDialog(context)),
        ),
    ]),
  ];
}
