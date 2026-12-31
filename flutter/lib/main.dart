// Cascade in Flutter: the redesigned Home for Windows, Linux and Android.
// One codebase; the window width picks the layout. Signed in, Home is the
// server's and songs really play; signed out, there is a demo.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cascade/ui/compact_mode.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/desktop.dart';
import 'package:cascade/ui/first_run.dart';
import 'package:cascade/ui/whats_new.dart';
import 'package:cascade/core/accounts.dart';
import 'package:cascade/core/benchmark.dart';
import 'package:cascade/core/connection_headers.dart';
import 'package:cascade/core/data_move.dart';
import 'package:cascade/core/electron_handover.dart';
import 'package:cascade/core/offline_lyrics.dart';
import 'package:cascade/core/spicy_lyrics.dart';
import 'package:cascade/core/font.dart';
import 'package:cascade/core/lyric_style.dart';
import 'package:cascade/core/server_style.dart';
import 'package:cascade/core/tuning_defaults.dart';
import 'package:cascade/core/profile.dart';
import 'package:cascade/core/log.dart';
import 'package:cascade/core/downloads.dart';
import 'package:cascade/core/jellyfin.dart';
import 'package:cascade/core/library.dart';
import 'package:cascade/core/list_cache.dart';
import 'package:cascade/core/local_library.dart';
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/translation_cache.dart';
import 'package:cascade/core/translation_models.dart';
import 'package:cascade/core/updater.dart';
import 'package:cascade/platform/discord.dart';
import 'package:cascade/platform/stream_control.dart';
import 'package:cascade/platform/media_controls.dart';
import 'package:cascade/platform/remote.dart';
import 'package:cascade/platform/waterfall.dart';
import 'package:cascade/platform/url_actions.dart';
import 'package:cascade/ui/panels.dart';
import 'package:cascade/ui/phone.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/engine/translator.dart';
import 'package:cascade/ui/sign_in.dart';
import 'package:cascade/ui/update_dialog.dart';
import 'package:cascade/ui/lyrics_view.dart';
import 'package:cascade/ui/pages/browse.dart' show videoPlayer;
import 'package:cascade/ui/title_bar.dart';
import 'package:cascade/ui/video_player.dart';
import 'package:cascade/ui/widgets.dart';
import 'package:cascade/ui/scopes.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before anything reads settings: the Linux app id's old folder moves over.
  try {
    final here = await getApplicationSupportDirectory();
    final old = oldLinuxDataDir(here);
    if (old != null && await moveAppData(old, here)) log('moved app data from ${old.path}');
  } catch (e) {
    log('app data move failed: $e');
  }
  await applyProfile();
  _benchmarkLaunch = benchmarkArgs(args) != null;
  cleanUpAfterUpdate();
  await loadConnectionHeaders();
  // Before the saved sign-in is read: a switch from the classic app brings one.
  // Not into a test profile, which would use up the real switch's marker.
  if (profile == null) await runElectronHandover();
  MediaKit.ensureInitialized();
  await setUpWindow();
  await loadTuning();
  videoPlayer = openVideoPlayer;
  final player = Player(settings: await Settings.load());
  await attachMediaControls(player);
  // Links like fallwater-cascade://next, from this launch's arguments or the system.
  UrlActions.start(player, args).ignore();
  // After the handover, which may bring a sign-in: it becomes the first account.
  final accounts = Accounts(TokenStore());
  if (handoverSpicyKey case final k? when await accounts.tokens.read(spicyKeySlot) == null) await accounts.tokens.write(spicyKeySlot, k);
  final session = await accounts.load();
  final downloads = Downloads()..folder = accounts.active?.downloads ?? 'downloads';
  await downloads.load();
  final support = (await appDataDir()).path;
  keepProblems(File('$support/problems.log'));
  final cacheDir = Directory('$support/cache');
  final models = TranslationModels(
    Directory('$support/translation-models'),
    TranslationManifest.parse(await rootBundle.loadString('assets/translation-models.json')),
  );
  final bergamot = Bergamot(models);
  lyricTranslator = LyricTranslator(
    settings: player.settings,
    models: models,
    cache: TranslationCache(File('$support/translation-cache.json')),
    mozilla: bergamot,
    apple: Platform.isMacOS ? AppleTranslation() : null,
    libraryLoads: () => bergamot.available,
  )..refreshApple().ignore();
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) DiscordPresence(player, player.settings);
  // Local mode, as last left: the folders instead of the saved sign-in.
  final prefs = await SharedPreferences.getInstance();
  final localRoots = prefs.getString('libraryMode') == 'local' ? prefs.getStringList('localLibraryRoots') : null;
  runApp(CascadeApp(player: player, session: session, accounts: accounts, downloads: downloads, cacheDir: cacheDir, localRoots: localRoots));
  if (benchmarkArgs(args) case final bench?) _autoBenchmark(player, bench);
}

