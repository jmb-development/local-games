import XCTest
import GameCore
import RealtimeKit
@testable import Football

/// Computer players, the computer-run helpers, and the phone-side helpers (prediction, interpolation, aim pad).
final class FootballBotTests: XCTestCase {
    typealias F = Football

    @MainActor
    func testBotsPlayAFullMatchToAResult() async throws {
        let arena = BotArena<Football>(skills: [.medium, .hard, .easy, .medium], seed: 3)
        let result = try XCTUnwrap(arena.run(timeLimit: 400))
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        XCTAssertEqual(result.standings.count, 4)
        let s = arena.state
        XCTAssertGreaterThan(s.scores[0] + s.scores[1], 0, "somebody scores")
        for p in arena.ids { XCTAssertGreaterThan(arena.acceptedActions[p] ?? 0, 50) }
    }

    @MainActor
    func testHardBotsOutscoreEasyBots() async throws {
        var hard = 0, easy = 0
        for seed in 1...4 as ClosedRange<UInt64> {
            let hardFirst = seed % 2 == 0
            let arena = BotArena<Football>(skills: hardFirst ? [.hard, .easy] : [.easy, .hard], seed: seed)
            _ = try XCTUnwrap(arena.run(timeLimit: 400))
            XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
            let s = arena.state
            hard += s.scores[hardFirst ? 0 : 1]
            easy += s.scores[hardFirst ? 1 : 0]
        }
        XCTAssertGreaterThan(hard, easy, "hard \(hard) vs easy \(easy)")
    }

    @MainActor
    func testBotKeepsPlayingAfterTheOtherPlayerLeaves() async throws {
        let arena = BotArena<Football>(skills: [.medium, .medium], seed: 9)
        arena.advance(by: 8)
        arena.playerLeft(arena.ids[1])
        XCTAssertNil(arena.result, "the computer takes over the leaver's figurine")
        let result = try XCTUnwrap(arena.run(timeLimit: 400))
        XCTAssertEqual(result.standings.last?.playerID, arena.ids[1])
        XCTAssertTrue(arena.rejections.isEmpty)
    }

    @MainActor
    func testSameSeedGivesTheSameBotMatch() async throws {
        func run() -> F.State {
            let arena = BotArena<Football>(skills: [.medium, .hard], seed: 21)
            arena.advance(by: 20)
            return arena.state
        }
        XCTAssertEqual(run(), run())
    }

    func testBrainShootsWhenCloseAndFacingTheMug() {
        var s = F.initialState(players: [PlayerInfo(id: PlayerID("a"), name: "A")], seed: 1)
        s.figures[0] = F.Figure(position: Vec2(180, 10), facing: 0)
        s.figures[2] = F.Figure(position: Vec2(-200, 0), facing: 0)
        s.figures[3] = F.Figure(position: Vec2(-220, 50), facing: 0)
        s.ball.owner = 0
        var rng = GameRNG(seed: 1)
        let intent = FootballBrain.think(FootballBrain.Pitch(state: s), me: 0, skill: 1, rng: &rng)
        XCTAssertNotNil(intent.shot)
    }

