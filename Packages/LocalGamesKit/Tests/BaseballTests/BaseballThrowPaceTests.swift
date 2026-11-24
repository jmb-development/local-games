import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Nobody holds the ball on a live play: every throw leaves at the fielder's release, a throw to a cover still on
/// the way is lobbed softer or taken on the run (the call made once they are on the bag), a ball with nobody to
/// get is thrown in, the covers jog back once the play is over, and the drawing never snaps (the throw ends in the
/// cover's glove, a loose ball lies where it is picked up). Plus the runner pad's live dots and the edge arrows.
final class BaseballThrowPaceTests: XCTestCase {
    typealias B = Baseball

    // MARK: The release

    func testTheReleaseIsShortAndTheSameEveryTime() {
        let infield = B.FieldChance(fielder: 4, x: -8, y: 37, time: 1.0, window: 0.5, hang: 0, dive: false)
        XCTAssertEqual(B.liveRelease(infield), 1.0 + B.throwRelease, accuracy: 1e-9)
        var outfield = B.FieldChance(fielder: 7, x: 0, y: 70, time: 3.0, window: 0.5, hang: 2, dive: false)
        outfield.flight = B.BallLaunch(speed: 60, launch: 30, spray: 0)
        XCTAssertEqual(B.liveRelease(outfield), 3.0 + B.outfieldRelease, accuracy: 1e-9)
        XCTAssertLessThan(B.outfieldRelease / B.pace, 1.01, "an outfielder's crow hop under a second, as seen")
        // A loose ball picked up in the infield: the grip first.
        let pickup = B.FieldChance(fielder: 5, x: -15, y: 30, time: 2.0, window: 0, hang: 0, dive: false)
        XCTAssertTrue(pickup.isPickup)
        XCTAssertEqual(B.liveRelease(pickup), 2.0 + B.throwRelease + B.regrip, accuracy: 1e-9)
    }

    // MARK: The throw meets its cover

    /// A cover on the bag in time: a straight throw, caught as it lands. Not yet: lobbed up to `softLob` softer to
    /// arrive with them; later still, they take it on the way and are on the bag with it when they get there.
    func testAThrowIsLobbedOrTakenOnTheWayNeverHeld() {
        let from = B.basePosition(1) + Vec2(-4, 6)
        let straight = B.liveThrowFlight(from: from, to: 1)
        let early = B.liveThrowArc(from: from, to: 1, leaves: 2, coverOn: 1)
        XCTAssertEqual(early.flight, straight, accuracy: 1e-9)
        XCTAssertEqual(early.held, 2 + straight, accuracy: 1e-9)
        let soon = B.liveThrowArc(from: from, to: 1, leaves: 2, coverOn: 2 + straight + 0.2)
        XCTAssertEqual(soon.flight, straight + 0.2, accuracy: 1e-9, "lobbed to land as they get there")
        XCTAssertEqual(soon.held, 2 + straight + 0.2, accuracy: 1e-9)
        let late = B.liveThrowArc(from: from, to: 1, leaves: 2, coverOn: 2 + straight + 1.2)
        XCTAssertEqual(late.flight, straight + B.softLob, accuracy: 1e-9)
        XCTAssertEqual(late.held, 2 + straight + 1.2, accuracy: 1e-9, "on the bag with it when they get there")
    }

