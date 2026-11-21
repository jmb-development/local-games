import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// Slipstream and catch-up (`RaceKart.lift`): a few percent of top speed for the kart tucked in behind another and
/// for the kart far behind, set by the host and carried in the snapshot so my phone's prediction drives the same kart.
final class RaceLiftTests: XCTestCase {
    func testSlipstreamNeedsToBeCloseBehindAndMoving() {
        let me = Vec2(0, 0), fast = 220.0
        // Straight ahead, 60 units: in it.
        XCTAssertTrue(RaceKart.inSlipstream(me: me, heading: 0, other: Vec2(60, 0), mySpeed: fast, otherSpeed: fast))
        XCTAssertTrue(RaceKart.inSlipstream(me: me, heading: 0, other: Vec2(100, 15), mySpeed: fast, otherSpeed: fast))
        // Too close, too far, beside, behind, or slow: not.
        XCTAssertFalse(RaceKart.inSlipstream(me: me, heading: 0, other: Vec2(10, 0), mySpeed: fast, otherSpeed: fast))
        XCTAssertFalse(RaceKart.inSlipstream(me: me, heading: 0, other: Vec2(140, 0), mySpeed: fast, otherSpeed: fast))
        XCTAssertFalse(RaceKart.inSlipstream(me: me, heading: 0, other: Vec2(60, 30), mySpeed: fast, otherSpeed: fast))
        XCTAssertFalse(RaceKart.inSlipstream(me: me, heading: 0, other: Vec2(-60, 0), mySpeed: fast, otherSpeed: fast))
        XCTAssertFalse(RaceKart.inSlipstream(me: me, heading: 0, other: Vec2(60, 0), mySpeed: 100, otherSpeed: fast))
        XCTAssertFalse(RaceKart.inSlipstream(me: me, heading: 0, other: Vec2(60, 0), mySpeed: fast, otherSpeed: 100))
        // Heading matters: facing up the screen, a kart up the screen is ahead.
        XCTAssertTrue(RaceKart.inSlipstream(me: me, heading: .pi / 2, other: Vec2(0, 60), mySpeed: fast, otherSpeed: fast))
    }

    func testCatchUpGrowsWithTheGapAndStaysSmall() {
        XCTAssertEqual(RaceKart.catchUp(behind: 0), 0)
        XCTAssertEqual(RaceKart.catchUp(behind: RaceKart.catchUpFrom), 0)
        let half = RaceKart.catchUp(behind: (RaceKart.catchUpFrom + RaceKart.catchUpFull) / 2)
        XCTAssertEqual(half, RaceKart.catchUpLift / 2, accuracy: 1)
        XCTAssertEqual(RaceKart.catchUp(behind: RaceKart.catchUpFull), RaceKart.catchUpLift)
        XCTAssertEqual(RaceKart.catchUp(behind: 50_000), RaceKart.catchUpLift)
        XCTAssertEqual(RaceKart.catchUp(behind: .nan), 0)
        // At most 8% together, and only the top speed: a boost is untouched.
        XCTAssertLessThanOrEqual(RaceKart.maxLift, 80)
        var kart = KartState()
        kart.lift = RaceKart.maxLift
        XCTAssertEqual(RaceKart.params(for: kart).maxSpeed, RacePhysics.params.maxSpeed * 1.08, accuracy: 1e-9)
        kart.boost = 10
        XCTAssertEqual(RaceKart.params(for: kart).maxSpeed, RaceKart.boostSpeed, accuracy: 1e-9)
        kart.lift = 5000
        kart.boost = 0
        XCTAssertEqual(RaceKart.params(for: kart).maxSpeed, RacePhysics.params.maxSpeed * 1.08, accuracy: 1e-9,
                       "capped whatever the snapshot says")
    }

    /// Two karts racing: one tucked in behind the other, then one far behind.
    private func race(_ players: Int = 2) -> (Racing.State, RaceCourse) {
        var s = Racing.initialState(players: .sample(players), seed: 4)
        s.phase = .racing
        s.startedWith = players
        let course = RaceCourse.course(for: s.circuit)
        return (s, course)
    }

    private func place(_ s: inout Racing.State, _ i: Int, _ course: RaceCourse, at d: Double, lap: Int = 0) {
        let track = course.track
        let pose = track.pose(atDistance: d, lateralOffset: 0)
        s.racers[i].car = CarState(position: pose.position, heading: pose.heading, speed: 220)
        let proj = track.closestPoint(to: pose.position)
        s.racers[i].segment = proj.segmentIndex
        s.racers[i].progress = track.progress(atDistance: proj.distanceAlong)
        s.racers[i].lap = lap
        s.racers[i].nextCheckpoint = Int(s.racers[i].progress * Double(Racing.checkpoints)) + 1
    }

    func testTheHostGivesTheKartBehindASlipstreamAndTheLaggardACatchUp() {
        var (s, course) = race()
        // Kart 1 just ahead of kart 0 on a straight bit: kart 0 drafts, kart 1 gets nothing.
        place(&s, 0, course, at: 400)
        place(&s, 1, course, at: 460)
        RaceSimulation.lift(&s, lapLength: course.track.length)
        let straight = abs(course.track.pose(atDistance: 400, lateralOffset: 0).heading
            - course.track.pose(atDistance: 460, lateralOffset: 0).heading) < 0.2
        if straight { XCTAssertEqual(s.racers[0].kart.lift, RaceKart.slipstreamLift) }
        XCTAssertEqual(s.racers[1].kart.lift, 0, "the leader never gets help")
        // Kart 0 most of a lap behind: catch-up at full, still nothing for the leader.
        place(&s, 0, course, at: 100)
        place(&s, 1, course, at: 100 + RaceKart.catchUpFull + 300)
        RaceSimulation.lift(&s, lapLength: course.track.length)
        XCTAssertEqual(s.racers[0].kart.lift, RaceKart.catchUpLift)
        XCTAssertEqual(s.racers[1].kart.lift, 0)
        // Spinning or in the air: none.
        s.racers[0].kart.spin = 5
        RaceSimulation.lift(&s, lapLength: course.track.length)
        XCTAssertEqual(s.racers[0].kart.lift, 0)
    }

    func testATimeTrialHasNoHelp() {
        var (s, course) = race(1)
        s.startedWith = 1
        place(&s, 0, course, at: 300)
        s.racers[0].kart.lift = 30
        RaceSimulation.lift(&s, lapLength: course.track.length)
        XCTAssertEqual(s.racers[0].kart.lift, 0)
    }

    func testMyLiftRidesInMyPrivateViewOnly() throws {
        let players = (0..<2).map { PlayerInfo(id: PlayerID("p\($0)"), name: "P\($0)", colorIndex: $0) }
        var s = Racing.initialState(players: players, seed: 3)
        s.racers[0].kart.lift = 45
        let priv = Racing.privateView(s, for: s.racers[0].id)
        let back = try JSONDecoder().decode(Racing.PrivateView.self, from: JSONEncoder().encode(priv))
        XCTAssertEqual(back.lift, 45)
        XCTAssertNil(Racing.privateView(s, for: s.racers[1].id).lift, "left out at 0")
        let json = String(decoding: try JSONEncoder().encode(Racing.publicView(s)), as: UTF8.self)
        XCTAssertFalse(json.contains("lift"), "the public view carries nobody's lift")
    }
}
