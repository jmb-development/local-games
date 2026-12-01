import XCTest
import GameCore
import RealtimeKit
@testable import Football

/// The Learn match (`GameSetting.isLesson`): calm until a computer player moves (the other figurines stand still,
/// the clock stands, no goal decides it), the learner kicks off, and an ordinary match is untouched.
final class FootballLessonTests: XCTestCase {
    typealias F = Football

    /// The learner and one computer player, the way a Learn session seats them (the person first).
    let players = [PlayerInfo(id: PlayerID("me"), name: "Me"),
                   PlayerInfo(id: PlayerID("cpu"), name: "Pip", isBot: true)]
    var me: PlayerID { players[0].id }
    var cpu: PlayerID { players[1].id }

    func lesson(seed: UInt64 = 1) -> F.State {
        F.initialState(players: players, seed: seed, settings: GameSetting.withLesson([:]))
    }

    func tick(_ s: inout F.State, _ steps: Int = 1) throws {
        for _ in 0..<steps { _ = try F.reduce(&s, .tick(elapsed: F.dt)) }
    }

    func team(of player: PlayerID, in s: F.State) -> Int? {
        s.controllers.first { $0.id == player }?.team
    }

    func testOnlyALessonStartsCalm() {
        XCTAssertNotNil(lesson().lessonComputers)
        XCTAssertNil(F.initialState(players: players, seed: 1, settings: [:]).lessonComputers)
        XCTAssertNil(F.initialState(players: players, seed: 1).lessonComputers)
        // With no computer to wait for there is nothing to be calm for.
        let people = [PlayerInfo(id: PlayerID("a"), name: "A"), PlayerInfo(id: PlayerID("b"), name: "B")]
        XCTAssertNil(F.initialState(players: people, seed: 1, settings: GameSetting.withLesson([:])).lessonComputers)
    }

    func testTheLearnerKicksOffWhateverTheSeed() throws {
        for seed in UInt64(1)...12 {
            let s = lesson(seed: seed)
            let owner = try XCTUnwrap(s.ball.owner)
            XCTAssertEqual(F.team(ofFigure: owner), team(of: me, in: s), "seed \(seed)")
            XCTAssertEqual(s.controllers.first { $0.id == me }?.figure, owner, "seed \(seed): the learner has it")
        }
    }

    func testWhileCalmTheOthersStandAndTheClockStands() throws {
        var s = lesson()
        try tick(&s, F.firstCountdownSteps + 1)
        XCTAssertEqual(s.phase, .play)
        let start = s.figures.map(\.position)
        let mine = try XCTUnwrap(s.controllers.first { $0.id == me }?.figure)
        try tick(&s, 150)
        for f in 0..<4 where f != mine {
            XCTAssertEqual(s.figures[f].position.distance(to: start[f]), 0, accuracy: 0.5, "figurine \(f) moved")
        }
        XCTAssertEqual(s.played, 0)
        XCTAssertEqual(F.publicView(s).timeLeft, F.matchSeconds)
    }

    func testAGoalWhileCalmNeverDecidesTheMatch() throws {
        var s = lesson()
        try tick(&s, F.firstCountdownSteps + 1)
        let mine = try XCTUnwrap(team(of: me, in: s))
        s.scores[mine] = F.goalsToWin - 1
        // The tomato rolling into the goal the learner attacks.
        let sign = F.attackSign(team: mine)
        s.ball = F.Ball()
        s.ball.position = Vec2(sign * (F.halfLength - 40), 0)
        s.ball.velocity = Vec2(sign * 450, 0)
        s.ball.lastKickTeam = mine
        for _ in 0..<30 where s.phase == .play { try tick(&s) }
        XCTAssertEqual(s.phase, .goal)
        XCTAssertEqual(s.scores[mine], F.goalsToWin)
        XCTAssertFalse(s.decided)
        try tick(&s, F.goalCardSteps)
        XCTAssertNotEqual(s.phase, .finished)
    }

    func testTheCalmEndsWhenAComputerMoves() throws {
        var s = lesson()
        try tick(&s, F.firstCountdownSteps + 1)
        // The learner's own input changes nothing.
        _ = try F.reduce(&s, .action(.input(x: 1, y: 0, seq: 1), from: me))
        XCTAssertNotNil(s.lessonComputers)
        // The computer's first input (it is let go at the lesson's Tackle step) ends it.
        _ = try F.reduce(&s, .action(.input(x: 0, y: 0, seq: 1), from: cpu))
        XCTAssertNil(s.lessonComputers)
        try tick(&s, 30)
        XCTAssertGreaterThan(s.played, 0, "the clock runs again")
    }

    func testAnOrdinaryMatchWithAComputerIsUnchanged() throws {
        // The same seed with and without the settings call: identical play.
        var a = F.initialState(players: players, seed: 9)
        var b = F.initialState(players: players, seed: 9, settings: [:])
        XCTAssertEqual(a, b)
        try tick(&a, F.firstCountdownSteps + 60)
        try tick(&b, F.firstCountdownSteps + 60)
        XCTAssertEqual(a, b)
        XCTAssertGreaterThan(a.played, 0)
    }

    func testTheLessonStateRoundTrips() throws {
        let s = lesson()
        XCTAssertEqual(try GameCoding.decode(F.State.self, from: GameCoding.encode(s)), s)
    }

    func testTheAimPadClearsTheCoachCardOnlyInALesson() {
        for height in [320.0, 375, 393, 430, 820] {
            let usual = FootballAimPadPlace(height: height, clearance: 64, isLesson: false)
            let lesson = FootballAimPadPlace(height: height, clearance: 64, isLesson: true)
            XCTAssertGreaterThanOrEqual(lesson.top, 64 + FootballAimPadPlace.lessonCardRoom)
            XCTAssertLessThanOrEqual(lesson.top + lesson.side + FootballAimPadPlace.captionHeight, height,
                                     "on screen at \(height)")
            XCTAssertLessThan(usual.top, lesson.top)
        }
    }
}
