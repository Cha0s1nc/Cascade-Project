import SwiftUI
import CascadeKit

/// The full-window Now Playing layer. Shown while AppState.nowPlayingOpen; otherwise it draws
/// nothing at all (no timelines running, nothing to hit-test), but stays in the tree: its task
/// loads the lyrics for both Now Playing and the side panel (MacRootView's inspector).
struct NowPlayingOverlay: View {
    /// The Player bar stays layout (in the window body, toolbar and player bar left alone)
    /// rather than Controls under the art (the whole window).
    var bar = false
    @Environment(AppState.self) private var state
    private var ui: MacNowPlayingUI { .shared }
    private var prefs: LyricsPrefs { .shared }

    // Radio has no lyrics, so it never asks for them.
    private var wantsLyrics: Bool {
        ((state.nowPlayingOpen && ui.rightPanel == .lyrics) || ui.sidePanelOpen) && !(state.player?.isRadio ?? false)
    }

    var body: some View {
        ZStack {
            if let player = state.player {
                if state.nowPlayingOpen {
                    // trackActionHost: Media Info, Delete and multi-song Add to
                    // Playlist from the More menu present from here.
                    OverlayContent(player: player, bar: bar)
                        .trackActionHost()
                        .transition(.move(edge: .bottom))
                        .zIndex(2)
                }
            }
        }
        // In the window body, it slides up from behind the player bar rather than over it.
        .clipped()
        .translationHost(ui.translator)
        #if DEBUG
        .task { await NowPlayingDebug.run(state) }
        #endif
        // Lyrics are asked for only while something shows them. Everything that changes
        // which lyrics a song gets (the plugin turning up, server-only, a Spotify link, a
        // forced source, a reload) asks again.
        .task(id: [state.player?.item?.id ?? "", String(describing: state.cascadePluginApi),
                   "\(state.cascadePluginInfo.capabilities.sorted())", "\(state.serverOnlyLyrics)",
                   state.localSpotifyLinks[state.player?.item?.id ?? ""] ?? "", "\(state.lyricsRevision)",
                   prefs.forcedSource.rawValue, "\(wantsLyrics)", "\(ui.reloadTick)"]) {
            guard wantsLyrics else { return }
            await ui.lyrics.load(item: state.player?.item, state: state)
        }
        // A new sheet (or none) tells the translator, which works out its language.
        .onChange(of: ui.lyrics.lines?.first?.start) { syncTranslator() }
        .onChange(of: state.player?.item?.id) { syncTranslator() }
        .onChange(of: ui.lyrics.isLoading) { syncTranslator() }
        .onChange(of: prefs.translationEnabled) { ui.translator.enabledChanged() }
        .alert("Install \(LyricLanguages.displayName(ui.translator.promptingInstall ?? "")) in macOS?",
               isPresented: Binding(get: { ui.translator.promptingInstall != nil },
                                    set: { if !$0 { ui.translator.dismissInstallPrompt() } })) {
            Button("Open Language & Region") { ui.translator.openLanguageSettings() }
            Button("Cancel", role: .cancel) { ui.translator.dismissInstallPrompt() }
        } message: {
            Text("Translation runs on this Mac and downloads nothing through Cascade. The language just needs to be installed in macOS first: click Translation Languages in Language & Region and download it, then press Translate again.")
        }
        .sheet(isPresented: Binding(get: { ui.linkingSpotify }, set: { ui.linkingSpotify = $0 })) {
            if let track = state.player?.item { SpotifyLinkSheet(track: track).environment(state) }
        }
        .animation(.easeInOut(duration: 0.38), value: state.nowPlayingOpen)
    }

    private func syncTranslator() {
        let model = ui.lyrics
        ui.translator.sheetChanged(lines: model.lines, id: model.lines == nil ? nil : state.player?.item?.id,
                                   player: state.player)
    }
}

// MARK: - The overlay

private struct OverlayContent: View {
    @Environment(\.showLibraryItem) private var showLibraryItem
    let player: PlaybackService
    let bar: Bool
    @Environment(AppState.self) private var state
    @Environment(\.uiScale) private var zoom
    private var ui: MacNowPlayingUI { .shared }
    private var theme: MacTheme { .shared }

