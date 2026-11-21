import XCTest
@testable import GameCore

/// A game played slower or faster than real time (`GameInfo.timeScale`): the phones' match clock and the host's
/// computer players' clock run at its rate, and nothing jumps when the rate changes.
final class TimeScaleTests: XCTestCase {
    private final class Raw: @unchecked Sendable { var value = 0.0 }

    func testTheClockRateIsKeptSane() {
        XCTAssertEqual(GameInfo.clockRate(nil), 1)
        XCTAssertEqual(GameInfo.clockRate(0.75), 0.75)
        XCTAssertEqual(GameInfo.clockRate(.nan), 1)
        XCTAssertEqual(GameInfo.clockRate(.infinity), 1)
        XCTAssertEqual(GameInfo.clockRate(0), GameInfo.clockRates.lowerBound)
        XCTAssertEqual(GameInfo.clockRate(100), GameInfo.clockRates.upperBound)
    }

    func testTheMatchClockRunsAtItsRateWithoutAJump() {
        let raw = Raw(), line = MatchTimeline(rawNow: { raw.value })
        raw.value = 10
        XCTAssertEqual(line.now(), 10, accuracy: 1e-12)
        line.rate = 0.75
        XCTAssertEqual(line.now(), 10, accuracy: 1e-12, "no jump when the rate is set")
        raw.value = 14
        XCTAssertEqual(line.now(), 13, accuracy: 1e-12)
        // Paused: game time stands still, and skips the pause after.
        line.pause()
        raw.value = 20
        XCTAssertEqual(line.now(), 13, accuracy: 1e-12)
        line.resume()
        raw.value = 24
        XCTAssertEqual(line.now(), 16, accuracy: 1e-12)
        // The same rate again changes nothing; back to real time carries on from where it is.
        line.rate = 0.75
        XCTAssertEqual(line.now(), 16, accuracy: 1e-12)
        line.rate = 1
        raw.value = 25
        XCTAssertEqual(line.now(), 17, accuracy: 1e-12)
    }

    @MainActor
    func testTheComputersClockRunsAtTheRate() async {
        let base = ManualBotClock()
        let clock = PausableBotClock(base: base, rate: 0.75)
        var ran: [Double] = []
        _ = clock.schedule(after: 1.5) { ran.append(clock.now) }
        base.advance(to: 1.9)
        XCTAssertTrue(ran.isEmpty, "1.5 game seconds is 2 real ones")
        base.advance(to: 2.1)
        XCTAssertEqual(ran.count, 1)
        XCTAssertEqual(ran.first ?? 0, 1.5, accuracy: 1e-9)
        XCTAssertEqual(clock.now, 2.1 * 0.75, accuracy: 1e-12)
    }
}