/// Started with --benchmark: no update offer over the run.
bool _benchmarkLaunch = false;

/// Started with --benchmark (core/benchmark.dart): once signed in, run it,
/// write the report, say where and quit (exit code 1 for a run that failed).
Future<void> _autoBenchmark(Player player, BenchmarkArgs a) async {
  Map<String, Object?> report;
  try {
    log('benchmark: waiting for the sign-in');
    for (var i = 0; i < 120 && player.jf?.token == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    report = await runBenchmark(player, track: a.track, settle: a.settle, seconds: a.seconds);
  } catch (e) {
    report = {'app': 'flutter', 'version': appVersion, 'error': '$e'};
  }
  final path = await saveBenchmark(report, out: a.out);
  stdout.writeln('benchmark: $path');
  exit(report.containsKey('error') ? 1 : 0);
}

class CascadeApp extends StatefulWidget {
  /// [session] is a saved sign-in; [demo] starts in the demo instead.
  const CascadeApp({super.key, required this.player, this.session, this.accounts, this.demo = false, this.downloads, this.cacheDir, this.localRoots});
  final Player player;

  /// The saved accounts; null in tests: an in-memory one is made.
  final Accounts? accounts;

  /// Null in tests: a throwaway one is made.
  final Downloads? downloads;

  /// Where the big library lists are kept between launches (null in tests).
  final Directory? cacheDir;

  /// Local mode's folders when the app was left in it (libraryMode 'local').
  final List<String>? localRoots;
  final Jellyfin? session;
  final bool demo;

  @override
  State<CascadeApp> createState() => _CascadeAppState();
}

class _CascadeAppState extends State<CascadeApp> with WidgetsBindingObserver {
  final _library = Library();
  late final _downloads = widget.downloads ?? Downloads();
  late final _accounts = widget.accounts ?? Accounts(TokenStore.memory());
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _navigator = GlobalKey<NavigatorState>();
  RemoteSocket? _remote;
  Timer? _hourly;

  /// Downloads left from last time or from before the server went away go on,
  /// then new episodes of followed shows (both online only), and watched ones
  /// removed.
  late final _lyricsFill = OfflineLyricsFill(_downloads);

  /// Lyrics for downloaded songs without any, once the songs are in.
  void _fillLyrics() {
    final j = _library.jf, f = _library.lyrics, s = widget.player.settings;
    if (j == null || f == null || _library.offline || _library.local != null || _library.demo) return;
    f.serverOnly = s.serverOnlyLyrics;
    f.mugen = s.mugenLyrics;
    f.lrcRed = s.lrcRedLyrics;
    f.lrcmux = s.lrcmuxLyrics;
    _lyricsFill
        .run(
          (song) => f.fetch(song, pin: s.spicyOverrides[song.id]?.spicyId, pick: s.spicyOverrides[song.id]?.pick),
          song: j.song,
          offline: () => j.offline != null || _library.jf != j,
          unsure: (id) => f.retryIn(id) != null,
        )
        .ignore();
  }

  void _videoChores() {
    final j = _library.jf;
    if (j != null && !_library.offline && _library.local == null && !_library.demo) {
      _downloads.resume(j);
      _downloads.syncFollowed(j).ignore();
    }
    _downloads.sweepWatched().ignore();
  }

  /// Other apps can control this one while signed in.
  void _remoteFollows() {
    final j = _library.jf;
    if (waterfall.jf != j) {
      if (waterfall.active) waterfall.leave();
      waterfall.jf = j;
    }
    // Not while offline: no requests to the server at all.
    if (j?.token != null && !_library.demo && !_library.offline) {
      if (_remote?.jf == j) return;
      _remote?.close();
      _remote = RemoteSocket(
        j!,
        widget.player,
        ownership: () => waterfall.ownership,
        onMessage: (m) => _messenger.currentState?.showSnackBar(
          SnackBar(
            content: Text(m.header.isEmpty ? m.text : '${m.header}: ${m.text}', style: ts(13)),
            backgroundColor: K.surface,
            behavior: SnackBarBehavior.floating,
            width: 420,
            duration: Duration(milliseconds: m.timeoutMs ?? 6000),
          ),
        ),
      )..start();
    } else {
      _remote?.close();
      _remote = null;
    }
  }

  /// The theme: the Style menu's Mode, or the system's for System, and its
  /// font. A change swaps them and rebuilds everything in place.
  void _applyTheme({bool rebuild = true}) {
    final s = widget.player.settings;
    final mode = s.themeMode;
    final light = mode == 'light' || (mode == 'system' && WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.light);
    final palette = light ? lightPalette : darkPalette;
    final font = resolveUiFont(s.uiFont.preset, s.uiFont.custom);
    if (identical(palette, K.current) && font == appFont) return;
    K.current = palette;
    appFont = font;
    if (rebuild) rebuildAll();
  }

  @override
  void didChangePlatformBrightness() => _applyTheme();

  void _applyWindow() => applyMinimumSize(widget.player.settings);

  /// The server's look (core/server_style.dart), read against the desktop's
  /// lyric defaults as the desktop reads it, into the settings that draw.
  Object? _serverStyleSeen;
  void _serverStyleFollows() {
    final raw = _library.serverStyleRaw, json = tuningJson;
    if (identical(raw, _serverStyleSeen) || json == null) return;
    _serverStyleSeen = raw;
    widget.player.settings.setServerStyle(parseServerStyle(raw, LyricStyleTuning(TuningDefaults(json, platform: 'desktop'))));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _applyTheme(rebuild: false);
    widget.player.settings.addListener(_applyTheme);
    // The window's narrowest: compact or the phone layout, at the interface size.
    widget.player.settings.addListener(_applyWindow);
    _applyWindow();
    // The queue comes back once the library has loaded, so a server that was
    // down at launch still gets it back when it answers.
    _library
      ..downloads = _downloads
      ..accounts = _accounts
      ..signedInWith = _signedInWith
      ..startLocal = _startLocal
      ..stopLocal = _stopLocal
      ..switchTo = _switchTo
      ..signOutActive = _signOutActive;
    if (widget.cacheDir != null) _library.disk = ListCache(widget.cacheDir!);
    // With the cache folder: only the real app, never a test.
    if (widget.cacheDir != null && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      streamControl = StreamControl(
        widget.player,
        widget.player.settings,
        session: () => _library.demo || _library.local != null ? null : _library.jf,
        likes: _library,
      );
    }
    final artId = RegExp(r'/Items/([A-Za-z0-9]+)/Images/Primary');
    localArt = (url) {
      final id = artId.firstMatch(url)?.group(1) ?? '';
      return _library.local?.artOf(id) ?? _downloads.artOf(id);
    };
    widget.player.localFile = (s) => _library.local?.fileOf(s.id) ?? _downloads.fileOf(s.id);
    _downloads
      ..videoQuality = (() => widget.player.settings.videoDownloadQuality)
      ..onIdle = _fillLyrics
      ..removeWatched = (() => widget.player.settings.removeWatchedEpisodes)
      ..limitBytes = (() => widget.player.settings.downloadLimitGB > 0 ? widget.player.settings.downloadLimitGB * (1 << 30) : null);
    // Followed shows' new episodes and the watched-episode sweep: once the
    // library loads (below) and hourly.
    _hourly = Timer.periodic(const Duration(hours: 1), (_) => _videoChores());
    widget.player.onStart = (s) => _library.offlinePlay(s.id);
    _library.onLoaded = () {
      widget.player.restore();
      _videoChores();
      final c = _navigator.currentContext;
      if (c != null && handoverResult != null) {
        toast(c, handoverResult!, always: true);
        handoverResult = null;
      }
      // What's New and the update offer (at most once a day, not in a
      // --benchmark run) wait for the first-run wizard to close rather than
      // sitting on top of it, one after the other.
      if (c != null) {
        maybeShowFirstRun(c, _library, widget.player.settings).then((shown) async {
          if (c.mounted && !_benchmarkLaunch) await maybeShowWhatsNew(c, _library, wizardShown: shown);
          if (c.mounted && !_library.demo && !_benchmarkLaunch) maybeOfferUpdate(c, widget.player.settings);
        });
      }
    };
    // Likes go through the library, so they reach the server.
    widget.player.likedOf = (s) => _library.isFavorite(s.id, s.favorite);
    widget.player.onToggleLike = (s) {
      if (s.id.isNotEmpty && !_library.demo) _library.toggleFavorite(s.id, s.favorite);
    };
    waterfall = Waterfall(widget.player)
      ..onNotice = (t) => _messenger.currentState?.showSnackBar(
        SnackBar(
          content: Text(t, style: ts(13)),
          backgroundColor: K.surface,
          behavior: SnackBarBehavior.floating,
          width: 420,
        ),
      );
    _library.addListener(_remoteFollows);
    _library.addListener(_serverStyleFollows);
    final s = widget.session;
    if (widget.localRoots case final roots?) {
      _startLocal(roots);
    } else if (s != null) {
      widget.player.jf = s;
      _library.use(s);
    } else if (widget.demo) {
      _library.useDemo();
    }
  }

  // Accounts (core/accounts.dart) ------------------------------------------------

  /// A sign-in that worked: the sign-in screen, or Add account in Settings.
  Future<void> _signedInWith(Jellyfin jf) async {
    await _leave();
    final a = await _accounts.add(jf);
    await _enter(a, jf);
  }

  Future<void> _switchTo(Account a) async {
    if (a.id == _accounts.activeId && _library.signedIn) return;
    await _leave();
    final jf = await _accounts.activate(a);
    await _enter(a, jf);
  }

  /// Signs the active account out (on the server too) and lands on the next
  /// signed-in one, or the sign-in screen. The account stays in the list.
  Future<void> _signOutActive() async {
    final a = _accounts.active;
    await widget.player.stop();
    await _library.signOut();
    if (a == null) return;
    await _accounts.signOut(a);
    if (_accounts.nextAfter(a) case final next?) await _switchTo(next);
  }

  /// Local mode on [roots] (User Story 7): the folders become the library,
  /// with no server, until switched back.
  Future<void> _startLocal(List<String> roots) async {
    await _leave();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('libraryMode', 'local');
    await prefs.setStringList('localLibraryRoots', roots);
    widget.player.settings.localQueue = true;
    final l = LocalLibrary();
    await l.start(roots);
    await _library.useLocal(l);
    widget.player.jf = _library.jf;
  }

  /// Back to Jellyfin: nothing of Local mode stays in the session, and the
  /// active account comes back, or the sign-in screen.
  Future<void> _stopLocal() async {
    await _leave();
    widget.player.jf = null;
    if (_accounts.active case final a?) await _enter(a, await _accounts.activate(a));
  }

  /// Before the account settings are swapped: playback stops (so nothing
  /// saves the old queue under the new account) and the old library goes.
  Future<void> _leave() async {
    await widget.player.stop();
    // Leaving Local mode for an account: the next launch opens the account.
    if (_library.local != null) {
      await (await SharedPreferences.getInstance()).setString('libraryMode', 'jellyfin');
      widget.player.settings.localQueue = false;
      await _library.leaveLocal();
    }
    _library.forget();
  }

  /// [a] is active: its settings, its downloads, then its session, or the
  /// sign-in screen when it has none.
  Future<void> _enter(Account a, Jellyfin? jf) async {
    widget.player.settings.reloadAccount();
    await loadConnectionHeaders();
    await _downloads.useFolder(a.downloads, jf);
    if (jf == null) {
      _library.jf = null;
      _library.forget();
      return;
    }
    widget.player.jf = jf;
    await _library.use(jf);
  }

  /// Back in the app with the server still unreachable: try now, not later.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _library.error != null) _library.refresh();
  }

  @override
  void dispose() {
    widget.player.settings.removeListener(_applyTheme);
    widget.player.settings.removeListener(_applyWindow);
    WidgetsBinding.instance.removeObserver(this);
    _hourly?.cancel();
    _remote?.close();
    widget.player.dispose();
    _library.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Cascade',
    scaffoldMessengerKey: _messenger,
    navigatorKey: _navigator,
    debugShowCheckedModeBanner: false,
    // The interface size (the Style menu, or Ctrl/Cmd +, - and 0) scales the
    // whole app, dialogs and menus too; not Compact mode, whose sizes are its own.
    builder: (context, child) => ListenableBuilder(
      listenable: Listenable.merge([widget.player.settings, compactMode]),
      builder: (context, _) {
        final s = widget.player.settings;
        void by(double d) => s.setUiScale((s.uiScale + d).clamp(0.8, 1.5));
        return CallbackShortcuts(
          bindings: {
            for (final mod in [(control: true, meta: false), (control: false, meta: true)]) ...{
              SingleActivator(LogicalKeyboardKey.equal, control: mod.control, meta: mod.meta): () => by(0.1),
              SingleActivator(LogicalKeyboardKey.equal, control: mod.control, meta: mod.meta, shift: true): () => by(0.1),
              SingleActivator(LogicalKeyboardKey.numpadAdd, control: mod.control, meta: mod.meta): () => by(0.1),
              SingleActivator(LogicalKeyboardKey.minus, control: mod.control, meta: mod.meta): () => by(-0.1),
              SingleActivator(LogicalKeyboardKey.numpadSubtract, control: mod.control, meta: mod.meta): () => by(-0.1),
              SingleActivator(LogicalKeyboardKey.digit0, control: mod.control, meta: mod.meta): () => s.setUiScale(1),
            },
            // ? lists the shortcuts, unless it is being typed into a field. By
            // the character, not Shift and /: Linux sends the key as ?, and
            // other keyboard layouts put it elsewhere.
            const NotTyping(CharacterActivator('?')): () {
              if (_navigator.currentContext case final nav?) showShortcuts(nav);
            },
          },
          child: RoundedWindow(
            child: UiScale(
              scale: compactMode.value ? 1 : s.uiScale,
              // Over the navigator, not inside the home page: dialogs and
              // pushed pages (audio calibration, Add an account) sit above
              // the home page and could not reach these, which was a red
              // "Null check operator" screen.
              child: DownloadsScope(
                downloads: _downloads,
                child: LibraryScope(
                  library: _library,
                  child: PlayerScope(
                    player: widget.player,
                    child: SongAnnouncer(player: widget.player, child: child!),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
    theme: ThemeData(
      brightness: K.dark ? Brightness.dark : Brightness.light,
      fontFamily: appFont?.family ?? 'Inter',
      fontFamilyFallback: appFont?.fallback,
      // Desktop feedback is a hover tint, not Android's ink ripple.
      splashFactory: NoSplash.splashFactory,
      popupMenuTheme: PopupMenuThemeData(
        color: K.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: K.line),
        ),
        textStyle: ts(13),
      ),
      dialogTheme: DialogThemeData(backgroundColor: K.panel, surfaceTintColor: Colors.transparent),
      snackBarTheme: SnackBarThemeData(backgroundColor: K.surface),
      textSelectionTheme: TextSelectionThemeData(cursorColor: K.accent, selectionColor: K.accentTint),
      colorScheme: ColorScheme.fromSeed(seedColor: K.accent, brightness: K.dark ? Brightness.dark : Brightness.light).copyWith(primary: K.accent),
      scaffoldBackgroundColor: K.root,
      tooltipTheme: TooltipThemeData(
        textStyle: TextStyle(fontSize: 12, color: K.text),
        decoration: BoxDecoration(color: K.surface2, borderRadius: BorderRadius.all(Radius.circular(6))),
      ),
    ),
    home: CompactHost(
      child: ListenableBuilder(
        listenable: Listenable.merge([_library, widget.player.settings]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, c) {
            // Below 900 px a computer keeps the desktop layout, compact,
            // unless the Style menu picks the phone layout; Android goes
            // by width.
            final computer = !(Platform.isAndroid || Platform.isIOS);
            final desktop = _library.signedIn && (c.maxWidth >= 900 || (computer && widget.player.settings.narrowLayout == 'compact'));
            final page = !_library.signedIn ? const SignIn() : (desktop ? const DesktopShell() : const PhoneShell());
            return desktop
                ? page
                : ColoredBox(
                    color: K.root,
                    child: Column(
                      children: [
                        const BareTitleBar(),
                        Expanded(child: page),
                      ],
                    ),
                  );
          },
        ),
      ),
    ),
  );
}
