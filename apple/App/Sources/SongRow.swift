import SwiftUI
import CascadeKit

// Lists of songs (a playlist, Songs, History, a download) the way Apple Music
// draws them on iPhone: full-width rows straight on the page, no card around
// them, a hairline that starts under the title, and a ··· button for the song's
// menu. tvOS keeps its focusable TrackRow buttons.

/// One song in a list. Tap plays; the ··· and a long press open its menu.
struct SongRow: View {
    let track: JfItem
    /// Off for a song that cannot play right now (not downloaded yet, offline).
    var ready = true
    let play: () -> Void

    #if os(iOS)
    @Environment(AppState.self) private var state
    @Environment(\.editMode) private var editMode
    /// Overrides of the row's snapshot, as in TrackContextMenu.
    @State private var favorite: Bool?
    @State private var played: Bool?
    @State private var addingToPlaylist = false

    var body: some View {
        let current = state.player?.item?.id == track.id
        HStack(spacing: 0) {
            Button(action: play) {
                HStack(spacing: 14) {
                    ArtworkView(itemId: track.albumId ?? track.id, size: 48)
                        .overlay { if current { playingMark } }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.name ?? "Unknown")
                            .font(.cxBody(16))
                            .foregroundStyle(current ? Cx.accent : Cx.text)
                            .lineLimit(1)
                            .explicitMark(track.id)
                        Text(track.songArtist)
                            .font(.cxBody(13))
                            .foregroundStyle(Cx.text2)
                            .lineLimit(1)
                    }
                    // Where the row's hairline starts, as in Apple Music: under the title.
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    Spacer(minLength: 8)
                    if !ready { NotDownloadedMark() }
                }
                .contentShape(Rectangle())
            }
            .disabled(!ready)
            .opacity(ready ? 1 : 0.5)
            .accessibilityElement(children: .combine)
            // The delete and drag handles take its place while editing.
            if editMode?.wrappedValue.isEditing != true {
                Menu { menuItems } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Cx.text2)
                        .frame(width: 44, height: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More for \(track.name ?? "this song")")
            }
        }
        // Each button answers for itself: with the list's own style the whole row is one button.
        .buttonStyle(.plain)
        .contextMenu { menuItems }
        .sheet(isPresented: $addingToPlaylist) { AddToPlaylistSheet(track: track).environment(state) }
        .songListRow()
    }

    private var menuItems: some View {
        TrackMenuItems(track: track, favorite: $favorite, played: $played, addingToPlaylist: $addingToPlaylist)
    }

    private var playingMark: some View {
        ZStack {
            Color.black.opacity(0.45)
            Image(systemName: "waveform")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.variableColor.iterative, isActive: state.player?.isPaused == false)
        }
        .clipShape(ProportionalRoundedRectangle())
        .accessibilityLabel("Now playing")
    }
    #else
    var body: some View {
        Button(action: play) {
            HStack {
                TrackRow(track: track)
                if !ready { NotDownloadedMark() }
            }
        }
        .buttonStyle(.plain)
        .disabled(!ready)
    }
    #endif
}

/// Beside a song or episode of a download that is not on this device yet.
struct NotDownloadedMark: View {
    var body: some View {
        Image(systemName: "arrow.down.circle.dotted")
            .foregroundStyle(.secondary)
            .accessibilityLabel("Not downloaded yet")
    }
}

extension View {
    /// A list on the page itself rather than in a grouped card, on iPhone and iPad.
    @ViewBuilder func songList() -> some View {
        #if os(iOS)
        listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
        #else
        self
        #endif
    }

    /// A row of `songList`: the page's margins, no background of its own.
    @ViewBuilder func songListRow() -> some View {
        #if os(iOS)
        listRowInsets(EdgeInsets(top: 7, leading: 20, bottom: 7, trailing: 8))
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Cx.line)
        #else
        self
        #endif
    }

    /// The page's header inside a `songList`: edge to edge, no hairline.
    @ViewBuilder func songListHeader() -> some View {
        #if os(iOS)
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        #else
        self
        #endif
    }
}

#if os(iOS)
/// Play and Shuffle, side by side and equally wide, over a list of songs.
struct PlayShuffleButtons: View {
    let play: () -> Void
    let shuffle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            PillButton("Play", symbol: "play.fill", primary: true, wide: true, action: play)
            PillButton("Shuffle", symbol: "shuffle", wide: true, action: shuffle)
        }
        .buttonStyle(.plain)
    }
}
#endif
