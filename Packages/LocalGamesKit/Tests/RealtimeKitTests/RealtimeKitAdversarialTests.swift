import XCTest
import Foundation
@testable import RealtimeKit

/// Edge cases found in review: malformed/decoded data, extreme inputs, and timeline discontinuities.
final class RealtimeKitAdversarialTests: XCTestCase {

    // MARK: Vec2 / AngleMath

    func testRoundedToManyPlacesStaysFinite() throws {
        // pow(10, 400) is infinity and 0 × ∞ is NaN: a huge `places` must not produce NaN, which GameCoding rejects.
        for v in [Vec2.zero, Vec2(0.3, -1e10), Vec2(1e300, 2)] {
            for places in [15, 300, 400, Int.max] {
                let r = v.rounded(toPlaces: places)
                XCTAssertTrue(r.isFinite, "\(v).rounded(toPlaces: \(places)) = \(r)")
                XCTAssertTrue(r.isApproximatelyEqual(to: v, tolerance: max(abs(v.x), abs(v.y)) * 1e-12 + 1e-12), "\(r) vs \(v)")
            }
        }
        XCTAssertEqual(Vec2(0.123456, 1.5).rounded(toPlaces: 2), Vec2(0.12, 1.5))
        XCTAssertEqual(Vec2(1.26, -1.26).rounded(toPlaces: -3), Vec2(1, -1), "negative places mean whole units")
    }

