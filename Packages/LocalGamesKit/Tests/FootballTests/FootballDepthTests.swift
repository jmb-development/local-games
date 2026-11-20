import XCTest
import GameCore
import RealtimeKit
@testable import Football

/// The deeper play: sprinting on stamina, firm ground passes and lobs over a defender in the lane, body blocks and diving
/// saves (by players and by the computer), match stats on the results, and the compact new wire fields.
final class FootballDepthTests: XCTestCase {
    typealias F = Football

    func players(_ n: Int) -> [PlayerInfo] {
        (0..<n).map { PlayerInfo(id: PlayerID("p\($0)"), name: "Player \($0)") }
    }

    func id(_ i: Int) -> PlayerID { PlayerID("p\(i)") }

    /// Two phones in play: p0 on figurine 0 (Mint), p1 on figurine 2 (Mustard, defending the +x goal); the
    /// board cleared to the corners, the ball loose at `ball`.
    func playing(ball: Vec2 = .zero) -> F.State {
        var s = F.initialState(players: players(2), seed: 7)
        FootballSimulation.setUpKickoff(&s, team: 0)
        s.phase = .play
        s.phaseSteps = 0
        s.controllers[0].figure = 0
        s.controllers[1].figure = 2
        let corners = [Vec2(-250, -140), Vec2(-250, 140), Vec2(250, -140), Vec2(250, 140)]
        for f in 0..<4 { s.figures[f] = F.Figure(position: corners[f], facing: f < 2 ? 0 : .pi) }
        s.ball = F.Ball()
        s.ball.position = ball
        return s
    }

    @discardableResult
    func tick(_ s: inout F.State, _ steps: Int = 1) throws -> [GameEffect] {
        var effects: [GameEffect] = []
        for _ in 0..<steps where s.phase == .play { effects += try F.reduce(&s, .tick(elapsed: F.dt)) }
        return effects
    }

    @discardableResult
    func send(_ s: inout F.State, _ action: F.Action, as player: PlayerID) throws -> [GameEffect] {
        try F.reduce(&s, .action(action, from: player))
    }

    /// A struck Mint shot at the Mustard (+x) goal, flying from `from` along +x.
    func shot(_ s: inout F.State, from: Vec2, z: Double, speed: Double = 600) {
        s.ball = F.Ball()
        s.ball.position = from
        s.ball.velocity = Vec2(speed, 0)
        s.ball.z = z
        s.ball.isShot = true
        s.ball.lastKicker = id(0)
        s.ball.lastKickTeam = 0
    }

    // MARK: Sprint

    func testFullStickSprintsFasterUntilStaminaRunsOut() {
        var p = Vec2(-250, 0), v = Vec2.zero
        var stamina = 1.0, winded = false
        var topSprint = 0.0, topTired = 0.0, topPlain = 0.0
        var plainV = Vec2.zero, plainP = Vec2(-250, 0)
        for _ in 0..<60 {
            FootballPhysics.move(position: &plainP, velocity: &plainV, stick: Vec2(1, 0), carrying: false, h: F.dt)
            plainP = Vec2(-250, 0)
            topPlain = max(topPlain, plainV.length)
        }
        var ranDry = false
        for k in 0..<Int(3.2 / F.dt) {
            let sprint = FootballPhysics.isSprinting(stick: Vec2(1, 0), stamina: stamina, winded: winded)
            p = Vec2(-250, 0)   // stay clear of the rim: only the speed matters here
            FootballPhysics.move(position: &p, velocity: &v, stick: Vec2(1, 0), carrying: false, h: F.dt, sprint: sprint)
            FootballPhysics.updateStamina(&stamina, winded: &winded, sprinting: sprint, resting: false, h: F.dt)
            if Double(k) * F.dt < 1.5 { topSprint = max(topSprint, v.length) }
            if Double(k) * F.dt > 2.9 { topTired = max(topTired, v.length) }
            if winded { ranDry = true }
        }
        XCTAssertGreaterThan(topSprint, topPlain * 1.25, "a sprint is clearly quicker than a run")
        XCTAssertTrue(ranDry && winded, "sprinting the whole time runs you dry")
        XCTAssertLessThan(topTired, topPlain + 3, "back to running speed once out of breath")

        // Easing off refills it; once past the winded mark the sprint is back.
        var rested = 0
        while winded {
            FootballPhysics.updateStamina(&stamina, winded: &winded, sprinting: false, resting: true, h: F.dt)
            rested += 1
        }
        XCTAssertLessThan(Double(rested) * F.dt, 1.0, "standing still gets your breath back in under a second")
        XCTAssertTrue(FootballPhysics.isSprinting(stick: Vec2(1, 0), stamina: stamina, winded: winded))
        XCTAssertFalse(FootballPhysics.isSprinting(stick: Vec2(0.7, 0), stamina: 1, winded: false),
                       "a part push is a normal run")
    }

