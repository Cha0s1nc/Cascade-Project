// Settings, stored under electron-store's key names so importing the
// desktop's config.json is a straight mapping. Each setter is the one path
// that changes its value, as on the desktop.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/core/offline_video.dart' show parseVideoQuality;
import 'package:cascade/core/jellyfin.dart' show appVersion;
import 'package:cascade/core/playback.dart';
import 'package:cascade/core/server_style.dart';
import 'package:cascade/core/spicy_lyrics.dart';

class Settings extends ChangeNotifier {
  Settings._(this._p);

  /// Loaded once at startup; tests use [Settings.memory].
  static Future<Settings> load() async {
    final p = await SharedPreferences.getInstance();
    // Decided once, before setup leaves its mark: a new install starts in
    // Simple, and anyone who used either app before stays in Advanced.
    if (!p.containsKey('settingsLayout')) {
      final used = const ['flutterWizardSeen', 'server', 'token', 'accounts', 'libraryMode'].any(p.containsKey);
      await p.setString('settingsLayout', used ? 'advanced' : 'simple');
    }
    return Settings._(p);
  }

  final SharedPreferences? _p;

  /// Defaults only, nothing saved: for tests and the demo.
  Settings.memory() : _p = null;

  /// Settings as a few plainly worded pages (ui/simple_settings.dart), or all
  /// of them. One per computer, and only what is shown: both write the same
  /// settings.
  late bool simpleLayout = _p?.getString('settingsLayout') == 'simple';
  void setSimpleLayout(bool on) {
    simpleLayout = on;
    _changed(_p?.setString('settingsLayout', on ? 'simple' : 'advanced'));
  }

  /// Waterfall goes through a relay of the person's own.
  bool get ownRelay => (_p?.getString('waterfallRelay') ?? '').isNotEmpty;

  // Crossfade: off on the desktop by default, 6 s when turned on (1-15).
  late bool crossfadeEnabled = _p?.getBool('crossfadeEnabled') ?? false;
  late int crossfadeSeconds = (_p?.getInt('crossfadeSeconds') ?? 6).clamp(1, 15);

  late int maxStreamingBitrate = _p?.getInt('maxStreamingBitrate') ?? defaultMaxBitrate;

  late bool normalizationEnabled = _p?.getBool('normalizationEnabled') ?? false;

  /// 'track' or 'album'.
  late String normalizationSource = _p?.getString('normalizationSource') == 'album' ? 'album' : 'track';

  late bool eqEnabled = _p?.getBool('eqEnabled') ?? false;
  late EqProfile eqMusic = _profile('eqMusic');
  late EqProfile eqVideo = _profile('eqVideo');

  /// mpv's name for the output device; 'auto' follows the system default.
  late String outputDeviceId = _p?.getString('outputDeviceId') ?? 'auto';

  late double volume = (_p?.getDouble('volume') ?? 0.7).clamp(0, 1);
  late String repeatMode = _p?.getString('repeatMode') ?? 'none';
  late bool shuffle = _p?.getBool('shuffle') ?? false;
  late bool autoMix = _p?.getBool('autoMixEnabled') ?? false;

  /// Show the server's Live TV channels as Radio (off, as on the desktop).
  late bool radioEnabled = _p?.getBool('radioEnabled') ?? false;

  /// Never tell the server what plays, for test runs against a real server
  /// (like the Swift app's -cascade.noReports). Also CASCADE_NO_REPORTS=1.
  late bool noReports = (_p?.getBool('noReports') ?? false) || Platform.environment['CASCADE_NO_REPORTS'] == '1';

  EqProfile _profile(String key) {
    try {
      return normalizeProfile(jsonDecode(_p?.getString(key) ?? 'null'));
    } catch (_) {
      return normalizeProfile(null);
    }
  }

  /// Called with the save in flight, which is never awaited.
  void _changed(Object? _) => notifyListeners();