    func testVec2DecodingRejectsMalformedArrays() {
        let d = JSONDecoder()
        XCTAssertThrowsError(try d.decode(Vec2.self, from: Data("[1]".utf8)))
        XCTAssertThrowsError(try d.decode(Vec2.self, from: Data("[1,2,3]".utf8)))
        XCTAssertThrowsError(try d.decode(Vec2.self, from: Data(#"{"x":1,"y":2}"#.utf8)))
        XCTAssertThrowsError(try d.decode(Vec2.self, from: Data(#"[1,"a"]"#.utf8)))
        XCTAssertEqual(try d.decode(Vec2.self, from: Data("[1,2]".utf8)), Vec2(1, 2))
    }

    func testWrapIsAlwaysInHalfOpenRange() {
        var seed: UInt64 = 99
        var samples: [Double] = [.pi, -.pi, 3 * .pi, -3 * .pi, .pi.nextUp, (-Double.pi).nextDown, 1e15, -1e15,
                                 .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .leastNonzeroMagnitude]
        for k in -50...50 {
            let base = Double(k) * .pi
            samples += [base, base.nextUp, base.nextDown]
        }
        for _ in 0..<20_000 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            samples.append((Double(seed >> 11) / Double(1 << 53) - 0.5) * 200)
        }
        for r in samples {
            let w = AngleMath.wrap(r)
            XCTAssertTrue(w > -.pi && w <= .pi, "wrap(\(r)) = \(w)")
            XCTAssertEqual(cos(w), cos(r), accuracy: 1e-6 * max(1, abs(r) / 1e9))
        }
    }

    // MARK: FixedStep

    func testFixedStepHugeElapsedKeepsAccumulatorBelowDt() {
        for elapsed in [3600.0, 1e12, 1e20, 1e300] {
            var s = FixedStep(rate: 60)
            let r = s.advance(by: elapsed)
            XCTAssertEqual(r.steps, 5)
            XCTAssertGreaterThanOrEqual(s.accumulator, 0)
            XCTAssertLessThan(s.accumulator, s.dt, "elapsed \(elapsed): accumulator \(s.accumulator)")
            XCTAssertLessThan(r.alpha, 1)
            // The next normal frame runs normally (no second burst of capped steps).
            XCTAssertLessThanOrEqual(s.advance(by: 1.0 / 60).steps, 2)
        }
    }

    /// The pattern from FixedStep's documentation, as a game reducer would write it: the step closure mutates a
    /// sibling property of the same `inout` state while `stepper` is being advanced (exclusivity must allow it).
    func testDocumentedReducerPatternCompilesAndRuns() {
        struct World: Codable, Equatable { var stepper = FixedStep(rate: 60); var car = CarState(); var steps = 0 }
        func reduce(_ state: inout World, elapsed: Double) {
            state.stepper.advance(by: elapsed) { _, dt in
                CarModel.step(&state.car, input: CarInput(throttle: 1), params: .standard, dt: dt)
                state.steps += 1
            }
        }
        var world = World()
        for _ in 0..<30 { reduce(&world, elapsed: 1.0 / 30) }
        XCTAssertEqual(world.steps, 60)
        XCTAssertEqual(world.stepper.tick, 60)
        XCTAssertGreaterThan(world.car.position.x, 0)
    }

    func testFixedStepDecodingRejectsInvalidStepSize() throws {
        let d = JSONDecoder()
        let ok = try JSONEncoder().encode(FixedStep(rate: 30))
        XCTAssertEqual(try d.decode(FixedStep.self, from: ok), FixedStep(rate: 30))
        for bad in [#"{"dt":0,"maxSteps":5,"accumulator":0,"tick":0,"droppedTime":0}"#,
                    #"{"dt":-0.1,"maxSteps":5,"accumulator":0,"tick":0,"droppedTime":0}"#] {
            XCTAssertThrowsError(try d.decode(FixedStep.self, from: Data(bad.utf8)), bad)
        }
        // A decoded cap below 1 and a negative / oversized accumulator are repaired, not trusted.
        let odd = #"{"dt":0.1,"maxSteps":0,"accumulator":-5,"tick":7,"droppedTime":0}"#
        var s = try d.decode(FixedStep.self, from: Data(odd.utf8))
        XCTAssertEqual(s.maxSteps, 1)
        XCTAssertEqual(s.accumulator, 0)
        XCTAssertEqual(s.tick, 7)
        XCTAssertEqual(s.advance(by: 0.1).steps, 1, "a decoded stepper still steps")
    }

    // MARK: SnapshotBuffer

    /// Host stalls (main thread busy for 0.3 s); its tick counter loses that time, so every later snapshot arrives
    /// "late" relative to the old tick timeline. The rendered position must never jump backwards, and the full
    /// interpolation delay must be restored afterwards.
    func testHostStallNeverRewindsAndRecoversTheDelay() {
        let dt = 1.0 / 30
        var buffer = SnapshotBuffer<Vec2>(delay: 0.1, tickInterval: dt)
        var arrivals: [(tick: Int, at: Double)] = []
        for tick in 0..<60 { arrivals.append((tick, 10 + Double(tick) * dt + 0.01)) }
        // Stall: ticks 60... are produced 0.3 s later than the timeline says.
        for tick in 60..<240 { arrivals.append((tick, 10 + Double(tick) * dt + 0.01 + 0.3)) }
        var next = 0
        var previous = -Double.infinity
        var now = 10.5
        var lagsAtEnd: [Double] = []
        while now < 10 + 240 * dt {
            while next < arrivals.count && arrivals[next].at <= now {
                buffer.insert(Vec2(Double(arrivals[next].tick), 0), tick: arrivals[next].tick, receivedAt: arrivals[next].at)
                next += 1
            }
            let x = buffer.sample(renderTime: now, interpolate: Vec2.lerp)!.x
            XCTAssertGreaterThanOrEqual(x, previous - 1e-9, "rendered tick went backwards at t=\(now)")
            previous = x
            if now > 10 + 220 * dt { lagsAtEnd.append(Double(buffer.latest!.tick) - x) }
            now += 1.0 / 60
        }
        // Back to rendering ~delay (3 ticks) behind the newest snapshot, give or take one frame of arrival phase.
        let meanLag = lagsAtEnd.reduce(0, +) / Double(lagsAtEnd.count)
        XCTAssertEqual(meanLag, 0.1 / dt - 0.5, accuracy: 0.6, "lag after recovery \(meanLag) ticks")
    }

    /// Random network conditions: 0–40 ms jitter, 5 % loss, reordering, host stalls of 0.1–0.6 s (tick counter
    /// loses the time) and client frame hitches. The view must never visibly rewind, and must not stay starved.
    func testRandomNetworkFuzzNeverRewinds() {
        for adaptive in [nil, SnapshotBuffer<Vec2>.Adaptive.standard] {
            randomNetworkFuzz(adaptive: adaptive)
        }
    }

    private func randomNetworkFuzz(adaptive: SnapshotBuffer<Vec2>.Adaptive?) {
        for seed0 in UInt64(1)...40 {
            var seed = seed0 &* 0x9E3779B97F4A7C15
            func rand() -> Double {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double(seed >> 11) / Double(1 << 53)
            }
            let dt = 1.0 / 30
            var buffer = SnapshotBuffer<Vec2>(delay: 0.1, tickInterval: dt, adaptive: adaptive)
            var arrivals: [(tick: Int, at: Double)] = []
            var hostTime = 5.0
            for tick in 0..<600 {
                if rand() < 0.004 { hostTime += 0.1 + rand() * 0.5 }        // host stall: timeline slips
                hostTime += dt
                if rand() < 0.05 { continue }                                // lost packet
                arrivals.append((tick, hostTime + 0.015 + rand() * 0.04))
            }
            arrivals.sort { $0.at < $1.at }                                  // late packets become out of order
            var next = 0, previous = -Double.infinity, now = 5.2
            var worstBackStep = 0.0, frames = 0, healthy = 0
            while next < arrivals.count {
                while next < arrivals.count && arrivals[next].at <= now {
                    buffer.insert(Vec2(Double(arrivals[next].tick), 0), tick: arrivals[next].tick, receivedAt: arrivals[next].at)
                    next += 1
                }
                if let pair = buffer.samplePair(renderTime: now) {
                    let x = buffer.sample(renderTime: now, interpolate: Vec2.lerp)!.x
                    worstBackStep = max(worstBackStep, previous - x)
                    previous = x
                    frames += 1
                    if !pair.isClamped { healthy += 1 }
                }
                now += rand() < 0.01 ? 0.2 : 1.0 / 60                         // occasional client hitch
            }
            XCTAssertLessThan(worstBackStep, 0.1, "seed \(seed0): rendered tick moved back by \(worstBackStep)")
            XCTAssertGreaterThan(Double(healthy) / Double(frames), 0.8, "seed \(seed0): mostly interpolating, not starved")
        }
    }

    /// The same host stall with the adaptive delay: the view never rewinds, the delay never passes its ceiling, and
    /// once the link is steady again the delay comes back down to `delay`.
    func testHostStallWithAdaptiveDelayNeverRewindsAndSettles() {
        let dt = 1.0 / 30
        let adaptive = SnapshotBuffer<Vec2>.Adaptive.standard
        var buffer = SnapshotBuffer<Vec2>(delay: 0.1, tickInterval: dt, adaptive: adaptive)
        var arrivals: [(tick: Int, at: Double)] = []
        for tick in 0..<60 { arrivals.append((tick, 10 + Double(tick) * dt + 0.01)) }
        for tick in 60..<600 { arrivals.append((tick, 10 + Double(tick) * dt + 0.01 + 0.3)) }
        var next = 0
        var previous = -Double.infinity
        var now = 10.5
        while now < 10 + 600 * dt {
            while next < arrivals.count && arrivals[next].at <= now {
                buffer.insert(Vec2(Double(arrivals[next].tick), 0), tick: arrivals[next].tick, receivedAt: arrivals[next].at)
                next += 1
            }
            let x = buffer.sample(renderTime: now, interpolate: Vec2.lerp)!.x
            XCTAssertGreaterThanOrEqual(x, previous - 1e-9, "rendered tick went backwards at t=\(now)")
            previous = x
            XCTAssertLessThanOrEqual(buffer.currentDelay(at: now), adaptive.maxDelay + 1e-9)
            now += 1.0 / 60
        }
        XCTAssertEqual(buffer.currentDelay(at: now), buffer.delay, accuracy: 1e-9, "back to the least delay")
    }

    func testFasterRouteIsAdoptedAndLateBurstDoesNotPinTheEstimate() {
        var buffer = SnapshotBuffer<Vec2>(capacity: 8, delay: 0.1, tickInterval: 0.1)
        buffer.insert(.zero, tick: 0, receivedAt: 1.5)      // first packet slow
        XCTAssertEqual(buffer.timeOffset!, 1.5, accuracy: 1e-12)
        buffer.insert(.zero, tick: 1, receivedAt: 1.6)      // still slow
        buffer.insert(.zero, tick: 2, receivedAt: 1.65)     // 0.25 s faster route
        XCTAssertEqual(buffer.timeOffset!, 1.45, accuracy: 1e-12, "a faster route is adopted at once")
    }

    func testArrivalTimelineWithBackwardsClockStaysMonotonic() {
        // A clock reading that goes backwards (e.g. a reset ManualClock) must not break the time ordering the
        // binary search relies on.
        var buffer = SnapshotBuffer<Vec2>(delay: 0)
        buffer.insert(Vec2(0, 0), tick: 0, receivedAt: 1.0)
        buffer.insert(Vec2(1, 0), tick: 1, receivedAt: 0.5)
        buffer.insert(Vec2(2, 0), tick: 2, receivedAt: 2.0)
        let times = buffer.entries.map { buffer.playbackTime(of: $0) }
        XCTAssertEqual(times, times.sorted(), "playback times are non-decreasing")
        var previous = -Double.infinity
        for i in 0...30 {
            let x = buffer.sample(renderTime: Double(i) * 0.1, interpolate: Vec2.lerp)!.x
            XCTAssertGreaterThanOrEqual(x, previous)
            previous = x
        }
    }

    func testDelaySetAfterInitIsSanitised() {
        var buffer = SnapshotBuffer<Vec2>(delay: 0.1)
        buffer.delay = -1
        XCTAssertEqual(buffer.delay, 0)
        buffer.delay = .nan
        XCTAssertEqual(buffer.delay, 0)
        buffer.insert(Vec2(0, 0), tick: 0, receivedAt: 0)
        buffer.insert(Vec2(1, 0), tick: 1, receivedAt: 1)
        XCTAssertEqual(buffer.sample(renderTime: 0.5, interpolate: Vec2.lerp)!.x, 0.5, accuracy: 1e-12)
    }

    // MARK: Collision

    func testNegativeRadiiAreTreatedAsPoints() {
        XCTAssertNil(Collision.circleCircle(.zero, -2, Vec2(1, 0), 0), "a negative radius is not a radius-2 circle")
        XCTAssertNil(Collision.circleSegment(center: Vec2(0, 1), radius: -2, Vec2(-1, 0), Vec2(1, 0)))
        XCTAssertFalse(AABB(min: .zero, max: Vec2(1, 1)).intersects(circleCenter: Vec2(2, 0.5), radius: -2))
    }

    func testAABBDecodingSortsCorners() throws {
        let box = try JSONDecoder().decode(AABB.self, from: Data(#"{"min":[5,5],"max":[0,0]}"#.utf8))
        XCTAssertEqual(box.min, .zero)
        XCTAssertEqual(box.max, Vec2(5, 5))
        XCTAssertTrue(box.contains(Vec2(1, 1)))
        let round = try JSONDecoder().decode(AABB.self, from: JSONEncoder().encode(box))
        XCTAssertEqual(round, box)
    }

    // MARK: Path / Track

    func testSampleWithTinySpacingDoesNotTrap() {
        let line = Polyline([.zero, Vec2(100, 0)])
        let pts = line.sample(spacing: 1e-300)            // 1e302 samples requested: capped, no Int overflow
        XCTAssertEqual(pts.count, 100_001, "capped at 100 000 plus the end point")
        XCTAssertEqual(pts.last, Vec2(100, 0))
        XCTAssertEqual(Polyline([.zero, Vec2(1, 0), Vec2(1, 1)], closed: true).sample(spacing: .leastNonzeroMagnitude).count,
                       100_000)
    }

    func testWindowedSearchWithExtremeArgumentsDoesNotTrap() {
        let track = Track.oval(center: .zero, radiusX: 100, radiusY: 60, halfWidth: 10)
        let p = Vec2(100, 5)
        let full = track.closestPoint(to: p)
        for hint in [Int.max, Int.min, Int.max - 1, Int.min + 1] {
            for window in [0, 1, 3, Int.max] {
                let r = track.closestPoint(to: p, nearSegment: hint, window: window)
                XCTAssertTrue(r.point.isFinite)
                if window == Int.max { XCTAssertEqual(r, full) }
            }
        }
        let open = Polyline([.zero, Vec2(10, 0), Vec2(20, 0), Vec2(30, 0), Vec2(40, 0)])
        for hint in [Int.max, Int.min] {
            XCTAssertEqual(open.closestPoint(to: Vec2(25, 1), nearSegment: hint, window: 1).segmentIndex, 2,
                           "a hint far outside an open path falls back to the full search")
        }
    }

    func testTrackDecodingAlwaysClosesTheCentreline() throws {
        // Hand-written track JSON that forgets "closed" (Polyline defaults to open) must still be a lap.
        let json = #"{"centerline":{"points":[[0,0],[100,0],[100,100],[0,100]]},"halfWidth":-3}"#
        let track = try JSONDecoder().decode(Track.self, from: Data(json.utf8))
        XCTAssertTrue(track.centerline.isClosed)
        XCTAssertEqual(track.length, 400, accuracy: 1e-9)
        XCTAssertEqual(track.halfWidth, 0, "negative half-width is clamped like init")
        XCTAssertEqual(track.progress(of: Vec2(-1, 50)), 0.875, accuracy: 1e-9)
        let reencoded = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(track))
        XCTAssertEqual(reencoded, track)
    }

    func testLateralOffsetMagnitudeMatchesDistanceAtCorners() {
        // Clockwise-on-screen square: right of travel is inside.
        let track = Track([.zero, Vec2(100, 0), Vec2(100, 100), Vec2(0, 100)], halfWidth: 10)
        let outsideCorner = Vec2(106, -6)                       // diagonal off the top-right corner
        let d = track.closestPoint(to: outsideCorner).distance
        XCTAssertEqual(track.lateralOffset(of: outsideCorner), -d, accuracy: 1e-9, "outside = left, full distance")
        XCTAssertEqual(track.lateralOffset(of: Vec2(108, 0)), -8, accuracy: 1e-9, "on the extension of a segment")
        XCTAssertEqual(track.lateralOffset(of: Vec2(100, -8)), -8, accuracy: 1e-9)
        XCTAssertEqual(track.lateralOffset(of: Vec2(50, 4)), 4, accuracy: 1e-9)
        XCTAssertEqual(track.lateralOffset(of: Vec2(50, -4)), -4, accuracy: 1e-9)
        // Consistency with isInside for points all around.
        for x in stride(from: -20.0, through: 120, by: 7) {
            for y in stride(from: -20.0, through: 120, by: 7) {
                let p = Vec2(x, y)
                XCTAssertEqual(abs(track.lateralOffset(of: p)) <= track.halfWidth, track.isInside(p), "\(p)")
            }
        }
    }

    // MARK: Easing

    func testDegenerateSmoothStepIsAHardStep() {
        XCTAssertEqual(Easing.smoothStep(5, 5, 4), 0)
        XCTAssertEqual(Easing.smoothStep(5, 5, 5), 1)
        XCTAssertEqual(Easing.smoothStep(5, 5, 6), 1)
        XCTAssertEqual(Easing.smoothStep(0, 10, 5), 0.5, accuracy: 1e-12)
    }

    func testSmoothDampAtTargetWithResidualVelocityDoesNotOvershoot() {
        // Both directions must behave the same: sitting on the target with leftover velocity is not a licence to
        // run past it.
        for v0 in [5.0, -5.0] {
            var v = v0
            let out = SmoothFollow.smoothDamp(current: 10, target: 10, velocity: &v, smoothTime: 0.3, dt: 1.0 / 60)
            XCTAssertEqual(out, 10, "velocity \(v0)")
            XCTAssertEqual(v, 0)
        }
    }

    // MARK: Car model

    func testZeroFullTurnSpeedDoesNotResetHeading() {
        var params = CarParams.standard
        params.fullTurnSpeed = 0                                  // public var: can be set past the init's clamp
        let parked = CarState(position: .zero, heading: 2, speed: 0)
        let after = CarModel.step(parked, input: CarInput(steer: 1, throttle: 0), params: params, dt: 1.0 / 30)
        XCTAssertEqual(after.heading, 2, accuracy: 1e-12, "a parked car keeps its heading")
        let moving = CarModel.step(CarState(heading: 2, speed: 10), input: CarInput(steer: 1), params: params, dt: 0.1)
        XCTAssertGreaterThan(moving.heading, 2, "full grip at any speed")
    }

    func testDecodedInputAndParamsAreSanitised() throws {
        let input = try JSONDecoder().decode(CarInput.self, from: Data(#"{"steer":40,"throttle":-1e300}"#.utf8))
        XCTAssertEqual(input, CarInput(steer: 1, throttle: -1))
        let p = try JSONDecoder().decode(CarParams.self, from: JSONEncoder().encode(CarParams.standard))
        XCTAssertEqual(p, .standard)
        let bad = #"{"maxSpeed":-5,"maxReverseSpeed":-1,"acceleration":-1,"brake":-1,"turnRate":-1,"fullTurnSpeed":0,"drag":-1}"#
        let q = try JSONDecoder().decode(CarParams.self, from: Data(bad.utf8))
        XCTAssertEqual([q.maxSpeed, q.maxReverseSpeed, q.acceleration, q.brake, q.turnRate, q.drag], [0, 0, 0, 0, 0, 0])
        XCTAssertGreaterThan(q.fullTurnSpeed, 0)
    }
}
