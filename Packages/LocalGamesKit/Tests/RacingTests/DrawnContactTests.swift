import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// My predicted kart is drawn outside rivals it overlaps, so bumps look solid before the host's knock arrives.
final class DrawnContactTests: XCTestCase {
    func car(_ id: String, _ x: Double, _ y: Double = 0) -> Racing.CarView {
        Racing.CarView(id: PlayerID(id), x: x, y: y, heading: 0, speed: 200, lap: 0, progress: 0, place: 1)
    }

    func testPushedOutByTheOverlapOnlyAndLetGoSmoothly() {
        let reach = 2 * RacePhysics.carRadius
        var sides: [PlayerID: Vec2] = [:]
        let rival = car("r", 100)
        // Clear of the rival: drawn where predicted.
        XCTAssertEqual(RaceClient.clearOfOthers(car("me", 100 - reach - 1), in: [rival], sides: &sides), Vec2(100 - reach - 1, 0))
        // Overlapping from behind: drawn just touching.
        let drawn = RaceClient.clearOfOthers(car("me", 90), in: [rival], sides: &sides)
        XCTAssertEqual(drawn.x, 100 - reach, accuracy: 1e-9)
        // Predicted deep inside and past the middle: still drawn on the side it hit from, never flipped ahead.
        let deep = RaceClient.clearOfOthers(car("me", 104), in: [rival], sides: &sides)
        XCTAssertEqual(deep.x, 100 - reach, accuracy: 1e-9)
        // Out of contact again: drawn where predicted, and the side is forgotten.
        _ = RaceClient.clearOfOthers(car("me", 100 + reach + 1), in: [rival], sides: &sides)
        XCTAssertTrue(sides.isEmpty)
    }

    func testFinishedAndAirborneKartsAreGhosts() {
        var sides: [PlayerID: Vec2] = [:]
        var rival = car("r", 100)
        rival.finishTime = 60
        XCTAssertEqual(RaceClient.clearOfOthers(car("me", 95), in: [rival], sides: &sides), Vec2(95, 0))
        var me = car("me", 95)
        me.airLift = 10
        XCTAssertEqual(RaceClient.clearOfOthers(me, in: [car("r", 100)], sides: &sides), Vec2(95, 0))
    }
}