    func testHostTracksStaminaAndShowsTheSprint() throws {
        var s = playing(ball: Vec2(200, 120))
        s.figures[0] = F.Figure(position: Vec2(-200, -60), facing: 0)
        try send(&s, .input(x: 1, y: 0, seq: 1), as: id(0))
        try tick(&s, 10)
        XCTAssertLessThan(s.figures[0].stamina, 1)
        XCTAssertTrue(F.publicView(s).figures[0].isSprinting)
        let priv = F.privateView(s, for: id(0))
        XCTAssertEqual(try XCTUnwrap(priv.stamina), s.figures[0].stamina, accuracy: 0.01)
        XCTAssertNil(priv.winded)

        // A part push doesn't sprint, and stamina comes back.
        let drained = s.figures[0].stamina
        try send(&s, .input(x: 0.6, y: 0, seq: 2), as: id(0))
        try tick(&s, 10)
        XCTAssertFalse(F.publicView(s).figures[0].isSprinting)
        XCTAssertGreaterThan(s.figures[0].stamina, drained)
    }

    func testPhonePredictsMySprint() {
        func run(stamina: Double?) -> (Vec2, Double?) {
            var p = FigurePredictor()
            p.record(stick: Vec2(1, 0), seq: 1, at: 0)
            p.reconcile(figure: 0, position: Vec2(-200, 0), velocity: .zero, facing: 0, carrying: false, scale: 1,
                        stamina: stamina, at: 0.1)
            let drawn = p.render(at: 0.9)
            return (drawn?.position ?? .zero, p.stamina)
        }
        let (sprint, left) = run(stamina: 1)
        let (plain, none) = run(stamina: nil)
        XCTAssertGreaterThan(sprint.x, plain.x + 20, "my sprint shows at once on my phone")
        XCTAssertLessThan(try XCTUnwrap(left), 1, "and the ring drains")
        XCTAssertNil(none, "an older host without sprinting: no ring, no sprint")
    }

    // MARK: Pass and Lob

    func testLobGoesOverAnOpponentInTheLaneAndTheTeammateTakesIt() throws {
        var s = playing()
        s.figures[0] = F.Figure(position: Vec2(-26, 0), facing: 0)
        s.figures[1] = F.Figure(position: Vec2(200, 10), facing: 0)
        s.figures[2] = F.Figure(position: Vec2(80, 4), facing: .pi)   // p1, standing still in the lane
        s.ball.owner = 0
        try tick(&s)
        try send(&s, .lob, as: id(0))
        XCTAssertGreaterThan(s.ball.vz, 0, "lofted")
        XCTAssertEqual(s.ball.passTarget, 1)
        var peak = 0.0
        for _ in 0..<60 where s.ball.owner == nil {
            try tick(&s)
            peak = max(peak, s.ball.z)
        }
        XCTAssertGreaterThan(peak, F.bodyBlockHeight + 20, "well over the defender's head")
        XCTAssertEqual(s.ball.owner, 1, "the teammate collects it")
        XCTAssertEqual(s.controllers[0].passes, 1)
    }