  void setCrossfade({bool? enabled, int? seconds}) {
    if (enabled != null) _p?.setBool('crossfadeEnabled', crossfadeEnabled = enabled);
    if (seconds != null) _p?.setInt('crossfadeSeconds', crossfadeSeconds = seconds.clamp(1, 15));
    _changed(null);
  }

  /// The same for movies and episodes (core/video_stream.dart's steps).
  late int maxVideoBitrate = _p?.getInt('maxVideoBitrate') ?? defaultMaxBitrate;
  void setMaxVideoBitrate(int bitrate) => _changed(_p?.setInt('maxVideoBitrate', maxVideoBitrate = bitrate));

  void setMaxBitrate(int bitrate) => _changed(_p?.setInt('maxStreamingBitrate', maxStreamingBitrate = bitrate));

  void setNormalization({bool? enabled, String? source}) {
    if (enabled != null) _p?.setBool('normalizationEnabled', normalizationEnabled = enabled);
    if (source != null) _p?.setString('normalizationSource', normalizationSource = source == 'album' ? 'album' : 'track');
    _changed(null);
  }

  void setEqEnabled(bool on) => _changed(_p?.setBool('eqEnabled', eqEnabled = on));

  void setEqProfile(EqProfile p, {bool video = false}) {
    if (video) {
      eqVideo = p;
    } else {
      eqMusic = p;
    }
    _changed(_p?.setString(video ? 'eqVideo' : 'eqMusic', jsonEncode(profileJson(p))));
  }

  void setOutputDevice(String id) => _changed(_p?.setString('outputDeviceId', outputDeviceId = id));

  /// Saved quietly: these change constantly while playing.
  void remember({double? volume, String? repeatMode, bool? shuffle}) {
    if (volume != null) _p?.setDouble('volume', this.volume = volume);
    if (repeatMode != null) _p?.setString('repeatMode', this.repeatMode = repeatMode);
    if (shuffle != null) _p?.setBool('shuffle', this.shuffle = shuffle);
  }

  void setAutoMix(bool on) => _changed(_p?.setBool('autoMixEnabled', autoMix = on));

  void setRadioEnabled(bool on) => _changed(_p?.setBool('radioEnabled', radioEnabled = on));

  void setNoReports(bool on) => _changed(_p?.setBool('noReports', noReports = on));

  /// Updates include betas: on by default for a beta build, as in the desktop
  /// app, until chosen either way.
  late bool betaUpdates = _p?.getBool('betaUpdates') ?? appVersion.contains('-b');
  void setBetaUpdates(bool on) => _changed(_p?.setBool('betaUpdates', betaUpdates = on));

  /// When the updater last looked on its own, so it does at most once a day.
  DateTime get lastUpdateCheck => DateTime.fromMillisecondsSinceEpoch(_p?.getInt('lastUpdateCheck') ?? 0);
  void markUpdateCheck() => _p?.setInt('lastUpdateCheck', DateTime.now().millisecondsSinceEpoch);

  /// The lyrics source to use: 'auto' or one of lyricSources (desktop's key).
  late String lyricsSource = _p?.getString('lyricsForcedSource') ?? 'auto';
  void setLyricsSource(String v) => _changed(_p?.setString('lyricsForcedSource', lyricsSource = v));

  /// Lyrics from the Cascade Server plugin only (the desktop's serverOnlyMode).
  /// Switching it puts the source back on Best available, since the forced
  /// choices differ between the two.
  late bool serverOnlyLyrics = _p?.getBool('serverOnlyMode') ?? false;
  void setServerOnlyLyrics(bool on) {
    serverOnlyLyrics = on;
    lyricsSource = 'auto';
    _p?.setString('lyricsForcedSource', 'auto');
    _changed(_p?.setBool('serverOnlyMode', on));
  }

  /// Karaoke Mugen is asked for lyrics too (karaoke_mugen.dart). On unless
  /// turned off: its timing is free to use, with credit.
  late bool mugenLyrics = _p?.getBool('mugenLyrics') ?? true;
  void setMugenLyrics(bool on) {
    mugenLyrics = on;
    if (!on && lyricsSource == 'Karaoke Mugen') _p?.setString('lyricsForcedSource', lyricsSource = 'auto');
    _changed(_p?.setBool('mugenLyrics', on));
  }