    /// The host's throw on a ball the first baseman fields (the pitcher covers first, late): the ball leaves at
    /// the release, the call is made with the pitcher on the bag, and the drawn throw ends in the pitcher's glove
    /// where the pitcher is then, and rides in it onto the bag.
    func testTheHostsThrowLeavesAtTheReleaseAndEndsInTheCoversGlove() throws {
        var state = B.initialState(players: [PlayerInfo].sample(2), seed: 3, chase: true, running: true, flight: true)
        state.phase = .play
        state.bases = 0
        // Deep behind first, too far to run it there (`carryReach`): thrown to the pitcher.
        let chance = B.FieldChance(fielder: 2, x: 27, y: 33, time: 0.6, window: 0.5, hang: 0, dive: false)
        state.chance = chance
        state.ifFielded = B.HitRecord(kind: .groundOut, speed: 40, launch: -5, spray: 30, hang: 0, distance: 25,
                                      fielder: 2, fieldX: 27, fieldY: 33, fieldTime: 0.6, runners: [0, -1, -1, -1],
                                      runs: 0)
        var run = B.contactRun(bases: 0, hold: nil)
        run.ballFielder = 2
        state.run = run
        state.runOn = true
        state.step = state.phaseStep + Int((B.liveRelease(chance) + 0.01) * B.stepRate)
        state.throwChoice = B.ThrowChoice(targets: [1], auto: 1, opens: 0.85, window: B.liveThrowWindow,
                                          thrower: state.players[0])
        _ = B.resolveLiveThrow(&state, to: 1, at: B.liveRelease(chance))
        let hit = try XCTUnwrap(state.hit)
        let plan = try XCTUnwrap(B.throwTimeline(hit))
        XCTAssertEqual(plan.start, B.liveRelease(chance), accuracy: 0.011, "away at the release, not held")
        let on = try XCTUnwrap(run.covers?.onBag(1))
        XCTAssertGreaterThanOrEqual(plan.caught, on - 1e-9, "the call is made with the cover on the bag")
        XCTAssertTrue(plan.metOnTheWay, "the pitcher is still on the way as it gets there")
        let covers = try XCTUnwrap(run.covers)
        let ball = B.ballInPlay(hit, covers: covers, at: plan.arrive)
        let pitcher = try XCTUnwrap(covers.position(0, at: plan.arrive))
        // In the pitcher's glove, reached out toward the throw (`gloveReach`), as it lands and on the bag.
        XCTAssertEqual((ball.position - pitcher).length, B.gloveReach, accuracy: 1e-6, "in the pitcher's glove as it lands")
        let onTheBag = B.ballInPlay(hit, covers: covers, at: plan.caught + 0.05)
        XCTAssertEqual((onTheBag.position - B.coverSpot(1)).length, B.gloveReach, accuracy: 1e-6, "and on the bag with them")
    }

    /// A straight throw to a cover already there ends at their glove, a step off the bag's middle.
    func testAThrowEndsAtTheCoverNotTheBagsMiddle() throws {
        let chance = B.FieldChance(fielder: 7, x: 0, y: 70, time: 3.0, window: 0.4, hang: 2, dive: false)
        var hit = B.HitRecord(kind: .single, speed: 50, launch: 20, spray: 0, hang: 2, distance: 70, fielder: 7,
                              fieldX: 0, fieldY: 70, fieldTime: 3.0, runners: [1, -1, -1, -1], runs: 0)
        hit.chance = chance
        hit.choice = B.ThrowChoice(targets: [], auto: 2, opens: 3.25, window: 1.4, thrower: PlayerID("f"))
        hit.throwTo = 2
        hit.throwAt = 3.75
        let plan = try XCTUnwrap(B.throwTimeline(hit))
        let covers = B.LiveCovers(ball: 7, pickup: nil, pickupFrom: 0)
        let landed = B.ballInPlay(hit, covers: covers, at: plan.arrive + 0.1)
        // In the glove of the fielder on the bag (`coverSpot`), reached out toward the throw (`gloveReach`, Nov 23),
        // up at glove height: never down on the bag's middle.
        XCTAssertEqual((landed.position - B.coverSpot(2)).length, B.gloveReach, accuracy: 1e-6)
        XCTAssertGreaterThan(landed.position.y, B.coverSpot(2).y, "toward the throw from centre field")
        XCTAssertEqual(landed.height, B.gloveHeight, accuracy: 1e-9)
    }

    // MARK: The throw in

