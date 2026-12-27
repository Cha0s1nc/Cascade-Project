// Windows and Linux layout: the in-line title bar, the sidebar, the page and
// the player bar. The pages themselves are in ui/pages/.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:cascade/core/data.dart' show Album, Artist, Song, Video;
import 'package:cascade/core/library.dart';
import 'package:cascade/core/nav.dart';
import 'package:cascade/core/offline_mode.dart' show OfflineState;
import 'package:cascade/core/queue.dart' show SkipDirection;
import 'package:cascade/core/settings.dart';
import 'package:cascade/core/url_actions.dart';
import 'package:cascade/engine/player.dart';
import 'package:cascade/platform/media_controls.dart' show VideoSession, videoSession;
import 'package:cascade/platform/touch_bar.dart';
import 'package:cascade/platform/url_actions.dart';
import 'package:cascade/ui/compact_mode.dart';
import 'package:cascade/ui/lyrics_editor.dart';
import 'package:cascade/ui/now_playing.dart';
import 'package:cascade/ui/pages/pages.dart';
import 'package:cascade/ui/panels.dart';
import 'package:cascade/ui/settings_panel.dart';
import 'package:cascade/ui/title_bar.dart';
import 'package:cascade/ui/tips.dart';
import 'package:cascade/ui/widgets.dart';
import 'package:cascade/ui/controls.dart';
import 'package:cascade/ui/pages/common.dart';
import 'package:cascade/ui/pages/home.dart' show openVideo;
import 'package:cascade/core/offline_index.dart' show downloadSections;
import 'package:cascade/ui/scopes.dart';
import 'package:cascade/ui/style_menu.dart';

typedef NavItem = (String? section, String id, String label, IconData icon);

// Home is the Cascade logo above these (_HomeBrand).
const _navItems = <NavItem>[
  ('Library', 'albums', 'Albums', Icons.album_outlined),
  (null, 'artists', 'Artists', Icons.person_outline_rounded),
  (null, 'songs', 'Songs', Icons.music_note_outlined),
  (null, 'playlists', 'Playlists', Icons.queue_music_rounded),
  (null, 'genres', 'Genres', Icons.sell_outlined),
  ('Listening', 'history', 'History', Icons.history_rounded),
  (null, 'radio', 'Radio', Icons.radio_outlined),
  (null, 'rediscover', 'Rediscover', Icons.auto_awesome_outlined),
  ('Video', 'movies', 'Movies', Icons.movie_outlined),
  (null, 'shows', 'TV Shows', Icons.tv_rounded),
];

/// The sidebar's rows that lead somewhere, each with the section header to
/// draw above it (only on a section's first shown row). Radio needs Live TV on
/// the server and the setting on; Movies and TV Shows a chosen library.
List<(String?, NavItem)> _visibleNav(Library lib, Settings s) {
  bool shown(NavItem i) => switch (i.$2) {
    'radio' => s.radioEnabled && lib.hasLiveTv,
    'movies' => lib.demo || lib.movieIds.isNotEmpty,
    'shows' => lib.demo || lib.showIds.isNotEmpty,
    // A server with only movies and shows: no music side at all.
    _ => lib.demo || lib.loading || lib.musicLibs.isNotEmpty,
  };
  final out = <(String?, NavItem)>[];
  String? section, last;
  for (final i in _navItems) {
    section = i.$1 ?? section;
    if (!shown(i)) continue;
    out.add((section != last ? section : null, i));
    last = section;
  }
  return out;
}

// The 'downloads' row is the Offline Mode switch (named for what it does; the
// downloads themselves are in Settings > Offline).
const _navBottom = <NavItem>[(null, 'downloads', 'Offline Mode', Icons.cloud_off_outlined), (null, 'settings', 'Settings', Icons.settings_outlined)];