    /// Overrides of the playing item's snapshot, which a server answer does not update. Reset on
    /// every track change.
    @State private var playedOverride: Bool?
    @State private var addingToPlaylist = false
    /// The controls fold away after 3 s without a sign of life, while something is playing; the
    /// progress row stays, so a glance still says where you are.
    @State private var idle = false
    /// Buttons, icons and the bar grow with the cover, so a big window on a
    /// high-resolution screen does not leave them tiny under it.
    @State private var controlScale: CGFloat = 1
    private var u: CGFloat { controlScale }
    /// 1 up to a 360 pt cover, then in step with it, to at most 1.8.
    static func scale(forCover side: CGFloat) -> CGFloat { min(1.8, max(1, side / 360)) }
    @State private var wake = 0
    @State private var artHovering = false

    private var artId: String? { player.item?.albumId ?? player.item?.id }
    private var light: Bool { theme.isLight }
    private var artTheme: Bool { theme.settings.albumArt }
    private var ink: Color { light ? Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255) : .white }
    /// Lyrics were asked for. They show unless this song has none (known, not still
    /// loading): then the queue shows, and the next song with lyrics brings them back.
    private var wantsLyricsPanel: Bool { ui.rightPanel == .lyrics }
    private var showingLyrics: Bool { wantsLyricsPanel && !(ui.lyrics.lines == nil && !ui.lyrics.isLoading) }
    private var isFavorite: Bool { ui.isFavorite(player.item) }
    /// A white scrim over each part in light mode with album art, so text reads over the blobs.
    private var scrim: Color { light && artTheme ? .white.opacity(theme.tuning.bgDim) : .clear }

    var body: some View {
        ZStack {
            background
            if let tab = ui.editing {
                editor(tab)
                    .transition(.opacity)
            } else if bar {
                barLayout
            } else {
                VStack(spacing: 0) {
                    header
                    HStack(spacing: 0) {
                        leftColumn
                        rightPanel
                    }
                }
            }
            // Esc closes it, as the chevron does. A hidden button, so it works without focus.
            Button("", action: close).keyboardShortcut(.escape, modifiers: []).opacity(0).frame(width: 0, height: 0)
        }
        .foregroundStyle(ink)
        .environment(\.lyricInk, ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The window's toolbar (search, devices, theme) is the library's, not Now Playing's:
        // hidden while the full-window layout is open, as the video player does. The
        // traffic lights stay. Player bar stays keeps it, as the Penpot Mac board does.
        .background { if !bar { ToolbarHider() } }
        .onContinuousHover { _ in poke() }
        .simultaneousGesture(TapGesture().onEnded { poke() })
        .task(id: wake) {
            idle = false
            // Paused is not idle: hiding the controls of something that is going nowhere reads as
            // broken, and pause is when you are most likely to reach for them.
            guard !player.isPaused else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, !player.isPaused else { return }
            withAnimation(.easeInOut(duration: 0.35)) { idle = true }
        }
        // Pausing brings the controls back. Playing restarts the hide timer only when they are
        // showing: a song starting by itself (a crossfade, the next track) leaves hidden
        // controls hidden, so the cover slice plays over a clean screen (the desktop does the same).
        // Closing Now Playing closes the Style menu with it; the next open is the song again.
        .onDisappear { ui.editing = nil }
        .onChange(of: player.isPaused) { _, paused in
            if paused { if idle { withAnimation(.easeInOut(duration: 0.2)) { idle = false } } }
            else if !idle { wake += 1 }
        }
        .task(id: player.item?.id) {
            if ui.favorite?.id != player.item?.id { ui.favorite = nil }
            playedOverride = nil
        }
        .newLyricDefaultsPrompt()
        .sheet(isPresented: $addingToPlaylist) {
            if let track = player.item { AddToPlaylistSheet(track: track).environment(state) }
        }
    }

    private func poke() {
        if idle { withAnimation(.easeInOut(duration: 0.2)) { idle = false } }
        wake += 1
    }

    /// Esc and the chevrons: the Style menu first, when it is open, then Now Playing.
    private func close() {
        if ui.editing != nil { return ui.stopEditing() }
        withAnimation(.easeInOut(duration: 0.38)) { state.nowPlayingOpen = false }
    }

    // MARK: Style menu

    /// The Style menu inside Now Playing, as the desktop's and Flutter's _editor: the cover and
    /// transport in a narrow column, the menu, then the live lyrics it changes (the cover, on
    /// Crossfade, whose settings are about it).
    private func editor(_ tab: StyleTab) -> some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                VStack(spacing: 14) {
                    Button { ui.stopEditing() } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)) }
                        .buttonStyle(.hover)
                        .help("Close the Style menu (Esc)")
                        .accessibilityLabel("Close the Style menu")
                        .padding(.top, 14)
                    Spacer()
                    ArtworkView(itemId: artId, size: 48).clipShape(RoundedRectangle(cornerRadius: 8))
                    Button { Task { await player.previous() } } label: { Image(systemName: "backward.fill") }
                        .buttonStyle(.hover).accessibilityLabel("Previous")
                    Button { player.togglePlayPause() } label: {
                        Image(systemName: player.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Cx.ink)
                            .frame(width: 36, height: 36)
                            .background(Cx.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(player.isPaused ? "Play" : "Pause")
                    Button { Task { await player.next() } } label: { Image(systemName: "forward.fill") }
                        .buttonStyle(.hover).accessibilityLabel("Next")
                    Spacer()
                }
                .frame(width: 72)
                StyleMenu(tab: Binding(get: { tab }, set: { ui.editing = $0 }), live: true)
                    .frame(width: min(460, max(380, geo.size.width * 0.34)))
                    .background(Cx.surface.opacity(0.78))
                    .overlay(alignment: .leading) { Cx.line.frame(width: 1) }
                    .overlay(alignment: .trailing) { Cx.line.frame(width: 1) }
                Group {
                    if tab == .crossfade {
                        art(side: min(geo.size.height * 0.5, 360 * zoom))
                    } else {
                        VStack(spacing: 8) {
                            LyricsPanelHeader()
                            MacLyricsBody(player: player)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(EdgeInsets(top: 40, leading: 32, bottom: 24, trailing: 24))
                .background(scrim)
            }
        }
    }

    /// Opens the Style menu here (the desktop's brush in Now Playing).
    private var styleButton: some View {
        Button { ui.editStyle(.nowPlaying, state: state) } label: { Image(systemName: "paintbrush") }
            .buttonStyle(.hover)
            .help("Style")
            .accessibilityLabel("Style")
    }

    // MARK: Background

    @ViewBuilder private var background: some View {
        if artTheme {
            NowPlayingBackground(itemId: artId, behindLyrics: showingLyrics, light: light, multiply: theme.tuning.bgBlend)
        } else {
            // Personality v1: bg with the accent-deep wash down from the top.
            Cx.bg.overlay(alignment: .top) {
                LinearGradient(colors: [Cx.accentDeep.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 520 * zoom)
            }
            .ignoresSafeArea()
        }
    }

    // MARK: Player bar stays

    /// The Penpot "Mac / Now Playing" board, as Flutter's _split: the art stack, title,
    /// artist and album, and the quality line on the left (5 parts), lyrics or the queue on
    /// the right (7 parts). The transport stays in the player bar, whose Lyrics and Queue
    /// buttons pick the panel; Esc, the chevron or the bar itself closes it.
    private var barLayout: some View {
        GeometryReader { geo in
            let side = max(160, min(340 * zoom, geo.size.height * 0.42))
            let inner = geo.size.width * 0.9 - 32
            HStack(spacing: 32) {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    ZStack(alignment: .leading) {
                        ArtStack(song: player.item ?? JfItem(id: ""), next: upNext, size: side, showsFront: false)
                        art(side: side)
                    }
                    Button(action: viewAlbum) {
                        Text(player.item?.name ?? "Nothing playing").cx(.title).foregroundStyle(Cx.text)
                            .lineLimit(2).multilineTextAlignment(.leading)
                            .explicitMark(player.item?.id ?? "")
                    }
                    .buttonStyle(.plain)
                    .help("View album")
                    .padding(.top, 26)
                    HStack(spacing: 0) {
                        ArtistLink(name: player.item?.albumArtist ?? player.item?.artists?.first ?? "",
                                   id: (player.item?.albumArtists?.first ?? player.item?.artistItems?.first)?.id)
                            .lineLimit(1)
                        if let album = player.item?.album {
                            Text(" \u{00B7} ").foregroundStyle(Cx.text3)
                            Button(album, action: viewAlbum).buttonStyle(.plain).lineLimit(1)
                        }
                    }
                    .font(.cxBody(14 * zoom))
                    .foregroundStyle(Cx.text2)
                    .padding(.top, 6)
                    QualityLine(player: player).padding(.top, 14)
                    if let error = player.error { Text(error).cx(.small).foregroundStyle(.red).padding(.top, 10) }
                    Spacer(minLength: 0)
                }
                .frame(width: inner * 5 / 12, alignment: .leading)
                rightPanel
                    .frame(width: inner * 7 / 12)
            }
            .padding(.leading, geo.size.width * 0.06)
            .padding(.trailing, geo.size.width * 0.04)
            .padding(.top, 12)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 4) {
            styleButton.font(.system(size: 13 * zoom, weight: .semibold)).foregroundStyle(Cx.text2)
            Button(action: close) {
                Image(systemName: "chevron.down").font(.system(size: 13 * zoom, weight: .semibold))
                    .foregroundStyle(Cx.text2)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.hover)
            .help("Close Now Playing (Esc)")
            .accessibilityLabel("Close Now Playing")
            }
            .padding(.top, 12).padding(.trailing, 16)
        }
    }

    private var upNext: [JfItem] { Array(player.queue.items.dropFirst(player.queue.index + 1)) }

    // MARK: Header

    private var header: some View {
        ZStack {
            Button(action: close) {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.down").font(.system(size: 12 * u, weight: .bold))
                    Text("Now Playing").font(.caption.weight(.semibold))
                }
                .foregroundStyle(ink.opacity(0.6))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.hover)
            .help("Close Now Playing (Esc)")
            .accessibilityLabel("Close Now Playing")
            HStack {
                Spacer()
                HStack(spacing: 6) {
                    styleButton
                    ThemePanelButton().buttonStyle(.hover)
                }
                .foregroundStyle(ink.opacity(0.6))
            }
            .padding(.trailing, 20)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(scrim)
    }

    // MARK: Left column

    private var leftColumn: some View {
        GeometryReader { geo in
            let side = max(180, min(geo.size.width - 80, geo.size.height * (idle ? 0.58 : 0.5)))
            VStack(spacing: 18) {
                Spacer(minLength: 0)
                art(side: side)
                VStack(spacing: 3) {
                    Text(player.item?.name ?? "Nothing playing").font(.title3.weight(.semibold)).lineLimit(1)
                        .explicitMark(player.item?.id ?? "")
                    ArtistLink(name: player.item?.albumArtist ?? player.item?.artists?.first ?? "",
                               id: (player.item?.albumArtists?.first ?? player.item?.artistItems?.first)?.id)
                        .foregroundStyle(ink.opacity(0.7)).lineLimit(1)
                }
                if let error = player.error { Text(error).scaledFont(.caption).foregroundStyle(.red) }
                controls.frame(maxWidth: min(side + 80, 460 * u))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 28)
            .frame(width: geo.size.width, height: geo.size.height)
            .onChange(of: side, initial: true) { controlScale = Self.scale(forCover: side) }
        }
        .frame(maxWidth: .infinity)
        .background(scrim)
        .animation(.easeInOut(duration: 0.35), value: idle)
    }

    /// The cover, with Favorite, Add to Playlist and View Album over it while the pointer is on it.
    private func art(side: CGFloat) -> some View {
        ArtworkView(itemId: artId, size: side, fillsFrame: true, animated: true)
            .frame(width: side, height: side)
            .overlay { CoverSliceOverlay(player: player, size: side).clipShape(ProportionalRoundedRectangle()) }
            .overlay { LoadingCoverOverlay(active: player.isWaitingToPlay, large: true).clipShape(ProportionalRoundedRectangle()) }
            .brightness(artHovering ? -0.25 : 0)
            .saturation(artHovering ? 0.7 : 1)
            .overlay {
                HStack(spacing: 14) {
                    // Both write to the server.
                    if !state.isOffline {
                        artButton(isFavorite ? "heart.fill" : "heart", label: isFavorite ? "Unfavorite" : "Favorite",
                                  tint: isFavorite ? MacTheme.favorite : .white, action: toggleFavorite)
                        artButton("text.badge.plus", label: "Add to playlist") { addingToPlaylist = true }
                    }
                    artButton("square.stack", label: "View album", action: viewAlbum)
                }
                .opacity(artHovering ? 1 : 0)
            }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
            .onHover { artHovering = $0 }
            .animation(.easeOut(duration: 0.2), value: artHovering)
            // Apple's artwork breathes with playback: full size while playing, eased back a
            // little when paused.
            .scaleEffect(player.isPaused ? 0.94 : 1)
            .animation(.spring(duration: 0.45, bounce: 0.25), value: player.isPaused)
    }

    private func artButton(_ symbol: String, label: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18 * u, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 48 * u, height: 48 * u)
                .background(Circle().fill(.ultraThinMaterial))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func toggleFavorite() { ui.toggleFavorite(player.item, client: state.client) }

    private func viewAlbum() {
        guard let albumId = player.item?.albumId, let client = state.client else { return }
        let show = showLibraryItem
        Task { @MainActor in
            // The whole album, so its page has the artist, year and everything else.
            guard let album = try? await client.item(id: albumId) else { return }
            close()
            // Through the shell's deep link, which switches to Music and Albums first.
            show?(album)
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 10) {
            progress
            if !idle {
                VStack(spacing: 14) {
                    transport
                    volume
                    secondary
                }
                .transition(.opacity)
            }
        }
    }

    @State private var scrubbing: Double?

    @ViewBuilder private var progress: some View {
        if player.isRadio {
            // A live stream has no length to scrub.
            Text("LIVE").font(.caption2.weight(.bold)).foregroundStyle(ink.opacity(0.8))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().stroke(ink.opacity(0.5)))
        } else {
            scrubber
        }
    }

    private var scrubber: some View {
        HStack(spacing: 8) {
            Text(clock(scrubbing.map { $0 * player.durationSeconds } ?? player.positionSeconds))
                .font(.caption2.monospacedDigit()).foregroundStyle(ink.opacity(0.6))
            MacSlider(value: scrubbing ?? (player.durationSeconds > 0 ? player.positionSeconds / player.durationSeconds : 0),
                      step: 5 / max(player.durationSeconds, 1), bigStep: 30 / max(player.durationSeconds, 1), height: 4 * u,
                      fill: ink, label: "Seek",
                      valueText: { "\(clock($0 * player.durationSeconds)) of \(clock(player.durationSeconds))" },
                      onChange: { scrubbing = $0 },
                      onCommit: { ratio in
                          Task {
                              await player.seek(to: ratio * player.durationSeconds)
                              scrubbing = nil
                          }
                      })
            Text(clock(player.durationSeconds)).font(.caption2.monospacedDigit()).foregroundStyle(ink.opacity(0.6))
        }
    }

    private var transport: some View {
        HStack(spacing: 26 * u) {
            Button { player.toggleShuffle() } label: { Image(systemName: "shuffle").font(.system(size: 16 * u)).overlay(alignment: .bottom) { OnDot(isOn: player.shuffle) } }
                .foregroundStyle(player.shuffle ? MacTheme.shared.accent : ink.opacity(0.7))
                .accessibilityLabel("Shuffle")
                .accessibilityValue(player.shuffle ? "On" : "Off")
            Button { Task { await player.previous() } } label: { Image(systemName: "backward.fill").font(.system(size: 22 * u)) }
                .accessibilityLabel("Previous")
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 22 * u))
                    .foregroundStyle(HexColor.prefersDarkInk(over: theme.accentHex) ? Color.black : Color.white)
                    .frame(width: 52 * u, height: 52 * u)
                    .background(Circle().fill(MacTheme.shared.accent))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPaused ? "Play" : "Pause")
            Button { Task { await player.next() } } label: { Image(systemName: "forward.fill").font(.system(size: 22 * u)) }
                .accessibilityLabel("Next")
            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.system(size: 16 * u))
                    .overlay(alignment: .bottom) { OnDot(isOn: player.repeatMode != .none) }
            }
            .foregroundStyle(player.repeatMode == .none ? ink.opacity(0.7) : MacTheme.shared.accent)
            .accessibilityLabel("Repeat")
            .accessibilityValue(player.repeatMode == .one ? "One" : player.repeatMode == .all ? "All" : "Off")
        }
        .buttonStyle(.hover)
    }

    private var volume: some View {
        HStack(spacing: 10) {
            Button { player.setMuted(!player.isMuted) } label: {
                Image(systemName: player.isMuted ? "speaker.slash.fill" : "speaker.fill")
            }
            .buttonStyle(.hover)
            .accessibilityLabel(player.isMuted ? "Unmute" : "Mute")
            MacSlider(value: Double(player.isMuted ? 0 : player.volume), height: 4 * u, fill: ink.opacity(0.6), label: "Volume") {
                if player.isMuted { player.setMuted(false) }
                player.setVolume(Float($0))
            }
            Image(systemName: "speaker.wave.3.fill")
        }
        .scaledFont(.caption)
        .foregroundStyle(ink.opacity(0.6))
    }

    private var secondary: some View {
        HStack {
            moreMenu
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.3)) { ui.rightPanel = wantsLyricsPanel ? .queue : .lyrics }
            } label: {
                Image(systemName: wantsLyricsPanel ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 17 * u))
                    .frame(width: 36, height: 30)
                    .background(Circle().fill(wantsLyricsPanel ? ink.opacity(0.18) : .clear))
            }
            .buttonStyle(.hover)
            .help(wantsLyricsPanel && !showingLyrics ? "No lyrics for this song. They show again for the next song that has them." : "Lyrics")
            .accessibilityLabel("Lyrics")
            .accessibilityValue(showingLyrics ? "Showing" : wantsLyricsPanel ? "No lyrics for this song" : "")
        }
    }

    /// The same actions as a track row's menu, then the rest the desktop's More menu has.
    private var moreMenu: some View {
        Menu {
            if let track = player.item {
                TrackMenuItems(track: track, favorite: ui.favoriteBinding(track.id), played: $playedOverride,
                               addingToPlaylist: $addingToPlaylist, nowPlaying: true)
            }
            Section {
                SleepTimerMenu(player: player)
                LyricsTimingMenu()
                if state.cascadePluginInfo.spotifyLink, player.item != nil, !state.isOffline {
                    Button("Link Spotify Track\u{2026}", systemImage: "link") { ui.linkingSpotify = true }
                }
            }
            Section {
                Button("Stop Playback", systemImage: "stop.fill") {
                    Task {
                        await player.stop()
                        close()
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17 * u))
                .frame(width: 36, height: 30)
        }
        .menuStyle(.button)
        .buttonStyle(.hover)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More")
    }

    // MARK: Right panel

    /// The queue always, with lyrics sliding over it.
    private var rightPanel: some View {
        ZStack {
            QueuePanel(player: player)
                // Room for the close chevron in the corner.
                .padding(.trailing, bar ? 30 : 0)
                .opacity(showingLyrics ? 0 : 1)
                .offset(x: showingLyrics ? -40 : 0)
                .allowsHitTesting(!showingLyrics)
            VStack(spacing: 8) {
                LyricsPanelHeader()
                    .padding(.leading, 24).padding(.trailing, bar ? 44 : 24)
                    .padding(.top, 10)
                MacLyricsBody(player: player)
                    .padding(.horizontal, 12)
            }
            .opacity(showingLyrics ? 1 : 0)
            .offset(x: showingLyrics ? 0 : 40)
            .allowsHitTesting(showingLyrics)
        }
        .frame(maxWidth: .infinity)
        .background(scrim)
        .clipped()
    }
}

