import XCTest
@testable import RealtimeKit

/// A tiny snapshot: one moving entity and its heading.
private struct Snap: Equatable, Sendable {
    var x: Double
    var heading: Double = 0
    static func lerp(_ a: Snap, _ b: Snap, _ t: Double) -> Snap {
        Snap(x: a.x + (b.x - a.x) * t, heading: AngleMath.lerpAngle(a.heading, b.heading, t))
    }
}

final class SnapshotBufferTests: XCTestCase {
    private func value(_ buffer: SnapshotBuffer<Snap>, at time: Double) -> Double? {
        buffer.sample(renderTime: time, interpolate: Snap.lerp)?.x
    }

    func testEmptyReturnsNil() {
        let buffer = SnapshotBuffer<Snap>()
        XCTAssertNil(buffer.sample(renderTime: 1, interpolate: Snap.lerp))
        XCTAssertNil(buffer.samplePair(renderTime: 1))
        XCTAssertNil(buffer.latest)
        XCTAssertNil(buffer.latestSnapshot)
        XCTAssertTrue(buffer.isEmpty)
    }

    func testOrderingDropsDuplicateAndOlderTicks() {
        var buffer = SnapshotBuffer<Snap>()
        XCTAssertTrue(buffer.insert(Snap(x: 1), tick: 1, receivedAt: 0.0))
        XCTAssertTrue(buffer.insert(Snap(x: 3), tick: 3, receivedAt: 0.1))
        XCTAssertFalse(buffer.insert(Snap(x: 2), tick: 2, receivedAt: 0.2), "out of order")
        XCTAssertFalse(buffer.insert(Snap(x: 9), tick: 3, receivedAt: 0.2), "duplicate")
        XCTAssertFalse(buffer.insert(Snap(x: 9), tick: 4, receivedAt: .nan), "bad timestamp")
        XCTAssertEqual(buffer.entries.map(\.tick), [1, 3])
        XCTAssertEqual(buffer.latest?.snapshot, Snap(x: 3))
        XCTAssertEqual(buffer.oldest?.snapshot, Snap(x: 1))
        XCTAssertTrue(buffer.insert(Snap(x: 4), tick: 4, receivedAt: 0.2))
        XCTAssertEqual(buffer.count, 3)
        // A restarted counter needs an explicit reset.
        buffer.removeAll()
        XCTAssertTrue(buffer.isEmpty)
        XCTAssertTrue(buffer.insert(Snap(x: 0), tick: 0, receivedAt: 1))
    }

    func testBoundedCapacityKeepsNewest() {
        var buffer = SnapshotBuffer<Snap>(capacity: 4)
        for i in 0..<10 { buffer.insert(Snap(x: Double(i)), tick: i, receivedAt: Double(i) * 0.1) }
        XCTAssertEqual(buffer.count, 4)
        XCTAssertEqual(buffer.entries.map(\.tick), [6, 7, 8, 9])
        XCTAssertEqual(SnapshotBuffer<Snap>(capacity: 0).capacity, 2)
    }

    func testSingleSnapshotIsReturnedAsIs() {
        var buffer = SnapshotBuffer<Snap>()
        buffer.insert(Snap(x: 5), tick: 10, receivedAt: 1)
        var called = false
        for time in [-100.0, 0.5, 1, 1.1, 100] {
            let s = buffer.sample(renderTime: time) { a, _, _ in called = true; return a }
            XCTAssertEqual(s, Snap(x: 5))
        }
        XCTAssertFalse(called, "nothing to interpolate")
    }

