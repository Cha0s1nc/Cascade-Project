import SwiftUI
import CascadeKit

/// The bars on the playing row, for any track list to put on a row. Nothing is drawn for a
/// row that is not the playing track, or while it is paused. The bars only ever show the real
/// audio, from the playing item's tap (PlaybackService.tapBars, the desktop's analyser ported
/// in PlayingBars); with no tap attached they lie flat as a marker, never a canned animation.
/// A tap is never attached just for this: it costs the gapless handover (apple/CODEMAP.md),
/// so it is there only while the EQ is on. With Reduce Motion on they hold still too.
struct PlayingIndicator: View {
    let itemId: String
    var color: Color?
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let player = state.player, player.item?.id == itemId, !player.isPaused {
            let live = player.tapBars != nil && !reduceMotion
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !live)) { _ in
                let bars = (live ? player.tapBars : nil) ?? SIMD8(repeating: PlayingBars.minHeight)
                HStack(alignment: .bottom, spacing: 1) {
                    ForEach(0..<PlayingBars.count, id: \.self) { i in
                        Capsule().frame(width: 2, height: 14 * CGFloat(bars[i]))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .animation(.linear(duration: 0.05), value: bars)
                .foregroundStyle(color ?? MacTheme.shared.accent)
            }
            .frame(width: 20, height: 14)
            .accessibilityLabel("Playing")
        }
    }
}

/// A track row's cover that plays it on one click (Flutter's and the desktop's): the playing
/// song's bars over a dimmed cover, a play mark under the pointer, and on the playing song a
/// click pauses or resumes instead of starting it over.
struct TrackCover: View {
    let track: JfItem
    var size: CGFloat = 36
    let play: () -> Void
    @Environment(AppState.self) private var state
    @State private var hovering = false

    var body: some View {
        let player = state.player
        let current = player?.item?.id == track.id
        let playing = current && player?.isPaused == false
        Button {
            if current { player?.togglePlayPause() } else { play() }
        } label: {
            ArtworkView(itemId: track.albumId ?? track.id, size: size)
                .overlay {
                    if playing || hovering {
                        ZStack {
                            Color.black.opacity(0.45)
                            if hovering {
                                Image(systemName: playing ? "pause.fill" : "play.fill")
                                    .font(.system(size: size * 0.36, weight: .bold)).foregroundStyle(.white)
                            } else {
                                PlayingIndicator(itemId: track.id, color: .white)
                            }
                        }
                        .clipShape(ProportionalRoundedRectangle())
                    }
                }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(playing ? "Pause" : "Play")
        .accessibilityLabel(playing ? "Pause \(track.name ?? "")" : "Play \(track.name ?? "")")
    }
}