class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key});

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  final _nav = Nav();
  final _np = NowPlaying();
  final _search = FocusNode();
  final _query = TextEditingController();

  /// The rail is slid out under the mouse (the 'hover' sidebar).
  bool _railOut = false;

  /// The title bar's right-hand buttons, measured so tucked search sits
  /// right beside them.
  final _rightButtons = GlobalKey();
  double _rightWidth = 0;

  @override
  void initState() {
    super.initState();
    // Search opens and closes with focus and text.
    _search.addListener(_searchChanged);
    _query.addListener(_searchChanged);
  }

  // The Mac's Touch Bar, kept in step with the player, Now Playing and history.
  TouchBar? _touchBar;
  Listenable? _touchBarWatch;
  final _skip = SkipDirection();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_touchBarWatch != null) return;
    final p = PlayerScope.read(context);
    // While a video is open its controls are the video's, as the system's
    // media keys are (platform/media_controls.dart).
    VideoSession? video() => videoSession.value;
    _touchBar = TouchBar.attach(_touchBarState, (
      back: () => compactMode.value ? closeCompact(least: const Size(1200, 720)) : _back(),
      search: _search.requestFocus,
      prev: () {
        if (video() case final v?) return v.prev();
        p.prev();
      },
      playPause: () => switch (video()) {
        final v? => v.playing ? v.pause() : v.play(),
        null => p.toggle(),
      },
      next: () {
        if (video() case final v?) return v.next();
        p.next();
      },
      open: () => _np.open ? null : _np.toggle(),
      lyrics: () => compactMode.value ? compactLyrics.toggle?.call() : _np.setPanel(_np.panel == NpPanel.lyrics ? NpPanel.queue : NpPanel.lyrics),
      // A video has no like: the heart is not for the paused song behind it.
      like: () => video() == null ? p.toggleLike() : null,
      seek: (sec) => video()?.seek(sec) ?? p.seek(sec),
      volume: (v) {
        if (video() case final s?) return s.setVolume(v);
        p.setVolume(v);
      },
    ));
    UrlActions.screen(_urlAction);
    _touchBarWatch = Listenable.merge([p, p.settings, _np, _nav, compactMode, compactLyrics]);
    if (_touchBar != null) {
      _touchBarWatch!.addListener(_touchBar!.update);
      videoSession.addListener(_videoChanged);
    }
  }

  // URL actions only this layout can do (platform/url_actions.dart); playback
  // ones run without it.
  bool _urlAction(UrlAction a) {
    if (!mounted) return false;
    switch (a.kind) {
      case UrlActionKind.compact:
        if (compactMode.value) {
          closeCompact(least: const Size(1200, 720)).ignore();
        } else if (videoSession.value == null) {
          openCompact(context).ignore();
        }
      case UrlActionKind.nowPlaying:
        if (compactMode.value) closeCompact(least: const Size(1200, 720)).ignore();
        if (!_np.open) _np.show(_np.panel);
      case UrlActionKind.lyrics:
        if (compactMode.value) {
          compactLyrics.toggle?.call();
        } else if (_np.open && _np.panel == NpPanel.lyrics) {
          _np.setPanel(NpPanel.queue);
        } else {
          _np.show(NpPanel.lyrics);
        }
      default:
        return false;
    }
    return true;
  }

  // The open video's session, followed so its volume shows as it changes.
  VideoSession? _video;
  void _videoChanged() {
    _video?.removeListener(_touchBar!.update);
    _video = videoSession.value?..addListener(_touchBar!.update);
    _touchBar!.update();
  }

  Map<String, Object?> _touchBarState() {
    final p = PlayerScope.read(context);
    if (videoSession.value case final v?) {
      return touchBarState(
        song: Song(v.title, v.subtitle, v.album, 0, v.length.round(), const [], id: v.id, image: v.image),
        headers: LibraryScope.read(context).headers,
        playing: v.playing,
        position: v.position,
        length: v.length,
        liked: false,
        volume: v.volume,
        nowPlaying: _np.open,
        lyrics: _np.open && _np.panel == NpPanel.lyrics,
        canBack: _nav.canBack,
        calm: calm(context),
        accent: K.accent.toARGB32(),
      );
    }
    final s = p.song, image = s?.image;
    return touchBarState(
      song: s,
      back: s != null && _skip.follow(s.id, p.upNext.firstOrNull?.id),
      coverFile: image == null ? null : localArt?.call(image),
      headers: LibraryScope.read(context).headers,
      playing: p.playing,
      position: p.position,
      length: p.length,
      liked: p.isLiked,
      volume: p.volume,
      nowPlaying: _np.open,
      compact: compactMode.value,
      lyrics: compactMode.value ? compactLyrics.value : _np.open && _np.panel == NpPanel.lyrics,
      canBack: _nav.canBack,
      calm: calm(context),
      accent: K.accent.toARGB32(),
    );
  }

  bool _searchOpen = false;
  void _searchChanged() {
    final open = _search.hasFocus || _query.text.isNotEmpty;
    if (open) PlayerScope.read(context).settings.markTipSeen('search-key');
    if (open != _searchOpen) setState(() => _searchOpen = open);
  }

  /// Expanded, then a rail that slides out, then a plain rail.
  void _cycleSidebar() {
    final s = PlayerScope.read(context).settings;
    // A touch screen has no hover to slide the rail out: open or a rail.
    s.setSidebarMode(switch (s.sidebarMode) {
      'expanded' => touch(context) ? 'rail' : 'hover',
      'hover' => 'rail',
      _ => 'expanded',
    });
    setState(() => _railOut = false);
  }

  @override
  void dispose() {
    UrlActions.screen(null);
    if (_touchBar case final bar?) {
      _touchBarWatch!.removeListener(bar.update);
      videoSession.removeListener(_videoChanged);
      _video?.removeListener(bar.update);
      bar.dispose();
    }
    _nav.dispose();
    _np.dispose();
    _search.dispose();
    _query.dispose();
    super.dispose();
  }

  // Back and Forward: the title bar buttons, the mouse's side buttons, and
  // Alt+Left/Right, as on the desktop. Now Playing, when open, closes first.
  void _back() {
    if (_np.open) return _np.close();
    _nav.back();
  }

  void _go(String view) {
    _np.close();
    _nav.show(view);
  }

  @override
  Widget build(BuildContext context) => NavScope(
    nav: _nav,
    child: NowPlayingScope(
      np: _np,
      child: SearchScope(
        query: _query,
        child: ListenableBuilder(listenable: Listenable.merge([_nav, _np, PlayerScope.read(context).settings]), builder: (context, _) => _shell(context)),
      ),
    ),
  );

  Widget _shell(BuildContext context) => CallbackShortcuts(
    bindings: {
      cmd(LogicalKeyboardKey.keyK): _search.requestFocus,
      cmd(LogicalKeyboardKey.keyF): _search.requestFocus,
      const NotTyping(SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true)): _back,
      const NotTyping(SingleActivator(LogicalKeyboardKey.arrowRight, alt: true)): _nav.forward,
      // The Mac's own back and forward, as in Electron and Safari.
      if (Platform.isMacOS) ...{
        const SingleActivator(LogicalKeyboardKey.bracketLeft, meta: true): _back,
        const SingleActivator(LogicalKeyboardKey.bracketRight, meta: true): _nav.forward,
      },
      const SingleActivator(LogicalKeyboardKey.escape): _np.close,
      ...playbackShortcuts(PlayerScope.read(context)),
    },
    child: Listener(
      onPointerDown: (e) {
        if (e.buttons & kBackMouseButton != 0) _back();
        if (e.buttons & kForwardMouseButton != 0) _nav.forward();
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: K.root,
          body: Column(
            children: [
              _topBar(context),
              Expanded(
                child: NowPlayingLayer(
                  body: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: _body(context)),
                ),
              ),
              const PlayerBar(),
            ],
          ),
        ),
      ),
    ),
  );

  /// The section to light in the sidebar: the one the open page is about
  /// (an artist page lights Artists, wherever it was opened from).
  String _activeSection() {
    final kind = _nav.top.page;
    final about = kind == null ? null : pageCategory[kind];
    return about == null || about == 'library' ? _nav.view : about;
  }

  /// The sidebar and the page. A 'hover' sidebar keeps a rail's room and
  /// slides out over the page, which dims under it, as the desktop's does.
  Widget _body(BuildContext context) {
    final chosen = PlayerScope.read(context).settings.sidebarMode;
    // A compact window (under 900 px) has no room for the open sidebar: it
    // slides out over the page instead, and the choice is back when wider.
    // A touch screen cannot hover, so a rail that slides out is a plain rail.
    final wanted = touch(context) && chosen == 'hover' ? 'rail' : chosen;
    final mode = wanted == 'expanded' && compactWindow(context) && !touch(context) ? 'hover' : wanted;
    final out = mode == 'expanded' || (mode == 'hover' && _railOut);
    const ease = Cubic(.4, 0, .2, 1), time = Duration(milliseconds: 180);
    return Stack(
      // The sidebar sits a gutter to the left, over the window's edge.
      clipBehavior: Clip.none,
      children: [
        Row(
          // Stretched, so a short page still fills the panel.
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedContainer(duration: time, curve: ease, width: mode == 'expanded' ? _Sidebar.wide : _Sidebar.rail),
            const SizedBox(width: 8),
            Expanded(
              child: _MainPanel(
                view: _nav.view,
                entry: _nav.top,
                // Where the page sits, for which way it slides in: the
                // sidebar's order, then how deep into that section.
                rank: (
                  _nav.view == 'home'
                      ? -1
                      : [
                          for (final (_, i) in _visibleNav(LibraryScope.read(context), PlayerScope.read(context).settings)) i.$2,
                          for (final i in _navBottom) i.$2,
                        ].indexOf(_nav.view),
                  _nav.stack(_nav.view).length,
                ),
              ),
            ),
          ],
        ),
        if (mode == 'hover')
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                duration: time,
                opacity: _railOut ? 1 : 0,
                child: ColoredBox(color: K.dark ? const Color(0x85000000) : const Color(0x47000000)),
              ),
            ),
          ),
        Positioned(
          left: -_Sidebar.gutter,
          top: 0,
          bottom: 0,
          child: MouseRegion(
            onEnter: mode == 'hover' ? (_) => setState(() => _railOut = true) : null,
            onExit: mode == 'hover' ? (_) => setState(() => _railOut = false) : null,
            child: _Sidebar(view: _activeSection(), collapsed: !out, overlay: mode == 'hover' && _railOut, onGo: _go),
          ),
        ),
      ],
    );
  }

  /// Both side groups are the same width, so search stays centered on the
  /// window whatever the window buttons take. With Now Playing in a full
  /// window layout, the bar keeps only its close button and the window's.
  Widget _topBar(BuildContext context) {
    final side = max(260.0, windowButtonsWidth + 182);
    final full = _np.open;
    return SizedBox(
      height: 48,
      child: LayoutBuilder(
        builder: (context, c) => Stack(
          children: [
            const Positioned.fill(child: TitleBarDrag(child: SizedBox.expand())),
            Row(
              children: [
                SizedBox(
                  width: side,
                  child: full
                      ? null
                      : Padding(
                          padding: EdgeInsets.only(left: 12 + windowButtonsLeading),
                          child: Row(
                            spacing: 4,
                            children: [
                              IconBtn(Icons.view_sidebar_outlined, switch (PlayerScope.read(context).settings.sidebarMode) {
                                'expanded' when touch(context) => 'Sidebar: icons only',
                                'expanded' => 'Sidebar: slide out on hover',
                                'hover' => 'Sidebar: icons only',
                                _ => 'Sidebar: expanded',
                              }, _cycleSidebar),
                              IconBtn(Icons.chevron_left_rounded, 'Back', _nav.canBack || _np.open ? _back : null),
                              IconBtn(Icons.chevron_right_rounded, 'Forward', _nav.canForward ? _nav.forward : null),
                            ],
                          ),
                        ),
                ),
                Expanded(
                  child: Center(
                    child: full
                        ? Hover(
                            onTap: _np.close,
                            builder: (_, on) => Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // A narrow window shortens it between the two side groups.
                                Flexible(
                                  child: Text(
                                    PlayerScope.read(context).source == null ? 'Now Playing' : 'Playing from ${PlayerScope.read(context).source}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ts(13, w: FontWeight.w500, c: on ? K.text : K.text2),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: on ? K.text : K.text2),
                              ],
                            ),
                          )
                        : null,
                  ),
                ),
                SizedBox(
                  width: side,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Row(
                      key: _rightButtons,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!full && LibraryScope.of(context).offline && LibraryScope.of(context).local == null)
                          TipTarget(
                            tip: 'offline-pill',
                            text: LibraryScope.of(context).offlineState == OfflineState.manual
                                ? "Offline Mode is on, so only downloaded music and videos show. The sidebar's Offline Mode turns it off."
                                : "Your server isn't answering, so only downloaded music and videos show. Cascade reconnects on its own.",
                            child: Tooltip(
                              message: 'Offline Mode: only your downloads',
                              child: Container(
                                margin: const EdgeInsets.only(right: 8),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(color: K.accentTint, borderRadius: BorderRadius.circular(99)),
                                child: Text(
                                  'Offline',
                                  style: ts(12, w: FontWeight.w600, c: K.accent),
                                ),
                              ),
                            ),
                          ),
                        if (!full) ...[const AnnouncementsButton(), const SizedBox(width: 4)],
                        // Quick Connect in reach, not only deep in Settings.
                        if (!full && !LibraryScope.of(context).demo && LibraryScope.of(context).jf != null) ...[
                          IconBtn(Icons.phonelink_lock_rounded, 'Approve a device (Quick Connect)', () => showQuickConnectApprove(context)),
                          const SizedBox(width: 4),
                        ],
                        // Now Playing's spare top right: the lyrics' own fixes, out of the source menu.
                        if (full && _np.editing == null) ..._lyricsButtons(context),
                        // Kept in every layout: Now Playing has no brush of its own.
                        TipTarget(
                          tip: 'np-customize',
                          text: 'Style changes how Now Playing and the lyrics look and move, live as you change it.',
                          when: full && _np.editing == null,
                          child: IconBtn(
                            Icons.brush_outlined,
                            _np.editing != null ? 'Close the Style menu' : 'Style',
                            () => openStyleMenu(context),
                            color: _np.editing != null ? K.accent : K.text2,
                          ),
                        ),
                        SizedBox(width: inlineTitleBar ? 8 : 12),
                        const WindowButtons(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (!full) _searchBox(c.maxWidth, side),
          ],
        ),
      ),
    );
  }

  /// Fix the match (beside the lyrics, so not in Focus) and Edit lyrics.
  List<Widget> _lyricsButtons(BuildContext context) {
    final p = PlayerScope.read(context), song = p.song;
    if (song == null) return const [];
    final noEditor = song.live ? null : editLyricsBlocked(context);
    return [
      if (p.settings.nowPlayingLayout != 'focus' && canFixMatch(context, song)) ...[
        IconBtn(
          Icons.tune_rounded,
          _np.fixing ? 'Close Fix the match' : 'Fix the match',
          () => _np.setFixing(!_np.fixing),
          color: _np.fixing ? K.accent : K.text2,
        ),
        const SizedBox(width: 4),
      ],
      if (!song.live && canEditLyrics(context)) ...[
        IconBtn(Icons.edit_note_rounded, 'Edit lyrics', () => openLyricsEditor(context, song)),
        const SizedBox(width: 4),
      ] else if (noEditor != null) ...[
        IconBtn(Icons.edit_note_rounded, 'Edit lyrics: ${noEditor[0].toLowerCase()}${noEditor.substring(1)}', null),
        const SizedBox(width: 4),
      ],
    ];
  }

  /// Search as the desktop's: centered on Home when there is room; elsewhere
  /// tucked into a small pill beside the right-hand buttons (the glass and
  /// the shortcut), which widens to fill the free space while in use. It
  /// slides between them.
  Widget _searchBox(double width, double side) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final w = (_rightButtons.currentContext?.findRenderObject() as RenderBox?)?.size.width;
      if (w != null && mounted && (w - _rightWidth).abs() > 0.5) setState(() => _rightWidth = w);
    });
    final centeredW = min(340.0, width * 0.36);
    final centered = _nav.view == 'home' && !_np.open && width - 2 * side >= centeredW;
    // In use, it fills the free space between the two button groups (up to
    // 720 px on very wide windows, centered there).
    final tucked = !centered && !_searchOpen;
    final freeLeft = side + 8, free = max(86.0, width - _rightWidth - 8 - freeLeft);
    final w = centered
        ? centeredW
        : tucked
        ? SearchField.tuckedWidth
        : min(free, 720.0);
    final left = centered
        ? (width - w) / 2
        : tucked
        ? width - _rightWidth - 8 - w
        : freeLeft + (free - w) / 2;
    return AnimatedPositioned(
      duration: Motion.slow,
      curve: const Cubic(.4, 0, .2, 1),
      left: left,
      width: w,
      top: 10,
      height: 28,
      child: ValueListenableBuilder(
        valueListenable: tipTourReady,
        builder: (_, ready, child) => TipTarget(
          tip: 'search-key',
          text: 'Search your whole library here. $searchKeyLabel jumps here from anywhere.',
          when: ready && !_np.open,
          child: child!,
        ),
        child: SearchField(
          focus: _search,
          wide: w >= 200,
          tucked: tucked,
          dropdown: _nav.view != 'search',
          // The results, not the page an earlier search was left on.
          onSearch: () {
            _go('search');
            _nav.home();
          },
        ),
      ),
    );
  }
}

