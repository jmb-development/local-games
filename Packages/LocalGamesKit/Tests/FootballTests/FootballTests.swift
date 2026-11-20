import XCTest
import GameCore
import RealtimeKit
@testable import Football

/// Rules, kickoff/goal logic, tackling and possession, the slow-motion window, departures and the wire format.
final class FootballTests: XCTestCase {
    typealias F = Football

    // MARK: Helpers

    func players(_ n: Int) -> [PlayerInfo] {
        (0..<n).map { PlayerInfo(id: PlayerID("p\($0)"), name: "Player \($0)") }
    }

    func id(_ i: Int) -> PlayerID { PlayerID("p\(i)") }

    /// A 2-player match already in play (countdown skipped), Mint (p0, figurine 0) kicking off.
    func playing(_ n: Int = 2, seed: UInt64 = 7) -> F.State {
        var s = F.initialState(players: players(n), seed: seed)
        FootballSimulation.setUpKickoff(&s, team: 0)
        s.phase = .play
        s.phaseSteps = 0
        return s
    }

    @discardableResult
    func tick(_ s: inout F.State, _ steps: Int = 1) throws -> [GameEffect] {
        var effects: [GameEffect] = []
        for _ in 0..<steps { effects += try F.reduce(&s, .tick(elapsed: F.dt)) }
        return effects
    }

    func send(_ s: inout F.State, _ action: F.Action, as player: PlayerID) throws {
        _ = try F.reduce(&s, .action(action, from: player))
    }

    /// Clears the board: every figurine far away in a corner, the ball loose at `ball`.
    func clearBoard(_ s: inout F.State, ball: Vec2, velocity: Vec2 = .zero, z: Double = 0, vz: Double = 0) {
        let corners = [Vec2(-250, -140), Vec2(-250, 140), Vec2(250, -140), Vec2(250, 140)]
        for f in 0..<4 { s.figures[f] = F.Figure(position: corners[f], facing: 0) }
        s.ball = F.Ball()
        s.ball.position = ball
        s.ball.velocity = velocity
        s.ball.z = z
        s.ball.vz = vz
    }

    // MARK: Info and setup

    func testInfo() {
        XCTAssertEqual(F.info.id, "football")
        XCTAssertEqual(F.info.title, "Table Kickabout")
        XCTAssertEqual(F.info.tickRate, 30)
        XCTAssertTrue(F.info.sendsViewsUnreliably)
        XCTAssertTrue(F.info.sendsActionsUnreliably, "the stick and press counts go unreliably (no head-of-line stalls)")
        XCTAssertEqual(F.info.maxPlayers, 4)
        XCTAssertFalse(GameCategory.allCases.map(\.symbol).contains(F.info.symbol))
        XCTAssertFalse(F.info.rules.isEmpty)
    }

    func testTeamsAlternateAndEveryoneControlsAFigurine() {
        let s = F.initialState(players: players(4), seed: 1)
        XCTAssertEqual(s.controllers.map(\.team), [0, 1, 0, 1])
        XCTAssertEqual(s.controllers.map(\.figure), [0, 2, 1, 3])
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.figures.count, 4)

