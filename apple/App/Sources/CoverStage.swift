#if os(iOS)
import SwiftUI
import AVFoundation
import CascadeKit

// Now Playing's cover on iPhone: the song playing in front, the next ones in
// the queue waiting behind it with their own covers, and in the Vinyl style a
// record beside the sleeve that turns with the music. A swipe to the left
// tosses the cover away for the next song, one to the right brings the last one
// back, and a skip or a crossfade plays the same move by itself. Where every
// piece is at each moment is CascadeKit's VinylRecord.swift.

struct CoverStage: View {
    let player: PlaybackService
    let table: Turntable
    /// The big cover. Small, in the header over lyrics or the queue, it is the
    /// cover alone.
    let big: Bool
    /// The side the covers are loaded for.
    let resolution: CGFloat

    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A change under way, by a finger or by itself.
    private struct Change {
        let id = UUID()
        /// The cover on its way out to the left (going back: in from there), the one
        /// coming up behind it, and those waiting behind that.
        let gone: JfItem, rising: JfItem, waiting: [JfItem]
        let back: Bool
        var held = false
        /// The song it ends on, once that is decided.
        var landing: JfItem { back ? gone : rising }
    }

    /// The change's progress, moved on by the frames it is drawn in. A song starting is
    /// when the main thread is busiest, and one late frame there would swallow half a skip
    /// that went by the clock alone: a late frame counts as a short one instead. `byClock`
    /// for the long first half of a crossfade, which has to keep time with the music.
    @MainActor
    private final class Move {
        let from: Double, to: Double, duration: Double, byClock: Bool
        private var elapsed = 0.0
        private var last: Date?

        init(from: Double, to: Double, duration: Double, byClock: Bool) {
            (self.from, self.to, self.duration, self.byClock) = (from, to, duration, byClock)
            if byClock { last = .now }
        }

        func at(_ date: Date) -> Double {
            if let last, date > last {
                let passed = date.timeIntervalSince(last)
                elapsed += byClock ? passed : min(passed, 1.0 / 20)
            }
            last = max(last ?? date, date)
            return duration <= 0 ? to : from + (to - from) * min(1, elapsed / duration)
        }