    func testWithNobodyToGetTheBallGoesInAheadOfTheLeadRunner() {
        var run = B.contactRun(bases: 0, hold: nil)
        run.ballFielder = 7
        // The batter still on the way to first: to second, ahead of them.
        XCTAssertEqual(B.throwInBase(run, at: 1), 2)
        // A runner on first going for third: there.
        var two = B.contactRun(bases: 0b001, hold: nil)
        two.ballFielder = 7
        two.runners[1].target = 3
        XCTAssertEqual(B.throwInBase(two, at: 1), 3)
        // Everyone standing, the lead runner on second: to third, never to an empty play past them.
        var standing = B.contactRun(bases: 0b010, hold: nil)
        standing.ballFielder = 7
        standing.runners[0] = B.LiveRunner(start: 0, s: 1, at: 4, target: 1, touched: 1)
        standing.runners[1] = B.LiveRunner(start: 2, s: 2, at: 0, target: 2, touched: 2)
        XCTAssertEqual(B.throwInBase(standing, at: 5), 3)
    }

    // MARK: The covers go back

    func testCoversJogBackOnceThePlayIsOverWithoutAJump() throws {
        var covers = B.LiveCovers(ball: 7, pickup: nil, pickupFrom: 0)
        covers.done = 4
        let who = try XCTUnwrap(covers.cover(2)?.fielder)
        XCTAssertEqual(try XCTUnwrap(covers.position(who, at: 4)), B.coverSpot(2))
        var last = try XCTUnwrap(covers.position(who, at: 4))
        for k in 1...600 {
            let t = 4 + Double(k) / 120
            let p = try XCTUnwrap(covers.position(who, at: t))
            XCTAssertLessThanOrEqual((p - last).length * 120, B.fielderSpeed * B.coverJog * 1.001)
            last = p
        }
        XCTAssertEqual((last - B.fielderHomes[who]).length, 0, accuracy: 1e-6, "back on their spot")
    }

    // MARK: A loose ball

    /// The fielder who missed a ball a teammate picks up backs the play up and slows to a stop: never home.
    func testTheFielderWhoMissedBacksUpRatherThanRunningHome() {
        let missed = B.FieldChance(fielder: 4, x: -6, y: 36, time: 1.0, window: 0.4, hang: 0, dive: false)
        var hit = B.HitRecord(kind: .single, speed: 50, launch: 0, spray: -10, hang: 0, distance: 60, fielder: 6,
                              fieldX: -25, fieldY: 60, fieldTime: 3.0, runners: [1, -1, -1, -1], runs: 0)
        hit.chance = missed
        hit.fielded = false
        let covers = B.LiveCovers(ball: 4, pickup: 6, pickupFrom: 1.0)
        var last = B.fielderPosition(4, hit: hit, covers: covers, at: 1.0)
        XCTAssertLessThan((last - missed.point).length, 0.5)
        for k in 1...480 {
            let t = 1.0 + Double(k) / 120
            let p = B.fielderPosition(4, hit: hit, covers: covers, at: t)
            XCTAssertLessThanOrEqual((p - last).length * 120, B.fielderSpeed * 1.01, "at \(t)")
            last = p
        }
        XCTAssertLessThan((last - missed.point).length, B.backUpReach + 1e-6)
        XCTAssertGreaterThan((last - B.fielderHomes[4]).length, 1, "not home")
    }

    /// A pick-up's ball lies where it was picked up, whatever the drawn time (no snap back onto the flight), and the
    /// loose ball before it settles there and stays (no old scoop and throw toward second).
    func testALooseBallLiesWhereItIsPickedUp() {
        var pickup = B.FieldChance(fielder: 6, x: -25, y: 60, time: 3.0, window: 0, hang: 0, dive: false)
        pickup.flight = B.BallLaunch(speed: 50, launch: 5, spray: -20)
        XCTAssertEqual(B.ballToGlove(pickup, at: 2.5).position, pickup.point)
        XCTAssertEqual(B.ballToGlove(pickup, at: 2.5).height, B.rollHeight, accuracy: 1e-9)
        var hit = B.HitRecord(kind: .single, speed: 50, launch: 0, spray: -20, hang: 0, distance: 60, fielder: 6,
                              fieldX: -25, fieldY: 60, fieldTime: 2.0, runners: [1, -1, -1, -1], runs: 0)
        hit.fielded = nil
        let covers = B.LiveCovers(ball: 6, pickup: nil, pickupFrom: 0)
        for t in stride(from: 2.3, through: 3.0, by: 0.1) {
            let ball = B.ballInPlay(hit, covers: covers, at: t)
            XCTAssertEqual(ball.position, Vec2(-25, 60))
            XCTAssertEqual(ball.height, B.rollHeight, accuracy: 0.02)
        }
    }