/// The song's quality under its title (Flutter's QualityLine): each value over its caps
/// label. Asked of the server once per song, since queue items leave the file details out.
private struct QualityLine: View {
    let player: PlaybackService
    @Environment(AppState.self) private var state
    @State private var detail: (id: String, detail: MediaDetail?)?
    private static var cache: [String: MediaDetail] = [:]

    var body: some View {
        let id = player.item?.id ?? ""
        let pairs = NowPlayingQuality.of(detail?.id == id ? detail?.detail : nil, transcoding: player.isTranscoding,
                                         transcodeBitrate: player.streamingQuality.bitrate)
        HStack(alignment: .top, spacing: 22) {
            ForEach(pairs, id: \.label) { pair in
                VStack(alignment: .leading, spacing: 2) {
                    Text(pair.value).cx(.strong).foregroundStyle(Cx.text)
                    Text(pair.label).cx(.caps).foregroundStyle(Cx.text3)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .opacity(pairs.isEmpty ? 0 : 1)
        .animation(.easeOut(duration: 0.3), value: pairs.isEmpty)
        .task(id: id) {
            guard !id.isEmpty else { return }
            if let cached = Self.cache[id] { detail = (id, cached); return }
            let fetched = try? await state.client?.mediaDetail(itemId: id)
            guard !Task.isCancelled else { return }
            // ponytail: an unbounded cache cleared at 200 songs, as Flutter's.
            if Self.cache.count > 200 { Self.cache.removeAll() }
            if let fetched { Self.cache[id] = fetched }
            detail = (id, fetched)
        }
    }
}

// MARK: - More menu pieces

/// The desktop's sleep timer choices, as a submenu of More.
struct SleepTimerMenu: View {
    let player: PlaybackService

    var body: some View {
        Menu {
            switch player.sleepTimer {
            case .at(let date): Text("Pauses at \(date.formatted(date: .omitted, time: .shortened))")
            case .endOfTrack: Text("Pauses after this track")
            case .off: EmptyView()
            }
            ForEach([15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) Minutes") { player.setSleepTimer(minutes: minutes) }
            }
            Button("End of Current Track") { player.setSleepTimerAtEndOfTrack() }
            if player.sleepTimer != .off {
                Button("Turn Off", role: .destructive) { player.cancelSleepTimer() }
            }
        } label: {
            Label(player.sleepTimer == .off ? "Sleep Timer" : "Sleep Timer (On)",
                  systemImage: player.sleepTimer == .off ? "moon.zzz" : "moon.zzz.fill")
        }
    }
}

/// Nudges the lyrics against the audio, for an output (Bluetooth especially) where they run early
/// or late. The one lyric lead for every window: it is StyleTuning's lyricsDelay, which the
/// miniplayer reads too (the desktop's two windows once differed, 0.35 s and 0.225 s).
struct LyricsTimingMenu: View {
    var body: some View {
        // Counted from the default, which already leads a little: "in time" means as shipped,
        // and Reset goes back there, not to zero.
        let delay = StyleTuning.shared.values.lyricsDelay
        let standard = StyleTuning.Values().lyricsDelay
        let offset = delay - standard
        Menu {
            Text(abs(offset) < 0.001 ? "In time with the audio"
                 : "\(abs(offset), format: .number.precision(.fractionLength(2))) s \(offset > 0 ? "later" : "earlier")")
            Button("Later by 0.1 s", systemImage: "plus") { nudge(delay, 0.1) }
            Button("Earlier by 0.1 s", systemImage: "minus") { nudge(delay, -0.1) }
            if abs(offset) >= 0.001 {
                Button("Reset", systemImage: "arrow.counterclockwise") { StyleTuning.shared.values.lyricsDelay = standard }
            }
        } label: {
            Label("Lyrics Timing", systemImage: "timer")
        }
    }

    private func nudge(_ delay: Double, _ by: Double) {
        StyleTuning.shared.values.lyricsDelay = ((delay + by) * 20).rounded() / 20
    }
}

/// Hides the window's toolbar while it is on screen and puts it back after,
/// through the NSWindow, since SwiftUI's own toolbar visibility took the
/// traffic lights with it.
private struct ToolbarHider: NSViewRepresentable {
    final class Coordinator {
        weak var window: NSWindow?
        var wasVisible: Bool?
        var titleWas: NSWindow.TitleVisibility?
        var titleObservation: NSKeyValueObservation?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window, let toolbar = window.toolbar else { return }
            context.coordinator.window = window
            context.coordinator.wasVisible = toolbar.isVisible
            context.coordinator.titleWas = window.titleVisibility
            toolbar.isVisible = false
            window.titleVisibility = .hidden
            // SwiftUI writes the section's title back as the view updates;
            // keep the title bar empty while this is up.
            context.coordinator.titleObservation = window.observe(\.titleVisibility) { window, _ in
                if window.titleVisibility != .hidden { DispatchQueue.main.async { window.titleVisibility = .hidden } }
            }
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let wasVisible = coordinator.wasVisible { coordinator.window?.toolbar?.isVisible = wasVisible }
        coordinator.titleObservation = nil
        if let titleWas = coordinator.titleWas { coordinator.window?.titleVisibility = titleWas }
    }
}