/// The title bar's search field. Typing opens the Search page.
class SearchField extends StatefulWidget {
  const SearchField({super.key, required this.focus, required this.onSearch, this.wide = true, this.tucked = false, this.dropdown = true});
  final FocusNode focus;

  /// The full Search page: Enter, or "See all results".
  final VoidCallback onSearch;

  /// Room for the full hint and the shortcut; narrow, it reads Search.
  final bool wide;

  /// Idle off Home: only the glass and the shortcut show.
  final bool tucked;

  /// Top matches under the field while typing; off on the Search page, which
  /// shows them all.
  final bool dropdown;

  /// The tucked pill: the glass and "Ctrl K".
  static const tuckedWidth = 82.0;

  @override
  State<SearchField> createState() => _SearchFieldState();
}

typedef _Matches = ({List<Song> songs, List<Album> albums, List<Artist> artists, List<Video> movies, List<Video> shows});

/// Typing shows a few top matches under the field, as the desktop app does,
/// without leaving the page; Enter opens the full Search page.
class _SearchFieldState extends State<SearchField> {
  final _portal = OverlayPortalController(), _link = LayerLink(), _panel = FocusNode(skipTraversal: true);
  final _group = Object();
  TextEditingController? _query;
  Timer? _wait;
  String _asked = '';
  _Matches? _matches;
  double _width = 340;

