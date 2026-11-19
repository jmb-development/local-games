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
        var sides: [PlayerID: RaceClient.ContactSide] = [:]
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

    /// Run through a rival: on the far side but still touching (past 0.6 of the reach) it stays on the side it hit
    /// from, so it never flips ahead of the rival before the host's knock.
    func testRunningThroughNeverFlipsToTheFarSide() {
        let reach = 2 * RacePhysics.carRadius
        var sides: [PlayerID: RaceClient.ContactSide] = [:]
        let rival = car("r", 100)
        _ = RaceClient.clearOfOthers(car("me", 100 - reach * 0.9), in: [rival], sides: &sides)
        for f in stride(from: -0.5, through: 0.95, by: 0.05) {
            let drawn = RaceClient.clearOfOthers(car("me", 100 + reach * f), in: [rival], sides: &sides)
            XCTAssertLessThanOrEqual(drawn.x, 100 - reach + 1e-9, "at \(f) of the reach past the middle")
        }
    }

    /// Off the rival's centre line, at racing speed: never drawn inside the rival or round on its far side (once
    /// it went deep), and no jumps. A shallow pass slides round the edge instead.
    func testOffCentreRunThroughStaysOnItsSideWithoutJumps() {
        let reach = 2 * RacePhysics.carRadius
        let rival = car("r", 100)
        for offset in [0.5, 1, 3, 6, 10, 15, 19] {
            var sides: [PlayerID: RaceClient.ContactSide] = [:]
            var x = 100 - reach - 2
            var last: Vec2?
            var firstSide: Vec2?
            while x < 100 + reach + 2 {
                let drawn = RaceClient.clearOfOthers(car("me", x, offset), in: [rival], sides: &sides)
                if (Vec2(x, offset) - rival.position).length < reach {
                    XCTAssertGreaterThanOrEqual((drawn - rival.position).length, reach - 1e-6,
                                                "offset \(offset), at \(x): drawn inside the rival")
                    if let side = sides[rival.id], side.held {
                        firstSide = firstSide ?? side.normal
                        XCTAssertEqual(side.normal, firstSide, "offset \(offset), at \(x): side changed once held")
                        XCTAssertGreaterThan((drawn - rival.position).dot(side.normal), 0, "offset \(offset): far side")
                    }
                    if let last { XCTAssertLessThan((drawn - last).length, 6, "offset \(offset), at \(x): jumped") }
                    last = drawn
                }
                x += 1.7
            }
        }
    }

    /// A glancing contact slides round the rival's edge, following where my kart actually is.
    func testGlancingContactSlidesRoundTheEdge() {
        let reach = 2 * RacePhysics.carRadius
        var sides: [PlayerID: RaceClient.ContactSide] = [:]
        let rival = car("r", 100)
        _ = RaceClient.clearOfOthers(car("me", 100 - reach * 0.9, reach * 0.3), in: [rival], sides: &sides)
        let drawn = RaceClient.clearOfOthers(car("me", 100, reach * 0.8), in: [rival], sides: &sides)
        XCTAssertEqual(drawn.x, 100, accuracy: 1e-9)
        XCTAssertEqual(drawn.y, reach, accuracy: 1e-9)
    }

    /// Letting go eases out instead of jumping; a new contact pushes at once.
    func testContactPushEasesOut() {
        let push = Vec2(-30, 0)
        XCTAssertEqual(RaceClient.easedContactPush(push, from: .zero, dt: 1.0 / 60), push)
        let next = RaceClient.easedContactPush(.zero, from: push, dt: 1.0 / 60)
        XCTAssertLessThan(next.x, -20, "only a little of the push goes in one frame")
        var p = push
        for _ in 0..<30 { p = RaceClient.easedContactPush(.zero, from: p, dt: 1.0 / 60) }
        XCTAssertLessThan(p.length, 0.1)
    }

    func testFinishedAndAirborneKartsAreGhosts() {
        var sides: [PlayerID: RaceClient.ContactSide] = [:]
        var rival = car("r", 100)
        rival.finishTime = 60
        XCTAssertEqual(RaceClient.clearOfOthers(car("me", 95), in: [rival], sides: &sides), Vec2(95, 0))
        var me = car("me", 95)
        me.airLift = 10
        XCTAssertEqual(RaceClient.clearOfOthers(me, in: [car("r", 100)], sides: &sides), Vec2(95, 0))
    }
}
