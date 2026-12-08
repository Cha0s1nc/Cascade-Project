# Flutter parity

One line per feature in `docs/flutter-plan.md`. Status: built / partial / not built. "Built" means the code exists and `flutter analyze` and `flutter test` pass; notes after the dash say what was seen running and where (W: Windows VM, L: Linux VM, A: the Fire HD 8). Last checked against the code on 2026-12-03 (24689fe).

## Phase 0: foundation

- Folder layout (core, engine, platform, ui): built
- Full Jellyfin client (merged and paged requests, checked writes): built - merged, grouped and paged queries, the cross-library dedupe and read error messages, tested against the desktop's own cases; not yet run against a server since the port
- Settings store with electron-store key names: partial - `libraryIds`, `movieLibraryIds` and `showLibraryIds` are read; nothing writes them until Settings exists
- Library selection: partial - saved choices applied with the desktop's rules; no picker yet
- Permissions: built - the user's policy, `canDelete` and `canDownload`; nothing is gated on them yet
- Desktop back and forward history: built - per-tab history ported from `nav-history.ts`, plus Forward, the mouse's side buttons and Alt+Left/Right; the pages themselves are phase 2
- Phone layout: built - Music and Video modes (browseMode key) with their own navigation bars, the Library tab's rows into every view, search with its own field, the same pages as desktop at phone width; Home, Library, Artists and Settings seen on A
- Phone per-tab navigation: built - Android's Back walks the tab, then goes Home, then leaves; not yet tried on A
- Linux build: built - seen starting on L
- `flutter` in the root `npm test`: built

## Phase 1: playback engine