  @override
  void initState() {
    super.initState();
    widget.focus.addListener(_sync);
    _panel.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final q = SearchScope.of(context);
    if (q != _query) {
      _query?.removeListener(_typed);
      _query = q..addListener(_typed);
    }
  }

  @override
  void didUpdateWidget(SearchField old) {
    super.didUpdateWidget(old);
    if (old.focus != widget.focus) {
      old.focus.removeListener(_sync);
      widget.focus.addListener(_sync);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _sync() : null);
  }

  @override
  void dispose() {
    _wait?.cancel();
    widget.focus.removeListener(_sync);
    _query?.removeListener(_typed);
    _panel.dispose();
    super.dispose();
  }

  void _typed() {
    final q = _query!.text.trim();
    if (q != _asked) {
      _asked = q;
      _wait?.cancel();
      _wait = Timer(const Duration(milliseconds: 250), () async {
        if (!mounted || q.isEmpty) return;
        final r = await LibraryScope.read(context).search(q);
        if (mounted && _asked == q) setState(() => _matches = r);
      });
      if (q.isEmpty) _matches = null;
    }
    _sync();
  }

  /// Open while the field or a match has focus and there is something typed.
  void _sync() {
    final want = widget.dropdown && (widget.focus.hasFocus || _panel.hasFocus) && _asked.isNotEmpty;
    if (want != _portal.isShowing) want ? _portal.show() : _portal.hide();
  }

  void _close() {
    _panel.unfocus();
    if (_portal.isShowing) _portal.hide();
  }

  /// Picked: go there, and the search is done.
  void _pick(VoidCallback go) {
    go();
    _query!.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    _close();
  }

