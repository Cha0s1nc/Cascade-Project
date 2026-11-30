import SwiftUI
import CascadeKit
#if os(macOS)
import AppKit
#endif

/// Push a library item onto the current tab's stack. Set by TabStack; nil
/// where there is no stack to push onto (the Now Playing sheet, the tvOS
/// Now Playing tab), and the Go to entries hide there.
extension EnvironmentValues {
    @Entry var openItem: ((JfItem) -> Void)? = nil
}

extension View {
    /// The long-press menu for a track, the same everywhere a track is listed.
    func trackContextMenu(_ track: JfItem) -> some View {
        modifier(TrackContextMenu(track: track))
    }
}

/// The long-press menu on a track row: TrackMenuItems, plus the state and the
/// Add to Playlist sheet those items need.
private struct TrackContextMenu: ViewModifier {
    let track: JfItem
    @Environment(AppState.self) private var state
    /// Local, because the row's item is a snapshot the server's answer does
    /// not update. Nil until toggled here.
    @State private var favorite: Bool?
    @State private var played: Bool?
    @State private var addingToPlaylist = false

    func body(content: Content) -> some View {
        #if os(macOS)
        // The window's one host (MacRootView, the overlay, a table) presents
        // Add to Playlist, Media Info and the delete dialog. A host per row put
        // two sheets, a dialog and an alert on every row, and SwiftUI merged
        // all of them on each frame of a scroll: lists scrolled at ~13 fps.
        content.contextMenu {
            TrackMenuItems(track: track, favorite: $favorite, played: $played,
                           addingToPlaylist: $addingToPlaylist)
        }
        #else
        content.contextMenu {
            TrackMenuItems(track: track, favorite: $favorite, played: $played,
                           addingToPlaylist: $addingToPlaylist)
        }
        // Passed explicitly: a sheet is its own presentation, and the picker
        // reads the client from AppState.
        .sheet(isPresented: $addingToPlaylist) {
            AddToPlaylistSheet(track: track).environment(state)
        }
        #endif
    }
}

/// A track's actions, shared by the row long-press menu and Now Playing's ···
/// menu so the two cannot drift apart. Grouped in sections so a new entry is
/// one more Button in the right group. The caller owns the state (so Now
/// Playing's heart and this menu's Favorite agree) and presents the Add to
/// Playlist sheet, which cannot live inside a menu.
struct TrackMenuItems: View {
    let track: JfItem
    /// Overrides of the track's snapshot, nil until toggled.
    @Binding var favorite: Bool?
    @Binding var played: Bool?
    @Binding var addingToPlaylist: Bool
    /// The Now Playing menu: adds Stop and Clear Queue (Mac).
    var nowPlaying = false
    @Environment(AppState.self) private var state
    @Environment(\.openItem) private var openItem

    private var isFavorite: Bool { favorite ?? track.userData?.isFavorite ?? false }
    private var isPlayed: Bool { played ?? track.userData?.played ?? false }
    private var artist: JfNameId? { track.albumArtists?.first ?? track.artistItems?.first }

    var body: some View {
        #if os(macOS)
        MacTracksMenu(tracks: [track], nowPlaying: nowPlaying, favorite: $favorite, played: $played,
                      addingToPlaylist: $addingToPlaylist)
        #else
        iosBody
        #endif
    }

    @ViewBuilder
    private var iosBody: some View {
        Section {
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                Task { await state.player?.playNext([track]) }
            }
            Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") {
                Task { await state.player?.addToQueue([track]) }
            }
            // Offline Mode leaves out what needs the server, as the desktop does.
            if !state.isOffline {
                Button("Instant Mix", systemImage: "wand.and.stars") {
                    Task { await state.player?.playInstantMix(from: track.id) }
                }
                // Picked in Control Devices; the desktop's "Play on <device>".
                if let device = state.controlledDevice {
                    Button("Play on \(device.name)", systemImage: "hifispeaker") {
                        Task { try? await state.client?.play([track.id], on: device.id) }
                    }
                }
            }
        }
        if !state.isOffline {
            Section {
                Button(isFavorite ? "Unfavorite" : "Favorite", systemImage: isFavorite ? "heart.slash" : "heart") {
                    toggleFavorite()
                }
                Button(isPlayed ? "Mark as Unplayed" : "Mark as Played",
                       systemImage: isPlayed ? "circle" : "checkmark.circle") {
                    togglePlayed()
                }
                Button("Add to Playlist…", systemImage: "text.badge.plus") {
                    addingToPlaylist = true
                }
            }
        }
        if openItem != nil {
            Section {
                if let albumId = track.albumId {
                    Button("Go to Album", systemImage: "square.stack") { go(to: albumId) }
                }
                if let artist {
                    Button("Go to Artist", systemImage: "music.mic") { go(to: artist.id) }
                }
            }
        }
    }

    /// Flips only once the server has accepted it (CODEMAP rule 1).
    private func toggleFavorite() {
        guard let client = state.client else { return }
        let target = !isFavorite
        Task {
            do {
                try await client.setFavorite(target, itemId: track.id)
                favorite = target
            } catch {
                announceWriteFailed(target ? "add to Favorites" : "remove from Favorites")
            }
        }
    }

    /// Same rule as the favorite: only once the server has said yes.
    private func togglePlayed() {
        guard let client = state.client else { return }
        let target = !isPlayed
        Task {
            do {
                try await client.setPlayed(target, itemId: track.id)
                played = target
            } catch {
                announceWriteFailed(target ? "mark as played" : "mark as unplayed")
            }
        }
    }

    /// Fetched rather than built from the track's album name and id: the
    /// album and artist pages read fields a track does not carry.
    private func go(to id: String) {
        guard let client = state.client, let openItem else { return }
        Task {
            if let item = try? await client.item(id: id) { openItem(item) }
        }
    }
}