- Two decks, preload, equal-power crossfade, skip fade: built - heard on W and A; a skip fades the old song from the press (10 ms quarter-cosine) and other song changes over 60 ms, heard on W
- Playback reports and resume points, `CASCADE_NO_REPORTS`: built - start, progress and stop seen in jellyfin12's log from A with the right positions; the switch is a setting ("Do not report playback") and the environment variable
- Stream negotiation, transcoding, quality: built - direct play and 128 kbps transcodes seen on A (the server's ffmpeg), starting mid-track through StartTimeTicks; a skipped transcode is stopped on the server. Unlike the desktop, a transcode is progressive MP3, not AAC over HLS: mpv rejected Jellyfin 12's HLS stream
- Crossfade setting (1-15 s, off): built - not heard yet; off still keeps a 1 s overlap to hide the gap
- Auto-mix: built - not seen running
- Normalization (track or album): built - not heard yet
- Music EQ with presets: built - mpv lavfi filters with the desktop's bands and presets; not heard yet
- Video EQ: built - the Video graph in Settings > Equalizer applies to videos; not heard yet
- Output device picker with fallback: built - lists mpv's devices, follows the system default while the chosen one is missing; not tried with a second device
- Last-queue restore: built - seen on A, including mid-track on a transcode and after the server was unreachable at launch
- Reconnect when the server comes back: built - tested; seen on A
- Sleep timer: built - not seen firing
- Radio (Live TV channels): built - requests only; the test server has no Live TV
- Windows media controls and keys: built - seen on W
- Linux MPRIS: built - registers on L's session bus; not yet driven from the desktop's media widget
- Android notification, lock screen, background: built - seen on A
- Shared ownership with cast and Waterfall: built (2026-12-05) - the cast socket asks core/ownership.dart before every command: in a Waterfall room, host or guest, play, pause, seek, queue and volume from a cast controller are refused whole and logged, dashboard messages still show; tested in core/remote_control_test.dart, not yet seen with a real room and a cast at once

## Phase 2: library and browsing

- Personality v1 theme (colors, type, bundled fonts): built - seen on W, L and A. Since then a Light mode and System (follows the OS, live) in the Style menu, repainting in place; in the build tested on W
- In-line title bar (Windows, Linux): built - window_manager hides the OS bar, Cascade draws the window buttons; the Linux runner always uses a hidden header bar so GTK keeps the shadow and resize edges; seen on W (caption buttons) and L (round buttons, Cinnamon). Windows 11's snap layouts flyout on Maximize is not there (it needs native hit testing). Linux windows have rounded corners (12 px, GTK's frame and shadow rounded to match, square when maximized), seen on L; KDE Wayland and resize edges not yet tried. The Linux app id is xyz.chaosinc.cascade (it was xyz.chaosinc.cascade.flutter from 2026-11-15 to 11-23; back so the Flathub Flatpak can keep it for good), and the .flutter id's folder (settings, sign-in, downloads) moves over on first launch
- Home: built - seen on W and A
- Albums, Artists, Songs, Playlists, Genres, History: built - Artists seen on A against the test server; the rest not yet looked at on a device. Albums, artists and songs are cached on disk per server, user and library choice and refreshed with only what changed
- Movies, TV Shows: partial - poster grids and movie and series pages with seasons and episodes; playing them waits for the video player (phase 5)
- Sort and filter with per-view preferences: built - albums, artists and playlists under the desktop's store keys (albumsPrefs and so on), songs under songsSort
- Album, artist and playlist pages: built on desktop - album with discs and format, artist with top songs, bio, albums, appears on and similar artists
- Search and Ctrl+K: built on desktop - typing in the title bar opens Search; songs, albums, artists, movies and shows. The field sits centered or tucks into a pill that widens, as on the desktop; clear button, Esc, recent searches
- Context menus: built on desktop - songs, albums, artists, playlists (right click or long press); song rows also have a More button and open the menu from the Menu key or Shift+F10
- Admin gating: built (2026-12-05) - as the desktop: Delete from server and Scan library on server show greyed out with the reason ("Needs delete permission", "Needs a Jellyfin admin account") instead of missing; rights reset on every sign-in and account switch, so one account's never show under another's (tested); not yet seen running
- Playlist editing, Save as a Playlist: built - create, add, reorder, remove, rename and delete; Save as a playlist from Now Playing's queue
- Smart playlists: built - a row on Playlists, their page, and a rule editor; stored under the desktop's smartPlaylists key in its format
- Favorites and played state on the server: built - likes go to /UserFavoriteItems and show at once, put back if the server refuses
- Library pickers and grouping: partial - Settings > Library switches for music, movie and show libraries (same store keys; the last music library cannot be turned off; a server with only video hides the music side); Movies and TV Shows with two or more libraries chosen show a section per library that folds away (the desktop's collapsedLibs key), not yet seen with such a server; music's One library at a time switch (the desktop's singleLibraryMode key) shows with two or more music libraries, not yet seen with such a server
- Devices panel and remote control: built - send the queue to another Jellyfin client and drive it; and the other way, the command socket lets the dashboard and other apps control this one (seen on L: controllable session, a dashboard message shown)
- Waterfall: built - create or join a room on the shared relay, the host's queue and position followed by guests (placeholders for songs a guest cannot see), guest additions and guest control as the host allows; seen with W hosting and L joining, both playing in step
- Rediscover (new, not a parity item): built on desktop - Used to love, Never played, Forgotten favorites, the daily reshuffle and the mix; tested in core/rediscover.dart
- Queue editing (play next, add to queue, remove, move, clear): built in the player - also Move up and down by keyboard (Alt+Up and Down) and Undo after removing or clearing

## Phase 3: Now Playing, lyrics, theme

- Now Playing with queue and lyrics panels: built (all three desktop layouts seen on L, the bar layout on W, the phone view on A) - desktop layer with two layouts (controls under the art, Focus with idle hiding; Player bar stays was dropped in 2.5, see the differences below), the phone's full screen view with Lyrics, Queue and More; the queue reorders, removes, clears and saves as a playlist. Since then, seen on W: it slides up and back down, the player bar's cover steps aside, title, artist and album open their pages, hovering the cover shows Favorite, Add to playlist and View album, the Lyrics and Queue switch sits centered over the panel it changes (2.5, renders and tests, not yet seen), and the cover changes by the Style menu's choice (Toss by default; push, fade, none)
- Art background and tuning: built (renders and tests; not yet seen) - Electron's album color background behind Now Playing: the cover's top colors (Oklab k-means from the albumColors tuning section, ported from album-colors.ts with its tests) as drifting blobs, vivid on near-black, multiplied on near-white in light mode, still under Reduce motion, with Background dim and a color fade between songs; the colors also give Now Playing its accent (the light stop on dark, darkened to 4.5:1 on light; a colorless cover keeps the theme's). A debug-build switch in Settings > About draws them over a faint blurred cover for comparison, until one is picked. Lyric dimming, blur, past scale and the follow position come from shared/tuning-defaults.json (desktop column on desktop, iPhone column on phones)
- Lyrics sources and karaoke rendering: built (LRCLIB seen on L and W, SpicyLyrics word by word on L, A and W) - SpicyLyrics through Cascade Server, Kugou (KRC decrypted in Dart), LRCLIB and Jellyfin raced like the desktop, forced source from the pill, background vocals and duets, the next song's lyrics fetched ahead. Drawn as the desktop draws them: its spring, looks by distance, ripple, the soft-edged word wipe and lift, and held notes that swell letter by letter; a wheel or drag moves the sheet and it springs back. Server-only mode built (Settings, Lyrics, Only from your server, the desktop's serverOnlyMode key): only the Cascade Server plugin is asked, SpicyLyrics then its own karaoke or synced file, with Karaoke and Synced as forced choices; it will not turn on without the plugin; tested with a stubbed server, not yet seen against one. Fix the match (2.5, tested with a stubbed server, not yet seen): a top bar button in Now Playing (the phone's source pill on a phone) opens it over the art; search SpicyLyrics with the person's own key, else through Cascade Server's key (its spicy-search route), or paste a Spotify link; pin a result (sent to Cascade Server with each request; one SpicyLyrics no longer has falls back to the automatic match), and nudge the timing in 50 ms steps up to 5 s either way with the lyrics live; kept per account (spicyOverrides). The person's own SpicyLyrics key (Settings, Integrations; the secret store, one per computer, brought over from the classic app on a switch): with no Cascade Server on the server, the app asks ListenBrainz for the song's Spotify ids and SpicyLyrics with that key itself, as the desktop's spicy-client.js does (the playing song only, answers kept 25 days); tested against a fake network, not yet against the real APIs
- Translation: done - Cascade's bergamot models through `libcascade_translate` on Windows, Linux and the Mac, Apple Translation on macOS 26+, the Translate pill, lines under each lyric, a shared cache and Settings, Lyrics, Translation. Seen 2026-12-06 with CI run 47620942807's builds: Japanese translated on winvm and mintvm (model downloaded and hash-checked, then the whole sheet in about a second), again with the VM's network card cut, Translate hidden and playback fine with the library removed, and Apple Translation on this Mac
- Theme panel, presets, server style, fonts: partial - the Style menu replaces the Theme page: it opens inside Now Playing beside the live lyrics with Appearance, Now Playing, Lyrics, Crossfade (with a cover animation preview) and Presets tabs, Reset this tab and Undo; seen on W. Presets shares a look in the desktop's cascade-preset format as text or a .cascadepreset file (Include, Name, Export file, Copy, Import file, Paste); a preset's theme part sets the mode and font here, colors wait for an accent of this app's own. The interface font (Default, Helvetica, Georgia, Monospace, Custom) applies app-wide, lyrics included, stored as the desktop's uiFont. Server style is read and layered over the lyrics look (offered or enforced, with the Lyrics tab locked under enforced), and admins can offer, enforce or turn it off for the lyrics part.
- Customization editor and Style Tuning: partial - the lyric knobs live in the Style menu's Lyrics tab, stored under lyricStyle, with a server style shown through or locked; album color knobs not yet
- Announcements: built - the site's announcements (cached for offline starts) and Cascade Server's, with seen and dismissed kept under the desktop's keys

## Phase 4: windows and integrations

- Miniplayer: partial - the main window shrinks to a small always-on-top player and back; not a second window as on the desktop; not yet seen on a device
- Lyrics editor: partial - Cascade Server's editor (a modified AMLL TTML Tool in server/editor, served by the plugin) opens from the lyrics source menu and the song menu in a window of its own (desktop_webview_window), through a proxy on this machine so it works with a plain-http server; per-user saves and admins' Save for everyone, TTML in .slrc. Seen working on jellyfin12 in a browser through a stand-in for the proxy; the Flutter window itself not yet seen running, and not on Android (no editor there yet). The desktop's own editor is a different, older one
- Metadata editor: not built
- Discord Rich Presence: built - Discord's IPC on a Windows named pipe or a Linux socket (plain, Flatpak, Snap), off by default as on the desktop; no cover art yet
- Cha0s Stream control server: not built
- Keyboard shortcuts: built - Space, Ctrl+arrows (songs, volume), Ctrl+K or F, Alt+arrows (history, queue moves), Esc, Delete, Ctrl plus, minus and 0 (interface size), and ? for the full list (also in Settings > About); they work in the phone layout on a computer too. Not checked against the desktop's full list
- First-run wizard: built - after the first sign-in: libraries (when there is a choice), crossfade, streaming quality and the Now Playing look; not yet seen on a device
- Full Settings: partial - Electron's six tabs as pill tabs with sliding panes and group cards, plus an Equalizer group with the desktop's graph editors; Library (pickers, Offline, Radio, scan, refresh), Playback (Sound, Queue, Crossfade, Equalizer), Lyrics (source and server-only, moved out of the Style menu; translation), Integrations (Discord, Spicy Lyrics status and the person's own key, the Waterfall relay), Account (accounts, Quick Connect, proxy headers), About (updates, Tips, Messages, Help). Each setting lives in one place: looks in the Style menu, behavior in Settings. Tips port five of the desktop's (song right-click, the search key after setup, Style in Now Playing, Translate, Presets); its offline pill, lyrics mark, queue, card, video keys and auto-mix tips not yet. Advanced messages and client certificates not yet
- Client certificates and custom headers: partial - reverse proxy headers on the sign-in screen and in Settings > Account (the desktop's customHeaders key and rules), sent with every request to the server (API, images, streams, downloads, the remote socket) and nowhere else; not yet tried behind a real proxy. Client certificates not built: Dart cannot use the OS certificate store as Electron does, so it needs a certificate file
- Debug panel: partial - Settings > About shows and copies the recent log; the desktop's live tuning knobs are the Style menu's

## Phase 5: video

- Video player with Cascade's controls: built (seen on W: resume, subtitles, chapter marks, Esc; reports stayed off) - lives in the app's overlay; Back or Esc shrinks it to a corner window (play or pause, expand, stop) instead of stopping it, not yet seen running; media_kit video, direct play only (no transcode fallback yet: a converted stream cannot be seeked, so seeks would restart it at an offset that position, chapters, Skip Intro and reports all have to follow; needs testing against the server), resume, reports, the desktop's keys, full screen
- Audio and subtitle pickers, chapters, trickplay: partial - the file's own audio and subtitle tracks, chapter marks and a chapters menu (Ctrl+arrows too), volume with mute, speed 0.5x to 2x (< and >), the time and chapter under the pointer above the seek bar, previous and next episode, time left on click; narrow windows keep the essentials. Not yet seen running. External subtitle files and trickplay thumbnails not yet
- Skip Intro, resume, next episode: built - from /MediaSegments, with the auto-skip setting; next episode on outro, near the end and at the end

## Phase 6: offline and Local mode

- Downloads and the download manager: built - the sidebar's Downloads row switches Offline Mode and each section shows a mark while its downloads come in and once they are here; the downloads page opens from Settings > Offline > Manage; kept as the desktop's offline catalog (collections, each item's library from its ancestors, covers, the user); original files, one at a time; seen on L; video downloads (the file choice and finished-download check are ported in core/offline_video.dart, tested, not used yet) and stored lyrics not yet
- Offline Mode (four phases): partial - manual switch (offlineMode key) and the unreachable fallback with a backoff probe; the library is answered from the catalog by the shared query engine; likes queue and sync back with the per-item rule, plays queue and replay only when the history snapshot still matches; server-only features hidden. Seen on L: manual on, Home and album from the catalog, playing the file, a like queued then sent when switched off, and the fallback with the server unreachable. Not yet: offline lyrics, video, resume positions, the held-plays prompt, the storage limit
- Local mode: built (2.5, User Story 7) - folders on this computer as the library, desktop only: the classic app's catalog and playlist writes ported with matching ids (core/local_scan.dart, core/local_writes.dart), the walk, isolate tag reads, stream sniff and art (core/local_library.dart), answered through the Jellyfin client's offline and write hooks; video from its file with sidecar subtitles, lyrics from the .lrc or tags, Settings > Library folders, the sign-in link, and the switch both ways (keys and local/user.json). Seen on L (quickstart steps 2 to 7 and SC-005: 5,000 songs in 3.8 s, 2.2 s again) and W (steps 2, 3, 5 to 7), M up to Home; the switch with the classic app (step 8) not yet seen. W shows no cover in its media overlay in Local mode (smtc_windows takes web addresses only)

## Across the app

Not phase items in the plan, but built since and worth tracking.

- Electron's look: built - the desktop's glass page buttons (Buttons setting: overlay, push, labeled), the player bar's brighten-on-hover buttons, the song's format, bit depth, sample rate and bitrate in Now Playing, the sidebar's three modes (expanded, slide-out rail, icon rail), pages that slide by direction; seen on W and L
- Interface size: built - 80 to 150 percent, everything scales together; seen on W
- Window sizes: built - a test opens every main screen at 13 sizes from 420x520 to 2560 wide and at 150 percent, in both narrow layouts; checked on L
- Narrow windows and phones: built (renders and tests; not yet seen on a device) - below 900 px a computer keeps a compact desktop layout (the sidebar slides out, the player bar keeps Lyrics, Queue and the volume with the rest behind More; the window stops at 640 px) or, chosen in the Style menu, the phone layout (with a back button, and Movies and TV waiting for a wider window). The phone layout: Home, Search, Library, Settings tabs, Downloads in Library as on the desktop, an Apple Music style Now Playing that grows out of the mini player and closes on a drag down, Lyrics and Queue in the art's place, swipes to skip on the art and the mini player, Settings swiped between tabs. Android is touch-sized at every width
- Keyboard and screen readers: built - every button and row in the Tab order with a focus ring, labels for screen readers, "Now playing" announced, focus moves to a new page, 44 px touch targets. Closing a dialog with a screen reader on crashed Windows and macOS (Flutter 3.44's Slider portals broke the engine's tree); every Slider now goes through safeSlider and a test guards it; seen on W with Narrator
- Reduce motion: built - follows the system or the Style menu's Auto, On, Off; slides become fades and the lyrics step without the spring
- Contrast: built - dim text at 4.5:1 or better on every surface, in both modes
- Sign in with a password: built - beside Quick Connect on the sign-in screen; only the token is kept (tested with a stubbed server, not yet tried on one). Quick Connect approval also sits in the title bar
- Desktop-style dropdowns and no ink ripple: built - one SelectBox everywhere
- Movie and show posters: built - hover shows Play or Resume and More; More and right click open Play, Play from the start, Mark played, Like, Go to details
- Lyrics: built - the waiting dots in long instrumental breaks (6 s or more, needs a known line end), lyrics roll the way the cover goes on a skip, a steadier lyrics clock (no leap on resume, steered through uneven position updates with no freeze, lurch or step back; the flash on held notes seen on CachyOS), held notes filling with one soft edge across the word and no seams or sliver at letter edges, the SpicyLyrics credit always shown under the lyrics (names only, no links yet), font weight and letter spacing knobs in the Style menu, and tap calibration of each output device's audio delay (Settings > Playback > Audio delay). Not yet tried by ear
- Crossfade and the cover: built - the cover toss holds partway through a crossfade (the next cover's corner showing behind the old one) and finishes as it ends; a pause holds the crossfade, both songs and the cover, until play
- Speed: built - library grids sort once per list and choice, saved lists decode off the UI thread, small covers decode at their size

- macOS target: partial (2026-11-29) - flutter/macos (macOS 15, arm64, "Cascade" under Electron's bundle id xyz.chaosinc.cascade since 2026-12-03), the real traffic lights in Cascade's bar, Command shortcuts, media controls, Discord and the desktop settings path wired; release build runs against the main server. Since 2026-12-03 the Swift Mac app is scrapped and the Flutter Mac app ships in 2.5: the Mac DMG in CI (flutter.yml macos), the Mac updater (core/mac_update.dart) and Electron's switch on the Mac (specs/001-flutter-2-5-release-cut/contracts/mac-release.md) are built and were seen end to end on 2026-12-06 (CI run 47620942807's DMG and a packaged Electron 2.4.9 in a test folder against a fake release list: switch over signed in with settings, a self-update to a bumped version, switch back); still missing are the menu bar and the miniplayer. No Swift settings import: the Swift Mac app never shipped

- Touch Bar (Mac, new, not a parity item): built (2026-12-03) - browsing and Now Playing controls in one bar whose middle Cascade animates between them in step with the Now Playing slide; native in macos/Runner/TouchBar.swift, state and taps through lib/platform/touch_bar.dart; desktop layout only. The browsing bar seen on the Touch Bar with a real song; the Now Playing bar and the switch only seen in a stand-alone demo so far

- Saved accounts and switching: built (2026-12-01) - Settings > Accounts lists every saved account (switch in one click, sign out keeping it in the list, remove with its downloads), Add signs in someone else or another server; each account has its own device id, downloads folder and copy of its personal settings (last queue, library choices, smart playlists, recent searches, page prefs, proxy headers), swapped on a switch (core/accounts.dart); the old single sign-in becomes the first account. Tested in test/accounts_test.dart; switching not yet seen with two real accounts
- Tokens out of the settings file: built (2026-12-01) - the system's secret store on Windows, Linux and Android (flutter_secure_storage), a file only the user can read on the Mac (as the Swift app: the ad-hoc signature changes every build, so the keychain would ask after each update) and wherever the secret store fails

## Differences from the desktop app, on purpose

Kept apart from the parity lines above, so 3.0's parity check does not count them as gaps.

- The sidebar's Offline Mode row switches Offline Mode; the desktop's Downloads row opens the downloads page (here in Settings > Offline > Manage)
- Back from a video keeps it playing in a corner window; the desktop's stops it
- A pause during a crossfade holds it; the desktop's drops the outgoing song
- Volume sliders show their level in a bubble while dragged, with no number beside them
- No Player bar stays layout: Now Playing always takes the window; a stored bar reads as Controls under the art (Electron's own value is left alone)
- The SpicyLyrics fix (pinned match and timing nudge) is the person's own, on this computer; Electron's Link a Spotify track sets one for the whole server
- Clicking a word of karaoke lyrics jumps to that word (the desktop seeks by line only); a click on a line or a word lands so it lights as it is heard, after the Lyrics timing knob and the device's audio delay

## Phase 7: release

- CI: built - `.github/workflows/flutter.yml` analyzes and tests pull requests, and build.yml calls it to build Windows and Linux for a [BETA] or release (or a manual run); `flutter` is a release platform, explicit only until 2.5 (`[desktop, flutter]`)
- Windows installer: built - Inno Setup, per user, beside the Electron app (`packaging/windows/cascade.iss`), unsigned
- Linux package: built - .tar.gz for advanced users (`packaging/linux/package.sh`), x64, glibc 2.39 or newer. The .deb was dropped 2026-11-23: the main Linux download is to be a Flatpak on Flathub (not built). No .rpm or AppImage
- Android APK: not built
- Updater: built (core/updater.dart): the Windows installer runs silently and relaunches (/relaunch=1), the Linux tarball is swapped beside itself, the Mac DMG's app is swapped in place of this one as Electron's mac-update.js does (opening the DMG where that is not safe); off in the Flatpak, on Android and in development builds. The Mac path and Mac switch back were seen running on 2026-12-06 (T017): the DMG downloaded, hash-checked, verified, swapped in place and relaunched each time. Tried on winvm and mintvm against a fake release list. Switching from and back to Electron: built and tried on both VMs (core/electron_handover.dart, core/switch_back.dart)
- Versions in lockstep, release marker, changelog: not built
- Settings import from Electron: built - Settings > About copies the desktop app's config.json settings (not its sign-in) and asks for a restart
