import XCTest
import GameCore
@testable import Baseball

/// Practice (`SpoonBallPractice`): the scripted balls go where their names say, and a request sets the situation up
/// on the host's next tick and puts the scripted ball in play whatever the batter does.
final class SpoonBallPracticeTests: XCTestCase {
    typealias B = Baseball
    typealias Ball = SpoonBallPractice.Ball

    /// Each scripted ball with real flight, bases empty: who gets a chance at it (or what it is when nobody can).
    func testScriptedBallsGoWhereTheirNamesSay() throws {
        // Fielders: 0 P, 1 C, 2 1B, 3 2B, 4 SS, 5 3B, 6 LF, 7 CF, 8 RF.
        let chances: [Ball: (fielder: Int, air: Bool)] = [
            .grounderShort: (4, false), .grounderSecond: (3, false), .grounderThird: (5, false),
            .grounderFirst: (2, false), .comebacker: (0, false), .bunt: (1, false),
            .lineLeft: (6, true), .lineCentre: (7, true), .lineRight: (8, true),
            .deepFly: (7, true), .popUp: (4, true),
        ]
        for ball in Ball.scripted {
            let launch = try XCTUnwrap(ball.launch)
            let flight = B.ballFlight(launch)
            XCTAssertFalse(flight.isFoul, "\(ball)")
            var batted = B.BattedBall(speed: launch.speed, launch: launch.launch, spray: launch.spray, isFoul: false)
            batted.real = true
            var rng = GameRNG(seed: 1)
            let play = B.flightPlay(batted, bases: 0, outs: 0, difficulty: .easy, rng: &rng)
            if let expected = chances[ball] {
                let chance = try XCTUnwrap(play.contest?.chance, "\(ball): \(play.auto.kind)")
                XCTAssertEqual(chance.fielder, expected.fielder, "\(ball)")
                XCTAssertEqual(chance.hang > 0, expected.air, "\(ball)")
            } else if ball == .homeRun {
                XCTAssertEqual(play.auto.kind, .homeRun)
            } else {
                // The gaps: extra bases, nobody near.
                XCTAssertNil(play.contest, "\(ball)")
                XCTAssertTrue([.double, .triple].contains(play.auto.kind), "\(ball): \(play.auto.kind)")
            }
        }
        XCTAssertNil(Ball.live.launch)
        XCTAssertNil(Ball.random.launch)
    }

    private func soloMatch() -> (state: B.State, me: PlayerID, bot: PlayerID) {
        var players = [PlayerInfo].sample(2)
        players[1].isBot = true
        let state = B.initialState(players: players, seed: 11, chase: true, running: true, flight: true)
        return (state, players[0].id, players[1].id)
    }

    private func tick(_ state: inout B.State, _ count: Int = 1) throws {
        for _ in 0..<count { _ = try B.reduce(&state, .tick(elapsed: B.dt)) }
    }

    /// Batting: the situation is set on the next tick, and the scripted ball is put in play even on a pitch let go.
    func testBattingSetsTheSituationAndPutsTheScriptedBallInPlay() throws {
        var (state, me, bot) = soloMatch()
        let setup = SpoonBallPractice(role: .bat, ball: .grounderShort, outs: 1, runners: 0b101, balls: 2, strikes: 1)
        SpoonBallPractice.request(setup, for: me)
        try tick(&state)
        XCTAssertEqual(state.teams[state.half], [me])
        XCTAssertEqual(state.batter, me)
        XCTAssertEqual(state.pitcher, bot)
        XCTAssertEqual(state.outs, 1)
        XCTAssertEqual(state.bases, 0b101)
        XCTAssertEqual(state.balls, 2)
        XCTAssertEqual(state.strikes, 1)
        XCTAssertEqual(state.phase, .aim)
        XCTAssertNotNil(state.practiceBall)
        XCTAssertNil(SpoonBallPractice.takeRequest(), "taken once")

        // The computer pitches; the batter lets it go: it is hit anyway, to short.
        _ = try B.reduce(&state, .action(.pitch(.init(kind: .simmer, x: 1.5, y: 1.5, accuracy: 1)), from: bot))
        XCTAssertEqual(state.phase, .pitch)
        var steps = 0
        while state.phase == .pitch, steps < 400 { try tick(&state); steps += 1 }
        XCTAssertEqual(state.phase, .play)
        XCTAssertEqual(state.call, .inPlay)
        XCTAssertEqual(state.chance?.fielder, 4)
        XCTAssertNil(state.practiceBall, "used once")
        XCTAssertNotNil(state.run, "the runners run")
    }

    /// Fielding a scripted ball: the pitch is thrown for me at once and the computer's at-bat ends up in play.
    func testFieldingThrowsThePitchAndThePlayComesToMe() throws {
        var (state, me, bot) = soloMatch()
        SpoonBallPractice.request(SpoonBallPractice(role: .field, ball: .deepFly, outs: 2, runners: 0b001), for: me)
        try tick(&state)
        XCTAssertEqual(state.pitcher, me)
        XCTAssertEqual(state.batter, bot)
        XCTAssertEqual(state.fieldBy, me)
        XCTAssertEqual(state.phase, .pitch)
        var steps = 0
        while state.phase == .pitch, steps < 400 { try tick(&state); steps += 1 }
        XCTAssertEqual(state.chance?.fielder, 7)
        XCTAssertEqual(state.chance?.by, me)
    }

    /// Again: the same request mid-play puts everything back as it was set up.
    func testAgainResetsMidPlay() throws {
        var (state, me, _) = soloMatch()
        let setup = SpoonBallPractice(role: .field, ball: .grounderThird, outs: 0, runners: 0b011)
        SpoonBallPractice.request(setup, for: me)
        try tick(&state)
        var steps = 0
        while state.phase != .play, steps < 400 { try tick(&state); steps += 1 }
        try tick(&state, 20)
        XCTAssertNotNil(state.run)
        let pitchBefore = state.pitchNumber
        SpoonBallPractice.request(setup, for: me)
        try tick(&state)
        XCTAssertNil(state.run)
        XCTAssertNil(state.chance)
        XCTAssertEqual(state.bases, 0b011)
        XCTAssertEqual(state.outs, 0)
        XCTAssertEqual(state.phase, .pitch, "thrown again at once")
        XCTAssertGreaterThan(state.pitchNumber, pitchBefore)
    }

    /// A live pitch sets the situation only: the swing decides, nothing is scripted.
    func testLivePitchScriptsNothing() throws {
        var (state, me, _) = soloMatch()
        SpoonBallPractice.request(SpoonBallPractice(role: .bat, ball: .live, strikes: 2), for: me)
        try tick(&state)
        XCTAssertNil(state.practiceBall)
        XCTAssertEqual(state.strikes, 2)
        XCTAssertEqual(state.phase, .aim)
    }

    /// Words for the setup (shown on the practice panel and written in the recording).
    func testSummary() {
        let setup = SpoonBallPractice(role: .field, ball: .popUp, outs: 1, runners: 0b111, balls: 3, strikes: 2)
        XCTAssertEqual(setup.summary, "1 out, bases loaded, 3-2: Pop-up (field)")
        XCTAssertEqual(SpoonBallPractice.runnerWords(0b101), "runners on first and third")
        XCTAssertEqual(SpoonBallPractice(outs: 9, balls: 9, strikes: 9).outs, 2, "clamped")
    }
}