        let two = F.initialState(players: players(2), seed: 1)
        XCTAssertEqual(two.controllers.map(\.figure), [0, 2])
        let view = F.publicView(two)
        XCTAssertEqual(view.figure(controlledBy: id(0)), 0)
        XCTAssertNil(view.figures[1].controller, "the teammate is run by the computer")
    }

    func testKickoffLineupGivesTheKickingTeamTheBall() {
        for team in 0...1 {
            var s = F.initialState(players: players(2), seed: 3)
            FootballSimulation.setUpKickoff(&s, team: team)
            let owner = try! XCTUnwrap(s.ball.owner)
            XCTAssertEqual(F.team(ofFigure: owner), team)
            XCTAssertNotNil(FootballSimulation.controller(of: owner, in: s), "the player takes the kick")
            for f in 0..<4 {
                let own = -F.attackSign(team: F.team(ofFigure: f))
                XCTAssertGreaterThanOrEqual(s.figures[f].position.x * own, 0, "everyone starts in their own half")
            }
        }
    }

    func testCountdownFreezesThenPlayStarts() throws {
        var s = F.initialState(players: players(2), seed: 3)
        let before = s.figures
        try send(&s, .input(x: 1, y: 0, seq: 1), as: id(0))
        try tick(&s, F.firstCountdownSteps - 1)
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.figures, before, "nobody moves before kickoff")
        try send(&s, .input(x: 1, y: 0, seq: 2), as: id(0))
        try tick(&s, 1)
        XCTAssertEqual(s.phase, .play)
        try send(&s, .input(x: 1, y: 0, seq: 3), as: id(0))
        try tick(&s, 10)
        let f = try XCTUnwrap(s.controllers[0].figure)
        XCTAssertGreaterThan(s.figures[f].position.x, before[f].position.x + 10)
    }

    // MARK: Goals and the ball

    func testGoalScoresCreditsTheKickerAndTheOtherTeamKicksOff() throws {
        var s = playing()
        clearBoard(&s, ball: Vec2(F.halfLength - 100, 0), velocity: Vec2(400, 0))
        s.ball.lastKicker = id(0)
        s.ball.lastKickTeam = 0
        var effects: [GameEffect] = []
        for _ in 0..<30 where s.phase == .play { effects += try tick(&s) }
        XCTAssertEqual(s.phase, .goal)
        XCTAssertEqual(s.scores, [1, 0])
        XCTAssertEqual(s.lastGoal, F.GoalInfo(team: 0, scorer: id(0), ownGoal: false))
        XCTAssertEqual(s.controllers[0].goals, 1)
        XCTAssertTrue(effects.contains(.haptic(.success, players: [id(0)])))
        XCTAssertEqual(F.publicView(s).lastGoal?.team, 0)

        try tick(&s, F.goalCardSteps)
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.kickoffTeam, 1)
        XCTAssertEqual(s.ball.owner.map { F.team(ofFigure: $0) }, 1)
        try tick(&s, F.countdownSteps)
        XCTAssertEqual(s.phase, .play)
    }

    func testOwnGoalCountsForTheOtherTeamWithoutCredit() throws {
        var s = playing()
        clearBoard(&s, ball: Vec2(-F.halfLength + 100, 0), velocity: Vec2(-400, 0))
        s.ball.lastKicker = id(0)
        s.ball.lastKickTeam = 0
        for _ in 0..<30 where s.phase == .play { try tick(&s) }
        XCTAssertEqual(s.scores, [0, 1])
        XCTAssertEqual(s.lastGoal?.ownGoal, true)
        XCTAssertNil(s.lastGoal?.scorer)
        XCTAssertEqual(s.controllers[0].goals, 0)
    }

    func testRimKeepsTheBallInPlay() throws {
        var s = playing()
        // Into the side rim, and into the end rim well wide of the mug's mouth.
        for (ball, v) in [(Vec2(0, 100), Vec2(0, 500)), (Vec2(F.halfLength - 80, 70), Vec2(600, 0)), (Vec2(-F.halfLength + 80, -70), Vec2(-600, 0))] {
            clearBoard(&s, ball: ball, velocity: v)
            var bounced = false
            for _ in 0..<20 where !bounced {
                try tick(&s)
                bounced = s.ball.velocity.dot(v) < 0
                XCTAssertLessThanOrEqual(abs(s.ball.position.x), F.halfLength)
                XCTAssertLessThanOrEqual(abs(s.ball.position.y), F.halfWidth)
            }
            XCTAssertTrue(bounced, "it bounced back")
            XCTAssertEqual(s.phase, .play)
            XCTAssertEqual(s.scores, [0, 0])
        }
    }

    func testBallOverTheBarBouncesOff() throws {
        var s = playing()
        clearBoard(&s, ball: Vec2(F.halfLength - 60, 0), velocity: Vec2(500, 0), z: 120, vz: 0)
        s.ball.z = 115
        for _ in 0..<5 { try tick(&s) }
        XCTAssertEqual(s.scores, [0, 0])
        XCTAssertLessThan(s.ball.velocity.x, 0)
    }

    func testMouthIsWideAndLow() {
        XCTAssertTrue(FootballPhysics.inMouth(y: 0, z: 0))
        XCTAssertTrue(FootballPhysics.inMouth(y: 38, z: 0), "wider along the board than the old sieve (32)")
        XCTAssertFalse(FootballPhysics.inMouth(y: 45, z: 0), "off the post")
        XCTAssertTrue(FootballPhysics.inMouth(y: 0, z: 30))
        XCTAssertFalse(FootballPhysics.inMouth(y: 0, z: 40), "over the bar, which is far lower than the sieve's top")
        XCTAssertLessThan(F.goalHeight, 2 * F.goalHalfWidth, "wider than it is tall")
    }

    // MARK: Possession, passing and tackling

    func testLooseBallIsPickedUpByTheNearestAndControlFollows() throws {
        var s = playing()
        clearBoard(&s, ball: Vec2(0, 0))
        s.figures[1].position = Vec2(-20, 0)   // p0's computer-run teammate is right there
        try tick(&s)
        XCTAssertEqual(s.ball.owner, 1)
        XCTAssertEqual(s.controllers[0].figure, 1, "the player takes over the figurine with the ball")
    }

    func testPassGoesToTheTeammateYouFaceAndControlFollows() throws {
        var s = playing()
        clearBoard(&s, ball: .zero)
        s.figures[0] = F.Figure(position: Vec2(-26, 0), facing: 0)
        s.figures[1] = F.Figure(position: Vec2(120, 60), facing: 0)
        s.ball.owner = 0
        s.controllers[0].figure = 0
        try tick(&s)
        try send(&s, .pass, as: id(0))
        XCTAssertNil(s.ball.owner)
        XCTAssertEqual(s.controllers[0].figure, 1)
        XCTAssertGreaterThan(s.ball.velocity.normalized.dot((s.figures[1].position - s.ball.position).normalized), 0.95)
        for _ in 0..<40 where s.ball.owner == nil { try tick(&s) }
        XCTAssertEqual(s.ball.owner, 1)
    }

    func testPassWithoutTheBallOrBeforePlayIsIgnored() throws {
        var s = playing()
        clearBoard(&s, ball: .zero)
        let before = s
        try send(&s, .pass, as: id(1))
        try send(&s, .shootStart, as: id(1))
        XCTAssertEqual(s, before)
    }

    func testTackleWinsTheBallAndTheCarrierStumbles() throws {
        var s = playing()
        clearBoard(&s, ball: .zero)
        s.figures[0] = F.Figure(position: Vec2(0, 0), facing: 0)
        s.ball.owner = 0
        s.controllers[0].figure = 0
        s.figures[2] = F.Figure(position: Vec2(60, 0), facing: .pi)   // p1 faces the carrier
        s.controllers[1].figure = 2
        try tick(&s)
        try send(&s, .tackle, as: id(1))
        var won = false
        for _ in 0..<12 {
            try tick(&s)
            if s.ball.owner != 0 { won = true; break }
        }
        XCTAssertTrue(won)
        XCTAssertGreaterThan(s.figures[0].stun, 0)
        for _ in 0..<20 where s.ball.owner != 2 { try tick(&s) }
        XCTAssertEqual(s.ball.owner, 2, "the ball pops forward and the tackler collects it")
        XCTAssertEqual(s.figures[2].stun, 0, "a won tackle doesn't make you dizzy")
    }

    func testWhiffedTackleMakesYouDizzy() throws {
        var s = playing()
        clearBoard(&s, ball: Vec2(-200, 0))
        s.figures[2] = F.Figure(position: Vec2(100, 0), facing: 0)
        s.controllers[1].figure = 2
        try send(&s, .tackle, as: id(1))
        XCTAssertGreaterThan(s.figures[2].lunge, 0)
        try tick(&s, 8)
        XCTAssertEqual(s.figures[2].lunge, 0)
        XCTAssertGreaterThan(s.figures[2].stun, 0)
        // Dizzy: the stick does nothing and another tackle is ignored.
        try send(&s, .input(x: 1, y: 0, seq: 1), as: id(1))
        try send(&s, .tackle, as: id(1))
        XCTAssertEqual(s.figures[2].lunge, 0)
        let at = s.figures[2].position
        try tick(&s, 5)
        XCTAssertLessThan(s.figures[2].position.distance(to: at), 6)
        try tick(&s, 20)
        XCTAssertEqual(s.figures[2].stun, 0)
    }

    func testSwitchTakesOverTheComputerTeammate() throws {
        var s = playing()
        clearBoard(&s, ball: Vec2(200, 0))
        s.controllers[0].figure = 0
        try send(&s, .switchPlayer, as: id(0))
        XCTAssertEqual(s.controllers[0].figure, 1)
        XCTAssertEqual(F.publicView(s).figure(controlledBy: id(0)), 1)
        // With the ball the switch is quietly ignored.
        s.ball.owner = 1
        try send(&s, .switchPlayer, as: id(0))
        XCTAssertEqual(s.controllers[0].figure, 1)
    }

    // MARK: Shooting and slow motion

    func testShotSlowsEveryoneThenFiresAndScores() throws {
        var s = playing()
        clearBoard(&s, ball: .zero)
        s.figures[0] = F.Figure(position: Vec2(150, 0), facing: 0)
        s.ball.owner = 0
        s.controllers[0].figure = 0
        try tick(&s)
        try send(&s, .shootStart, as: id(0))
        XCTAssertEqual(s.aim?.slowmo, true)
        try send(&s, .aim(u: 0, v: -0.3), as: id(0))
        try tick(&s, 5)
        XCTAssertEqual(s.timeScale, F.slowScale, accuracy: 0.001, "everyone is in slow motion")
        XCTAssertEqual(F.publicView(s).timeScale, F.slowScale)
        XCTAssertEqual(F.publicView(s).aim?.figure, 0)
        try tick(&s, 15)
        try send(&s, .shoot(u: 0, v: -0.3), as: id(0))
        XCTAssertNil(s.aim)
        XCTAssertNil(s.ball.owner)
        XCTAssertTrue(s.ball.isShot)
        XCTAssertGreaterThan(s.ball.velocity.length, F.shotBaseSpeed + F.shotPowerSpeed * 0.9)
        for _ in 0..<40 where s.phase == .play { try tick(&s) }
        XCTAssertEqual(s.scores, [1, 0])
        XCTAssertEqual(s.controllers[0].goals, 1)
    }

    func testSlowMotionLastsOneSecondAndHasACooldown() throws {
        var s = playing()
        clearBoard(&s, ball: .zero)
        s.figures[0] = F.Figure(position: Vec2(-100, 0), facing: 0)
        s.ball.owner = 0
        s.controllers[0].figure = 0
        try tick(&s)
        try send(&s, .shootStart, as: id(0))
        try tick(&s, F.slowSteps)
        XCTAssertEqual(s.aim?.slowmo, false, "the moment ends after a second even while still holding")
        try tick(&s, 8)
        XCTAssertEqual(s.timeScale, 1, accuracy: 0.001)
        try tick(&s, F.maxHoldSteps)
        XCTAssertNil(s.aim, "the shot goes by itself after the longest hold")
        XCTAssertNil(s.ball.owner)
        s.phase = .play   // (in case that shot went in)

        // Ball back at my feet straight away: Shoot works, but without slow motion (cooldown).
        s.ball = F.Ball()
        s.ball.owner = 0
        s.figures[0].position = Vec2(-100, 0)
        try tick(&s)
        try send(&s, .shootStart, as: id(0))
        XCTAssertEqual(s.aim?.slowmo, false)
        XCTAssertGreaterThan(F.privateView(s, for: id(0)).slowCooldown, 0)
        try send(&s, .shoot(u: 0, v: 0), as: id(0))

        // After the cooldown it is available again.
        try tick(&s, F.slowCooldownSteps)
        s.phase = .play   // (whatever that shot did)
        s.controllers[0].figure = 0
        s.ball = F.Ball()
        s.ball.owner = 0
        s.figures[0] = F.Figure(position: Vec2(-100, 0), facing: 0)
        try tick(&s)
        XCTAssertEqual(F.privateView(s, for: id(0)).slowCooldown, 0)
        try send(&s, .shootStart, as: id(0))
        XCTAssertEqual(s.aim?.slowmo, true)
    }

    func testNobodyCanChainSlowMotionRightAfterAnother() throws {
        var s = playing(4)
        clearBoard(&s, ball: .zero)
        s.figures[0] = F.Figure(position: Vec2(-100, 0), facing: 0)
        s.ball.owner = 0
        try tick(&s)
        try send(&s, .shootStart, as: id(0))
        try send(&s, .shoot(u: 0, v: 0), as: id(0))
        // A teammate (p2, figurine 1) gets it at once: the gap after a moment blocks a new one.
        s.ball = F.Ball()
        s.ball.owner = 1
        try send(&s, .shootStart, as: id(2))
        XCTAssertEqual(s.aim?.slowmo, false)
    }

    func testBeingTackledWhileChargingCancelsTheShot() throws {
        var s = playing()
        clearBoard(&s, ball: .zero)
        s.figures[0] = F.Figure(position: Vec2(0, 0), facing: 0)
        s.ball.owner = 0
        s.controllers[0].figure = 0
        s.figures[2] = F.Figure(position: Vec2(45, 0), facing: .pi)
        s.controllers[1].figure = 2
        try tick(&s)
        try send(&s, .shootStart, as: id(0))
        try send(&s, .tackle, as: id(1))
        for _ in 0..<30 where s.aim != nil { try tick(&s) }
        XCTAssertNil(s.aim)
        XCTAssertEqual(s.timeScale, 1, accuracy: 0.3)
        XCTAssertNotEqual(s.ball.owner, 0)
        // A late release is quietly ignored.
        let before = s
        try send(&s, .shoot(u: 0, v: 0), as: id(0))
        XCTAssertEqual(s, before)
    }

    func testFacingAwayMakesShotsWilder() {
        func spread(facing: Double) -> Double {
            var total = 0.0
            for seed in 1...30 as ClosedRange<UInt64> {
                var s = playing(seed: seed)
                clearBoard(&s, ball: .zero)
                s.figures[0] = F.Figure(position: Vec2(100, 0), facing: facing)
                s.ball.owner = 0
                s.ball.position = Vec2(126, 0)
                FootballSimulation.shoot(&s, figure: 0, u: 0, v: 0, power: 0.6, startFacing: facing, kicker: id(0))
                total += abs(s.ball.velocity.normalized.y)
            }
            return total
        }
        XCTAssertGreaterThan(spread(facing: .pi / 2), spread(facing: 0) * 3)
    }

    // MARK: Clock

    func testLevelAtTimeGoesToGoldenGoalThenADraw() throws {
        var s = playing()
        clearBoard(&s, ball: .zero)
        s.played = F.matchSeconds - 0.01
        let effects = try tick(&s)
        XCTAssertTrue(s.overtime)
        XCTAssertTrue(effects.contains(.announce("Level. Next goal wins")))
        XCTAssertEqual(s.phase, .play)
        s.played = F.matchSeconds + F.overtimeSeconds - 0.01
        try tick(&s)
        XCTAssertEqual(s.phase, .fullTime)
        try tick(&s, F.fullTimeSteps)
        let result = try XCTUnwrap(F.result(s))
        XCTAssertEqual(result.standings.map(\.rank), [1, 1])
        XCTAssertEqual(result.headline, "A 0-0 draw")
    }

    func testGoldenGoalWinsAtOnce() throws {
        var s = playing()
        s.overtime = true
        s.played = F.matchSeconds + 5
        clearBoard(&s, ball: Vec2(-200, 0), velocity: Vec2(-450, 0))
        s.ball.lastKickTeam = 1
        s.ball.lastKicker = id(1)
        for _ in 0..<30 where s.phase == .play { try tick(&s) }
        XCTAssertTrue(s.decided)
        try tick(&s, F.goalCardSteps)
        let result = try XCTUnwrap(F.result(s))
        XCTAssertEqual(result.standings.first?.playerID, id(1))
        XCTAssertEqual(result.standings.first?.rank, 1)
        XCTAssertEqual(result.standings.last?.rank, 2)
        XCTAssertEqual(result.headline, "Team Mustard wins 1-0")
    }

    func testFirstToFiveWins() throws {
        var s = playing()
        s.scores = [F.goalsToWin - 1, 2]
        clearBoard(&s, ball: Vec2(200, 0), velocity: Vec2(450, 0))
        s.ball.lastKickTeam = 0
        for _ in 0..<30 where s.phase == .play { try tick(&s) }
        XCTAssertEqual(F.publicView(s).decided, true)
        try tick(&s, F.goalCardSteps)
        XCTAssertEqual(s.phase, .finished)
        XCTAssertEqual(F.result(s)?.standings.first?.playerID, id(0))
        XCTAssertThrowsError(try send(&s, .pass, as: id(0)))
    }

    // MARK: Illegal actions

    func testIllegalActions() throws {
        var s = playing(3)
        XCTAssertThrowsError(try send(&s, .pass, as: PlayerID("stranger"))) { e in
            XCTAssertEqual((e as? GameError)?.message, "You're not playing in this match")
        }
        XCTAssertThrowsError(try send(&s, .input(x: .nan, y: 0, seq: 1), as: id(0)))
        XCTAssertThrowsError(try send(&s, .input(x: 0, y: 0, seq: -1), as: id(0)))
        XCTAssertThrowsError(try send(&s, .aim(u: .infinity, v: 0), as: id(0)))
        XCTAssertThrowsError(try send(&s, .shoot(u: 0, v: .nan), as: id(0)))
        // p0 and p2 are both Mint: neither can take the other's figurine.
        XCTAssertThrowsError(try send(&s, .switchPlayer, as: id(2))) { e in
            XCTAssertEqual((e as? GameError)?.message, "Your teammate is playing that one")
        }
        // A player who left can't act.
        _ = try F.reduce(&s, .playerLeft(id(1)))
        XCTAssertThrowsError(try send(&s, .tackle, as: id(1)))
    }

    func testHugeAndStaleInputsAreTamed() throws {
        var s = playing()
        try send(&s, .input(x: 1e308, y: 1e308, seq: 10), as: id(0))
        XCTAssertLessThanOrEqual(s.controllers[0].stick.length, 1.000001)
        try send(&s, .input(x: -1, y: 0, seq: 9), as: id(0))   // a late copy
        XCTAssertGreaterThan(s.controllers[0].stick.x, 0)
        try send(&s, .aim(u: 50, v: -50), as: id(0))           // not charging: ignored
        XCTAssertNil(s.aim)
    }

    // MARK: Departures

    func testComputerTakesOverWhenAPlayerLeaves() throws {
        var s = playing(2)
        let effects = try F.reduce(&s, .playerLeft(id(1)))
        XCTAssertEqual(effects, [.announce("Player 1 left. The computer takes over.")])
        XCTAssertNil(F.publicView(s).figure(controlledBy: id(1)))
        XCTAssertEqual(s.phase, .play, "the match goes on")
        try tick(&s, 60)
        XCTAssertGreaterThan(s.figures[2].position.distance(to: Vec2(95, 0)), 5, "the computer moves it")
        // Then everyone leaves.
        _ = try F.reduce(&s, .playerLeft(id(0)))
        let result = try XCTUnwrap(F.result(s))
        XCTAssertEqual(result.headline, "Everyone left the board")
        XCTAssertEqual(result.standings.count, 2)
        XCTAssertTrue(result.standings.allSatisfy { $0.detail == "Left the game" })
        XCTAssertEqual(try F.reduce(&s, .playerLeft(id(0))), [])
    }

    func testLeavingWhileChargingEndsSlowMotion() throws {
        var s = playing()
        clearBoard(&s, ball: .zero)
        s.ball.owner = 0
        s.controllers[0].figure = 0
        try send(&s, .shootStart, as: id(0))
        XCTAssertNotNil(s.aim)
        _ = try F.reduce(&s, .playerLeft(id(0)))
        XCTAssertNil(s.aim)
        try tick(&s, 6)
        XCTAssertEqual(s.timeScale, 1, accuracy: 0.001)
        // The leaver ranks last in the result.
        s.phase = .finished
        let result = try XCTUnwrap(F.result(s))
        XCTAssertEqual(result.standings.last?.playerID, id(0))
        XCTAssertEqual(result.standings.last?.detail, "Left the game")
    }

    // MARK: Wire format

    func testCodableRoundTripMidMatch() throws {
        var sim = GameSimulator<Football>(playerCount: 4, seed: 5)
        for i in 0..<(F.firstCountdownSteps + 40) {
            try sim.send(.input(x: i % 2 == 0 ? 1 : -0.5, y: 0.3, seq: i + 1), as: sim[0])
            try sim.tick(F.dt)
        }
        try sim.send(.tackle, as: sim[1])
        try sim.tick(F.dt)
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
        let pub = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(F.PublicView.self, from: GameCoding.encode(pub)), pub)
        let priv = sim.privateView(for: sim[0])
        XCTAssertEqual(try GameCoding.decode(F.PrivateView.self, from: GameCoding.encode(priv)), priv)
        for action: F.Action in [.input(x: 0.5, y: -0.25, seq: 3),
                                 .input(x: 0, y: 1, seq: 4, buttons: F.Buttons(pass: 2, tackle: 1, swap: 0, shots: 3,
                                                                              held: true, u: 0.2, v: -0.3)),
                                 .pass, .tackle, .switchPlayer, .shootStart,
                                 .aim(u: 0.2, v: -0.4), .shoot(u: -1, v: 0.5)] {
            XCTAssertEqual(try GameCoding.decode(F.Action.self, from: GameCoding.encode(action)), action)
        }
    }

    func testSnapshotIsSmall() throws {
        let long = (0..<4).map { _ in PlayerInfo(id: PlayerID("Somebody With A Long Name#\(UUID().uuidString)"), name: "x") }
        var s = F.initialState(players: long, seed: 1)
        s.phase = .play
        for f in 0..<4 {
            s.figures[f].position = Vec2(123.456 + Double(f), -98.765)
            s.figures[f].velocity = Vec2(201.234, -187.654)
            s.figures[f].stun = 0.2
        }
        s.ball.owner = nil
        s.ball.position = Vec2(-211.11, 133.33)
        s.ball.velocity = Vec2(512.3, -300.1)
        s.ball.z = 33.3
        s.ball.vz = 211.1
        s.aim = F.Aim(figure: 0, player: long[0].id, hold: 10, u: 0.333, v: -0.25, slowmo: true, startFacing: 0)
        s.timeScale = 0.3
        s.overtime = true
        let size = try GameCoding.encode(F.publicView(s)).count
        XCTAssertLessThan(size, 1000, "snapshot is \(size) bytes")
    }

    // MARK: Determinism

    func testSameSeedAndInputsGiveTheSameMatch() throws {
        func run() throws -> F.State {
            var sim = GameSimulator<Football>(playerCount: 2, seed: 11)
            for i in 0..<600 {
                let angle = Double(i) * 0.05
                try sim.send(.input(x: cos(angle), y: sin(angle), seq: i + 1), as: sim[i % 2])
                if i % 50 == 0 { try sim.send(.tackle, as: sim[1]) }
                if i % 70 == 0 { try sim.send(.pass, as: sim[0]) }
                try sim.tick(F.dt)
            }
            return sim.state
        }
        XCTAssertEqual(try run(), try run())
    }
}