    func testPassAlwaysStaysOnTheGroundEvenWithSomeoneInTheWay() throws {
        var s = playing()
        s.figures[0] = F.Figure(position: Vec2(-26, 0), facing: 0)
        s.figures[1] = F.Figure(position: Vec2(200, 10), facing: 0)
        s.figures[2] = F.Figure(position: Vec2(80, 4), facing: .pi)   // in the lane: your call, not the game's
        s.ball.owner = 0
        try tick(&s)
        try send(&s, .pass, as: id(0))
        XCTAssertEqual(s.ball.vz, 0)
        XCTAssertEqual(s.ball.passTarget, 1)
    }

    func testAPassThatDiesOnTheBoardIsNoLongerMeantForAnyone() {
        var s = playing()
        s.ball.owner = nil
        s.ball.position = Vec2(0, 100)
        s.ball.velocity = Vec2(F.passExpirySpeed + 40, 0)
        s.ball.passTarget = 1
        var effects: [GameEffect] = []
        FootballSimulation.moveBall(&s, h: F.dt, effects: &effects)
        XCTAssertEqual(s.ball.passTarget, 1, "still rolling briskly")
        for _ in 0..<60 { FootballSimulation.moveBall(&s, h: F.dt, effects: &effects) }
        XCTAssertNil(s.ball.passTarget, "slowed to a crawl: the pass is over")
    }

    func testAScoredBallSettlesInsideTheBasket() {
        var s = playing()
        s.ball.position = Vec2(F.halfLength + 20, 0)
        s.ball.velocity = Vec2(900, 0)
        for _ in 0..<90 { FootballSimulation.settleBallInNet(&s) }
        XCTAssertLessThanOrEqual(s.ball.position.x + F.ballRadius, F.halfLength + F.netDepth)
    }

    func testPassIsStruckFirmlyEnoughToArriveRolling() {
        for d in [80.0, 200, 350] {
            let v0 = FootballPhysics.passSpeed(distance: d)
            let arrive = v0 - F.rollFriction * d
            XCTAssertGreaterThanOrEqual(arrive, F.passArriveSpeed - 0.01, "a \(d) pass still rolls briskly when it arrives")
        }
        XCTAssertLessThanOrEqual(FootballPhysics.passSpeed(distance: 5000), F.passMaxSpeed)
    }

    func testAGroundPassReachesAnOpenTeammateQuickly() throws {
        var s = playing()
        s.figures[0] = F.Figure(position: Vec2(-100, 0), facing: 0)
        s.figures[1] = F.Figure(position: Vec2(150, 40), facing: 0)
        s.figures[2] = F.Figure(position: Vec2(0, 200), facing: .pi)
        s.figures[3] = F.Figure(position: Vec2(-300, -200), facing: .pi)
        s.ball.owner = 0
        try tick(&s)
        try send(&s, .pass, as: id(0))
        var steps = 0
        while s.ball.owner == nil && steps < 60 { try tick(&s); steps += 1 }
        XCTAssertEqual(s.ball.owner, 1)
        XCTAssertLessThan(Double(steps) * F.dt, 0.75, "about a quarter of a second per 100 units, not a slow roll")
    }

    func testAFastPassIsOnlyCutOutBySomeoneRightInItsPath() throws {
        // An opponent standing just off the line (inside the old grab reach, outside the cut-out reach) lets a
        // firm pass by; the teammate gets it.
        var s = playing()
        s.figures[0] = F.Figure(position: Vec2(-100, 0), facing: 0)
        s.figures[1] = F.Figure(position: Vec2(150, 0), facing: 0)
        s.figures[2] = F.Figure(position: Vec2(20, F.cutOutDistance + 3), facing: .pi)
        s.figures[3] = F.Figure(position: Vec2(-300, -200), facing: .pi)
        s.ball.owner = 0
        try tick(&s)
        try send(&s, .pass, as: id(0))
        for _ in 0..<40 where s.ball.owner == nil { try tick(&s) }
        XCTAssertEqual(s.ball.owner, 1)

        // Right in the path: it's cut out.
        var t = playing()
        t.figures[0] = F.Figure(position: Vec2(-100, 0), facing: 0)
        t.figures[1] = F.Figure(position: Vec2(150, 0), facing: 0)
        t.figures[2] = F.Figure(position: Vec2(20, 6), facing: .pi)
        t.ball.owner = 0
        try tick(&t)
        try send(&t, .pass, as: id(0))
        for _ in 0..<40 where t.ball.owner == nil { try tick(&t) }
        XCTAssertEqual(t.ball.owner, 2)
    }