    func testBrainTacklesACloseCarrierItFaces() {
        var s = F.initialState(players: [PlayerInfo(id: PlayerID("a"), name: "A")], seed: 1)
        s.figures[2] = F.Figure(position: Vec2(0, 0), facing: 0)
        s.ball.owner = 2
        s.figures[0] = F.Figure(position: Vec2(40, 0), facing: .pi)
        s.figures[1] = F.Figure(position: Vec2(-250, 0), facing: 0)
        s.carried = 1   // past the fresh-carrier grace
        var tackled = 0
        for seed in 1...20 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed)
            if FootballBrain.think(FootballBrain.Pitch(state: s), me: 0, skill: 1, rng: &rng).tackle { tackled += 1 }
        }
        XCTAssertGreaterThan(tackled, 10)
    }

    // MARK: Phone helpers

    func testStickResponse() {
        XCTAssertEqual(FootballStick.response(0.05), 0)
        XCTAssertEqual(FootballStick.response(1), 1, accuracy: 1e-9)
        XCTAssertEqual(FootballStick.response(2), 1, accuracy: 1e-9)
        XCTAssertGreaterThan(FootballStick.response(0.15), 0)
        let v = FootballStick.vector(origin: .zero, touch: Vec2(72, 0))
        XCTAssertEqual(v.x, 1, accuracy: 1e-9)
        XCTAssertEqual(FootballStick.followedOrigin(origin: .zero, touch: Vec2(100, 0)), Vec2(28, 0))
    }

    func testAimPad() {
        let rest = FootballAimPad.aim(translation: .zero)
        XCTAssertTrue(FootballAimPad.isOnTarget(u: rest.u, v: rest.v))
        let up = FootballAimPad.aim(translation: Vec2(0, -80))
        XCTAssertEqual(up.v, rest.v + 1, accuracy: 1e-9)
        XCTAssertFalse(FootballAimPad.isOnTarget(u: 1.2, v: 0))
        XCTAssertTrue(FootballAimPad.isOnTarget(u: 0, v: -1.4), "a low aim skims along the board and still goes in")
        XCTAssertFalse(FootballAimPad.isOnTarget(u: 0, v: 1.1), "over the bar")
        let far = FootballAimPad.aim(translation: Vec2(10_000, 10_000))
        XCTAssertEqual(far.u, F.maxAim)
        XCTAssertEqual(far.v, -F.maxAim)
    }

    func testAimTargetMatchesTheMouth() {
        // The pad's on-target area is exactly what goes in (without wildness).
        for team in 0...1 {
            for (u, v) in [(0.0, 0.0), (0.5, -0.5), (-0.9, 0.2), (0.3, 0.9)] {
                let t = FootballSimulation.shotTarget(team: team, u: u, v: v)
                XCTAssertEqual(abs(t.point.x), F.halfLength)
                XCTAssertEqual(FootballPhysics.inMouth(y: t.point.y, z: t.z), FootballAimPad.isOnTarget(u: u, v: v))
            }
        }
        // The shooter's right: +y attacking +x, -y attacking -x.
        XCTAssertGreaterThan(FootballSimulation.shotTarget(team: 0, u: 0.5, v: 0).point.y, 0)
        XCTAssertLessThan(FootballSimulation.shotTarget(team: 1, u: 0.5, v: 0).point.y, 0)
    }

    func testInputSenderHeartbeatAndChanges() {
        var sender = FootballInputSender()
        XCTAssertNotNil(sender.action(stick: Vec2(0.5, 0), at: 0))
        XCTAssertNil(sender.action(stick: Vec2(0.5, 0), at: 0.05))
        XCTAssertNotNil(sender.action(stick: Vec2(0.5, 0), at: 0.11))
        XCTAssertNotNil(sender.action(stick: Vec2(0.7, 0), at: 0.12))
        XCTAssertEqual(sender.seq, 3)
        XCTAssertEqual(FootballInputSender.wireStick(Vec2(.nan, 1)), .zero)
    }

    func testPredictionRunsAheadOfTheSnapshot() throws {
        var sim = GameSimulator<Football>(playerCount: 2, seed: 4)
        for _ in 0..<(F.firstCountdownSteps + 1) { try sim.tick(F.dt) }
        let client = FootballClient(me: sim[0])
        var t = 0.0
        if let a = client.input(stick: Vec2(1, 0), at: t) { try sim.send(a, as: sim[0]) }
        for _ in 0..<15 {
            t += F.dt
            try sim.tick(F.dt)
            if let a = client.input(stick: Vec2(1, 0), at: t) { try sim.send(a, as: sim[0]) }
            client.receive(sim.publicView(), sim.privateView(for: sim[0]), at: t)
        }
        let frame = try XCTUnwrap(client.frame(at: t))
        let f = try XCTUnwrap(frame.mine)
        XCTAssertGreaterThanOrEqual(frame.view.figures[f].x, frame.latest.figures[f].x - 0.5,
                                    "my figurine is drawn at or ahead of the last snapshot")
        if frame.view.ball.owner == f {
            XCTAssertGreaterThan(frame.view.ball.x, frame.view.figures[f].x, "the ball sits at my feet")
        }
    }

    func testInterpolationBlendsButDoesNotSlideAcrossKickoffs() throws {
        let sim = GameSimulator<Football>(playerCount: 2, seed: 4)
        let a = sim.publicView()
        var b = a
        b.figures[0].x += 10
        b.figures[1].x += 500
        let mid = FootballInterpolation.interpolate(a, b, 0.5)
        XCTAssertEqual(mid.figures[0].x, a.figures[0].x + 5, accuracy: 1e-9)
        XCTAssertEqual(mid.figures[1].x, b.figures[1].x)
    }
}
