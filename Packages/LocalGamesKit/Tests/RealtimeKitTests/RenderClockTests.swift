import XCTest
@testable import RealtimeKit

/// The drawing clock's edges: a paused match, and the same frame drawn twice. (Its even pacing over a jittery
/// callback is checked with the games that draw by it.)
final class RenderClockTests: XCTestCase {
    private let frame = 1.0 / 60

    /// The match clock stands still while a match is paused, though the display keeps refreshing: so does the drawn
    /// time, and it runs on from there without a jump, catching the match clock up.
    func testStandsStillWhileTheMatchClockIsStopped() {
        var clock = RenderClock()
        var wall = 10.0, display = 100.0
        for _ in 0..<30 {
            _ = clock.time(wall: wall, displayTime: display)
            wall += frame
            display += frame
        }
        wall -= frame * 0.6   // paused part way through a frame
        let held = clock.time(wall: wall, displayTime: display)
        for _ in 0..<600 {
            display += frame
            XCTAssertEqual(clock.time(wall: wall, displayTime: display), held)
        }
        XCTAssertEqual(held, wall, accuracy: frame, "it stopped where the match did, not further on")
        var last = held
        for _ in 0..<120 {
            wall += frame
            display += frame
            let now = clock.time(wall: wall, displayTime: display)
            XCTAssertGreaterThan(now, last)
            XCTAssertLessThan(now - last, frame * 1.1, "no jump when play resumes")
            last = now
        }
        XCTAssertEqual(last, wall, accuracy: 0.001)
    }

    /// A screen that draws one frame twice (something else on it changed) shows the same moment both times.
    func testTheSameFrameDrawnTwiceIsTheSameMoment() {
        var clock = RenderClock()
        _ = clock.time(wall: 1, displayTime: 50)
        let first = clock.time(wall: 1 + frame, displayTime: 50 + frame)
        XCTAssertEqual(clock.time(wall: 1 + frame + 0.004, displayTime: 50 + frame), first)
        XCTAssertEqual(clock.time(wall: 2, displayTime: 50 + frame), 2, "but a display clock that stopped can't freeze the game")
    }
}
