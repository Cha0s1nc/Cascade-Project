#if DEBUG
import SwiftUI
import CascadeKit

/// Drives Now Playing without a person, for checking a build against the local test server
/// when no UI scripting is allowed: launch with `-cascade.debugNP play,open,lyrics` (a comma list
/// run in order, once the player exists). Debug builds only, and it does nothing without the
/// argument.
///
/// play: plays 24 songs from the library. load: queues them paused at the fourth, as a
/// restored queue (nothing plays; it does save the queue as the last one). open: opens the overlay. lyrics, queue: the right
/// half. side: the side lyrics panel. light, dark: the mode. art: album-art accent on. idle:
/// no-op placeholder to read as "leave it". theme: nothing (the popover needs a click). style: the
/// Style menu on its Lyrics tab (beside the lyrics with a song, as a sheet without one); stylePresets: on
/// Presets. sweep: 300 Line gap changes through the knob path at 60 a second, printing how long they took
/// (`[sweep] ... took`); still: the same wait with no change, the baseline. How the Style menu lag was measured.
@MainActor
enum NowPlayingDebug {
    static func run(_ state: AppState) async {
        guard let script = UserDefaults.standard.string(forKey: "cascade.debugNP"), !script.isEmpty else { return }
        for _ in 0..<100 where state.player == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let player = state.player, let client = state.client else { return }
        let ui = MacNowPlayingUI.shared
        for step in script.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch step {
            case "play":
                if let songs = try? await client.songs(limit: 24) { await player.play(songs) }
                try? await Task.sleep(for: .seconds(1.5))
            case "load":
                if let songs = try? await client.songs(limit: 24), songs.count > 3 {
                    player.adoptRestoredQueue(RestoredQueue(queue: songs, index: 3, positionSec: 30, unshuffled: []),
                                              shuffled: false, repeatMode: player.repeatMode)
                }
            case "open": state.nowPlayingOpen = true
            case "lyrics": ui.rightPanel = .lyrics
            case "queue": ui.rightPanel = .queue
            case "side": ui.sidePanelOpen = true
            case "light": MacTheme.shared.settings.mode = .light
            case "dark": MacTheme.shared.settings.mode = .dark
            case "art": MacTheme.shared.settings.albumArt = true
            case "history": ui.historyOpen = true
            case "style": ui.editStyle(.lyrics, state: state)
            case "stylePresets": ui.editStyle(.presets, state: state)
            case "sweep", "still":
                // still: the same wait with nothing changed, the baseline to compare a sweep with.
                let moves = step == "sweep"
                // A slider drag's worth of knob changes (300 at 60 a second, as a drag sends them),
                // then how long they really took: a busy main thread stretches the 5 s.
                let tuning = StyleTuning.shared
                let saved = tuning.values.lineGap
                let clock = ContinuousClock()
                let started = clock.now
                for i in 0..<300 {
                    if moves { tuning.setFromKnob(\.lineGap, 6 + Double(i % 60) * 0.3) }
                    try? await Task.sleep(for: .milliseconds(16))
                }
                tuning.values.lineGap = saved
                FileHandle.standardError.write(Data("[\(step)] 300 knob changes took \(started.duration(to: clock.now)) (4.8 s if nothing waited)\n".utf8))
            default: break
            }
            try? await Task.sleep(for: .milliseconds(400))
        }
    }
}
#endif