extension View {
    /// The long-press menu for an album, artist or playlist tile, the desktop's
    /// card menu (src/core/context-menu.ts): play it, queue it, mix from it,
    /// favorite it, add it to a playlist, go to its artist.
    func itemContextMenu(_ item: JfItem) -> some View {
        modifier(ItemContextMenu(item: item))
    }
}

private struct ItemContextMenu: ViewModifier {
    let item: JfItem
    @Environment(AppState.self) private var state
    @Environment(\.openItem) private var openItem
    /// Local override of the tile's snapshot, nil until toggled here.
    @State private var favorite: Bool?
    /// The tracks to add, fetched when Add to Playlist is picked; set, the
    /// sheet shows.
    @State private var playlistTracks: [JfItem] = []
    @State private var addingToPlaylist = false

    private var isFavorite: Bool { favorite ?? item.userData?.isFavorite ?? false }
    private var artist: JfNameId? { item.type == "MusicAlbum" ? item.albumArtists?.first : nil }
    #if os(macOS)
    private let offlineLabel = "Download for Offline"
    #else
    private let offlineLabel = "Download"
    #endif

    func body(content: Content) -> some View {
        content.contextMenu {
            Section {
                Button("Play", systemImage: "play") {
                    withTracks { await state.player?.play($0) }
                }
                Button("Shuffle", systemImage: "shuffle") {
                    withTracks { await playShuffled($0, on: state.player) }
                }
            }
            Section {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    withTracks { await state.player?.playNext($0) }
                }
                Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") {
                    withTracks { await state.player?.addToQueue($0) }
                }
                // Offline Mode leaves out what needs the server, as the desktop does.
                if !state.isOffline {
                    if let device = state.controlledDevice, let client = state.client {
                        // The ids go in the query string, which Jellyfin caps at 8 KB: 200 is about 6.6 KB,
                        // so a bigger artist starts with its first 200 (as on the desktop).
                        Button("Play on \(device.name)", systemImage: "hifispeaker") {
                            withTracks { tracks in try? await client.play(Array(tracks.prefix(200)).map(\.id), on: device.id) }
                        }
                    }
                    Button("Instant Mix", systemImage: "wand.and.stars") {
                        Task { await state.player?.playInstantMix(from: item.id) }
                    }
                }
            }
            if !state.isOffline {
                Section {
                    Button(isFavorite ? "Unfavorite" : "Favorite", systemImage: isFavorite ? "heart.slash" : "heart") {
                        toggleFavorite()
                    }
                    Button("Add to Playlist\u{2026}", systemImage: "text.badge.plus") {
                        withTracks { tracks in
                            playlistTracks = tracks
                            addingToPlaylist = true
                        }
                    }
                }
            }
            #if os(iOS) || os(macOS)
            if let offline = state.offline, item.type == "MusicAlbum" || item.type == "Playlist" {
                if offline.isDownloaded(item.id) {
                    Button("Remove Download", systemImage: "trash", role: .destructive) {
                        Task { await offline.remove(item.id) }
                    }
                } else if !state.isOffline {
                    // "for Offline" on the Mac, beside its Download... that saves the files to a folder.
                    Button(offlineLabel, systemImage: "arrow.down.circle") {
                        Task { await state.download(item) }
                    }
                }
            }
            #endif
            if let artist, openItem != nil {
                Button("Go to Artist", systemImage: "music.mic") {
                    guard let client = state.client, let openItem else { return }
                    Task { if let found = try? await client.item(id: artist.id) { openItem(found) } }
                }
            }
            #if os(macOS)
            MacItemMenuExtras(item: item, deletingPlaylist: Binding(
                get: { trackActions?.deletingPlaylist?.id == item.id },
                set: { trackActions?.deletingPlaylist = $0 ? item : nil }))
            #endif
        }
        #if os(macOS)
        // Presented by the window's one host (trackActionHost): a sheet and a
        // dialog on every tile were merged by SwiftUI on each frame of a
        // scroll, and grids scrolled at ~13 fps.
        .onChange(of: addingToPlaylist) { _, on in
            guard on else { return }
            addingToPlaylist = false
            trackActions?.playlistTracks = playlistTracks
            trackActions?.addingToPlaylist = true
        }
        #else
        .sheet(isPresented: $addingToPlaylist) {
            AddToPlaylistSheet(tracks: playlistTracks).environment(state)
        }
        #endif
    }

    #if os(macOS)
    @Environment(\.trackActions) private var trackActions
    #endif


    /// The tile's songs, fetched when an action needs them: a grid of albums
    /// does not carry its tracks, and fetching them all up front would cost a
    /// request per tile for menus nobody opens.
    private func withTracks(_ action: @escaping @MainActor ([JfItem]) async -> Void) {
        guard let client = state.client else { return }
        Task {
            let tracks = await tracksOf(item, client: client)
            guard !tracks.isEmpty else { return }
            await action(tracks)
        }
    }

    /// Flips only once the server has accepted it (CODEMAP rule 1).
    private func toggleFavorite() {
        guard let client = state.client else { return }
        let target = !isFavorite
        Task {
            do {
                try await client.setFavorite(target, itemId: item.id)
                favorite = target
            } catch {
                announceWriteFailed(target ? "add to Favorites" : "remove from Favorites")
            }
        }
    }
}

