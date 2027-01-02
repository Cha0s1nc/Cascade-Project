import Foundation

// The Vinyl cover style, ported from the Flutter app: where the sleeves and
// their records are as one song gives way to the next (ui/widgets.dart's
// vinylPoses and vinylSkipPoses), how a record turns under the hand on a pause
// or a resume, the squiggles that show it turning, and the scratch that makes
// (core/record.dart). Pure; the iPhone's CoverStage draws it and RecordScratch
// plays it. The numbers were set by eye in docs/demos/vinyl-crossfade.html, so
// change them in both places.

/// One cover's place. Lengths are of the cover's width.
public struct VinylPose: Equatable, Sendable {
    /// Sideways from the front cover's own place.
    public var x = 0.0
    public var scale = 1.0
    /// Radians, about the sleeve's bottom middle.
    public var turn = 0.0
    public var opacity = 1.0
    /// 1 as it is, less is darkened toward black. Darkened and not faded, so a
    /// record never shows through the sleeve over it.
    public var dim = 1.0
    /// How far the record is out of the sleeve.
    public var record = 0.0
    /// How fast the record turns, of its own speed.
    public var spin = 0.0

    public init(x: Double = 0, scale: Double = 1, turn: Double = 0, opacity: Double = 1, dim: Double = 1,
                record: Double = 0, spin: Double = 0) {
        (self.x, self.scale, self.turn, self.opacity, self.dim, self.record, self.spin) = (x, scale, turn, opacity, dim, record, spin)
    }

    /// Part of the way from here to `to`.
    func toward(_ to: VinylPose, _ k: Double) -> VinylPose {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * k }
        return VinylPose(x: mix(x, to.x), scale: mix(scale, to.scale), turn: mix(turn, to.turn), opacity: mix(opacity, to.opacity),
                         dim: mix(dim, to.dim), record: mix(record, to.record), spin: mix(spin, to.spin))
    }
}

/// A moment of a change: the cover leaving, the one coming up, and how far up
/// it is (0 waiting behind, 1 in front), which the covers behind follow.
public struct VinylFrame: Equatable, Sendable {
    public var gone: VinylPose
    public var rising: VinylPose
    public var up: Double
}

public enum Vinyl {
    /// How far a resting record sticks out of its sleeve.
    public static let peek = 0.16
    /// How much further right each waiting cover reaches than the one before it.
    public static let step = 0.07
    /// A record's speed for a song with no tempo, as a real one.
    public static let rpm = 100.0 / 3

    /// The record's speed for a song at `bpm`: one turn a bar (BPM / 4),
    /// doubled or halved into 25 to 45 a minute so a tempo found at half or
    /// double speed turns the same.
    public static func rpm(bpm: Double?) -> Double {
        guard let bpm, bpm > 0, bpm.isFinite else { return rpm }
        var r = bpm / 4
        while r < 25 { r *= 2 }
        while r >= 50 { r /= 2 }
        return min(r, 45)
    }

    /// How long a skip takes, in seconds.
    public static let skipSeconds = 0.46
    /// The last part of a held change, at most half the crossfade.
    public static let endSeconds = 1.5

    private static let enter = 0.28, out = 0.3, shift = 0.6, land = 0.72, outAmount = 0.42, tilt = 31 * Double.pi / 180
    private static let travel = 0.7, skipTilt = 12 * Double.pi / 180, skipPop = 0.4
    /// The opening's share of a held crossfade: the slide over and the record out.
    public static let openShare = enter * 0.7 + out

    /// Where a cover waits behind the front one: 0 is the next song, 1 the one
    /// after it. In between while they move up; gone from sight past the second.
    public static func slot(_ i: Double) -> VinylPose {
        let scale = 0.9 - 0.07 * i
        return VinylPose(x: (1 - scale) / 2 + step * (i + 1), scale: scale, opacity: min(1, max(0, 2 - i)), dim: 0.62 - 0.17 * i)
    }

    /// At rest: in front, its record peeking out and turning.
    public static let resting = VinylPose(record: peek, spin: 1)

    /// A skip, `p` from 0 to 1: the old sleeve is tossed off to the left in the
    /// first 60%, its record still peeking, while the next one springs up from
    /// behind and then its record pops out. Going back plays it in reverse.
    public static func skip(_ p: Double) -> VinylFrame {
        let p = min(1, max(0, p))
        let u = min(1, p / 0.6), k = u * u * u
        let up = p >= 1 ? 1 : 1 - exp(-7 * p) * cos(0.09 * 14 * p)
        let pop = 1 - pow(1 - min(1, max(0, (p - skipPop) / (1 - skipPop))), 3)
        var rising = slot(0).toward(VinylPose(), up)
        rising.record = peek * pop
        rising.spin = pop
        return VinylFrame(gone: VinylPose(x: -travel * k, turn: -skipTilt * k, opacity: 1 - k, record: peek, spin: 1), rising: rising, up: up)
    }

