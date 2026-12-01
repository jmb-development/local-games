import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// A Learn match (`GameSetting.isLesson`): straight to round 1, held still until the computer moves (no kettle, no
/// time limit, no knockouts). An ordinary match is as before.
final class PerkDuelLessonTests: XCTestCase {
    private let players = [PlayerInfo(id: PlayerID("me"), name: "Ava"),
                           PlayerInfo(id: PlayerID("cpu"), name: "Gizmo", isBot: true)]
    private let me = PlayerID("me"), cpu = PlayerID("cpu")

    private func lesson() -> PerkDuel.State {
        PerkDuel.initialState(players: players, seed: 3, settings: GameSetting.withLesson([:]))
    }

    /// `steps` steps with my figure running, and dropped off the bottom of the room at low health every second
    /// (a fall that would knock me out in an ordinary round).
    private func runAndFall(_ s: inout PerkDuel.State, steps: Int, seq: inout Int,
                            check: (PerkDuel.State) -> Void = { _ in }) throws {
        for k in 0..<steps {
            seq += 1
            _ = try PerkDuel.reduce(&s, .action(.input(PerkDuel.DuelInput(mx: k % 120 < 60 ? 1 : -1), seq: seq),
                                                from: me))
            if s.phase == .combat, k % 30 == 0, s.fighters[0].alive, s.fighters[0].untouchable <= 0 {
                s.fighters[0].hp = 10
                s.fighters[0].body.pos.y = s.mapBuild.size.y + 400
            }
            _ = try PerkDuel.reduce(&s, .tick(elapsed: PerkDuel.Tuning.dt))
            check(s)
        }
    }

    func testALessonStartsOnRoundOneWithoutAPick() {
        let s = lesson()
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.round, 1)
        XCTAssertTrue(s.fighters.allSatisfy { $0.offer.isEmpty && $0.perks.isEmpty })
        XCTAssertEqual(s.lessonHeld, [cpu])
    }

    func testTheRoundHoldsStillUntilTheComputerMoves() throws {
        var s = lesson()
        var seq = 0
        // Twice the round's time limit, falling off at low health over and over.
        let steps = Int(2 * PerkDuel.Tuning.roundCap * PerkDuel.Tuning.stepRate)
        try runAndFall(&s, steps: steps, seq: &seq) { s in
            XCTAssertFalse(s.kettleBoiling)
        }
        XCTAssertEqual(s.phase, .combat)
        XCTAssertEqual(s.round, 1)
        XCTAssertTrue(s.fighters.allSatisfy { $0.alive && $0.isPresent }, "nobody is knocked out or dropped")
        XCTAssertGreaterThan(s.fighters[0].falls, 1, "the test should have dropped me off the counter")

        // The computer joins in: the clock runs on to the kettle.
        _ = try PerkDuel.reduce(&s, .action(.input(.idle, seq: 1), from: cpu))
        XCTAssertNil(s.lessonHeld)
        let kettle = Int(PerkDuel.Tuning.kettleStart * PerkDuel.Tuning.stepRate)
        var boiled = false
        try runAndFall(&s, steps: kettle + 30, seq: &seq) { s in boiled = boiled || s.kettleBoiling || s.phase != .combat }
        XCTAssertTrue(boiled, "once the computer plays, the round goes on to the kettle")
    }

    func testTheLessonClockKeepsEveryHazardInStepAndStopsShortOfTheKettle() {
        let rate = PerkDuel.Tuning.stepRate
        XCTAssertLessThan(PerkDuel.lessonClockLoop, Int(PerkDuel.Tuning.kettleStart * rate))
        for kind in PieceKind.allCases where kind.spec.cycle > 0 {
            let cycle = Int((kind.spec.cycle * rate).rounded())
            XCTAssertEqual(PerkDuel.lessonClockLoop % cycle, 0, "\(kind)'s cycle would jump when the lesson clock loops")
        }
    }

    func testAnOrdinaryMatchIsUnchanged() {
        let s = PerkDuel.initialState(players: players, seed: 3, settings: [:])
        XCTAssertEqual(s, PerkDuel.initialState(players: players, seed: 3))
        XCTAssertEqual(s.phase, .picking)
        XCTAssertNil(s.lessonHeld)
        XCTAssertFalse(s.silentChecked)
    }
}