        /// Returns once it is there, or soon after it should have been when nothing draws it.
        func done() async {
            let began = ContinuousClock.now
            while elapsed < duration, began.duration(to: .now) < .seconds(duration + 1), !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    @State private var change: Change?
    @State private var motion: Move?
    /// The progress while nothing moves it: under a finger, or held through a crossfade.
    @State private var still = 1.0
    /// The front cover's number. Each cover keeps its own as it moves up the
    /// stack, so it is one view all the way and its picture never reloads.
    @State private var front = 0
    @State private var task: Task<Void, Never>?
    /// A finger has hold of the cover.
    @State private var dragging = false

    private var vinyl: Bool { DisplayPrefs.shared.vinyl && !reduceMotion }

    /// The song and what waits behind it, to tell a skip from a shuffle or a queue edit.
    private struct Seen: Equatable {
        let item: JfItem?
        let next: JfItem?
    }

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(paused: motion == nil)) { context in
                layers(side: g.size.width, p: motion?.at(context.date) ?? still)
            }
            .contentShape(Rectangle())
            .gesture(SidewaysPan(enabled: big, changed: { pull($0 / max(g.size.width, 1)) },
                                 ended: { letGo($0 / max(g.size.width, 1), speed: $1 / max(g.size.width, 1)) }))
        }
        .onChange(of: Seen(item: player.item, next: player.upcoming(1).first)) { old, new in songChanged(old, new) }
        .onChange(of: player.crossfadeArt?.cutAt) { if change?.held == true { release() } }
        .onChange(of: big) { if !big { settle() } }
        .task(id: player.item?.id) { await table.want(tempoOf: player.item, state: state) }
    }

    // MARK: Drawing

    private struct Card: Identifiable {
        let id: Int
        let item: JfItem
        let pose: VinylPose
        var isFront = false
    }

    /// Back to front.
    private func cards(_ p: Double) -> [Card] {
        guard let change else {
            guard let item = player.item else { return [] }
            return player.upcoming(2).enumerated().reversed().map { Card(id: front + 1 + $0.offset, item: $0.element, pose: Vinyl.slot(Double($0.offset))) }
                + [Card(id: front, item: item, pose: Vinyl.resting, isFront: true)]
        }
        let f = change.held ? Vinyl.crossfade(p) : Vinyl.skip(p)
        let rising = change.back ? front : front + 1
        return change.waiting.enumerated().reversed().map {
            Card(id: rising + 1 + $0.offset, item: $0.element, pose: Vinyl.slot(Double($0.offset) + 1 - f.up))
        } + [Card(id: rising, item: change.rising, pose: f.rising), Card(id: rising - 1, item: change.gone, pose: f.gone)]
    }

    private func layers(side: CGFloat, p: Double) -> some View {
        ZStack {
            ForEach(cards(p)) { card in
                // Small, only the cover itself: the rest fades as it shrinks.
                sleeve(card, side: side)
                    .opacity(big || card.isFront || card.id == front ? 1 : 0)
            }
            if player.item == nil { ArtworkView(itemId: nil, size: resolution, fillsFrame: true) }
        }
        .frame(width: side, height: side)
    }

    private func sleeve(_ card: Card, side: CGFloat) -> some View {
        let pose = card.pose
        return ZStack {
            if vinyl, pose.record > 0.002 {
                RecordDisc(table: table, number: card.id, item: card.item, spin: pose.spin, size: side * 0.96, label: resolution)
                    .offset(x: pose.record * side)
                    .opacity(big ? 1 : 0)
            }
            ArtworkView(itemId: card.item.albumId ?? card.item.id, size: resolution, fillsFrame: true, animated: card.isFront)
                .overlay {
                    if card.isFront, !vinyl { CoverSliceOverlay(player: player, size: resolution).clipShape(ProportionalRoundedRectangle()) }
                }
                .overlay {
                    LoadingCoverOverlay(active: card.item.id == player.item?.id && player.isWaitingToPlay, large: big)
                        .clipShape(ProportionalRoundedRectangle())
                }
                .overlay { Color.black.opacity(1 - pose.dim).clipShape(ProportionalRoundedRectangle()).allowsHitTesting(false) }
                .shadow(color: .black.opacity(big ? 0.35 : 0.2), radius: big ? 18 : 6, y: big ? 9 : 3)
        }
        .frame(width: side, height: side)
        .scaleEffect(pose.scale)
        .rotationEffect(.radians(pose.turn), anchor: .bottom)
        .offset(x: pose.x * side)
        // As one picture, or the record shows through the sleeve while they fade.
        .compositingGroup()
        .opacity(pose.opacity)
    }

    // MARK: A change by itself

    private func songChanged(_ old: Seen, _ new: Seen) {
        guard old.item != new.item else { return }
        // A swipe already has this song on its way in.
        if let change, change.landing == new.item, !dragging { return }
        settle()
        guard big, vinyl, let from = old.item, let to = new.item else { return }
        // Back: the song we left is next again.
        let back = new.next == from && old.next != to
        let after = player.upcoming(3)
        if !back, let fade = player.crossfadeArt, fade.cutAt == nil, abs(fade.started.timeIntervalSinceNow) < 1, fade.duration > 0.3 {
            change = Change(gone: from, rising: to, waiting: after, back: false, held: true)
            // Each half of the move takes its time: the opening spreads over half the
            // crossfade, and the end lands as the crossfade does.
            let close = min(Vinyl.endSeconds, fade.duration / 2), id = change?.id
            run(from: 0, to: 0.5, seconds: fade.duration * Vinyl.openShare, byClock: true)
            task = Task {
                try? await Task.sleep(for: .seconds(max(0, fade.duration - close)))
                if !Task.isCancelled, change?.id == id { release() }
            }
            return
        }
        change = back ? Change(gone: to, rising: from, waiting: Array(after.dropFirst()), back: true)
                      : Change(gone: from, rising: to, waiting: after, back: false)
        finish(from: back ? 1 : 0, to: back ? 0 : 1, seconds: Vinyl.skipSeconds)
    }

    /// The crossfade is ending, or was cut short: the old record goes away.
    private func release() {
        guard let fade = player.crossfadeArt else { return settle() }
        task?.cancel()
        finish(from: progress, to: 1, seconds: min(Vinyl.endSeconds, fade.duration / 2))
    }

    // MARK: A finger

    private func pull(_ x: CGFloat) {
        guard big else { return }
        if !dragging {
            settle()
            dragging = true
        }
        let left = x < 0
        // Over to the other side of where it started: another song's turn.
        if let change, change.back == left { cancelChange() }
        if change == nil, let item = player.item {
            let ahead = player.upcoming(4)
            if left, let next = ahead.first {
                change = Change(gone: item, rising: next, waiting: Array(ahead.dropFirst()), back: false)
            } else if !left, let previous = player.previousItem {
                change = Change(gone: previous, rising: item, waiting: Array(ahead.prefix(2)), back: true)
            }
        }
        guard let change else { return }
        still = change.back ? Vinyl.skipProgress(draggedRight: x) : Vinyl.skipProgress(draggedLeft: -x)
    }

    private func letGo(_ x: CGFloat, speed: CGFloat) {
        dragging = false
        guard let change else { return }
        // Past a quarter of the cover, or flicked that way; not when flicked back.
        let along = change.back ? x : -x, flick = change.back ? speed : -speed
        let goes = flick > -0.8 && (along > 0.25 || (flick > 1.2 && along > 0.03))
        let end = goes == change.back ? 0.0 : 1.0
        guard goes else { return finish(from: still, to: end, seconds: 0.22, landed: false) }
        finish(from: still, to: end, seconds: max(0.2, Vinyl.skipSeconds * abs(end - still)))
        Task { change.back ? await player.previous() : await player.next() }
    }

    // MARK: Moving

    private var progress: Double { motion?.at(.now) ?? still }

    @discardableResult
    private func run(from: Double, to: Double, seconds: Double, byClock: Bool = false) -> Move {
        let move = Move(from: from, to: to, duration: seconds, byClock: byClock)
        still = to
        motion = move
        return move
    }

    /// Runs the change to its end and puts everything at rest there.
    private func finish(from: Double, to: Double, seconds: Double, landed: Bool = true) {
        let id = change?.id
        let move = run(from: from, to: to, seconds: seconds)
        task?.cancel()
        task = Task {
            await move.done()
            guard !Task.isCancelled, change?.id == id else { return }
            landed ? settle() : cancelChange()
        }
    }

    /// At rest on the song the change was for, at once.
    private func settle() {
        task?.cancel()
        if let change { front += change.back ? -1 : 1 }
        cancelChange()
    }

    /// At rest where it was.
    private func cancelChange() {
        change = nil
        motion = nil
        still = 1
    }
}

