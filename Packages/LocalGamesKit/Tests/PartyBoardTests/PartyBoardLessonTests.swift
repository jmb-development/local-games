import XCTest
import AppUI
import GameCore
@testable import PartyBoard

/// Learn's Placemat Party lesson: every step that waits is reported by the game, and in a real two-player match
/// (the lesson's: this phone and one computer) each watched step's moment comes up early, in lesson order.
final class PartyBoardLessonTests: XCTestCase {
    private typealias Step = LessonCatalog.PartyBoardStep

    func testEveryStepThatWaitsIsOneTheGameReports() {
        let reported: Set<String> = [Step.roll, Step.land, Step.minigame]
        let waiting = Set(LessonCatalog.partyBoard.filter { $0.advance == .whenDone }.map(\.id))
        XCTAssertEqual(waiting, reported)
        XCTAssertTrue(LessonCatalog.partyBoard.first?.computersJoin == true,
                      "the board runs on a clock: the computer must play from the start")
    }

    func testTheWatchedStepsComeUpInOrderInTheFirstRound() throws {
        var t = Table(players: 2, seed: 3)
        let me = t[0]
        XCTAssertEqual(t.state.turn, me, "the lesson's player rolls first")
        XCTAssertTrue(t.view.lessonReports(me: me).isEmpty, "nothing is done before rolling")
        try t.send(.roll, as: me)
        var landed = false
        var minigame = false
        var hidden = false
        for _ in 0..<4000 where !minigame {
            // Forks and standoffs answer themselves on their timers.
            t.tick()
            let reports = t.view.lessonReports(me: me)
            if reports.contains(Step.land) { landed = true }
            if t.view.hidesLessonCoach { hidden = true }
            if reports.contains(Step.minigame) {
                XCTAssertTrue(landed, "my space shows before the minigame")
                minigame = true
            }
            if t.state.phase == .roll && t.state.turn != me { try t.send(.roll, as: t.state.turn!) }
        }
        XCTAssertTrue(landed)
        XCTAssertTrue(minigame, "a minigame is played and its results show in the first round")
        XCTAssertTrue(hidden, "the coach card steps aside while the minigame plays")
        XCTAssertFalse(t.view.hidesLessonCoach, "and comes back for the results")
    }

    func testAnotherPlayersLandingIsNotMine() throws {
        var t = Table(players: 2, seed: 5)
        let me = t[0], computer = t[1]
        try t.send(.roll, as: me)
        XCTAssertTrue(t.advance(until: { $0.phase == .roll && $0.turn == computer }, limit: 30))
        try t.send(.roll, as: computer)
        XCTAssertTrue(t.advance(until: { $0.phase == .event && $0.turn == computer }, limit: 30))
        XCTAssertFalse(t.view.lessonReports(me: me).contains(Step.land))
        XCTAssertTrue(t.view.lessonReports(me: computer).contains(Step.land))
    }
}