  Widget _row(String title, String subtitle, List<Color> art, String? image, VoidCallback go, {bool round = false}) => Hover(
    onTap: () => _pick(go),
    radius: 8,
    label: '$title, $subtitle',
    builder: (_, on) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(color: on ? K.surface : null, borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          Cover(art, image: image, size: 32, radius: round ? 16 : 5),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: ts(13, w: FontWeight.w500),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  subtitle,
                  style: ts(11.5, c: K.text3),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _results(BuildContext context) {
    final r = _matches;
    final p = PlayerScope.read(context);
    final rows = <Widget>[
      if (r != null) ...[
        for (final s in r.songs.take(4)) _row(s.title, 'Song · ${s.artist}', s.art, s.image, () => p.play(s, [s])),
        for (final a in r.artists.take(3)) _row(a.name, 'Artist', a.art, a.image, () => openPage(context, PageKind.artist, [a.id]), round: true),
        for (final a in r.albums.take(3)) _row(a.title, 'Album · ${a.artist}', a.art, a.image, () => openPage(context, PageKind.album, [a.id])),
        for (final v in r.movies.take(3)) _row(v.title, 'Movie', v.art, v.image, () => openVideo(context, v)),
        for (final v in r.shows.take(3)) _row(v.title, 'Show', v.art, v.image, () => openVideo(context, v)),
      ],
    ];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          _query!.clear();
          FocusManager.instance.primaryFocus?.unfocus();
          _close();
        },
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => FocusManager.instance.primaryFocus?.nextFocus(),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => FocusManager.instance.primaryFocus?.previousFocus(),
      },
      child: Focus(
        focusNode: _panel,
        child: TapRegion(
          groupId: _group,
          child: FocusTraversalGroup(
            child: Container(
              width: _width,
              constraints: const BoxConstraints(maxHeight: 460),
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: K.panel,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: K.line),
                boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 24, offset: Offset(0, 10))],
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (r == null)
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text('Searching…', style: ts(12, c: K.text3)),
                      )
                    else if (rows.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text('No matches for "$_asked".', style: ts(12, c: K.text3)),
                      ),
                    ...rows,
                    if (rows.isNotEmpty) Container(height: 1, color: K.line, margin: const EdgeInsets.symmetric(vertical: 4)),
                    Hover(
                      onTap: () {
                        _close();
                        widget.onSearch();
                      },
                      radius: 8,
                      label: 'See all results',
                      builder: (_, on) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        decoration: BoxDecoration(color: on ? K.surface : null, borderRadius: BorderRadius.circular(8)),
                        child: Text(
                          'See all results',
                          style: ts(12.5, w: FontWeight.w500, c: K.accent),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = SearchScope.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        _width = max(box.maxWidth, 340.0).clamp(0.0, 520.0);
        return CompositedTransformTarget(
          link: _link,
          child: OverlayPortal(
            controller: _portal,
            // The follower must be the box's size, not the window's, or its topCenter is the window's middle.
            overlayChildBuilder: (_) => Align(
              alignment: Alignment.topLeft,
              child: CompositedTransformFollower(
                link: _link,
                targetAnchor: Alignment.bottomCenter,
                followerAnchor: Alignment.topCenter,
                offset: const Offset(0, 6),
                child: _results(context),
              ),
            ),
            child: _field(query),
          ),
        );
      },
    );
  }

  // Escape empties it and lets go; a second Escape reaches the window.
  Widget _field(TextEditingController query) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          query.clear();
          widget.focus.unfocus();
        },
        // Down from the field reaches the matches.
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _panel.traversalDescendants.firstOrNull?.requestFocus(),
      },
      child: SizedBox(
        height: 28,
        child: TextField(
          focusNode: widget.focus,
          controller: query,
          groupId: _group,
          onSubmitted: (_) {
            _close();
            widget.onSearch();
          },
          style: ts(13),
          cursorColor: K.accent,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: K.surface2,
            contentPadding: const EdgeInsets.symmetric(vertical: 6),
            prefixIcon: Icon(Icons.search_rounded, size: 15, color: K.text3),
            prefixIconConstraints: const BoxConstraints(minWidth: 30),
            hintText: widget.wide ? 'Search your library' : 'Search',
            hintMaxLines: 1,
            // Tucked, the hint stays for a screen reader but is not drawn.
            hintStyle: ts(12.5, c: widget.tucked ? Colors.transparent : K.text3),
            suffixIcon: query.text.isNotEmpty
                ? IconBtn(Icons.close_rounded, 'Clear the search', query.clear, size: 14)
                : !widget.wide && !widget.tucked
                ? null
                : Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Center(
                      widthFactor: 1,
                      child: Text(
                        Platform.isMacOS ? '\u2318K' : 'Ctrl K',
                        style: ts(11, w: FontWeight.w500, c: K.text3),
                      ),
                    ),
                  ),
            suffixIconConstraints: const BoxConstraints(minHeight: 28),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: K.accent),
            ),
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.view, required this.collapsed, required this.onGo, this.overlay = false});
  final String view;
  final bool collapsed;
  final ValueChanged<String> onGo;

  /// Slid out over the page: it casts a shadow, and reaches over the
  /// window's left gutter to its edge, square there, rounded on the right.
  final bool overlay;

  static const wide = 232.0, rail = 60.0;

  /// The window's side gutter, which a slid-out sidebar covers.
  static const gutter = 8.0;

  @override
  // Rebuilt when the settings change too: Radio follows its switch.
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: PlayerScope.read(context).settings,
    builder: (context, _) => AnimatedContainer(
      duration: Motion.base,
      curve: const Cubic(.4, 0, .2, 1),
      // Placed a gutter to the left; in place, a margin fills that back.
      margin: EdgeInsets.only(left: overlay ? 0 : gutter),
      width: (collapsed ? rail : wide) + (overlay ? gutter : 0),
      padding: EdgeInsets.fromLTRB(overlay ? 10 + gutter : 10, 12, 10, 10),
      decoration: BoxDecoration(
        color: K.panel,
        borderRadius: overlay ? const BorderRadius.horizontal(right: Radius.circular(14)) : BorderRadius.circular(14),
        boxShadow: overlay ? const [BoxShadow(color: Color(0x66000000), blurRadius: 20, offset: Offset(0, 4))] : null,
      ),
      // The content follows the animated width, as the desktop's does: rows
      // keep their layout and only the labels fold away (_SideLabel), so
      // nothing jumps or rebuilds while the sidebar opens and closes.
      child: ClipRect(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _HomeBrand(active: view == 'home', collapsed: collapsed, onGo: onGo),
            // A short window: the scrollbar shows there is more below.
            Expanded(
              child: _ScrollHint(
                builder: (controller) => SingleChildScrollView(
                  controller: controller,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (header, item) in _visibleNav(LibraryScope.of(context), PlayerScope.read(context).settings)) ...[
                        // Sections are a line in both modes, so opening
                        // the sidebar moves nothing; a screen reader still
                        // hears the section's name.
                        if (header != null)
                          Semantics(
                            header: true,
                            label: header,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                              child: Divider(height: 1, color: K.line),
                            ),
                          ),
                        _NavRow(
                          item,
                          active: view == item.$2,
                          collapsed: collapsed,
                          onGo: onGo,
                          badge: item.$2 == 'rediscover' ? 'New' : null,
                          downloads: downloadSections(DownloadsScope.of(context).index)[item.$2],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            for (final item in _navBottom)
              // Offline Mode (only your downloads, still signed in); the
              // downloads themselves are managed from Settings > Offline.
              // The demo and Local mode have no server to go offline from.
              if (item.$2 == 'downloads' && (LibraryScope.of(context).demo || LibraryScope.of(context).local != null))
                const SizedBox.shrink()
              else if (item.$2 == 'downloads')
                _NavRow(
                  item,
                  active: LibraryScope.of(context).offline,
                  collapsed: collapsed,
                  onGo: (_) => LibraryScope.read(context).setOfflineMode(!LibraryScope.read(context).offline),
                  badge: LibraryScope.of(context).offline ? 'On' : null,
                  tip: LibraryScope.of(context).offline
                      ? 'Offline Mode is on: only your downloads. Click to go back online.'
                      : 'Offline Mode: only your downloads',
                )
              else if (item.$2 == 'settings')
                // The tip tour's second stop, right after the search one.
                ListenableBuilder(
                  listenable: Listenable.merge([PlayerScope.of(context).settings, tipTourReady]),
                  builder: (context, child) => TipTarget(
                    tip: 'tour-settings',
                    text: 'Everything you just set up lives in Settings, along with a lot more. Tips like this one point out the rest as you go.',
                    when: tipTourReady.value && PlayerScope.read(context).settings.tipSeen('search-key'),
                    chained: true,
                    child: child!,
                  ),
                  child: _NavRow(item, active: view == item.$2, collapsed: collapsed, onGo: onGo),
                )
              else
                _NavRow(item, active: view == item.$2, collapsed: collapsed, onGo: onGo),
          ],
        ),
      ),
    ),
  );
}