    /// A crossfade, `p` from 0 to 1. The first half slides the playing sleeve
    /// over, its record half out and winding down, while the next one comes up
    /// beside it and its record slides out spinning; it stays like that while
    /// both songs play. The second half puts the old record away, tosses its
    /// sleeve off, and brings the new one to the middle.
    public static func crossfade(_ p: Double) -> VinylFrame {
        func snappy(_ x: Double) -> Double { 1 - pow(1 - min(1, max(0, x)), 4) }
        let start = slot(0)
        let open = min(1, max(0, p / 0.5)), o = open * openShare, e = min(1, max(0, (p - 0.5) / 0.5))
        let a = snappy(o / enter), b = snappy((o - enter * 0.7) / out)
        let putAway = snappy(e / 0.5), toss = snappy((e - 0.4) / 0.6)
        var rising = start.toward(VinylPose(), a)
        rising.x = (start.x + (land - start.x) * a) * (1 - toss)
        rising.record = outAmount * b + (peek - outAmount) * toss
        rising.spin = b
        let gone = VinylPose(x: -shift * a - travel * toss, turn: -tilt * toss, opacity: 1 - toss * toss,
                             record: peek + (outAmount - peek) * a - outAmount * putAway, spin: 1 - open)
        return VinylFrame(gone: gone, rising: rising, up: toss)
    }

    /// The `p` of a skip that puts the sleeve under a finger that has pulled it
    /// `drag` cover widths to the left.
    public static func skipProgress(draggedLeft drag: Double) -> Double {
        0.6 * cbrt(min(1, max(0, drag / travel)))
    }

    /// The same for a pull to the right, which brings the last song's sleeve
    /// back in from the left: 1 untouched, 0 all the way back.
    public static func skipProgress(draggedRight drag: Double) -> Double {
        // The first little bit tucks the playing record in and lets it sink.
        let tuck = 0.06
        if drag < tuck { return 1 - 0.4 * max(0, drag) / tuck }
        return 0.6 * cbrt(max(0, 1 - (drag - tuck) / travel))
    }
}

// MARK: - Under the hand

/// The speed a record turns at (1 is its own) as playback stops and starts.
public struct Platter: Sendable {
    /// Through a pause and a resume by hand, as (seconds, times its speed): a
    /// hand catches it, pulls it back and lets go of it still; then back a
    /// little and pushed off. The scratch is made from these too, so what is
    /// heard is the move that is seen.
    private static let stopKeys = [(0.0, 1.0), (0.04, 0.3), (0.13, -3.0), (0.3, 0.0)]
    private static let startKeys = [(0.0, 0.0), (0.08, -1.3), (0.15, 0.0), (0.25, 3.2), (0.42, 1.0)]

    /// How long the move for a pause, or a resume (`play`), takes.
    public static func handSeconds(play: Bool) -> Double { (play ? startKeys : stopKeys).last!.0 }

    /// The record's speed `t` seconds into it.
    public static func handSpeed(play: Bool, at t: Double) -> Double {
        let k = play ? startKeys : stopKeys
        if t <= 0 { return k[0].1 }
        for i in 1..<k.count where t < k[i].0 {
            let x = (t - k[i - 1].0) / (k[i].0 - k[i - 1].0)
            return k[i - 1].1 + (k[i].1 - k[i - 1].1) * x * x * (3 - 2 * x)
        }
        return k[k.count - 1].1
    }

    public private(set) var playing: Bool
    public private(set) var speed: Double
    private var t = 0.0, off = 0.0
    private var hand = false

    public init(playing: Bool) {
        self.playing = playing
        speed = playing ? 1 : 0
    }

    /// Stopped, and staying so: nothing to draw.
    public var isStill: Bool { !playing && speed == 0 }

    /// Playback went on or stopped. By `hand`, the record is caught or pushed
    /// off; otherwise (the sleep timer, a stream opening again) it only slows
    /// down or comes up to speed.
    public mutating func turn(_ on: Bool, byHand: Bool) {
        playing = on
        hand = byHand
        t = 0
        // A quick second press starts from the speed the first one left it at.
        off = speed - Self.handSpeed(play: on, at: 0)
    }

    /// `dt` seconds on; the speed to turn at meanwhile.
    public mutating func advance(_ dt: Double) -> Double {
        let end = playing ? 1.0 : 0
        if hand {
            t += dt
            speed = Self.handSpeed(play: playing, at: t) + off * exp(-t / 0.04)
            if t >= Self.handSeconds(play: playing) { hand = false }
        } else if speed != end {
            speed = end + (speed - end) * exp(-dt / 0.15)
        }
        if !hand, abs(speed - end) < 0.01 { speed = end }
        return speed
    }
}