  /// lrc.red is asked for lyrics too: off until turned on, since its lyrics
  /// appear to be Apple Music's (lyric_sources.dart lrcRedSource).
  late bool lrcRedLyrics = _p?.getBool('lrcRedLyrics') ?? false;
  void setLrcRedLyrics(bool on) {
    lrcRedLyrics = on;
    if (!on && lyricsSource == 'lrc.red') _p?.setString('lyricsForcedSource', lyricsSource = 'auto');
    _changed(_p?.setBool('lrcRedLyrics', on));
  }

  /// lrcmux is asked for lyrics too: off until turned on, since they are
  /// Deezer's (lrcmux.dart).
  late bool lrcmuxLyrics = _p?.getBool('lrcmuxLyrics') ?? false;
  void setLrcmuxLyrics(bool on) {
    lrcmuxLyrics = on;
    if (!on && lyricsSource == 'lrcmux') _p?.setString('lyricsForcedSource', lyricsSource = 'auto');
    _changed(_p?.setBool('lrcmuxLyrics', on));
  }

  /// Lyric translation exists at all (default on); off hides Translate and
  /// downloads nothing. Separate from [lyricsTranslateOn], whether
  /// translations are showing right now (default off).
  late bool lyricsTranslationEnabled = _p?.getBool('lyricsTranslationEnabled') ?? true;
  void setLyricsTranslationEnabled(bool on) {
    lyricsTranslationEnabled = on; // before _p?., which skips its arguments without a store
    _changed(_p?.setBool('lyricsTranslationEnabled', on));
  }

  late bool lyricsTranslateOn = _p?.getBool('lyricsTranslateOn') ?? false;
  void setLyricsTranslateOn(bool on) {
    lyricsTranslateOn = on;
    _changed(_p?.setBool('lyricsTranslateOn', on));
  }

  /// The language picked by hand for a sheet whose guess was wrong or missing,
  /// by [sheetMark] (core/lyric_translation.dart), the latest last.
  late final Map<String, String> _lyricLanguages = {
    for (final e in _p?.getStringList('lyricsLanguagePicked') ?? const <String>[])
      if (e.split('=') case [final mark, final lang]) mark: lang,
  };
  String? lyricLanguage(String mark) => _lyricLanguages[mark];
  void setLyricLanguage(String mark, String? lang) {
    _lyricLanguages.remove(mark);
    if (lang != null) _lyricLanguages[mark] = lang;
    while (_lyricLanguages.length > 300) {
      _lyricLanguages.remove(_lyricLanguages.keys.first);
    }
    _changed(_p?.setStringList('lyricsLanguagePicked', [for (final e in _lyricLanguages.entries) '${e.key}=${e.value}']));
  }

  /// Apple Translation on a Mac that has it (default on), and the languages
  /// the person chose Cascade's model for instead of installing them in macOS.
  late bool appleTranslationEnabled = _p?.getBool('appleTranslationEnabled') ?? true;
  void setAppleTranslationEnabled(bool on) {
    appleTranslationEnabled = on;
    _changed(_p?.setBool('appleTranslationEnabled', on));
  }

  late Set<String> appleMozillaChosen = {...?_p?.getStringList('appleTranslationMozillaChosen')};
  void setAppleMozillaChosen(Set<String> keys) {
    appleMozillaChosen = {...keys};
    _changed(_p?.setStringList('appleTranslationMozillaChosen', [...keys]));
  }

  /// Discord Rich Presence (desktop's discordRpcEnabled), off by default as there.
  late bool discordRpc = _p?.getBool('discordRpcEnabled') ?? false;
  void setDiscordRpc(bool on) => _changed(_p?.setBool('discordRpcEnabled', discordRpc = on));

