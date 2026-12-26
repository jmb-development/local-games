import XCTest
import GameCore
import RealtimeKit
@testable import Bumper

/// A Learn match (`GameSetting.isLesson`) holds still until its computer player moves; an ordinary one is as before.
final class BumperLessonTests: XCTestCase {
    private let players = [PlayerInfo(id: PlayerID("me"), name: "Ava"),
                           PlayerInfo(id: PlayerID("cpu"), name: "Gizmo", isBot: true)]
    private let me = PlayerID("me"), cpu = PlayerID("cpu")

    private func start(lesson: Bool) -> Bumper.State {
        Bumper.initialState(players: players, seed: 7, settings: lesson ? GameSetting.withLesson([:]) : [:])
    }

    /// Ticks `steps` steps with my stick pushed straight out from the middle (a fresh input every step).
    private func rollOutward(_ state: inout Bumper.State, steps: Int, seq: inout Int) throws {
        for _ in 0..<steps {
            let mine = state.pucks.first { $0.id == me }!
            let out = mine.position.length > 1 ? mine.position.normalized : Vec2(1, 0)
            seq += 1
            _ = try Bumper.reduce(&state, .action(.input(x: out.x, y: out.y, dash: 0, seq: seq), from: me))
            _ = try Bumper.reduce(&state, .tick(elapsed: Bumper.dt))
        }
    }

    func testALessonHoldsTheRoundStillUntilTheComputerMoves() throws {
        var state = start(lesson: true)
        XCTAssertEqual(state.lessonHeld, [cpu])
        var seq = 0
        // Well past the shrink, the pickups and the time limit of an ordinary round, rolling for the rim.
        try rollOutward(&state, steps: Bumper.firstCountdownSteps + Bumper.roundTimeLimitSteps + 60, seq: &seq)
        XCTAssertEqual(state.phase, .fight)
        XCTAssertEqual(state.radius, Bumper.panRadius, "the pan shrank during the lesson")
        XCTAssertNil(state.pickup)
        XCTAssertTrue(state.pucks.allSatisfy(\.isActive), "someone fell off during the lesson")
        XCTAssertTrue(state.pucks.allSatisfy { $0.wins == 0 })

        // The computer joins in: the round runs on as usual, and rolling off the rim now loses it.
        _ = try Bumper.reduce(&state, .action(.input(x: 0, y: 0, dash: 0, seq: 1), from: cpu))
        XCTAssertNil(state.lessonHeld)
        try rollOutward(&state, steps: Bumper.hotStep, seq: &seq)
        XCTAssertGreaterThan(state.fightSteps, 0)
        XCTAssertFalse(state.pucks.first { $0.id == me }!.isActive, "I should slide off the pan once it is a real round")
    }

    func testMyOwnInputsDontEndTheHold() throws {
        var state = start(lesson: true)
        var seq = 0
        try rollOutward(&state, steps: 30, seq: &seq)
        XCTAssertEqual(state.lessonHeld, [cpu])
    }

    func testAnOrdinaryMatchIsUnchanged() throws {
        var state = start(lesson: false)
        XCTAssertNil(state.lessonHeld)
        XCTAssertEqual(state, Bumper.initialState(players: players, seed: 7))
        var seq = 0
        try rollOutward(&state, steps: Bumper.firstCountdownSteps + Bumper.hotStep, seq: &seq)
        XCTAssertFalse(state.pucks.first { $0.id == me }!.isActive, "rolling off the rim should lose the round")
    }

    func testALessonWithoutComputerPlayersHoldsNothing() {
        let people = [PlayerInfo(id: me, name: "Ava"), PlayerInfo(id: PlayerID("p2"), name: "Ben")]
        XCTAssertNil(Bumper.initialState(players: people, seed: 7, settings: GameSetting.withLesson([:])).lessonHeld)
    }
}