    func testInterpolatesDelayBehindNewestOnArrivalTimeline() {
        let clock = ManualClock(0)
        var buffer = SnapshotBuffer<Snap>(delay: 0.1)
        for i in 0...3 {
            buffer.insert(Snap(x: Double(i) * 10), tick: i, receivedAt: clock.now())
            if i < 3 { clock.advance(by: 0.1) }
        }
        // Newest arrived at 0.3; rendering "now" shows the moment 0.1 s earlier, which is tick 2 exactly.
        XCTAssertEqual(value(buffer, at: clock.now())!, 20, accuracy: 1e-9)
        XCTAssertEqual(value(buffer, at: 0.25)!, 15, accuracy: 1e-9)
        XCTAssertEqual(value(buffer, at: 0.175)!, 7.5, accuracy: 1e-9)
        let pair = buffer.samplePair(renderTime: 0.25)!
        XCTAssertEqual(pair.from.tick, 1)
        XCTAssertEqual(pair.to.tick, 2)
        XCTAssertEqual(pair.t, 0.5, accuracy: 1e-9)
        XCTAssertEqual(pair.tick, 1.5, accuracy: 1e-9)
        XCTAssertFalse(pair.isClamped)
    }

    func testDelayIsConfigurable() {
        var buffer = SnapshotBuffer<Snap>(delay: 0)
        buffer.insert(Snap(x: 0), tick: 0, receivedAt: 0)
        buffer.insert(Snap(x: 10), tick: 1, receivedAt: 0.1)
        XCTAssertEqual(value(buffer, at: 0.1)!, 10, accuracy: 1e-9, "no delay: newest")
        buffer.delay = 0.05
        XCTAssertEqual(value(buffer, at: 0.1)!, 5, accuracy: 1e-9)
        XCTAssertEqual(SnapshotBuffer<Snap>(delay: -1).delay, 0)
    }

    func testGapClampsToNewestAndOldest() {
        var buffer = SnapshotBuffer<Snap>(delay: 0.1)
        buffer.insert(Snap(x: 0), tick: 0, receivedAt: 1.0)
        buffer.insert(Snap(x: 10), tick: 1, receivedAt: 1.1)
        XCTAssertEqual(value(buffer, at: 1.2)!, 10, accuracy: 1e-9)
        // Packets stop arriving: hold the newest still, never extrapolate past it.
        for time in [1.5, 10] {
            XCTAssertEqual(value(buffer, at: time), 10)
            XCTAssertTrue(buffer.samplePair(renderTime: time)!.isClamped)
        }
        XCTAssertEqual(buffer.samplePair(renderTime: 5)?.to.tick, 1)
        // Before the oldest: show the oldest.
        XCTAssertEqual(value(buffer, at: 0), 0)
        XCTAssertTrue(buffer.samplePair(renderTime: 0)!.isClamped)
        XCTAssertEqual(value(buffer, at: .nan), 0)
    }

    func testBurstWithEqualArrivalTimesDoesNotDivideByZero() {
        var buffer = SnapshotBuffer<Snap>(delay: 0)
        buffer.insert(Snap(x: 0), tick: 0, receivedAt: 1)
        buffer.insert(Snap(x: 10), tick: 1, receivedAt: 1)
        buffer.insert(Snap(x: 20), tick: 2, receivedAt: 2)
        for time in stride(from: 0.5, through: 2.5, by: 0.125) {
            let x = value(buffer, at: time)!
            XCTAssertTrue(x.isFinite)
        }
        XCTAssertEqual(value(buffer, at: 1.5)!, 15, accuracy: 1e-9)
    }

    func testInterpolatesHeadingsAcrossSeam() {
        var buffer = SnapshotBuffer<Snap>(delay: 0)
        buffer.insert(Snap(x: 0, heading: .pi - 0.1), tick: 0, receivedAt: 0)
        buffer.insert(Snap(x: 0, heading: -.pi + 0.1), tick: 1, receivedAt: 1)
        let mid = buffer.sample(renderTime: 0.5, interpolate: Snap.lerp)!
        XCTAssertEqual(abs(mid.heading), .pi, accuracy: 1e-9)
    }

