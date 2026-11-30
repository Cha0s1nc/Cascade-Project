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
        // In the window body, it slides up from behind the player bar rather than over it. Only
        // the bottom edge clips: with the title bar hidden the background runs up under it.
        .clipShape(OpenTop())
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
        .animation(Motion.nowPlaying, value: state.nowPlayingOpen)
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
    /// Focus's controls fade after 3 s without a sign of life while something is playing
    /// (Flutter's _idle); the hairline of progress stays.
    @State private var idle = false
    @State private var wake = 0
    @State private var artHovering = false
    @AppStorage(MacNowPlayingUI.layoutKey) private var layout = MacNowPlayingUI.Layout.bar
    @AppStorage(MacNowPlayingUI.hidesTitleBarKey) private var hidesTitleBar = true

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
            // Up under the title bar, which Now Playing hides (or shows through, see hidesTitleBar).
            background.ignoresSafeArea(edges: .top)
            if let tab = ui.editing {
                editor(tab)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else if bar {
                splitLayout(under: false)
            } else if layout == .focus {
                focusLayout
            } else {
                splitLayout(under: true)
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
        // Player bar stays hides it too unless the Style menu says to keep it (Now Playing >
        // Hide the title bar); the full-window layouts always do.
        .background { if !bar || hidesTitleBar { ToolbarHider() } }
        .onContinuousHover { _ in poke() }
        .simultaneousGesture(TapGesture().onEnded { poke() })
        .task(id: wake) {
            idle = false
            // Paused is not idle: hiding the controls of something that is going nowhere reads as
            // broken, and pause is when you are most likely to reach for them.
            guard !player.isPaused else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, !player.isPaused else { return }
            withAnimation(.linear(duration: Motion.long)) { idle = true }
        }
        // Pausing brings the controls back. Playing restarts the hide timer only when they are
        // showing: a song starting by itself (a crossfade, the next track) leaves hidden
        // controls hidden, so the cover slice plays over a clean screen (the desktop does the same).
        // Closing Now Playing closes the Style menu with it; the next open is the song again.
        .onDisappear { ui.editing = nil }
        .onChange(of: player.isPaused) { _, paused in
            if paused { if idle { withAnimation(.linear(duration: Motion.long)) { idle = false } } }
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
        if idle { withAnimation(.linear(duration: Motion.long)) { idle = false } }
        wake += 1
    }

    /// Esc and the chevrons: the Style menu first, when it is open, then Now Playing.
    private func close() {
        if ui.editing != nil { return ui.stopEditing() }
        withAnimation(Motion.nowPlaying) { state.nowPlayingOpen = false }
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
                    .modifier(MenuSlideIn())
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

    // MARK: Layouts

    /// Flutter's _split, for Player bar stays and Controls under the art alike: the art stack,
    /// title, artist and album, and the quality line on the left (5 parts), lyrics or the queue
    /// on the right (7 parts). Under the art adds the transport under them (width: the cover
    /// plus 60) and the Lyrics/Queue switcher top right, since the player bar is gone.
    private func splitLayout(under: Bool) -> some View {
        GeometryReader { geo in
            let side = max(160, min(340 * zoom, geo.size.height * (under ? 0.36 : 0.42)))
            let inner = geo.size.width * 0.9 - 32
            HStack(spacing: 32) {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    ZStack(alignment: .leading) {
                        ArtStack(song: player.item ?? JfItem(id: ""), next: upNext, size: side, showsFront: false)
                        art(side: side)
                    }
                    titleBlock.padding(.top, 26)
                    QualityLine(player: player).padding(.top, 14)
                    if let error = player.error { Text(error).cx(.small).foregroundStyle(.red).padding(.top, 10) }
                    if under {
                        underControls(compact: false).frame(width: side + 60).padding(.top, 26)
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: inner * 5 / 12, alignment: .leading)
                rightPanel
                    .frame(width: inner * 7 / 12)
            }
            .padding(.leading, geo.size.width * 0.06)
            .padding(.trailing, geo.size.width * 0.04)
            // Under the art fills the window, so it clears the traffic lights as Flutter's clears its title bar.
            .padding(.top, under ? 64 : 12)
            .padding(.bottom, under ? 24 : 0)
        }
        .overlay(alignment: .topTrailing) { topRight(switcher: under).padding(.top, under ? 16 : 12).padding(.trailing, under ? 20 : 16) }
    }

    /// Flutter's _focus: the lyrics alone, big, with the song in a corner, a hairline of progress
    /// along the bottom, and compact controls that fade out when the pointer rests.
    private var focusLayout: some View {
        ZStack {
            VStack(spacing: 8) {
                LyricsPanelHeader().opacity(idle ? 0 : 1)
                MacLyricsBody(player: player)
                    // Flutter's 54 pt over the usual 30.
                    .environment(\.lyricScale, 1.8)
            }
            .frame(maxWidth: 1100)
            .padding(EdgeInsets(top: 52, leading: 80, bottom: 72, trailing: 80))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 12) {
                ArtworkView(itemId: artId, size: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(player.item?.name ?? "").font(.cxBody(14 * zoom, .semibold)).foregroundStyle(Cx.text).lineLimit(1)
                    Text(player.item?.albumArtist ?? player.item?.artists?.first ?? "").font(.cxBody(12 * zoom)).foregroundStyle(Cx.text2).lineLimit(1)
                }
            }
            .padding(.leading, 24).padding(.top, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            topRight(switcher: false)
                .opacity(idle ? 0 : 1)
                .padding(.top, 16).padding(.trailing, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            VStack(spacing: 0) {
                underControls(compact: true).frame(width: 520).opacity(idle ? 0 : 1).padding(.bottom, 12)
                GeometryReader { g in
                    let ratio = player.durationSeconds > 0 ? min(1, max(0, player.positionSeconds / player.durationSeconds)) : 0
                    ZStack(alignment: .leading) {
                        Cx.text.opacity(0.1)
                        Cx.accent.frame(width: g.size.width * ratio)
                    }
                }
                .frame(height: 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .animation(.linear(duration: Motion.long), value: idle)
    }

    /// Top right: Lyrics and Queue when nothing else switches them (Flutter's _TopRight), the
    /// Style brush, and the close chevron (Flutter closes from its title bar, which this hides).
    private func topRight(switcher: Bool) -> some View {
        HStack(spacing: 8) {
            if switcher { panelSwitcher }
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
    }

    private var panelSwitcher: some View {
        HStack(spacing: 0) {
            ForEach([(MacNowPlayingUI.RightPanel.lyrics, "Lyrics", "quote.bubble"), (.queue, "Queue", "list.bullet")], id: \.1) { panel, label, icon in
                let on = ui.rightPanel == panel
                Button {
                    withAnimation(Motion.outCubic(Motion.slow)) { ui.rightPanel = panel }
                } label: {
                    Label(label, systemImage: icon)
                        .font(.cxBody(12 * zoom, .medium))
                        .foregroundStyle(on ? Cx.accent : Cx.text2)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(on ? Cx.accentTint : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .help(panel == .lyrics && on && !showingLyrics ? "No lyrics for this song. They show again for the next song that has them." : label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Cx.surface.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
    }

    /// The title (opens the album, underlined under the pointer), then artist and album.
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            NPLink(action: player.item?.albumId == nil ? nil : { viewAlbum() }) { (on: Bool) in
                Text(player.item?.name ?? "Nothing playing").underline(on, color: Cx.text3)
                    .cx(.title).foregroundStyle(Cx.text)
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .explicitMark(player.item?.id ?? "")
            }
            HStack(spacing: 0) {
                ArtistLink(name: player.item?.albumArtist ?? player.item?.artists?.first ?? "",
                           id: (player.item?.albumArtists?.first ?? player.item?.artistItems?.first)?.id)
                    .lineLimit(1)
                if let album = player.item?.album {
                    Text(" \u{00B7} ").foregroundStyle(Cx.text3)
                    NPLink(action: { viewAlbum() }) { (on: Bool) in
                        Text(album).foregroundStyle(on ? Cx.text : Cx.text2).lineLimit(1)
                    }
                }
            }
            .font(.cxBody(14 * zoom))
            .foregroundStyle(Cx.text2)
        }
    }

    private var upNext: [JfItem] { Array(player.queue.items.dropFirst(player.queue.index + 1)) }

    /// The cover; under the pointer it dims and Favorite, Add to Playlist and View Album come up
    /// (Flutter's _ArtActions).
    private func art(side: CGFloat) -> some View {
        ArtworkView(itemId: artId, size: side, fillsFrame: true, animated: true)
            .frame(width: side, height: side)
            .overlay { CoverSliceOverlay(player: player, size: side).clipShape(ProportionalRoundedRectangle()) }
            .overlay { LoadingCoverOverlay(active: player.isWaitingToPlay, large: true).clipShape(ProportionalRoundedRectangle()) }
            .overlay {
                ZStack {
                    Color.black.opacity(0.45)
                    HStack(spacing: 14) {
                        // Both write to the server.
                        if !state.isOffline {
                            ArtAction(symbol: isFavorite ? "heart.fill" : "heart", label: isFavorite ? "Unfavorite" : "Favorite",
                                      tint: isFavorite ? MacTheme.favorite : .white, action: toggleFavorite)
                            ArtAction(symbol: "plus", label: "Add to playlist") { addingToPlaylist = true }
                        }
                        ArtAction(symbol: "opticaldisc", label: "View album", action: viewAlbum)
                    }
                }
                .clipShape(ProportionalRoundedRectangle())
                .opacity(artHovering ? 1 : 0)
                .allowsHitTesting(artHovering)
            }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
            .onHover { artHovering = $0 }
            .animation(.easeOut(duration: Motion.base), value: artHovering)
            // Apple's artwork breathes with playback: full size while playing, eased back a
            // little when paused.
            .scaleEffect(player.isPaused ? 0.94 : 1)
            .animation(.spring(duration: 0.45, bounce: 0.25), value: player.isPaused)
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

    @State private var scrubbing: Double?

    /// Flutter's _UnderControls: times either side of a thin bar, then shuffle, previous, the
    /// play circle, next and repeat; then Like and More at the left, volume at the right.
    /// Compact (Focus) drops the last row and a size off the play circle.
    private func underControls(compact: Bool) -> some View {
        VStack(spacing: 0) {
            if player.isRadio {
                // A live stream has no length to scrub.
                Text("LIVE").font(.caption2.weight(.bold)).foregroundStyle(ink.opacity(0.8))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().stroke(ink.opacity(0.5)))
            } else {
                HStack(spacing: 0) {
                    Text(clock(scrubbing.map { $0 * player.durationSeconds } ?? player.positionSeconds))
                        .frame(width: 40, alignment: .leading)
                    MacSlider(value: scrubbing ?? (player.durationSeconds > 0 ? player.positionSeconds / player.durationSeconds : 0),
                              step: 5 / max(player.durationSeconds, 1), bigStep: 30 / max(player.durationSeconds, 1), height: 4,
                              fill: ink, label: "Seek",
                              valueText: { "\(clock($0 * player.durationSeconds)) of \(clock(player.durationSeconds))" },
                              onChange: { scrubbing = $0 },
                              onCommit: { ratio in
                                  Task {
                                      await player.seek(to: ratio * player.durationSeconds)
                                      scrubbing = nil
                                  }
                              })
                    Text(clock(player.durationSeconds))
                        .frame(width: 40, alignment: .trailing)
                }
                .font(.cxBody(11 * zoom).monospacedDigit())
                .foregroundStyle(Cx.text3)
            }
            HStack(spacing: 20) {
                Button { player.toggleShuffle() } label: {
                    Image(systemName: "shuffle").font(.system(size: 17 * zoom, weight: .semibold))
                        .overlay(alignment: .bottom) { OnDot(isOn: player.shuffle) }
                }
                .foregroundStyle(player.shuffle ? Cx.accent : Cx.text2)
                .help("Shuffle")
                .accessibilityLabel("Shuffle")
                .accessibilityValue(player.shuffle ? "On" : "Off")
                Button { Task { await player.previous() } } label: { Image(systemName: "backward.fill").font(.system(size: 24 * zoom)) }
                    .foregroundStyle(Cx.text)
                    .help("Previous")
                    .accessibilityLabel("Previous")
                Button { player.togglePlayPause() } label: {
                    let d = (compact ? 48 : 60) * zoom
                    Image(systemName: player.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: d * 0.4))
                        .foregroundStyle(HexColor.prefersDarkInk(over: theme.accentHex) ? Color.black : Color.white)
                        .frame(width: d, height: d)
                        .background(Circle().fill(Cx.accent))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPaused ? "Play" : "Pause")
                Button { Task { await player.next() } } label: { Image(systemName: "forward.fill").font(.system(size: 24 * zoom)) }
                    .foregroundStyle(Cx.text)
                    .help("Next")
                    .accessibilityLabel("Next")
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.system(size: 17 * zoom, weight: .semibold))
                        .overlay(alignment: .bottom) { OnDot(isOn: player.repeatMode != .none) }
                }
                .foregroundStyle(player.repeatMode == .none ? Cx.text2 : Cx.accent)
                .help("Repeat")
                .accessibilityLabel("Repeat")
                .accessibilityValue(player.repeatMode == .one ? "One" : player.repeatMode == .all ? "All" : "Off")
            }
            .buttonStyle(.hover)
            .padding(.top, 8)
            if !compact {
                HStack(spacing: 6) {
                    if !state.isOffline {
                        Button(action: toggleFavorite) {
                            Image(systemName: isFavorite ? "heart.fill" : "heart").font(.system(size: 16 * zoom))
                        }
                        .foregroundStyle(isFavorite ? MacTheme.favorite : Cx.text2)
                        .help(isFavorite ? "Unfavorite" : "Favorite")
                        .accessibilityLabel(isFavorite ? "Unfavorite" : "Favorite")
                    }
                    moreMenu.foregroundStyle(Cx.text2)
                    Spacer()
                    Button { player.setMuted(!player.isMuted) } label: {
                        Image(systemName: player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 14 * zoom))
                    }
                    .foregroundStyle(Cx.text2)
                    .help(player.isMuted ? "Unmute" : "Mute")
                    .accessibilityLabel(player.isMuted ? "Unmute" : "Mute")
                    MacSlider(value: Double(player.isMuted ? 0 : player.volume), height: 4, fill: Cx.text2, label: "Volume") {
                        if player.isMuted { player.setMuted(false) }
                        player.setVolume(Float($0))
                    }
                    .frame(width: 110)
                }
                .buttonStyle(.hover)
                .padding(.top, 10)
            }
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
            Image(systemName: "ellipsis").font(.system(size: 16 * zoom))
                .frame(width: 30, height: 26)
        }
        .menuStyle(.button)
        .buttonStyle(.hover)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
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
                .offset(x: showingLyrics ? 40 : 0)
                .allowsHitTesting(!showingLyrics)
            VStack(spacing: 8) {
                LyricsPanelHeader()
                    .padding(.leading, 24).padding(.trailing, bar ? 44 : 24)
                    .padding(.top, 10)
                MacLyricsBody(player: player)
                    .padding(.horizontal, 12)
            }
            .opacity(showingLyrics ? 1 : 0)
            .offset(x: showingLyrics ? 0 : -40)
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

/// A title or album name that opens its page, as Flutter's _Link: the caller styles it by hover.
private struct NPLink<Label: View>: View {
    let action: (() -> Void)?
    @ViewBuilder let label: (Bool) -> Label
    @State private var hovering = false

    var body: some View {
        if let action {
            Button(action: action) { label(hovering) }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .pointerStyle(.link)
        } else {
            label(false)
        }
    }
}

/// One of the cover's hover buttons (Flutter's _ArtActions btn): a 48 pt white-glass circle
/// that brightens and grows a little under the pointer.
private struct ArtAction: View {
    let symbol: String
    let label: String
    var tint: Color = .white
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 48, height: 48)
                .background(Circle().fill(.white.opacity(hovering ? 0.28 : 0.16)))
                .contentShape(Circle())
                .scaleEffect(hovering ? 1.06 : 1)
                .animation(.easeOut(duration: Motion.fast), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .cxTip(label)
        .accessibilityLabel(label)
    }
}

/// The Style menu's column arriving beside the lyrics, as Flutter's editor: it waits the first
/// fifth of Motion.long, then fades in from 32 pt to the left on the editor curve.
private struct MenuSlideIn: ViewModifier {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown || reduceMotion ? 0 : -32)
            .onAppear {
                withAnimation(Motion.editor(Motion.long * 0.78).delay(Motion.long * 0.22)) { shown = true }
            }
    }
}

/// A clip for the bottom edge only (and the sides): the top stays open, so a background that
/// runs up under the hidden title bar is not cut off there.
private struct OpenTop: Shape {
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY - 400, width: rect.width, height: rect.height + 400))
    }
}
