import XCTest
@testable import Racing

final class RaceClockTests: XCTestCase {
    func testRunsSmoothlyBetweenSnapshotsAndFollowsTheHost() {
        var clock = RaceSmoothClock()
        XCTAssertEqual(clock.advance(snapshot: 0, racing: false, dt: 1 / 60), 0, "still on the grid")
        clock.advance(snapshot: 1, racing: true, dt: 1 / 60)
        XCTAssertEqual(clock.time, 1, "jumps to the host's clock at the start")
        var last = clock.time
        // Snapshots every 0.1 s, the display at 60 Hz: the clock never steps back and stays near the host's.
        var host = 1.0
        for frame in 1...600 {
            if frame % 6 == 0 { host += 0.1 }
            let t = clock.advance(snapshot: host, racing: true, dt: 1 / 60)
            XCTAssertGreaterThanOrEqual(t, last - 1e-9)
            XCTAssertLessThan(abs(t - host), 0.15)
            last = t
        }
        clock.advance(snapshot: 2, racing: true, dt: 1 / 60)
        XCTAssertEqual(clock.time, 2, "a new race snaps back")
    }
}