/// A sidebar row's label: it folds into the row's own width and fades, so a
/// rail and an open sidebar have the same rows (the desktop's .nav-info).
class _SideLabel extends StatelessWidget {
  const _SideLabel({required this.collapsed, required this.gap, required this.child});
  final bool collapsed;
  final double gap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Expanded(
    child: ClipRect(
      child: OverflowBox(
        alignment: Alignment.centerLeft,
        minWidth: 0,
        // The label's room in the open sidebar: its content (wide less 20 of
        // padding) less a row's padding and icon (22 + 18, or the brand's
        // 14 + 26). Wider, and the end (Rediscover's New) was clipped.
        maxWidth: _Sidebar.wide - 20 - 40,
        child: AnimatedOpacity(
          opacity: collapsed ? 0 : 1,
          duration: Motion.fast,
          child: Padding(
            padding: EdgeInsets.only(left: gap),
            child: child,
          ),
        ),
      ),
    ),
  );
}

/// The Cascade logo is the Home button, labeled Your Cascade: hovering it
/// shows a home icon over the logo.
class _HomeBrand extends StatelessWidget {
  const _HomeBrand({required this.active, required this.collapsed, required this.onGo});
  final bool active, collapsed;
  final ValueChanged<String> onGo;

  @override
  Widget build(BuildContext context) {
    final row = Hover(
      onTap: () => onGo('home'),
      builder: (_, on) => Container(
        height: 42,
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: active
              ? K.accentTint
              : on
              ? K.line
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                Image.asset('assets/icon.png', width: 26, height: 26),
                AnimatedOpacity(
                  duration: Motion.fast,
                  opacity: on ? 1 : 0,
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(7)),
                    child: const Icon(Icons.home_rounded, size: 17, color: Colors.white),
                  ),
                ),
              ],
            ),
            _SideLabel(
              collapsed: collapsed,
              gap: 10,
              child: Text('Your Cascade', maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.brand()),
            ),
          ],
        ),
      ),
    );
    return TooltipVisibility(
      visible: collapsed,
      child: Tooltip(message: 'Your Cascade', waitDuration: const Duration(milliseconds: 300), child: row),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow(this.item, {required this.active, required this.collapsed, required this.onGo, this.badge, this.downloads, this.tip});
  final NavItem item;
  final bool active, collapsed;
  final ValueChanged<String> onGo;
  final String? badge;

  /// This section's downloads, done of total: a ring while they come in, a
  /// download mark with a check once all are on this device.
  final ({int done, int total})? downloads;

  /// A tooltip shown open as well as on the rail (the row's name is not
  /// enough to say what it does).
  final String? tip;

  @override
  Widget build(BuildContext context) {
    final row = Hover(
      onTap: () => onGo(item.$2),
      builder: (_, on) => Container(
        height: 34,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: active
              ? K.accentTint
              : on
              ? K.line
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              item.$4,
              size: 18,
              color: active
                  ? K.accent
                  : on
                  ? K.text
                  : K.text2,
            ),
            _SideLabel(
              collapsed: collapsed,
              gap: 12,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      item.$3,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: ts(13, w: active ? FontWeight.w600 : FontWeight.w500, c: active || on ? K.text : K.text2),
                    ),
                  ),
                  if (downloads case final d?) DownloadMark(d),
                  if (badge != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(color: K.accentTint, borderRadius: BorderRadius.circular(6)),
                      child: Text(
                        badge!,
                        style: ts(11, w: FontWeight.w500, c: K.accent),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    // Always the same tree, the tooltip only shown on the rail: swapping it
    // in and out rebuilt the row and dropped its hover.
    return TooltipVisibility(
      visible: collapsed || tip != null,
      child: Tooltip(message: tip ?? item.$3, waitDuration: const Duration(milliseconds: 300), child: row),
    );
  }
}

/// A sidebar section's downloads: a ring filling round an arrow while they
/// come in, a download mark with a check in its corner once all are here.
class DownloadMark extends StatelessWidget {
  const DownloadMark(this.d, {super.key});
  final ({int done, int total}) d;

  @override
  Widget build(BuildContext context) {
    final busy = d.done < d.total;
    return Semantics(
      label: busy ? 'Downloading, ${d.done} of ${d.total}' : 'Downloaded',
      child: SizedBox(
        width: 18,
        height: 18,
        child: busy
            ? Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(value: d.done / d.total, strokeWidth: 2, color: K.accent, backgroundColor: K.line),
                  Icon(Icons.arrow_downward_rounded, size: 10, color: K.accent),
                ],
              )
            : Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Icon(Icons.download_rounded, size: 16, color: K.text3),
                  Positioned(
                    right: -2,
                    bottom: -1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: K.panel, shape: BoxShape.circle),
                      child: Icon(Icons.check_circle_rounded, size: 9, color: K.accent),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _MainPanel extends StatefulWidget {
  const _MainPanel({required this.view, required this.entry, required this.rank});
  final String view;
  final NavEntry entry;
  final (int, int) rank;

  @override
  State<_MainPanel> createState() => _MainPanelState();
}

/// Pages slide as they change: up when going further down the sidebar or
/// deeper into a section, down when going back up, as Settings' tabs slide
/// sideways.
class _MainPanelState extends State<_MainPanel> {
  double _dir = 1;

  /// Where keyboard focus lands on a new page, so Tab goes on into it
  /// rather than back through the sidebar (and a screen reader follows).
  final _landing = FocusNode(debugLabel: 'page');

  @override
  void dispose() {
    _landing.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_MainPanel old) {
    super.didUpdateWidget(old);
    if (old.entry == widget.entry) return;
    final (a, b) = (old.rank, widget.rank);
    _dir = b.$1 > a.$1 || (b.$1 == a.$1 && b.$2 >= a.$2) ? 1 : -1;
    // Only for the keyboard: a click leaves focus alone.
    if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _landing.requestFocus();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = ValueKey((widget.entry, LibraryScope.of(context).edits));
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: K.root,
          border: Border.all(color: K.line),
          borderRadius: BorderRadius.circular(14),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: K.wash),
          // A fade through: the old page is gone (120 ms) before the new one
          // comes in, so the two never show half-transparent together, which
          // read as a flicker.
          child: AnimatedSwitcher(
            duration: Motion.slow,
            reverseDuration: Motion.fast,
            switchInCurve: const Interval(120 / 320, 1, curve: settingsCurve),
            layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
            // One shape for every page, coming or going: a page that went from
            // Fade(Slide()) to Fade() as it left was rebuilt from scratch and
            // drew nothing for a frame, the flash between sections. Only the
            // incoming page actually moves.
            transitionBuilder: (c, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(begin: c.key != key || calm(context) ? Offset.zero : Offset(0, 0.035 * _dir), end: Offset.zero).animate(a),
                child: c,
              ),
            ),
            child: KeyedSubtree(
              key: key,
              child: Focus(focusNode: _landing, child: widget.entry.page != null ? pageFor(widget.entry) : viewFor(widget.view)),
            ),
          ),
        ),
      ),
    );
  }
}