/// A sideways drag. UIKit's recognizer, because SwiftUI's takes a drag in any
/// direction: started on the cover, the swipe down that closes Now Playing
/// would never have reached it.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    var enabled = true
    let changed: (CGFloat) -> Void
    /// Where it ended, and how fast it was going (points a second).
    let ended: (CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.2
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { pan.isEnabled = enabled }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: changed(x)
        case .ended: ended(x, pan.velocity(in: pan.view).x)
        // Taken over by the system (a call, a notification pulled down): back where it was.
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}

// MARK: - The record

/// Turns the records, at the speed the hand or the music gives them, and keeps
/// each one's angle, squiggles and tempo by its number in the stack.
@MainActor @Observable
final class Turntable {
    /// Nothing turns, so nothing needs drawing again.
    private(set) var isStill = true
    @ObservationIgnored private var platter = Platter(playing: false)
    @ObservationIgnored private var angles: [Int: Double] = [:]
    @ObservationIgnored private var spins: [Int: Double] = [:]
    @ObservationIgnored private var squiggles: [Int: [Squiggle]] = [:]
    @ObservationIgnored private var rpm = Vinyl.rpm
    @ObservationIgnored private var wantedRpm = Vinyl.rpm
    @ObservationIgnored private var tempos: [String: Double] = [:]
    @ObservationIgnored private var last: Date?

    func turn(_ on: Bool, byHand: Bool) {
        guard on != platter.playing else { return }
        platter.turn(on, byHand: byHand)
        last = nil
        isStill = false
    }

    /// Where record `number` is turned to, radians. Moves every record on to `date` first.
    func angle(of number: Int, spin: Double, at date: Date) -> Double {
        spins[number] = spin
        if let last, date > last, !isStill {
            let dt = date.timeIntervalSince(last)
            // A stall jumps nothing.
            if dt < 0.1 {
                // Eases to a new song's tempo rather than jumping when it arrives.
                rpm += (wantedRpm - rpm) * (1 - exp(-dt / 0.8))
                let turned = dt * platter.advance(dt) * rpm / 60 * 2 * .pi
                for (n, spin) in spins { angles[n] = ((angles[n] ?? 0) + turned * spin).truncatingRemainder(dividingBy: 2 * .pi) }
            }
            // Observed, so not from inside the drawing that asked.
            if platter.isStill { Task { if platter.isStill { isStill = true } } }
        }
        if last.map({ date > $0 }) ?? true { last = date }
        return angles[number] ?? 0
    }

    func squiggles(of number: Int) -> [Squiggle] {
        if let made = squiggles[number] { return made }
        var random = SystemRandomNumberGenerator()
        let made = Squiggle.record(using: &random)
        // Only a few are ever out at once.
        for old in squiggles.keys where abs(old - number) > 6 { squiggles[old] = nil; angles[old] = nil; spins[old] = nil }
        squiggles[number] = made
        return made
    }

    /// Turns at the song's own tempo when Cascade Server knows it, else at a record's 33 1/3.
    func want(tempoOf item: JfItem?, state: AppState) async {
        guard let item, DisplayPrefs.shared.vinyl else { return }
        if let known = tempos[item.id] { wantedRpm = known; return }
        wantedRpm = Vinyl.rpm
        guard state.cascadePluginInfo.capabilities.contains("tempo"), !state.isOffline, let client = state.client else { return }
        let found = Vinyl.rpm(bpm: await client.tempo(of: item.id))
        tempos[item.id] = found
        if !Task.isCancelled { wantedRpm = found }
    }
}

