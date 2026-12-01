import XCTest
import AppUI
import GameCore
@testable import WhoSaidIt

/// Learn's pretend round of Who Said It?: the whole lesson can be played through, each step is reported by the
/// thing it asks for, and the others never end a phase before the player has acted.
final class WhoSaidItLessonRoundTests: XCTestCase {
    typealias Step = LessonCatalog.WhoSaidItStep
    private let you = PlayerInfo(id: PlayerID("you"), name: "Sam", colorIndex: 1)

    private func othersAct(_ round: inout WhoSaidItLessonRound) {
        var guardCount = 0
        while round.nextOtherActs() { guardCount += 1; XCTAssertLessThan(guardCount, 10) }
    }

    func testEveryReportedStepIsInTheLesson() {
        let ids = Set(LessonCatalog.whoSaidIt.map(\.id))
        for id in [Step.pack, Step.write, Step.guess, Step.next, Step.points, Step.winning] {
            XCTAssertTrue(ids.contains(id), id)
        }
    }

    func testTheWholeLessonPlaysThrough() throws {
        var round = WhoSaidItLessonRound(me: you)
        XCTAssertGreaterThanOrEqual(round.players.count, WhoSaidIt.minimumActivePlayers)
        XCTAssertEqual(Set(round.players.map(\.colorIndex)).count, round.players.count)
        var reported: [String] = []

        othersAct(&round)
        XCTAssertEqual(round.phase, .packVote, "the vote waits for me")
        reported += try round.play(.votePack(.family))
        XCTAssertEqual(round.phase, .writing)

        othersAct(&round)
        XCTAssertEqual(round.phase, .writing, "the writing waits for me")
        reported += try round.play(.submit("Something only I would say"))
        XCTAssertEqual(round.phase, .guessing)

        othersAct(&round)
        XCTAssertEqual(round.phase, .guessing, "the guessing waits for me")
        let mine = Set(round.privateView.myCards)
        let cards = round.publicView.cards.filter { !mine.contains($0.id) }
        XCTAssertFalse(cards.isEmpty)
        for (i, card) in cards.enumerated() {
            let steps = try round.play(.guess(answer: card.id, writer: WhoSaidItLessonRound.mia))
            XCTAssertEqual(steps.contains(Step.guess), i == cards.count - 1, "done only with every card picked")
            reported += steps
        }
        XCTAssertEqual(round.phase, .reveal)

        round.othersReady()
        XCTAssertEqual(round.phase, .reveal, "the others alone don't end a reveal")
        let first = round.revealNumber
        reported += try round.play(.ready)
        XCTAssertEqual(round.revealNumber, first + 1, "my Next shows the next answer")

        // Through the rest of the reveals to the scores, where the round waits.
        while round.phase == .reveal {
            round.othersReady()
            _ = try round.play(.ready)
        }
        XCTAssertEqual(round.phase, .roundEnd)
        XCTAssertGreaterThan(round.publicView.scores.map(\.score).reduce(0, +), 0, "someone scored")

        let doable = LessonCatalog.whoSaidIt.filter { $0.advance == .whenDone }.map(\.id)
        for id in doable { XCTAssertTrue(reported.contains(id), "\(id) was never reported") }
    }

    func testMyAnswerIsNeverAJinxWithTheOthers() throws {
        // Every quick pick, sent unchanged, before and after the others have written.
        for othersFirst in [true, false] {
            for index in 0..<3 {
                var round = WhoSaidItLessonRound(me: you)
                othersAct(&round)
                _ = try round.play(.votePack(.catchUp))
                let ideas = round.privateView.suggestions
                guard ideas.indices.contains(index) else { continue }
                if othersFirst { othersAct(&round) }
                _ = try round.play(.submit(ideas[index]))
                othersAct(&round)
                XCTAssertEqual(round.phase, .guessing)
                XCTAssertTrue(round.state.answers.allSatisfy { $0.coAuthors.isEmpty }, "a jinx with \(ideas[index])")
                XCTAssertEqual(round.state.answers.count, round.players.count)
            }
        }
    }

    func testSkippingStillGetsToTheGuessing() throws {
        var round = WhoSaidItLessonRound(me: you)
        othersAct(&round)
        _ = try round.play(.votePack(.mix))
        XCTAssertEqual(try round.play(.pass), [Step.write])
        othersAct(&round)
        XCTAssertEqual(round.phase, .guessing)
        XCTAssertFalse(round.publicView.cards.isEmpty)
    }

    func testRulesStillRejectWhatAHostWould() {
        var round = WhoSaidItLessonRound(me: you)
        XCTAssertThrowsError(try round.play(.submit("Too early")))
        XCTAssertThrowsError(try round.play(.ready))
    }
}
