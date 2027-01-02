import Foundation
import Testing
@testable import CascadeKit

// The record half is ported from the Flutter app's record_scratch_test.dart.
struct VinylRecordTests {
    private func close(_ a: VinylPose, _ b: VinylPose, _ by: Double = 0.02) -> Bool {
        abs(a.x - b.x) < by && abs(a.scale - b.scale) < by && abs(a.dim - b.dim) < by && abs(a.record - b.record) < by
    }

    @Test func aSkipStartsFromTheStackAndEndsAtRest() {
        let start = Vinyl.skip(0), end = Vinyl.skip(1)
        #expect(close(start.gone, Vinyl.resting))
        #expect(close(start.rising, Vinyl.slot(0)))
        #expect(close(end.rising, Vinyl.resting) && end.rising.spin == 1 && end.up == 1)
        #expect(end.gone.opacity == 0)
    }

    @Test func aCrossfadeDoesTooAndHoldsBothRecordsOut() {
        let start = Vinyl.crossfade(0), held = Vinyl.crossfade(0.5), end = Vinyl.crossfade(1)
        #expect(close(start.gone, Vinyl.resting))
        #expect(close(start.rising, Vinyl.slot(0)))
        #expect(close(end.rising, Vinyl.resting))
        #expect(end.gone.opacity < 0.01)
        #expect(held.gone.opacity == 1 && held.rising.opacity == 1)
        #expect(held.gone.record > 0.4 && held.rising.record > 0.35)
        #expect(held.gone.spin == 0 && held.rising.spin > 0.9)
    }

    @Test func theWaitingCoversMoveUpWithoutJumping() {
        // The one after next, as the next comes to the front, lands where the next one waited.
        for j in 0..<2 {
            #expect(Vinyl.slot(Double(j) + 1 - Vinyl.skip(0).up) == Vinyl.slot(Double(j) + 1))
            #expect(Vinyl.slot(Double(j) + 1 - Vinyl.skip(1).up) == Vinyl.slot(Double(j)))
        }
        #expect(Vinyl.slot(2).opacity == 0)
        #expect(Vinyl.slot(1).x > Vinyl.slot(0).x)
    }

    @Test func theSleeveStaysUnderTheFinger() {
        for d in stride(from: 0.0, through: 0.7, by: 0.05) {
            #expect(abs(Vinyl.skip(Vinyl.skipProgress(draggedLeft: d)).gone.x + d) < 1e-9)
        }
        #expect(Vinyl.skipProgress(draggedLeft: 5) == 0.6)
        #expect(Vinyl.skipProgress(draggedRight: 0) == 1)
        #expect(Vinyl.skipProgress(draggedRight: -1) == 1)
        #expect(Vinyl.skipProgress(draggedRight: 5) == 0)
        // Steadily back in from the left.
        let xs = stride(from: 0.1, through: 0.7, by: 0.1).map { Vinyl.skip(Vinyl.skipProgress(draggedRight: $0)).gone.x }
        #expect(xs == xs.sorted())
    }

    @Test func aRecordTurnsOncePerBarWithinReason() {
        #expect(Vinyl.rpm(bpm: nil) == Vinyl.rpm && Vinyl.rpm(bpm: 0) == Vinyl.rpm && Vinyl.rpm(bpm: .infinity) == Vinyl.rpm)
        #expect(Vinyl.rpm(bpm: 120) == 30)
        #expect(Vinyl.rpm(bpm: 60) == 30 && Vinyl.rpm(bpm: 240) == 30)
        #expect(Vinyl.rpm(bpm: 190) == 45)
    }

    @Test func aPauseByHandPullsTheRecordBackAndLeavesItStill() {
        var p = Platter(playing: true)
        p.turn(false, byHand: true)
        let speeds = (0..<60).map { _ in p.advance(1.0 / 60) }
        #expect(speeds.min()! < -2)
        #expect(p.isStill)
    }

    @Test func aResumeByHandEndsAtItsOwnSpeed() {
        var p = Platter(playing: false)
        p.turn(true, byHand: true)
        let speeds = (0..<60).map { _ in p.advance(1.0 / 60) }
        #expect(speeds.min()! < -0.5 && speeds.max()! > 2)
        #expect(p.speed == 1)
    }

    @Test func aStopNobodyPressedOnlySlowsDown() {
        var p = Platter(playing: true)
        p.turn(false, byHand: false)
        let speeds = (0..<120).map { _ in p.advance(1.0 / 60) }
        #expect(speeds.allSatisfy { $0 >= 0 } && speeds == speeds.sorted(by: >))
        #expect(p.isStill)
    }

    @Test func squigglesAreNewEachTimeAndSomeAlwaysShow() {
        var r = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            let a = Squiggle.record(using: &r)
            #expect(a != Squiggle.record(using: &r))
            // The sliver out of the sleeve, at every quarter turn.
            for turn in stride(from: 0.0, to: 2 * .pi, by: .pi / 2) {
                #expect(a.contains { s in
                    s.radius > 0.75 && s.points().contains { cos($0.angle + turn) * $0.radius > 0.7 }
                })
            }
        }
    }

    @Test func theScratchLastsAsLongAsTheMoveAndNeverClicks() {
        var r = SystemRandomNumberGenerator()
        for play in [true, false] {
            let wav = scratchWav(play: play, using: &r)
            #expect(wav.prefix(4) == Data("RIFF".utf8))
            let samples = wav.dropFirst(44).withUnsafeBytes { raw in (0..<raw.count / 2).map { raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self) } }
            #expect(abs(Double(samples.count) / 44100 - Platter.handSeconds(play: play)) < 0.001)
            #expect(samples.first == 0 && abs(Int(samples.last!)) < 400)
            let loudest = samples.map { abs(Int($0)) }.max()!
            #expect(loudest > 4000 && loudest < 23000)
        }
    }
}