  /// The control server for Cha0s Stream and Cha0s Control
  /// (platform/stream_control.dart). Off by default, also after switching from
  /// the desktop app, where it always runs.
  late bool streamControl = _p?.getBool('streamControl') ?? false;
  void setStreamControl(bool on) {
    _p?.setBool('streamSignIn', streamSignIn);
    _changed(_p?.setBool('streamControl', streamControl = on));
  }

  /// Whether that server also hands out the Jellyfin sign-in, which only Cha0s
  /// Stream's song requests need. It used to come with the server, so it stays
  /// on for whoever had that on before this switch existed.
  late bool streamSignIn = _p?.getBool('streamSignIn') ?? streamControl;
  void setStreamSignIn(bool on) => _changed(_p?.setBool('streamSignIn', streamSignIn = on));

  /// Movies and episodes downloaded as they are, or capped (the desktop's
  /// keys; core/offline_video.dart's videoQualities).
  late String videoDownloadQuality = parseVideoQuality(_p?.getString('videoDownloadQuality'));
  void setVideoDownloadQuality(String q) => _changed(_p?.setString('videoDownloadQuality', videoDownloadQuality = parseVideoQuality(q)));

  /// Downloaded episodes go a day after they were watched.
  late bool removeWatchedEpisodes = _p?.getBool('removeWatchedEpisodes') ?? false;
  void setRemoveWatchedEpisodes(bool on) => _changed(_p?.setBool('removeWatchedEpisodes', removeWatchedEpisodes = on));

  /// The storage limit for downloads in GB, 0 for none (the desktop's key and
  /// its choices).
  static const downloadLimits = [0, 5, 10, 25, 50, 100, 250, 500];
  late int downloadLimitGB = (_p?.getInt('downloadLimitGB') ?? 0).clamp(0, 1 << 20);
  void setDownloadLimitGB(int gb) => _changed(_p?.setInt('downloadLimitGB', downloadLimitGB = gb));

  /// Skip intros and credits by themselves (media segments).
  late bool autoSkipSegments = _p?.getBool('autoSkipSegments') ?? false;
  void setAutoSkipSegments(bool on) => _changed(_p?.setBool('autoSkipSegments', autoSkipSegments = on));

  /// How late sound reaches this person on each output device (seconds),
  /// beyond what mpv knows, from tap calibration. Lyrics subtract it.
  late Map<String, double> audioDelays = () {
    try {
      final m = jsonDecode(_p?.getString('audioDelayByDevice') ?? '{}');
      return {
        for (final MapEntry(:key, :value) in (m as Map).entries)
          if (value is num && value.abs() <= 1) '$key': value.toDouble(),
      };
    } catch (_) {
      return <String, double>{};
    }
  }();

  /// The delay for the output device in use now.
  double get audioDelay => audioDelays[outputDeviceId] ?? 0;

  /// Keep [seconds] for the device in use, or forget it with null.
  void setAudioDelay(double? seconds) {
    seconds == null ? audioDelays.remove(outputDeviceId) : audioDelays[outputDeviceId] = seconds;
    _changed(_p?.setString('audioDelayByDevice', jsonEncode(audioDelays)));
  }

  /// The lyric style knobs this person changed (the desktop's lyricStyle:
  /// only changes are stored; defaults come from tuning-defaults.json).
  late Map<String, double> lyricStyle = () {
    try {
      final m = jsonDecode(_p?.getString('lyricStyle') ?? '{}');
      return {
        for (final MapEntry(:key, :value) in (m as Map).entries)
          if (value is num) '$key': value.toDouble(),
      };
    } catch (_) {
      return <String, double>{};
    }
  }();

  /// A look the server's admin set (core/server_style.dart), layered over
  /// this person's own when read and never saved into it. Not stored: it
  /// comes from the server at each sign-in.
  ServerStyle serverStyle = serverStyleOff;
  void setServerStyle(ServerStyle v) {
    serverStyle = v;
    notifyListeners();
  }