/// A little wavy line in the grooves: where it starts and how far round it
/// goes (radians), how far out and how high (shares of the record's radius),
/// how many waves it has and how bright it is (0 to 1).
public struct Squiggle: Sendable, Equatable {
    public let angle, span, radius, height, waves, phase, light: Double

    /// A record's squiggles, new ones each time. Spread out rather than thrown
    /// anywhere, since only the edge sticks out of the sleeve: some of them
    /// always have to be there to see.
    public static func record(using r: inout some RandomNumberGenerator) -> [Squiggle] {
        func ring(_ n: Int, _ from: Double, _ to: Double) -> [Squiggle] {
            let turn = Double.random(in: 0..<2 * .pi, using: &r)
            return (0..<n).map { i in
                Squiggle(angle: turn + (Double(i) + .random(in: 0..<0.5, using: &r)) * 2 * .pi / Double(n),
                         span: .random(in: 0.12..<0.42, using: &r), radius: .random(in: from..<to, using: &r),
                         height: .random(in: 0.006..<0.018, using: &r), waves: .random(in: 2..<5, using: &r),
                         phase: .random(in: 0..<2 * .pi, using: &r), light: .random(in: 0.45..<1, using: &r))
            }
        }
        return ring(11, 0.86, 0.96) + ring(9, 0.76, 0.85) + ring(7, 0.42, 0.62)
    }

    /// The line from end to end, as (angle, radius): flat at both ends, so it
    /// grows out of the groove and back into it.
    public func points(steps: Int = 28) -> [(angle: Double, radius: Double)] {
        (0...steps).map { i in
            let x = Double(i) / Double(steps)
            return (angle + span * x, radius + height * sin(.pi * x) * sin(phase + 2 * .pi * waves * x))
        }
    }
}

/// The scratch for a pause or a resume, as a 16-bit mono WAV: a made-up sound
/// "in the groove" (a rough voice and hiss) played at `Platter.handSpeed`,
/// backwards while the record goes back, as a needle would. Each one sounds a
/// little different, as no two real ones are the same.
public func scratchWav(play: Bool, rate: Int = 44100, using r: inout some RandomNumberGenerator) -> Data {
    func near(_ x: Double) -> Double { x * .random(in: 0.88..<1.12, using: &r) }
    let pitch = near(190), formants = [(near(720), 1.0), (near(1350), 0.8), (near(2700), 0.45)]
    // One period of the voice: its harmonics, loudest round the formants.
    let size = 2048
    var voice = [Double](repeating: 0, count: size)
    var h = 1.0
    while h * pitch < 4500 {
        let a = formants.reduce(0) { sum, f in
            let d = (h * pitch - f.0) / (f.0 * 0.22)
            return sum + f.1 * exp(-d * d / 2)
        }
        let phase = Double.random(in: 0..<2 * .pi, using: &r)
        for i in 0..<size { voice[i] += a * sin(2 * .pi * h * Double(i) / Double(size) + phase) }
        h += 1
    }
    let top = voice.reduce(1e-9) { max($0, abs($1)) }
    let hiss = (0..<4096).map { _ in Double.random(in: -1..<1, using: &r) }

    let seconds = Platter.handSeconds(play: play), n = Int((seconds * Double(rate)).rounded())
    /// `table` read at `x`, going round, between two of its points.
    func read(_ table: [Double], _ x: Double) -> Double {
        let count = Double(table.count)
        var v = x.truncatingRemainder(dividingBy: count)
        if v < 0 { v += count }
        let k = min(Int(v), table.count - 1)
        return table[k] + (table[(k + 1) % table.count] - table[k]) * (v - Double(k))
    }
    var samples = [Int16]()
    samples.reserveCapacity(n)
    var at = 0.0, low = 0.0
    for i in 0..<n {
        let t = Double(i) / Double(rate), speed = Platter.handSpeed(play: play, at: t)
        at += speed / Double(rate)
        let tone = read(voice, at * pitch * Double(size)) / top, noise = read(hiss, at * 9000)
        // A needle hears speed: nothing while the record stands. Turning at its
        // own speed is left to the music.
        let push = (speed > 1 ? speed - 1 : speed < 0 ? -speed : 1.5 * speed * (1 - speed)) / 2.2
        let x = (0.72 * tone + 0.28 * noise) * min(push, 1.2)
        // Without the rumble a slow start leaves, and never a click at either end.
        low += (x - low) * 2 * .pi * 140 / Double(rate)
        let edge = min(1, min(t, seconds - t) / 0.006), y = 1.5 * (x - low)
        samples.append(Int16((y / (1 + abs(y)) * edge * 0.7 * 32767).rounded()))
    }

    var wav = Data()
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
    wav.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + n * 2)); wav.append(contentsOf: Array("WAVEfmt ".utf8))
    put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
    wav.append(contentsOf: Array("data".utf8)); put(UInt32(n * 2))
    for s in samples { put(s) }
    return wav
}