/// A record: still grooves, the squiggles and the label turning over them, and
/// the light on it, which stays put.
private struct RecordDisc: View {
    let table: Turntable
    let number: Int
    let item: JfItem
    let spin: Double
    let size: CGFloat
    /// The size its label's cover is loaded at: the sleeve's, so nothing more is fetched.
    let label: CGFloat

    var body: some View {
        ZStack {
            Grooves()
            TimelineView(.animation(paused: table.isStill)) { context in
                let angle = Angle(radians: table.angle(of: number, spin: spin, at: context.date))
                ZStack {
                    // Faint, and lit up while they pass through the light.
                    Self.light(0.27, 0.65)
                        .mask { SquiggleLines(squiggles: table.squiggles(of: number)).rotationEffect(angle) }
                    ArtworkView(itemId: item.albumId ?? item.id, size: label, fillsFrame: true)
                        .clipShape(Circle())
                        .frame(width: size * 0.34, height: size * 0.34)
                        .rotationEffect(angle)
                }
            }
            Circle().fill(Color(dark: 0x0A0E13, light: 0x0A0E13)).frame(width: size * 0.025, height: size * 0.025)
            Self.light(0, 0.23)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .shadow(color: .black.opacity(0.4), radius: size * 0.03, y: size * 0.03)
        .accessibilityHidden(true)
    }

    /// Two bands of light across the record, `bright` in the middle of them and
    /// `dim` elsewhere (white, by opacity).
    private static func light(_ dim: Double, _ bright: Double) -> some View {
        func white(_ o: Double, _ at: Double) -> Gradient.Stop { .init(color: .white.opacity(o), location: at) }
        return AngularGradient(stops: [white(dim, 0), white(dim, 0.04), white(bright, 0.09), white(dim, 0.16), white(dim, 0.5),
                                       white(dim + (bright - dim) * 0.8, 0.59), white(dim, 0.66), white(dim, 1)],
                               center: .center, angle: .degrees(-70))
    }
}

/// The parts of a record that look the same all the way round, so they are drawn once.
private struct Grooves: View {
    var body: some View {
        Canvas { context, size in
            let r = size.width / 2, c = CGPoint(x: r, y: r)
            func ring(_ d: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - d, y: c.y - d, width: d * 2, height: d * 2)) }
            context.fill(ring(r), with: .color(Color(.sRGB, white: 0.106)))
            for d in stride(from: r * 0.36, to: r * 0.99, by: 2.6) {
                context.stroke(ring(d), with: .color(Color(.sRGB, white: 0.07)), lineWidth: 1.3)
            }
            context.stroke(ring(r * 0.66), with: .color(Color(.sRGB, white: 0.086)), lineWidth: r * 0.016)
        }
    }
}

private struct SquiggleLines: View {
    let squiggles: [Squiggle]

    var body: some View {
        Canvas { context, size in
            let r = size.width / 2
            for s in squiggles {
                var line = Path()
                line.addLines(s.points().map { CGPoint(x: r + r * $0.radius * cos($0.angle), y: r + r * $0.radius * sin($0.angle)) })
                context.stroke(line, with: .color(.white.opacity(s.light)),
                               style: StrokeStyle(lineWidth: max(1, r * 0.0065), lineCap: .round))
            }
        }
    }
}

// MARK: - The scratch

/// The sound of the record stopped or started by hand (scratchWav). A player of
/// its own beside the music's: the queue, the play counts and the lock screen
/// never see it.
@MainActor
final class RecordScratch {
    private var ready: [Bool: AVAudioPlayer] = [:]
    /// How loud it is beside the music, which it plays over.
    private static let level: Float = 0.5

    /// Makes both sounds ahead, so one starts the moment it is asked for.
    func prepare() {
        for play in [true, false] where ready[play] == nil { make(play) }
    }

    private func make(_ play: Bool) {
        Task {
            let wav = await Task.detached(priority: .utility) {
                var random = SystemRandomNumberGenerator()
                return scratchWav(play: play, using: &random)
            }.value
            guard let player = try? AVAudioPlayer(data: wav) else { return }
            player.prepareToPlay()
            ready[play] = player
        }
    }

    /// Cuts off the one before, so quick presses never pile up, and makes a new
    /// one for next time: no two sound the same.
    func play(_ on: Bool, volume: Float) {
        ready[!on]?.stop()
        guard let player = ready[on], volume > 0 else { return prepare() }
        player.stop()
        player.currentTime = 0
        player.volume = Self.level * volume
        player.play()
        Task {
            try? await Task.sleep(for: .seconds(1))
            if ready[on] === player, !player.isPlaying { make(on) }
        }
    }
}
#endif