  /// The lyric knob changes to draw with: this person's, with a server look
  /// under or over them.
  Map<String, double> get shownLyricStyle => layeredLyricChanges(lyricStyle, serverStyle);

  /// The lyrics text size to draw with, the same way.
  double get shownLyricScale => switch (serverStylePart(serverStyle, 'lyrics')) {
    'force' => serverStyle.preset!.lyrics!.lyricScale,
    'fill' when !(_p?.containsKey('lyricScale') ?? false) => serverStyle.preset!.lyrics!.lyricScale,
    _ => lyricScale,
  };

  void setLyricStyle(Map<String, double> changes) {
    lyricStyle = changes;
    _changed(_p?.setString('lyricStyle', jsonEncode(changes)));
  }

  // The Style menu ---------------------------------------------------------

  double _num(String k, double d, double lo, double hi) => (_p?.getDouble(k) ?? d).clamp(lo, hi);

  /// How page buttons open their labels: 'overlay' (over their neighbors,
  /// Electron's default), 'push' (the row makes room) or 'labeled' (always).
  late String buttonStyle = switch (_p?.getString('buttonStyle')) {
    'push' => 'push',
    'labeled' => 'labeled',
    _ => 'overlay',
  };
  void setButtonStyle(String v) => _changed(_p?.setString('buttonStyle', buttonStyle = v));

  /// The desktop sidebar: 'expanded', 'hover' (a rail that slides out under
  /// the mouse, as the Electron app's) or 'rail' (icons only).
  late String sidebarMode = switch (_p?.getString('sidebarMode')) {
    'hover' => 'hover',
    'rail' => 'rail',
    _ => 'expanded',
  };
  void setSidebarMode(String v) => _changed(_p?.setString('sidebarMode', sidebarMode = v));

  /// The last searches that found something, newest first (at most 8).
  late List<String> recentSearches = _p?.getStringList('recentSearches') ?? [];
  void addRecentSearch(String q) {
    final t = q.trim();
    if (t.isEmpty) return;
    recentSearches = [t, ...recentSearches.where((x) => x.toLowerCase() != t.toLowerCase())].take(8).toList();
    _changed(_p?.setStringList('recentSearches', recentSearches));
  }

  /// Per-song lyrics fixes, this account's (core/spicy_lyrics.dart SpicyOverride).
  late Map<String, SpicyOverride> spicyOverrides = parseSpicyOverrides(_p?.getString('spicyOverrides'));
  void setSpicyOverride(String itemId, {String? spicyId, int offsetMs = 0, LyricPick? pick}) {
    spicyOverrides = withSpicyOverride(spicyOverrides, itemId, spicyId: spicyId, offsetMs: offsetMs, pick: pick);
    _changed(_p?.setString('spicyOverrides', encodeSpicyOverrides(spicyOverrides)));
  }

  void clearRecentSearches() => _changed(_p?.setStringList('recentSearches', recentSearches = []));

  /// After switching accounts (core/accounts.dart): the account's own settings
  /// that are held here are read again. The rest are read from the store each time.
  void reloadAccount() {
    recentSearches = _p?.getStringList('recentSearches') ?? [];
    spicyOverrides = parseSpicyOverrides(_p?.getString('spicyOverrides'));
    notifyListeners();
  }

  /// 'dark', 'light', or 'system' (follow the system's own setting).
  late String themeMode = switch (_p?.getString('themeMode')) {
    'light' => 'light',
    'system' => 'system',
    _ => 'dark',
  };
  void setThemeMode(String v) => _changed(_p?.setString('themeMode', themeMode = v));

  /// The interface font as the desktop stores it (`uiFont`, JSON text): one
  /// of core/font.dart's preset ids, and a family name for 'custom'.
  /// Electron's `tips`, {off, seen}: one-time pointers at a feature (ui/tips.dart).
  late bool tipsOff = _tipsJson()['off'] == true;
  late final Set<String> _tipsSeen = {...(_tipsJson()['seen'] is List ? (_tipsJson()['seen'] as List).whereType<String>() : const <String>[])};
  Map _tipsJson() {
    try {
      final m = jsonDecode(_p?.getString('tips') ?? 'null');
      if (m is Map) return m;
    } catch (_) {}
    return const {};
  }

