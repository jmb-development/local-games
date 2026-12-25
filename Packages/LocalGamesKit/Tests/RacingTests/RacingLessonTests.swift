import XCTest
import GameCore
@testable import Racing

/// A Learn match (`GameSetting.isLesson`): straight to a single race, which nobody finishes until the computer
/// races too. An ordinary match is as before.
final class RacingLessonTests: XCTestCase {
    private let players = [PlayerInfo(id: PlayerID("me"), name: "Ava"),
                           PlayerInfo(id: PlayerID("cpu"), name: "Gizmo", isBot: true)]
    private let me = PlayerID("me"), cpu = PlayerID("cpu")

    func testALessonSkipsTheVoteForASingleRace() {
        let s = Racing.initialState(players: players, seed: 9, settings: GameSetting.withLesson([:]))
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.mode, .single)
        XCTAssertEqual(s.trackID, s.randomTrack)
        XCTAssertTrue(s.itemsOn, "the lesson teaches items")
        XCTAssertEqual(s.lessonHeld, [cpu])
    }

    func testAnOrdinaryMatchIsUnchanged() {
        let s = Racing.initialState(players: players, seed: 9, settings: [:])
        XCTAssertEqual(s, Racing.initialState(players: players, seed: 9))
        XCTAssertEqual(s.phase, .setup)
        XCTAssertNil(s.lessonHeld)
    }

    func testNobodyFinishesUntilTheComputerRaces() throws {
        var s = Racing.initialState(players: players, seed: 9, settings: GameSetting.withLesson([:]))
        let i = try XCTUnwrap(s.racers.firstIndex { $0.id == me })
        var effects: [GameEffect] = []

        // My own inputs don't end the hold.
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 1), from: me))
        XCTAssertEqual(s.lessonHeld, [cpu])

        // Crossing the line on the last lap goes round the last lap again.
        var r = s.racers[i]
        r.lap = s.laps - 1
        RaceSimulation.completeLap(&r, in: &s, crossingFraction: 1, effects: &effects)
        XCTAssertNil(r.finishTime)
        XCTAssertEqual(r.lap, s.laps - 1)
        XCTAssertNil(s.closingAt)
        XCTAssertEqual(s.finishers, 0)

        // Once the computer sends its first input, the next crossing finishes.
        _ = try Racing.reduce(&s, .action(.input(steer: 0, throttle: 1, seq: 1), from: cpu))
        XCTAssertNil(s.lessonHeld)
        RaceSimulation.completeLap(&r, in: &s, crossingFraction: 1, effects: &effects)
        XCTAssertNotNil(r.finishTime)
        XCTAssertEqual(s.finishers, 1)
    }

    func testInAnOrdinaryRaceTheLastLapFinishes() throws {
        var s = Racing.initialState(players: players, seed: 9)
        Racing.startRace(&s, on: s.randomTrack)
        var r = try XCTUnwrap(s.racers.first { $0.id == me })
        r.lap = s.laps - 1
        var effects: [GameEffect] = []
        RaceSimulation.completeLap(&r, in: &s, crossingFraction: 1, effects: &effects)
        XCTAssertNotNil(r.finishTime)
    }
}