    // MARK: The thrower's figure

    /// The time from glove to release is drawn as the transfer and wind-up, reaching the release share exactly as
    /// the ball leaves, then the follow-through; facing where it goes.
    func testTheThrowIsDrawnFromGloveToFollowThrough() throws {
        let chance = B.FieldChance(fielder: 4, x: -6, y: 36, time: 1.0, window: 0.4, hang: 0, dive: false)
        var hit = B.HitRecord(kind: .groundOut, speed: 40, launch: -5, spray: -10, hang: 0, distance: 36,
                              fielder: 4, fieldX: -6, fieldY: 36, fieldTime: 1.0, runners: [0, -1, -1, -1], runs: 0)
        hit.chance = chance
        hit.choice = B.ThrowChoice(targets: [1], auto: 1, opens: 1.25, window: 1.4, thrower: PlayerID("f"))
        hit.throwTo = 1
        hit.throwAt = 1.3
        XCTAssertNil(B.throwPose(4, hit: hit, at: 0.95))
        let mid = try XCTUnwrap(B.throwPose(4, hit: hit, at: 1.15))
        XCTAssertGreaterThan(mid.progress, 0)
        XCTAssertLessThan(mid.progress, B.throwReleaseShare)
        let at = try XCTUnwrap(B.throwPose(4, hit: hit, at: 1.3))
        XCTAssertEqual(at.progress, B.throwReleaseShare, accuracy: 1e-9)
        XCTAssertGreaterThan(at.toward.x, 0, "toward first")
        XCTAssertNil(B.throwPose(4, hit: hit, at: 1.3 + B.throwFollowSeconds + 0.01))
        XCTAssertNil(B.throwPose(3, hit: hit, at: 1.2), "only the thrower")
        // The ball goes with the step and leaves from where it took them: no jump at the release.
        let before = B.ballInPlay(hit, at: 1.3 - 1e-4), after = B.ballInPlay(hit, at: 1.3 + 1e-4)
        XCTAssertLessThan((before.position - after.position).length, 0.05)
    }

    // MARK: The edge arrows

    func testAnEdgeArrowOnlyForARunnerOffScreenAndNeverInTheCorners() throws {
        let w: Float = 852, h: Float = 393
        XCTAssertNil(SpoonBallRunnerEdge.place(SIMD2(400, 200), width: w, height: h), "on screen: none")
        let left = try XCTUnwrap(SpoonBallRunnerEdge.place(SIMD2(-300, 190), width: w, height: h))
        XCTAssertEqual(left.point.x, SpoonBallRunnerEdge.margin, accuracy: 0.5)
        XCTAssertEqual(abs(left.angle), .pi, accuracy: 0.2, "points left")
        // Off the bottom-left corner: slid up the side, clear of the thumb.
        let corner = try XCTUnwrap(SpoonBallRunnerEdge.place(SIMD2(-200, 600), width: w, height: h))
        XCTAssertFalse(corner.point.x < SpoonBallRunnerEdge.bottomCorner.x
                       && corner.point.y > h - SpoonBallRunnerEdge.bottomCorner.y)
        let topRight = try XCTUnwrap(SpoonBallRunnerEdge.place(SIMD2(1000, -200), width: w, height: h))
        XCTAssertFalse(topRight.point.x > w - SpoonBallRunnerEdge.topRight.x
                       && topRight.point.y < SpoonBallRunnerEdge.topRight.y, "clear of the scoreboard")
    }
}