  void _saveTips() => _changed(
    _p?.setString(
      'tips',
      jsonEncode({
        'off': tipsOff,
        'seen': [..._tipsSeen],
      }),
    ),
  );
  bool tipSeen(String key) => _tipsSeen.contains(key);

  /// The feature was used, so its tip has nothing left to teach.
  void markTipSeen(String key) {
    if (_tipsSeen.add(key)) _saveTips();
  }

  void setTipsOff(bool off) {
    tipsOff = off;
    _saveTips();
  }

  /// Settings, About, "Show tips again": every tip, seen ones too.
  void resetTips() {
    tipsOff = false;
    _tipsSeen.clear();
    _saveTips();
  }

  /// Electron's `toasts`, {off, advanced}: off hides confirmations ("Added to
  /// playlist"); errors and messages with an Undo still show. advanced is kept
  /// for the desktop: this app has no background messages to add.
  late Map _toasts = () {
    try {
      final m = jsonDecode(_p?.getString('toasts') ?? 'null');
      if (m is Map) return m;
    } catch (_) {}
    return const {};
  }();
  bool get messagesOff => _toasts['off'] == true;
  void setMessagesOff(bool off) {
    _toasts = {..._toasts, 'off': off, 'advanced': _toasts['advanced'] == true};
    _changed(_p?.setString('toasts', jsonEncode(_toasts)));
  }

  late ({String preset, String custom}) uiFont = () {
    try {
      final m = jsonDecode(_p?.getString('uiFont') ?? 'null');
      if (m is Map) return (preset: m['preset'] is String ? m['preset'] as String : 'system', custom: m['custom'] is String ? m['custom'] as String : '');
    } catch (_) {}
    return (preset: 'system', custom: '');
  }();
  void setUiFont(String preset, String custom) {
    uiFont = (preset: preset, custom: custom);
    _changed(_p?.setString('uiFont', jsonEncode({'preset': preset, 'custom': custom})));
  }

  /// Motion kept to fades: 'auto' follows the system's reduce motion
  /// setting, 'on' always, 'off' never.
  late String reduceMotion = switch (_p?.getString('reduceMotion')) {
    'on' => 'on',
    'off' => 'off',
    _ => 'auto',
  };
  void setReduceMotion(String v) => _changed(_p?.setString('reduceMotion', reduceMotion = v));

  /// The whole interface's size, 0.8 to 1.5 (Ctrl + and - too).
  late double uiScale = _num('uiScale', 1, 0.8, 1.5);
  void setUiScale(double v) => _changed(_p?.setDouble('uiScale', uiScale = (v * 20).round() / 20));

  /// Lyric text size and plain (untimed) lyrics size (npTuning on the desktop).
  late double lyricScale = _num('lyricScale', 1, 0.8, 1.4);
  void setLyricScale(double v) => _changed(_p?.setDouble('lyricScale', lyricScale = v));
  late double plainLyricScale = _num('plainLyricScale', 0.55, 0.3, 1.4);
  void setPlainLyricScale(double v) => _changed(_p?.setDouble('plainLyricScale', plainLyricScale = v));

  /// How dark the cover behind Now Playing is (0 to 1).
  late double bgDim = _num('bgDim', 0.62, 0, 1);
  void setBgDim(double v) => _changed(_p?.setDouble('bgDim', bgDim = v));