/// A tab's navigation stack with a path, so the track menu's Go to entries
/// can push onto it.
struct TabStack<Content: View>: View {
    /// An item to push as soon as the stack is up, then cleared: how a deep
    /// link lands on a page in a section that was not showing (the Mac shell).
    var opening: Binding<JfItem?>?
    @ViewBuilder let content: Content
    @State private var path = NavigationPath()
    @State private var shown = false

    init(opening: Binding<JfItem?>? = nil, @ViewBuilder content: () -> Content) {
        self.opening = opening
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .libraryToolbar()
                .appNavigation()
                .cxPageBackground()
        }
        #if os(macOS)
        // On the stack, not a page, so it outlives the page it pops. The system Back is
        // hidden on pushed pages (appNavigation) since its glass bubble can't be turned off.
        .toolbar {
            if !path.isEmpty {
                FlatToolbarButton(symbol: "chevron.left", help: "Back",
                                  shortcut: KeyboardShortcut("[", modifiers: .command)) { path.removeLast() }
            }
        }
        #endif
        .environment(\.openItem) { path.append($0) }
        .onAppear { shown = true; take() }
        .onChange(of: opening?.wrappedValue) { if shown { take() } }
    }

    /// Pushes the opened item, a turn of the run loop later: a stack in the
    /// Mac's split view keeps a path set before it is on screen but still
    /// shows its root, which is why a link into another section took two clicks.
    private func take() {
        guard let item = opening?.wrappedValue else { return }
        opening?.wrappedValue = nil
        Task { @MainActor in path.append(item) }
    }
}

/// An artist's name that opens their page, like the desktop's artist links.
/// Plain text where nothing can navigate (or on tvOS, where it would steal focus).
struct ArtistLink: View {
    let name: String
    let id: String?
    @Environment(AppState.self) private var state
    @Environment(\.openItem) private var openItem
    @Environment(\.showLibraryItem) private var showLibraryItem
    @State private var hovering = false

    var body: some View {
        #if os(tvOS)
        Text(name)
        #else
        if let id, !name.isEmpty, showLibraryItem != nil || openItem != nil {
            Button { open(id) } label: { Text(name).underline(hovering) }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                #if os(macOS)
                .pointerStyle(.link)
                #endif
                .accessibilityHint("Opens the artist")
        } else {
            Text(name)
        }
        #endif
    }

    private func open(_ id: String) {
        guard let client = state.client else { return }
        let (show, push) = (showLibraryItem, openItem)
        Task { @MainActor in
            guard let artist = try? await client.item(id: id) else { return }
            if state.nowPlayingOpen { withAnimation(Motion.nowPlaying) { state.nowPlayingOpen = false } }
            if let show { show(artist) } else { push?(artist) }
        }
    }
}

/// An album's, artist's or playlist's songs, fetched when something asks to play them:
/// a list's item does not carry its tracks. Empty for anything else, or on failure.
@MainActor
func tracksOf(_ item: JfItem, client: JellyfinClient?) async -> [JfItem] {
    guard let client else { return [] }
    switch item.type {
    case "MusicAlbum": return (try? await client.tracks(inAlbum: item.id)) ?? []
    case "MusicArtist": return (try? await client.tracks(byArtist: item.id)) ?? []
    case "Playlist": return (try? await client.tracks(inPlaylist: item.id)) ?? []
    default: return []
    }
}
