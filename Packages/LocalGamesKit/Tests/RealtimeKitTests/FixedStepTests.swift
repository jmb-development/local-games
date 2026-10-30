import XCTest
@testable import RealtimeKit

final class FixedStepTests: XCTestCase {
    func testWholeAndPartialSteps() {
        var s = FixedStep(dt: 0.1)
        var r = s.advance(by: 0.05)
        XCTAssertEqual(r.steps, 0)
        XCTAssertEqual(r.alpha, 0.5, accuracy: 1e-12)
        r = s.advance(by: 0.05)
        XCTAssertEqual(r.steps, 1)
        XCTAssertEqual(r.firstTick, 0)
        XCTAssertEqual(r.alpha, 0, accuracy: 1e-9)
        r = s.advance(by: 0.25)
        XCTAssertEqual(r.steps, 2)
        XCTAssertEqual(r.firstTick, 1)
        XCTAssertEqual(r.alpha, 0.5, accuracy: 1e-9)
        XCTAssertEqual(s.tick, 3)
        XCTAssertEqual(s.simulatedTime, 0.3, accuracy: 1e-12)
        XCTAssertEqual(s.accumulator, 0.05, accuracy: 1e-9)
    }

    func testAccumulatesExactlyDespiteRounding() {
        // 0.1 + 0.1 + 0.1 != 0.3 in floating point; ten ticks of 0.1 must still be exactly ten steps.
        var s = FixedStep(dt: 0.1)
        var steps = 0
        for _ in 0..<10 { steps += s.advance(by: 0.1).steps }
        XCTAssertEqual(steps, 10)
        XCTAssertEqual(s.tick, 10)
        XCTAssertLessThan(s.accumulator, 1e-9)

        // 0.1 + 0.1 + 0.1 is 0.30000000000000004 and 0.3 - 0.1 - 0.1 - 0.1 is negative: still 10 steps, never 9 or 11.
        var w = FixedStep(dt: 0.3)
        steps = 0
        for _ in 0..<30 { steps += w.advance(by: 0.1).steps }
        XCTAssertEqual(steps, 10)

        // Three sub-ticks per step for one simulated second.
        var t = FixedStep(rate: 30, maxSteps: 10)
        steps = 0
        for _ in 0..<90 { steps += t.advance(by: 1.0 / 90).steps }
        XCTAssertEqual(steps, 30)

        // 60 Hz display, 30 Hz sim: exactly every other frame steps.
        var u = FixedStep(rate: 30)
        let pattern = (0..<12).map { _ in u.advance(by: 1.0 / 60).steps }
        XCTAssertEqual(pattern, [0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1])
    }

    func testTimeIsConservedForIrregularFrames() {
        var s = FixedStep(rate: 60, maxSteps: 1000)
        var seed: UInt64 = 12345
        var total = 0.0
        var steps = 0
        for _ in 0..<5000 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let elapsed = Double(seed >> 40) / Double(1 << 24) * 0.05   // 0 ..< 50 ms
            total += elapsed
            let r = s.advance(by: elapsed)
            steps += r.steps
            XCTAssertGreaterThanOrEqual(r.alpha, 0)
            XCTAssertLessThan(r.alpha, 1)
        }
        XCTAssertEqual(s.droppedTime, 0)
        XCTAssertEqual(Double(steps) * s.dt + s.accumulator, total, accuracy: 1e-6)
        XCTAssertEqual(steps, s.tick)
    }

    func testMaxStepsCapDropsBacklogButKeepsRemainder() {
        var s = FixedStep(dt: 0.1, maxSteps: 3)
        let r = s.advance(by: 1.05)
        XCTAssertEqual(r.steps, 3)
        XCTAssertEqual(r.droppedTime, 0.7, accuracy: 1e-9)
        XCTAssertEqual(r.alpha, 0.5, accuracy: 1e-6)
        XCTAssertEqual(s.droppedTime, 0.7, accuracy: 1e-9)
        XCTAssertEqual(s.accumulator, 0.05, accuracy: 1e-9)
        // Next normal frame behaves normally.
        XCTAssertEqual(s.advance(by: 0.05).steps, 1)
        XCTAssertEqual(FixedStep(dt: 0.1, maxSteps: 0).maxSteps, 1, "cap is at least one step")
    }

    func testBadElapsedIsIgnored() {
        var s = FixedStep(dt: 0.1)
        XCTAssertEqual(s.advance(by: -1).steps, 0)
        XCTAssertEqual(s.advance(by: .nan).steps, 0)
        XCTAssertEqual(s.advance(by: .infinity).steps, 0)
        XCTAssertEqual(s.accumulator, 0)
        XCTAssertEqual(s.tick, 0)
    }

    func testClosureRunsEachStepInOrder() {
        var s = FixedStep(dt: 0.25)
        var calls: [(Int, Double)] = []
        let alpha = s.advance(by: 0.6) { tick, dt in calls.append((tick, dt)) }
        XCTAssertEqual(calls.map(\.0), [0, 1])
        XCTAssertEqual(calls.map(\.1), [0.25, 0.25])
        XCTAssertEqual(alpha, 0.4, accuracy: 1e-9)
        s.advance(by: 0.4) { tick, _ in calls.append((tick, 0)) }
        XCTAssertEqual(calls.map(\.0), [0, 1, 2, 3], "0.1 left over + 0.4 = two more steps")
    }

    func testResetAndCodable() throws {
        var s = FixedStep(rate: 20, maxSteps: 4)
        _ = s.advance(by: 0.125)
        let copy = try TestJSON.roundTrip(s)
        XCTAssertEqual(copy, s)
        var a = s, b = copy
        XCTAssertEqual(a.advance(by: 0.033), b.advance(by: 0.033))
        s.reset()
        XCTAssertEqual(s.tick, 0)
        XCTAssertEqual(s.accumulator, 0)
        XCTAssertEqual(s.droppedTime, 0)
        XCTAssertEqual(s.dt, 0.05)
    }
}

final class GameClockTests: XCTestCase {
    func testManualClock() {
        let clock = ManualClock(10)
        XCTAssertEqual(clock.now(), 10)
        XCTAssertEqual(clock.advance(by: 0.5), 10.5)
        XCTAssertEqual(clock.now(), 10.5)
        clock.time = 3
        XCTAssertEqual(clock.now(), 3)
        let erased: any GameClock = clock
        clock.advance(by: 1)
        XCTAssertEqual(erased.now(), 4, "reference semantics: everyone sees the same time")
    }

    func testSystemClockIsMonotonic() {
        let clock = SystemClock()
        var last = clock.now()
        for _ in 0..<1000 {
            let now = clock.now()
            XCTAssertGreaterThanOrEqual(now, last)
            last = now
        }
        XCTAssertGreaterThan(last, 0)
    }
}