  /// The cover's change between songs: 'swipe' (flicked off to the side),
  /// 'fade', 'push', 'vinyl' (records out of their sleeves) or 'none'; how
  /// long it takes.
  late String coverAnim = switch (_p?.getString('coverAnim')) {
    'fade' => 'fade',
    'swipe' => 'swipe',
    'push' => 'push',
    'none' => 'none',
    _ => 'vinyl',
  };
  void setCoverAnim(String v) => _changed(_p?.setString('coverAnim', coverAnim = v));
  late double coverAnimSeconds = _num('coverAnimSeconds', 0.46, 0.2, 2);
  void setCoverAnimSeconds(double v) => _changed(_p?.setDouble('coverAnimSeconds', coverAnimSeconds = v));

  /// The Vinyl record scratches as it is stopped and started.
  late bool recordScratch = _p?.getBool('recordScratch') ?? true;
  void setRecordScratch(bool on) => _changed(_p?.setBool('recordScratch', recordScratch = on));

  /// Background colors fade between songs, over this long on a skip.
  late bool colorFade = _p?.getBool('colorFade') ?? true;
  void setColorFade(bool on) => _changed(_p?.setBool('colorFade', colorFade = on));
  late double colorFadeSeconds = _num('colorFadeSeconds', 0.7, 0.2, 2);
  void setColorFadeSeconds(double v) => _changed(_p?.setDouble('colorFadeSeconds', colorFadeSeconds = v));

  /// Computers: what a window narrower than 900 px shows, 'compact' (the desktop
  /// layout, slimmed, the default) or 'phone' (the phone layout).
  late String narrowLayout = _p?.getString('narrowLayout') == 'phone' ? 'phone' : 'compact';
  void setNarrowLayout(String v) => _changed(_p?.setString('narrowLayout', narrowLayout = v));

  /// Compact mode: the open card ('lyrics', 'queue' or 'library'), whether it
  /// stays above other windows, and whether making the window small offers it.
  late String compactCard = switch (_p?.getString('compactCard')) {
    'queue' => 'queue',
    'library' => 'library',
    _ => 'lyrics',
  };
  void setCompactCard(String v) => _changed(_p?.setString('compactCard', compactCard = v));
  late bool compactPinned = _p?.getBool('compactPinned') ?? false;
  void setCompactPinned(bool on) => _changed(_p?.setBool('compactPinned', compactPinned = on));
  late bool compactPrompt = _p?.getBool('compactPrompt') ?? true;
  void setCompactPrompt(bool on) => _changed(_p?.setBool('compactPrompt', compactPrompt = on));

  /// Personality v1: the queue's next songs stepped behind the art.
  late bool showArtStack = _p?.getBool('showArtStack') ?? true;
  void setShowArtStack(bool on) => _changed(_p?.setBool('showArtStack', showArtStack = on));

  /// Now Playing layout on desktop: 'under' (controls under the art) or
  /// 'focus'. Same key in every app. The desktop's 'bar' (player bar stays)
  /// is not offered here and reads as 'under', left as stored until the
  /// person picks a layout, so the desktop app keeps its own choice.
  late String nowPlayingLayout = switch (_p?.getString('nowPlayingLayout')) {
    'focus' => 'focus',
    _ => 'under',
  };
  void setNowPlayingLayout(String v) => _changed(_p?.setString('nowPlayingLayout', nowPlayingLayout = v));

  /// Where the saved queue came from, for Home's "Previously queued" card.
  String? get lastQueueSource => _p?.getString('lastQueueSource');
  void saveLastQueueSource(String? s) => s == null ? _p?.remove('lastQueueSource') : _p?.setString('lastQueueSource', s);

  /// Local mode keeps its queue apart (the desktop's localLastQueue), so a
  /// server's song ids never meet a folder's.
  bool localQueue = false;
  String get _queueKey => localQueue ? 'localLastQueue' : 'lastQueue';

  /// The last queue, as the desktop stores it (a JSON string under 'lastQueue').
  Object? get lastQueue {
    try {
      return jsonDecode(_p?.getString(_queueKey) ?? 'null');
    } catch (_) {
      return null;
    }
  }

  void saveLastQueue(Map<String, Object>? q) => q == null ? _p?.remove(_queueKey) : _p?.setString(_queueKey, jsonEncode(q));
}
