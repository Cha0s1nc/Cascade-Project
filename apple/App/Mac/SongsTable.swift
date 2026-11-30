import SwiftUI
import CascadeKit

// The Mac's Songs screen: the same rows as a playlist (TrackListRow), as the desktop and
// Flutter draw it. SongsView owns the loading, the persisted sort and Play / Shuffle All;
// this is only how that list is drawn. Sorting is the header's menu.

extension SongsView {
    /// Personality v1 (the Penpot "Mac / Songs" board): the page header with its voice line,
    /// sort, Play and Shuffle, the filter chips, then the list on the page's background.
    @MainActor var macContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            CxPageHeader(title: "Songs", voice: songsVoice) {
                SortMenu(fields: [(SongSortField.name, "Title"), (.artist, "Artist"), (.album, "Album"),
                                  (.added, "Date Added"), (.played, "Date Last Played")],
                         field: Binding(get: { sortField }, set: { sortField = $0; sortDirection = $0.defaultDirection }),
                         direction: Binding(get: { sortDirection }, set: { sortDirection = $0 }), chip: true)
                PillButton("Play", symbol: "play.fill", primary: true) { Task { await playAll(shuffled: false) } }
                PillButton("Shuffle", symbol: "shuffle", expands: true) { Task { await playAll(shuffled: true) } }
            } below: {
                FilterChips(filter: $filter, itemType: "Audio")
            }
            .disabled(isStarting)
            .cxPage(bottom: 0)
            if items.isEmpty {
                LoadingOverlay(isLoading: isLoading, error: error, isEmpty: true, skeleton: .rows)
                    .frame(maxHeight: .infinity)
            } else {
                SongsList(items: items)
                    // A new list per order. Handed a re-sorted list, SwiftUI's
                    // Table moved every row, and AppKit then built and measured
                    // a row view for all of them, not just the visible ones:
                    // 1,200 songs held the main thread for about 45 seconds.
                    .id("\(sortField.rawValue)|\(sortDirection)")
                    .padding(.horizontal, 24)
            }
        }
    }

    /// Flutter's "4,212 songs, 11d 6h of music", once every page is in. Before that, how
    /// many have loaded, so the page does not claim a total it has not seen.
    @MainActor private var songsVoice: String? {
        guard !items.isEmpty else { return nil }
        guard loadedAll else { return "\(cxCount(items.count, "song")) so far\u{2026}" }
        let total = items.reduce(0.0) { $0 + ($1.runTimeTicks.map(seconds(fromTicks:)) ?? 0) }
        return "\(cxCount(items.count, "song")), \(QueueMeta.formatSpan(total)) of music"
    }
}

private struct SongsList: View {
    let items: [JfItem]

    @Environment(AppState.self) private var state
    @State private var selection = Set<JfItem.ID>()

    var body: some View {
        List(selection: $selection) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, track in
                TrackListRow(track: track, number: index + 1, selected: selection.contains(track.id)) {
                    Task { await state.player?.play(items, startIndex: index) }
                }
                .listRowSeparator(.hidden)
            }
        }
        // Acts on the selection when the clicked row is in it, on that row
        // alone otherwise (the system decides which set `ids` is).
        .contextMenu(forSelectionType: JfItem.ID.self) { ids in
            MacTracksMenu(tracks: items.filter { ids.contains($0.id) })
                .environment(state)
        } primaryAction: { ids in
            // Double-click or Return. Several selected: just those, in list order. One: the
            // list on from that song, as every track list does.
            let chosen = items.filter { ids.contains($0.id) }
            Task {
                if chosen.count > 1 {
                    await state.player?.play(chosen)
                } else if let track = chosen.first, let index = items.firstIndex(of: track) {
                    await state.player?.play(items, startIndex: index)
                }
            }
        }
        .trackActionHost()
        .scrollContentBackground(.hidden)
    }
}
