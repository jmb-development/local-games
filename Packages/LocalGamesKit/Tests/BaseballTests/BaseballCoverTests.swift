import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Covering the bases on a live play (`Baseball.LiveCovers`): one fielder a bag, never the one with the ball, each
/// running there at fielder speed with no jump, and no out at a bag before its cover is on it with the ball. And
/// the dive's get-up: no throw from the ground. The whole-game sweep is `BaseballRunnerCallBotTests`.
final class BaseballCoverTests: XCTestCase {
    typealias B = Baseball

    func testOneCoverABagNeverTheFielderWithTheBall() {
        for ball in 0...8 {
            let covers = (1...4).map { B.liveCoverer(of: $0, ball: ball) }
            XCTAssertEqual(Set(covers).count, 4, "ball \(ball): four different fielders")
            XCTAssertFalse(covers.contains(ball), "ball \(ball)")
            XCTAssertTrue(covers.allSatisfy { $0 <= 5 }, "infielders, the pitcher and the catcher cover")
        }
        XCTAssertEqual(B.liveCoverer(of: 1, ball: 2), 0, "the pitcher covers first on a ball to the first baseman")
        XCTAssertEqual(B.liveCoverer(of: 1, ball: 4), 2)
        XCTAssertEqual(B.liveCoverer(of: 4, ball: 1), 0, "the pitcher covers home when the catcher has it")
    }

    /// Every cover run starts on the fielder's spot, ends on the bag at `onBag`, and never moves faster than a
    /// fielder runs nor changes speed in a jump: nothing for the scene to snap.
    func testCoverRunsAreContinuousAtFielderSpeed() {
        let dt = 1.0 / 120
        for ball in 0...8 {
            let covers = B.LiveCovers(ball: ball, pickup: nil, pickupFrom: 0)
            for base in 1...4 {
                let who = try! XCTUnwrap(covers.cover(base)?.fielder)
                let on = try! XCTUnwrap(covers.onBag(base))
                XCTAssertLessThanOrEqual(on, B.runnerToFirst + 0.1, "ball \(ball) base \(base): on the bag about as a batter reaches first, at the latest")
                var last = try! XCTUnwrap(covers.position(who, at: 0))
                XCTAssertEqual((last - B.fielderHomes[who]).length, 0, accuracy: 1e-9)
                var lastSpeed = 0.0
                for k in 1...Int(5 / dt) {
                    let t = Double(k) * dt
                    let p = try! XCTUnwrap(covers.position(who, at: t))
                    let speed = (p - last).length / dt
                    XCTAssertLessThanOrEqual(speed, B.fielderSpeed * 1.001, "ball \(ball) base \(base) at \(t)")
                    XCTAssertLessThanOrEqual(abs(speed - lastSpeed), B.fielderSpeed / B.coverRamp * dt * 1.01 + 1e-9,
                                             "ball \(ball) base \(base) at \(t): no jump in speed")
                    if t >= on { XCTAssertEqual((p - B.coverSpot(base)).length, 0, accuracy: 1e-9) }
                    last = p
                    lastSpeed = speed
                }
            }
        }
    }

    /// The cover stands on the bag: inside the plate, a foot on its infield side.
    func testTheCoverStandsOnTheBag() {
        for base in 1...3 {
            XCTAssertLessThan((B.coverSpot(base) - B.basePosition(base)).length, Double(SpoonBallPieces.baseRadius))
        }
    }

    /// A loose ball picked up by a fielder who was covering a bag: the pitcher takes the bag from the miss, running
    /// from the mound (no jump); with the pitcher taken, the bag is open and no out is made there.
    func testABagLeftForALooseBallIsTakenOver() {
        let covers = B.LiveCovers(ball: 4, pickup: 2, pickupFrom: 1.5)
        XCTAssertEqual(covers.cover(1)?.fielder, 0)
        XCTAssertEqual(covers.position(0, at: 1.5).map { ($0 - B.fielderHomes[0]).length } ?? 1, 0, accuracy: 1e-9)
        XCTAssertNil(covers.position(2, at: 2), "the first baseman goes for the ball")
        XCTAssertGreaterThan(try XCTUnwrap(covers.onBag(1)), 1.5 + B.coverReaction)
        let open = B.LiveCovers(ball: 2, pickup: 0, pickupFrom: 1)
        XCTAssertNil(open.onBag(1), "the first baseman has the ball and the pitcher went for it")
        var run = B.contactRun(bases: 0, hold: nil)
        run.ballFielder = 2
        run.pickupFielder = 0
        run.pickupFrom = 1
        XCTAssertEqual(B.caughtAt(run, base: 1, arrive: 2), .infinity)
        XCTAssertNil(B.bestLiveThrow(run, from: Vec2(20, 26), leaves: 1.2), "no throw to a bag nobody covers")
    }

    /// The first baseman fields a grounder near the bag: the throw to first is caught when the pitcher gets there,
    /// not as it arrives, and the batter beating the pitcher is safe.
    func testAThrowWaitsForTheCover() {
        var run = B.contactRun(bases: 0, hold: nil)
        run.ballFielder = 2
        let on = try! XCTUnwrap(run.covers?.onBag(1))
        XCTAssertGreaterThan(on, 2.5, "the pitcher's run from the mound")
        XCTAssertEqual(B.caughtAt(run, base: 1, arrive: 1.6), on, accuracy: 1e-9)
        XCTAssertEqual(B.caughtAt(run, base: 1, arrive: on + 0.4), on + 0.4, accuracy: 1e-9)
        // Without covers (an old play) the ball is caught as it gets there.
        run.ballFielder = nil
        XCTAssertEqual(B.caughtAt(run, base: 1, arrive: 1.6), 1.6)
    }

    // MARK: The dive's get-up

    /// A fielder who dived is drawn getting up, smoothly, and is up before the ball can leave their hand; after a
    /// miss they are up sooner, before they run after it.
    func testNoThrowFromTheGround() {
        var chance = B.FieldChance(fielder: 4, x: -10, y: 30, time: 1.2, window: 0.3, hang: 0, dive: true)
        let up = B.diveUpAt(chance)
        XCTAssertEqual(up, 1.2 + B.diveGetUp, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(B.liveRelease(chance), up + B.diveThrowBeat - 1e-9)
        XCTAssertGreaterThanOrEqual(B.throwOpens(chance, caughtAt: 1.2), up - 1e-9)
        var last = 0.0
        for k in 0...400 {
            let t = 0.5 + Double(k) * 0.005
            let down = B.diveDown(chance, upAt: up, at: t)
            XCTAssertLessThanOrEqual(abs(down - last), 0.04, "no snap at \(t)")
            if t >= up { XCTAssertEqual(down, 0) }
            if t >= chance.time, t < up - B.getUpSeconds { XCTAssertEqual(down, 1) }
            last = down
        }
        let missedUp = B.diveUpAt(chance, pickup: 3)
        XCTAssertLessThan(missedUp, up)
        XCTAssertGreaterThan(missedUp, chance.time)
        chance.dive = false
        XCTAssertEqual(B.diveUpAt(chance), chance.time, "no dive, nothing to get up from")
        XCTAssertEqual(B.liveRelease(chance), chance.time + B.throwRelease, accuracy: 1e-9)
    }
}