/// The player bar: the song, the transport and seek bar, and the extras.
/// The desktop layout in a window under 900 px wide (a computer's compact
/// layout): the sidebar slides out, and the player bar keeps its essentials.
bool compactWindow(BuildContext context) => MediaQuery.sizeOf(context).width < 900;

class PlayerBar extends StatelessWidget {
  const PlayerBar({super.key});

  @override
  Widget build(BuildContext context) {
    final p = PlayerScope.of(context);
    final np = NowPlayingScope.of(context);
    final song = p.song;
    // Now Playing takes the window and the controls with it.
    // Until Now Playing has slid all the way down: it covers the bar meanwhile.
    if (np.showing) return const SizedBox.shrink();
    // A narrow window: the side groups give way so the transport fits; a
    // compact one keeps Lyrics, Queue and the volume, the rest behind More.
    final tight = MediaQuery.sizeOf(context).width < 1100;
    final compact = compactWindow(context);
    return _OpenOnBar(
      onOpen: song == null ? null : () => np.show(np.panel),
      child: Container(
        height: 76,
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: K.line)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 0, 20, 0),
        child: BareIcons(
          child: Row(
            children: [
              SizedBox(
                width: compact
                    ? 170
                    : tight
                    ? 236
                    : 300,
                child: Row(
                  children: [
                    Expanded(
                      child: Hover(
                        onTap: song == null ? null : np.toggle,
                        builder: (_, on) {
                          return Row(
                            children: [
                              Cover(song?.art ?? [K.surface2, K.surface], image: song?.image, size: 48, radius: 8, shadow: song != null),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _BarLink(
                                      text: song?.title ?? 'Nothing playing',
                                      style: ts(13, w: FontWeight.w600, c: song == null ? K.text3 : K.text),
                                      onTap: song?.albumId == null ? null : () => openPage(context, PageKind.album, [song!.albumId]),
                                    ),
                                    if (p.error != null)
                                      Text(
                                        p.error!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ts(12, c: K.error),
                                      )
                                    else if (song != null) ...[
                                      const SizedBox(height: 2),
                                      _BarLink(
                                        text: song.artist,
                                        style: ts(12, c: K.text2),
                                        onTap: song.artistId == null ? null : () => openPage(context, PageKind.artist, [song.artistId]),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (song != null) LikeButton(p: p),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Transport(p: p),
                    SeekBar(p: p, maxWidth: 520),
                  ],
                ),
              ),
              SizedBox(
                width: compact
                    ? 206
                    : tight
                    ? 330
                    : 364,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IconBtn(
                      Icons.lyrics_outlined,
                      'Lyrics',
                      song == null ? null : () => np.show(NpPanel.lyrics),
                      color: np.open && np.panel == NpPanel.lyrics ? K.accent : K.text2,
                    ),
                    IconBtn(
                      Icons.queue_music_rounded,
                      'Queue',
                      song == null ? null : () => np.show(NpPanel.queue),
                      color: np.open && np.panel == NpPanel.queue ? K.accent : K.text2,
                    ),
                    if (compact) const _MoreButtons() else ...[const WaterfallButton(), const CompactButton(), const DevicesButton(), const SleepTimerButton()],
                    Container(width: 1, height: 18, margin: const EdgeInsets.symmetric(horizontal: 8), color: K.line),
                    VolumeControl(p: p, width: compact ? 56 : 96),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A click on the player bar's bare background opens Now Playing, unless it
/// lands within [_slop] of a control (anything showing the click cursor), so
/// a near miss on a button does nothing rather than opening it.
class _OpenOnBar extends StatelessWidget {
  const _OpenOnBar({required this.onOpen, required this.child});
  final VoidCallback? onOpen;
  final Widget child;

  static const _slop = 12.0;

  bool _nearControl(RenderBox bar, Offset at) {
    for (final r in const [0.0, _slop / 2, _slop]) {
      for (var i = 0; i < (r == 0 ? 1 : 8); i++) {
        final hit = BoxHitTestResult();
        bar.hitTest(hit, position: at + Offset.fromDirection(i * pi / 4, r));
        if (hit.path.any((e) => e.target is RenderMouseRegion && (e.target as RenderMouseRegion).cursor == SystemMouseCursors.click)) return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onTapUp: onOpen == null
        ? null
        : (d) {
            final bar = context.findRenderObject() as RenderBox?;
            if (bar != null && !_nearControl(bar, d.localPosition)) onOpen!();
          },
    child: child,
  );
}

/// The player bar's title or artist: opens its page, underlined on hover.
class _BarLink extends StatelessWidget {
  const _BarLink({required this.text, required this.style, required this.onTap});
  final String text;
  final TextStyle style;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Widget t(bool on) => FullText(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: on ? style.copyWith(decoration: TextDecoration.underline, decorationColor: K.text3) : style,
    );
    return onTap == null ? t(false) : Hover(onTap: onTap, builder: (_, on) => t(on));
  }
}

class LikeButton extends StatelessWidget {
  const LikeButton({super.key, required this.p, this.size = 17});
  final Player p;
  final double size;

  @override
  Widget build(BuildContext context) => IconBtn(
    p.isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
    p.isLiked ? 'Unlike' : 'Like',
    p.toggleLike,
    color: p.isLiked ? K.like : K.text2,
    size: size,
  );
}

/// Shuffle, previous, play, next, repeat.
class Transport extends StatelessWidget {
  const Transport({super.key, required this.p, this.big = false});
  final Player p;
  final bool big;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    spacing: big ? 22 : 14,
    children: [
      IconBtn(Icons.shuffle_rounded, 'Shuffle', p.toggleShuffle, color: p.shuffle ? K.accent : K.text2, size: big ? 22 : 16),
      IconBtn(Icons.skip_previous_rounded, 'Previous', p.prev, color: K.text, size: big ? 30 : 20),
      PlayCircle(playing: p.playing, onTap: p.toggle, size: big ? 60 : 32),
      IconBtn(Icons.skip_next_rounded, 'Next', p.next, color: K.text, size: big ? 30 : 20),
      IconBtn(
        p.repeat == Repeat.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
        'Repeat',
        p.toggleRepeat,
        color: p.repeat == Repeat.off ? K.text2 : K.accent,
        size: big ? 22 : 16,
      ),
    ],
  );
}

/// Elapsed, the seek bar, the length.
class SeekBar extends StatelessWidget {
  const SeekBar({super.key, required this.p, this.maxWidth = double.infinity});
  final Player p;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final length = p.length;
    return LayoutBuilder(
      builder: (context, c) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 40,
            child: RollingText(
              fmt(p.position),
              textAlign: TextAlign.right,
              style: ts(11, w: FontWeight.w500, c: K.text3, tab: true),
            ),
          ),
          SizedBox(
            width: max(40, min(maxWidth, c.maxWidth - 92)),
            child: ThinBar(value: length > 0 ? p.position / length : 0, onChanged: length > 0 ? (v) => p.seek(v * length) : null),
          ),
          SizedBox(
            width: 40,
            child: RollingText(
              fmt(length),
              style: ts(11, w: FontWeight.w500, c: K.text3, tab: true),
            ),
          ),
        ],
      ),
    );
  }
}

/// A compact player bar's More: Waterfall, Compact mode, the output device
/// and the sleep timer, the same buttons in a small panel above the bar.
class _MoreButtons extends StatelessWidget {
  const _MoreButtons();

  @override
  Widget build(BuildContext context) => MenuAnchor(
    alignmentOffset: const Offset(0, -8),
    style: MenuStyle(
      backgroundColor: WidgetStatePropertyAll(K.surface),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: K.line),
        ),
      ),
    ),
    menuChildren: const [
      BareIcons(
        child: Row(mainAxisSize: MainAxisSize.min, children: [WaterfallButton(), CompactButton(), DevicesButton(), SleepTimerButton()]),
      ),
    ],
    builder: (_, c, _) => IconBtn(Icons.more_horiz_rounded, 'More', () => c.isOpen ? c.close() : c.open()),
  );
}

class VolumeControl extends StatelessWidget {
  const VolumeControl({super.key, required this.p, this.width = 96});
  final Player p;

  /// The slider's width.
  final double width;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconBtn(
        p.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
        p.volume == 0 ? 'Unmute' : 'Mute',
        () => p.setVolume(p.volume == 0 ? 0.7 : 0),
      ),
      SizedBox(
        width: width,
        child: ThinBar(value: p.volume, onChanged: p.setVolume, color: K.text2, label: volumeLabel),
      ),
    ],
  );
}

/// Space plays and pauses, Ctrl+Left/Right skip, Ctrl+Up/Down change the
/// volume, as on the desktop (Command on the Mac, as in Apple Music). Space is
/// left to text fields.
/// Not while typing: Space is a space there, and Cmd or Ctrl+arrows move
/// the cursor.
Map<ShortcutActivator, VoidCallback> playbackShortcuts(Player p) => {
  const NotTyping(SingleActivator(LogicalKeyboardKey.space)): p.toggle,
  NotTyping(cmd(LogicalKeyboardKey.arrowRight)): p.next,
  NotTyping(cmd(LogicalKeyboardKey.arrowLeft)): p.prev,
  NotTyping(cmd(LogicalKeyboardKey.arrowUp)): () => p.setVolume(min(1, p.volume + 0.05)),
  NotTyping(cmd(LogicalKeyboardKey.arrowDown)): () => p.setVolume(max(0, p.volume - 0.05)),
};

/// [key] with Ctrl, or with Command on the Mac.
SingleActivator cmd(LogicalKeyboardKey key) => SingleActivator(key, control: !Platform.isMacOS, meta: Platform.isMacOS);

/// A scroll area whose scrollbar always shows when there is more than fits
/// (the sidebar on a short window), with its own controller.
class _ScrollHint extends StatefulWidget {
  const _ScrollHint({required this.builder});
  final Widget Function(ScrollController controller) builder;

  @override
  State<_ScrollHint> createState() => _ScrollHintState();
}

class _ScrollHintState extends State<_ScrollHint> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(
    controller: _controller,
    thumbVisibility: true,
    child: ScrollConfiguration(behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false), child: widget.builder(_controller)),
  );
}