    func testTheReceiverTakesAPassFromFurtherOut() throws {
        var s = playing(ball: .zero)
        s.ball.velocity = Vec2(100, 0)
        s.figures[1] = F.Figure(position: Vec2(0, F.grabDistance + F.receiveExtra - 4), facing: 0)
        s.ball.passTarget = 1
        try tick(&s)
        XCTAssertEqual(s.ball.owner, 1)
    }

    // MARK: Standing and slide tackles

    /// p1 (figurine 2) facing a Mint carrier (figurine 0) `gap` away along -x.
    func facingCarrier(gap: Double) throws -> F.State {
        var s = playing()
        s.figures[0] = F.Figure(position: Vec2(0, 0), facing: .pi)
        s.ball.owner = 0
        s.ball.position = FootballPhysics.dribbleSpot(position: Vec2(0, 0), facing: .pi)
        s.figures[2] = F.Figure(position: Vec2(-gap, 0), facing: 0)
        s.carried = 5
        return s
    }

    func testASlideReachesACarrierAStandingTackleCannot() throws {
        let gap = 95.0
        var stand = try facingCarrier(gap: gap)
        try send(&stand, .tackle, as: id(1))
        try tick(&stand, 12)
        XCTAssertNotEqual(stand.ball.owner.map(F.team(ofFigure:)), 1, "a standing tackle falls short")
        XCTAssertNotEqual(stand.lastGoal?.team, 1)
        XCTAssertFalse(stand.figures[2].sliding)

        var slide = try facingCarrier(gap: gap)
        try send(&slide, .slide, as: id(1))
        XCTAssertTrue(F.publicView(slide).figures[2].isSliding)
        try tick(&slide, 4)
        XCTAssertGreaterThan(slide.figures[0].stun, 0, "the carrier is taken out")
        XCTAssertNil(slide.ball.owner.flatMap { $0 == 0 ? $0 : nil }, "and loses the ball")
    }

    func testAMissedSlideLeavesYouOnTheFloorLongerThanAMissedTackle() throws {
        var stand = playing()
        stand.figures[2] = F.Figure(position: Vec2(0, 0), facing: 0)
        try send(&stand, .tackle, as: id(1))
        var standSteps = 0
        while stand.figures[2].isBusy && standSteps < 200 { try tick(&stand); standSteps += 1 }

        var slide = playing()
        slide.figures[2] = F.Figure(position: Vec2(0, 0), facing: 0)
        try send(&slide, .slide, as: id(1))
        var slideSteps = 0
        var down = false
        while slide.figures[2].isBusy && slideSteps < 200 {
            try tick(&slide); slideSteps += 1
            if slide.figures[2].lunge == 0 && slide.figures[2].stun > 0 {
                down = down || F.publicView(slide).figures[2].isSliding
            }
        }
        XCTAssertTrue(down, "drawn on the floor while it gets up")
        XCTAssertGreaterThan(slideSteps, standSteps + 10)
        XCTAssertFalse(slide.figures[2].sliding, "back up afterwards")
        let travelled = slide.figures[2].position.x
        XCTAssertGreaterThan(travelled, stand.figures[2].position.x + 40, "a slide covers more ground")
    }