    func testTickTimelineAcrossMissingTicks() {
        // Tick timeline: 0.1 s per tick. Ticks 3 and 4 were lost.
        var buffer = SnapshotBuffer<Snap>(delay: 0, tickInterval: 0.1)
        for tick in [0, 1, 2, 5, 6] {
            buffer.insert(Snap(x: Double(tick)), tick: tick, receivedAt: 50 + Double(tick) * 0.1)
        }
        XCTAssertEqual(buffer.timeOffset!, 50, accuracy: 1e-9)
        XCTAssertEqual(value(buffer, at: 50.35)!, 3.5, accuracy: 1e-9, "interpolates across the gap on the tick timeline")
        let pair = buffer.samplePair(renderTime: 50.35)!
        XCTAssertEqual([pair.from.tick, pair.to.tick], [2, 5])
        XCTAssertEqual(pair.t, 0.5, accuracy: 1e-9)
    }

    func testTickTimelineSmoothsJitteryArrivals() {
        // Host ticks at 30 Hz; packets arrive with 20 ms base latency plus 0–40 ms of jitter.
        let dt = 1.0 / 30
        var smooth = SnapshotBuffer<Snap>(delay: 0.1, tickInterval: dt)
        var naive = SnapshotBuffer<Snap>(delay: 0.1)
        var seed: UInt64 = 7
        var arrivals: [(tick: Int, at: Double)] = []
        for tick in 0..<120 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let jitter = Double(seed >> 40) / Double(1 << 24) * 0.04
            arrivals.append((tick, Double(tick) * dt + 0.02 + jitter))
        }
        // Deliver in arrival order (late packets that are overtaken become out-of-order and are dropped).
        arrivals.sort { $0.at < $1.at }
        var next = 0
        var previous: Double?
        var smoothSteps: [Double] = [], naiveSteps: [Double] = []
        var naivePrevious: Double?
        let frame = 1.0 / 60
        var now = 1.0
        while now < 3.5 {
            while next < arrivals.count && arrivals[next].at <= now {
                let a = arrivals[next]
                smooth.insert(Snap(x: Double(a.tick)), tick: a.tick, receivedAt: a.at)
                naive.insert(Snap(x: Double(a.tick)), tick: a.tick, receivedAt: a.at)
                next += 1
            }
            let x = value(smooth, at: now)!
            let y = value(naive, at: now)!
            if let p = previous { smoothSteps.append(x - p) }
            if let p = naivePrevious { naiveSteps.append(y - p) }
            previous = x
            naivePrevious = y
            now += frame
        }
        // 60 fps over 30 Hz ticks: ideal motion advances exactly half a tick per frame.
        XCTAssertTrue(smoothSteps.allSatisfy { $0 >= 0 }, "never moves backwards")
        let smoothError = smoothSteps.map { abs($0 - 0.5) }.max()!
        let naiveError = naiveSteps.map { abs($0 - 0.5) }.max()!
        XCTAssertLessThan(smoothError, 0.15, "tick timeline keeps per-frame motion nearly constant")
        XCTAssertGreaterThan(naiveError, 4 * smoothError, "arrival timeline is visibly jerkier")
        // Offset settles near the fastest arrivals (base latency 20 ms).
        XCTAssertEqual(smooth.timeOffset!, 0.02, accuracy: 0.02)
    }

    func testTimeOffsetTracksLeastDelayedArrivalInWindow() {
        // Arrival times only ever increase (one monotonic clock); tick interval 0.1 s, delay 0.1 s.
        var buffer = SnapshotBuffer<Snap>(capacity: 3, tickInterval: 0.1)
        buffer.insert(Snap(x: 0), tick: 0, receivedAt: 1.5)          // first packet was slow
        XCTAssertEqual(buffer.timeOffset!, 1.5, accuracy: 1e-9)
        buffer.insert(Snap(x: 1), tick: 1, receivedAt: 1.55)         // faster: adopted at once
        XCTAssertEqual(buffer.timeOffset!, 1.45, accuracy: 1e-9)
        buffer.insert(Snap(x: 2), tick: 2, receivedAt: 1.62)
        XCTAssertEqual(buffer.timeOffset!, 1.42, accuracy: 1e-9)
        buffer.insert(Snap(x: 3), tick: 3, receivedAt: 1.78)         // 60 ms late: does not move the estimate
        XCTAssertEqual(buffer.timeOffset!, 1.42, accuracy: 1e-9)
        XCTAssertEqual(buffer.playbackTime(of: buffer.latest!), 1.72, accuracy: 1e-9)
        XCTAssertEqual(buffer.playbackTime(of: buffer.oldest!), 1.52, accuracy: 1e-9)
        // Latency grows for good (1.50): once the fast entries leave the window the estimate drifts later at 10 %
        // of elapsed arrival time, so playback slows slightly instead of jumping back.
        buffer.insert(Snap(x: 4), tick: 4, receivedAt: 1.9)
        XCTAssertEqual(buffer.timeOffset!, 1.42, accuracy: 1e-9, "tick 2 (1.42) is still in the window")
        buffer.insert(Snap(x: 5), tick: 5, receivedAt: 2.0)
        XCTAssertEqual(buffer.timeOffset!, 1.43, accuracy: 1e-9)
        buffer.insert(Snap(x: 6), tick: 6, receivedAt: 2.1)
        XCTAssertEqual(buffer.timeOffset!, 1.44, accuracy: 1e-9)
        // Host stall: tick 7 arrives 0.4 s behind the timeline, already older than the render point. Re-anchor so
        // it plays as it arrives (delay seconds behind now) ...
        buffer.insert(Snap(x: 7), tick: 7, receivedAt: 2.6)
        XCTAssertEqual(buffer.timeOffset!, 1.8, accuracy: 1e-9)
        XCTAssertEqual(buffer.playbackTime(of: buffer.latest!), 2.6 - buffer.delay, accuracy: 1e-9)
        // ... then ease back toward the full delay; the pre-stall entries no longer pull the estimate.
        buffer.insert(Snap(x: 8), tick: 8, receivedAt: 2.7)
        XCTAssertEqual(buffer.timeOffset!, 1.81, accuracy: 1e-9)
        buffer.removeAll()
        XCTAssertNil(buffer.timeOffset)
        XCTAssertNil(SnapshotBuffer<Snap>(tickInterval: 0).tickInterval, "non-positive interval means arrival timeline")
    }

    // MARK: Adaptive delay

    /// Delivers ticks `0..<count` arriving at `at(tick)` into `buffer` in arrival order, sampling at 120 Hz from
    /// `from`; returns the shown tick and the delay on every frame.
    private func play(_ buffer: inout SnapshotBuffer<Snap>, ticks count: Int, dt: Double, from: Double,
                      at: (Int) -> Double) -> [(time: Double, tick: Double, delay: Double)] {
        let arrivals = (0..<count).map { ($0, at($0)) }.sorted { $0.1 < $1.1 }
        var next = 0
        var frames: [(Double, Double, Double)] = []
        var now = from
        while next < arrivals.count {
            while next < arrivals.count, arrivals[next].1 <= now {
                buffer.insert(Snap(x: Double(arrivals[next].0)), tick: arrivals[next].0, receivedAt: arrivals[next].1)
                next += 1
            }
            if let tick = buffer.samplePair(renderTime: now)?.tick { frames.append((now, tick, buffer.currentDelay(at: now))) }
            now += 1.0 / 120
        }
        return frames
    }

    func testAdaptiveDelayStaysAtTheLeastDelayOnASteadyLink() {
        let dt = 1.0 / 30
        var buffer = SnapshotBuffer<Snap>(delay: 0.1, tickInterval: dt, adaptive: .standard)
        let frames = play(&buffer, ticks: 300, dt: dt, from: 0.01) { Double($0) * dt + 0.01 + Double($0 % 3) * 0.005 }
        for f in frames { XCTAssertEqual(f.delay, 0.1, accuracy: 1e-9) }
    }

    /// A link that stalls: the first stall freezes the view, and the burst after it carries on from the frozen
    /// moment (no hop); the delay then grows to cover the stalls, so later ones don't freeze it at all.
    func testAdaptiveDelayTakesUpStallsWithoutAHop() {
        let dt = 1.0 / 30
        let adaptive = SnapshotBuffer<Snap>.Adaptive.standard
        var buffer = SnapshotBuffer<Snap>(delay: 0.1, tickInterval: dt, adaptive: adaptive)
        // A 0.18 s stall at the start of every second: what was sent during it arrives when it ends.
        func arrival(_ tick: Int) -> Double {
            let sent = Double(tick) * dt
            let second = sent.rounded(.down)
            return sent - second < 0.18 && second >= 1 ? second + 0.18 : sent + 0.005
        }
        let frames = play(&buffer, ticks: 300, dt: dt, from: 0.005, at: arrival)
        let steady = 1.0 / 120 / dt   // ticks a frame moves on a steady link
        var frozenLate = 0
        for (a, b) in zip(frames, frames.dropFirst()) {
            let moved = b.tick - a.tick
            XCTAssertGreaterThanOrEqual(moved, -1e-9, "never rewinds at \(b.time)")
            XCTAssertLessThan(moved, steady * 1.5, "no hop at \(b.time)")
            XCTAssertLessThanOrEqual(b.delay, adaptive.maxDelay + 1e-9)
            if b.time > 4, moved < 1e-9 { frozenLate += 1 }
        }
        // A fixed 0.1 s delay freezes for ~10 frames in each of these stalls. Once the stalls are measured, at most
        // the odd frame (a stall a touch longer than any before it).
        XCTAssertLessThanOrEqual(frozenLate, 3, "once it has measured the stalls the view hardly ever freezes")
        XCTAssertGreaterThan(frames.last!.delay, 0.18, "the delay covers the stall")
    }

    func testAdaptiveDelayIsForgottenWithTheBuffer() {
        let dt = 1.0 / 30
        var buffer = SnapshotBuffer<Snap>(delay: 0.1, tickInterval: dt, adaptive: .standard)
        _ = play(&buffer, ticks: 60, dt: dt, from: 0) { Double($0) * dt + ($0 == 40 ? 0.25 : 0) + ($0 > 40 ? 0.25 : 0) }
        XCTAssertGreaterThan(buffer.currentDelay(at: 3), 0.1)
        buffer.removeAll()
        XCTAssertEqual(buffer.currentDelay(at: 3), 0.1)
        // Without a tick timeline the delay is always `delay`.
        var arrivalTimeline = SnapshotBuffer<Snap>(delay: 0.1, adaptive: .standard)
        _ = play(&arrivalTimeline, ticks: 60, dt: dt, from: 0) { Double($0) * dt + ($0 > 40 ? 0.25 : 0) }
        XCTAssertEqual(arrivalTimeline.currentDelay(at: 3), 0.1)
    }

    func testDrivenByManualClock() {
        let clock = ManualClock(100)
        var buffer = SnapshotBuffer<Vec2>(delay: 0.1, tickInterval: 0.05)
        var shown: [Vec2] = []
        for tick in 0..<20 {
            buffer.insert(Vec2(Double(tick), 0), tick: tick, receivedAt: clock.now())
            clock.advance(by: 0.025)
            shown.append(buffer.sample(renderTime: clock.now(), interpolate: Vec2.lerp)!)
            clock.advance(by: 0.025)
            shown.append(buffer.sample(renderTime: clock.now(), interpolate: Vec2.lerp)!)
        }
        // After warm-up the view trails the newest tick by delay / tickInterval = 2 ticks and moves half a tick per frame.
        let tail = shown.suffix(10).map(\.x)
        for (a, b) in zip(tail, tail.dropFirst()) { XCTAssertEqual(b - a, 0.5, accuracy: 1e-9) }
        XCTAssertEqual(shown.last!.x, 19 - 1, accuracy: 1e-9)
    }
}