    func testLobAndSlidePressCountsAct() throws {
        var s = playing()
        s.figures[0] = F.Figure(position: Vec2(-26, 0), facing: 0)
        s.figures[1] = F.Figure(position: Vec2(200, 10), facing: 0)
        s.ball.owner = 0
        try tick(&s)
        try send(&s, .input(x: 0, y: 0, seq: 1, buttons: F.Buttons(lob: 1)), as: id(0))
        XCTAssertNil(s.ball.owner)
        XCTAssertGreaterThan(s.ball.vz, 0, "the press count lobbed it")

        s.figures[2] = F.Figure(position: Vec2(100, 100), facing: 0)
        try send(&s, .input(x: 0, y: 0, seq: 1, buttons: F.Buttons(slide: 1)), as: id(1))
        XCTAssertTrue(s.figures[2].sliding)
        let b = F.Buttons(pass: 1, tackle: 2, swap: 3, shots: 4, lob: 5, slide: 6)
        XCTAssertEqual(try JSONDecoder().decode(F.Buttons.self, from: JSONEncoder().encode(b)), b)
        XCTAssertEqual(b.total, 21)
        let old = try JSONDecoder().decode(F.Buttons.self, from: Data(#"{"p":1,"t":0,"w":0,"k":0}"#.utf8))
        XCTAssertEqual(old.lobs, 0, "an older phone's counts read as no lobs")
    }

    // MARK: Blocks and saves

    func testStandingFigurineBlocksALowShotButAHighOneGoesOver() throws {
        var s = playing()
        s.figures[2] = F.Figure(position: Vec2(230, 0), facing: .pi)
        shot(&s, from: Vec2(150, 0), z: 26)
        try tick(&s, 12)
        XCTAssertLessThan(s.ball.velocity.x, 0, "a low shot bounces off the body")
        XCTAssertEqual(s.scores, [0, 0])
        XCTAssertEqual(s.controllers[1].saves, 1, "stopping a shot at your goal counts as a save")

        var high = playing()
        high.figures[2] = F.Figure(position: Vec2(230, 0), facing: .pi)
        shot(&high, from: Vec2(150, 0), z: 62)
        high.ball.vz = 60
        try tick(&high, 20)
        XCTAssertEqual(high.scores, [1, 0], "over the figurine's head and in")
    }

    func testTackleDivesAcrossAShotAndSavesIt() throws {
        // Unchallenged, this shot goes in.
        var open = playing()
        open.figures[2] = F.Figure(position: Vec2(250, 46), facing: .pi)
        shot(&open, from: Vec2(150, 0), z: 40)
        try tick(&open, 20)
        XCTAssertEqual(open.scores, [1, 0])

        var s = playing()
        s.figures[2] = F.Figure(position: Vec2(250, 46), facing: .pi)
        shot(&s, from: Vec2(150, 0), z: 40)
        XCTAssertTrue(F.publicView(s).ball.isShot)
        var effects = try send(&s, .tackle, as: id(1))
        XCTAssertTrue(s.figures[2].diving, "Tackle with a shot coming is a dive")
        XCTAssertLessThan(abs(AngleMath.shortestDifference(from: s.figures[2].facing, to: Vec2(-1, -1).angle)), 0.6,
                          "across the ball's path")
        XCTAssertEqual((F.publicView(s).figures[2].flags ?? 0) & 8, 8)
        effects += try tick(&s, 20)
        XCTAssertEqual(s.scores, [0, 0], "saved")
        XCTAssertEqual(s.controllers[1].saves, 1)
        XCTAssertEqual(s.figures[2].stun, 0, "a save leaves you on your feet")
        XCTAssertTrue(effects.contains(.haptic(.medium, players: [id(1)])), "the keeper feels the save")
        XCTAssertTrue(effects.contains(.haptic(.light, players: [id(0)])), "and the shooter feels it stopped")
    }

    func testAShotIntoTheFarCornerIsOutOfDivingReach() {
        XCTAssertNil(FootballPhysics.assistedDive(from: Vec2(250, 150), aim: .pi, ball: Vec2(150, 0), z: 30,
                                                  velocity: Vec2(600, 0)))
        XCTAssertNil(FootballPhysics.assistedDive(from: Vec2(250, 40), aim: .pi, ball: Vec2(150, 0), z: 30,
                                                  velocity: Vec2(200, 0)), "a slow ball is just collected")
        XCTAssertNil(FootballPhysics.assistedDive(from: Vec2(100, 40), aim: .pi, ball: Vec2(150, 0), z: 30,
                                                  velocity: Vec2(600, 0)), "already past me")
    }

    func testComputerSometimesDivesAtShotsOnTargetButNeverAtWideOnes() {
        var s = playing()
        s.figures[3] = F.Figure(position: Vec2(250, 46), facing: .pi)
        shot(&s, from: Vec2(150, 0), z: 30)
        let onTarget = FootballBrain.Pitch(view: F.publicView(s))
        var wide = onTarget
        wide.ballVelocity = Vec2(600, 320)   // crosses the goal line well outside the mouth
        var rng = GameRNG(seed: 3)
        var dives = 0, wideDives = 0
        for _ in 0..<200 {
            if FootballBrain.think(onTarget, me: 3, skill: 1, rng: &rng).dive { dives += 1 }
            if FootballBrain.think(wide, me: 3, skill: 1, rng: &rng).dive { wideDives += 1 }
        }
        XCTAssertGreaterThan(dives, 60)
        XCTAssertLessThan(dives, 190, "not every time: shots stay beatable")
        XCTAssertEqual(wideDives, 0)
        var plain = onTarget
        plain.ballShot = false
        XCTAssertFalse(FootballBrain.think(plain, me: 3, skill: 1, rng: &rng).dive, "no dive at a pass")
    }

    func testADiverWhoLandsShortStillBlocksTheShotFromTheFloor() throws {
        // Down after a dive (dizzy, still diving): a shot at waist height hits it and the diver gets straight up.
        var s = playing()
        s.figures[2] = F.Figure(position: Vec2(230, 0), facing: .pi / 2)
        s.figures[2].stun = F.whiffStunSeconds
        s.figures[2].diving = true
        XCTAssertEqual((F.publicView(s).figures[2].flags ?? 0) & 9, 9, "drawn down, not wobbling")
        shot(&s, from: Vec2(150, 0), z: 44)
        let effects = try tick(&s, 12)
        XCTAssertLessThan(s.ball.velocity.x, 0, "parried")
        XCTAssertEqual(s.scores, [0, 0])
        XCTAssertEqual(s.controllers[1].saves, 1)
        XCTAssertEqual(s.figures[2].stun, 0)
        XCTAssertFalse(s.figures[2].diving)
        XCTAssertTrue(effects.contains(.haptic(.medium, players: [id(1)])))

        // Merely dizzy (a missed tackle) at the same spot: the shot flies past at that height.
        var dizzy = playing()
        dizzy.figures[2] = F.Figure(position: Vec2(230, 0), facing: .pi / 2)
        dizzy.figures[2].stun = F.whiffStunSeconds
        shot(&dizzy, from: Vec2(150, 0), z: 44)
        try tick(&dizzy, 20)
        XCTAssertEqual(dizzy.scores, [1, 0])
    }

    func testAMissedDiveKeepsTheDiverDownUntilTheDizzinessEnds() throws {
        var s = playing()
        s.figures[2] = F.Figure(position: Vec2(250, 46), facing: .pi)
        s.figures[2].lunge = 0.01
        s.figures[2].diving = true
        try tick(&s)
        XCTAssertGreaterThan(s.figures[2].stun, 0)
        XCTAssertTrue(s.figures[2].diving, "still down")
        try tick(&s, Int(F.whiffStunSeconds / F.dt) + 2)
        XCTAssertEqual(s.figures[2].stun, 0)
        XCTAssertFalse(s.figures[2].diving, "back on its feet")
    }

    func testTheComputerReadsEachShotOnceNotOnEveryThink() {
        var s = playing()
        s.figures[3] = F.Figure(position: Vec2(250, 46), facing: .pi)
        shot(&s, from: Vec2(150, 0), z: 30)
        var dived = 0
        let shots = 200
        for k in 0..<shots {
            s.ball.shotRoll = (Double(k) + 0.5) / Double(shots)
            let pitch = FootballBrain.Pitch(state: s)
            var rng = GameRNG(seed: UInt64(k))
            let first = FootballBrain.think(pitch, me: 3, skill: 0.5, rng: &rng).dive
            // The computer thinks many times during one shot's flight: the answer never changes.
            for _ in 0..<8 { XCTAssertEqual(FootballBrain.think(pitch, me: 3, skill: 0.5, rng: &rng).dive, first) }
            if first { dived += 1 }
        }
        let rate = Double(dived) / Double(shots)
        XCTAssertEqual(rate, 0.15 + 0.45 * 0.5, accuracy: 0.03, "about as often as its skill says, per shot")
    }

    func testStruckShotsDrawAFreshRoll() throws {
        var s = playing()
        s.figures[0] = F.Figure(position: Vec2(100, 0), facing: 0)
        s.ball.owner = 0
        var rolls = Set<Double>()
        for _ in 0..<5 {
            s.ball.owner = 0
            FootballSimulation.shoot(&s, figure: 0, u: 0, v: -0.3, power: 0.5, startFacing: 0, kicker: id(0))
            rolls.insert(s.ball.shotRoll)
        }
        XCTAssertEqual(rolls.count, 5)
    }

    // MARK: Stats

    func testResultsShowShotsPassesTacklesAndSaves() throws {
        var s = playing()
        // A pass and a shot by p0.
        s.figures[0] = F.Figure(position: Vec2(-26, 0), facing: 0)
        s.figures[1] = F.Figure(position: Vec2(120, 40), facing: 0)
        s.ball.owner = 0
        try tick(&s)
        try send(&s, .pass, as: id(0))
        for _ in 0..<40 where s.ball.owner == nil { try tick(&s) }
        XCTAssertEqual(s.ball.owner, 1)
        XCTAssertEqual(s.controllers[0].figure, 1)
        try send(&s, .shootStart, as: id(0))
        let effects = try send(&s, .shoot(u: 0, v: -0.3), as: id(0))
        XCTAssertTrue(effects.contains(.haptic(.medium, players: [id(0)])), "a struck shot thumps")
        XCTAssertEqual(s.controllers[0].shots, 1)
        XCTAssertEqual(s.controllers[0].passes, 1)

        s.controllers[1].tackles = 2
        s.controllers[1].saves = 1
        s.phase = .finished
        let result = try XCTUnwrap(F.result(s))
        let p0 = try XCTUnwrap(result.standings.first { $0.playerID == id(0) }?.detail)
        let p1 = try XCTUnwrap(result.standings.first { $0.playerID == id(1) }?.detail)
        XCTAssertTrue(p0.hasSuffix("1 shot, 1 pass, 0 tackles"), p0)
        XCTAssertTrue(p1.hasSuffix("0 shots, 0 passes, 2 tackles, 1 save"), p1)
    }

    func testWinningATackleCountsIt() throws {
        var s = playing()
        s.figures[2] = F.Figure(position: Vec2(0, 0), facing: .pi)
        s.figures[0] = F.Figure(position: Vec2(-40, 0), facing: 0)
        s.ball.owner = 2
        s.carried = 1
        try send(&s, .tackle, as: id(0))
        try tick(&s, 8)
        XCTAssertEqual(s.controllers[0].tackles, 1)
    }

    // MARK: Wire

    func testNewWireFieldsAreOptionalAndCompact() throws {
        var s = playing()
        shot(&s, from: Vec2(150, 0), z: 20)
        let data = try JSONEncoder().encode(F.publicView(s).ball)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"k\":true"))
        // A snapshot from an older host (no shot flag, no stamina) still reads.
        let old = Data(#"{"x":1,"y":2,"z":0,"u":0,"v":0,"w":0}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(F.BallView.self, from: old).isShot)
        let oldPriv = Data(#"{"a":3,"sc":0,"pr":0}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(F.PrivateView.self, from: oldPriv).stamina)
    }
}
