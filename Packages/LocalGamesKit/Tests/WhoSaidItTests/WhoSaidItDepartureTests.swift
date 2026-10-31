import XCTest
import GameCore
@testable import WhoSaidIt

/// A player leaving in every phase.
final class WhoSaidItDepartureTests: XCTestCase {
    func testLeavingDuringPackVoteFinishesTheVoteWhenTheRestHaveVoted() throws {
        var sim = Sim(playerCount: 5)
        try sim.send(.votePack(.spicy), as: sim[0])
        try sim.send(.votePack(.family), as: sim[1])
        try sim.send(.votePack(.family), as: sim[2])
        try sim.send(.votePack(.spicy), as: sim[4])
        try sim.playerLeft(sim[1])
        XCTAssertEqual(sim.state.phase, .packVote, "the leaver's vote is gone, Dev hasn't voted")
        XCTAssertFalse(sim.publicView().packVotes.contains { $0.player == sim[1] })
        try sim.playerLeft(sim[3])
        XCTAssertEqual(sim.state.phase, .writing)
        XCTAssertTrue([.spicy, .family].contains(sim.state.pack))
        XCTAssertTrue(sim.effects.contains(.announce("Ben left the game")))
    }

    func testLeavingWhileWritingDropsTheirAnswerAndCanCompleteThePhase() throws {
        var sim = Sim(playerCount: 4)
        try sim.voteAll(.catchUp)
        try sim.send(.submit("mine"), as: sim[0])
        try sim.send(.submit("theirs"), as: sim[1])
        try sim.send(.submit("hers"), as: sim[2])
        try sim.playerLeft(sim[2])
        XCTAssertEqual(sim.state.phase, .writing)
        XCTAssertNil(sim.state.written[sim[2]])
        try sim.playerLeft(sim[3]) // the last one we were waiting for, but now only 2 remain
        XCTAssertEqual(sim.state.phase, .gameOver)
        XCTAssertTrue(sim.state.endedEarly)
        let result = try XCTUnwrap(sim.result)
        XCTAssertTrue(result.headline.hasPrefix("Too few players left."))
        XCTAssertEqual(result.standings.first { $0.playerID == sim[2] }?.detail, "Left")
    }

    func testLeavingWhileWritingWithEnoughPlayersMovesOnWhenTheyWereTheLastToAnswer() throws {
        var sim = Sim(playerCount: 5)
        try sim.voteAll(.catchUp)
        for i in 0..<4 { try sim.send(.submit("answer \(i)"), as: sim[i]) }
        try sim.playerLeft(sim[4])
        XCTAssertEqual(sim.state.phase, .guessing)
        XCTAssertEqual(sim.state.answers.count, 4)
        XCTAssertFalse(sim.publicView().active.contains(sim[4]))
    }

    func testANonWriterLeavingWhileGuessingHandsBackGuessesForThem() throws {
        var sim = Sim(playerCount: 5, seed: 4)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        let author = try XCTUnwrap(sim.currentAuthor)
        let others = sim.ids.filter { $0 != author }
        let leaver = others[3]
        try sim.send(.guess(leaver), as: others[0])
        try sim.send(.guess(author), as: others[1])
        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.state.phase, .guessing)
        XCTAssertNil(sim.privateView(for: others[0]).myGuess, "their guess pointed at the leaver")
        XCTAssertEqual(sim.privateView(for: others[1]).myGuess, author)
        XCTAssertFalse(sim.state.answers.contains { $0.author == leaver }, "the leaver's answers are dropped")
        let answersLeft = sim.state.answers.count
        XCTAssertEqual(answersLeft, 4)
        // Guessing the leaver is now refused.
        assertRejected(&sim, .guess(leaver), as: others[0])
        try sim.send(.guess(author), as: others[0])
        try sim.send(.guess(others[0]), as: others[2])
        try sim.send(.guess(others[0]), as: author)
        XCTAssertEqual(sim.state.phase, .reveal)
        XCTAssertEqual(sim.publicView().reveal?.guesses.count, 3)
    }

    func testTheWriterLeavingWhileGuessingSkipsToTheNextAnswer() throws {
        var sim = Sim(playerCount: 4, seed: 8)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        let author = try XCTUnwrap(sim.currentAuthor)
        let serial = sim.state.phaseSerial
        try sim.playerLeft(author)
        XCTAssertEqual(sim.state.phase, .guessing)
        XCTAssertEqual(sim.state.answers.count, 3)
        XCTAssertNotEqual(sim.currentAuthor, author)
        XCTAssertGreaterThan(sim.state.phaseSerial, serial, "clients restart the countdown")
        XCTAssertTrue(sim.state.guesses.isEmpty)
        XCTAssertEqual(sim.publicView().answerNumber, 1)
    }

    func testTheLastWriterLeavingWhileGuessingEndsTheRound() throws {
        var sim = Sim(playerCount: 4, seed: 8)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        for _ in 0..<3 {
            try sim.guessAll()
            try sim.readyAll()
        }
        XCTAssertEqual(sim.publicView().answerNumber, 4)
        let author = try XCTUnwrap(sim.currentAuthor)
        try sim.playerLeft(author)
        XCTAssertEqual(sim.state.phase, .roundEnd)
    }

    func testTheLastWriterLeavingInTheLastRoundEndsTheGame() throws {
        var sim = Sim(playerCount: 6, seed: 8)
        try sim.voteAll(.catchUp)
        while !(sim.state.round == sim.state.roundCount && sim.state.phase == .guessing
                && sim.state.answerIndex == sim.state.answers.count - 1) {
            switch sim.state.phase {
            case .writing: try sim.answerAll()
            case .guessing: try sim.guessAll()
            case .reveal, .roundEnd: try sim.readyAll()
            default: XCTFail("unexpected \(sim.state.phase)"); return
            }
        }
        try sim.playerLeft(XCTUnwrap(sim.currentAuthor))
        XCTAssertEqual(sim.state.phase, .gameOver)
        XCTAssertFalse(sim.state.endedEarly)
    }

    func testLeavingDuringRevealKeepsTheRevealAndDropsTheirLaterAnswers() throws {
        var sim = Sim(playerCount: 5, seed: 12)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        try sim.guessAll()
        XCTAssertEqual(sim.state.phase, .reveal)
        let author = try XCTUnwrap(sim.currentAuthor)
        let later = sim.state.answers[(sim.state.answerIndex + 1)...].map(\.author)
        let leaver = try XCTUnwrap(later.last)
        for p in sim.ids where p != leaver { try sim.send(.ready, as: p) }
        XCTAssertEqual(sim.state.phase, .reveal, "still waiting for the leaver")
        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.state.phase, .guessing, "everyone left had tapped Next")
        XCTAssertFalse(sim.state.answers.contains { $0.author == leaver })
        XCTAssertTrue(sim.state.answers.contains { $0.author == author })
        XCTAssertEqual(sim.state.answers.count, 4)
    }

    func testTheRevealedWriterLeavingDuringRevealIsFine() throws {
        var sim = Sim(playerCount: 4, seed: 12)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        try sim.guessAll()
        let author = try XCTUnwrap(sim.currentAuthor)
        try sim.playerLeft(author)
        XCTAssertEqual(sim.state.phase, .reveal)
        XCTAssertEqual(sim.publicView().reveal?.author, author)
        try sim.readyAll()
        XCTAssertEqual(sim.state.phase, .guessing)
        XCTAssertEqual(sim.publicView().answerNumber, 2)
    }

    func testLeavingDuringRoundEnd() throws {
        var sim = Sim(playerCount: 4, seed: 1)
        try sim.voteAll(.catchUp)
        while sim.state.phase != .roundEnd {
            try sim.guessAllAfterAnswering()
        }
        try sim.send(.ready, as: sim[0])
        try sim.send(.ready, as: sim[1])
        try sim.send(.ready, as: sim[2])
        try sim.playerLeft(sim[3])
        XCTAssertEqual(sim.state.phase, .writing)
        XCTAssertEqual(sim.state.round, 2)
        XCTAssertEqual(sim.state.active.count, 3)
    }

    func testLeavingAfterGameOverChangesOnlyTheRoster() throws {
        var sim = Sim(playerCount: 3)
        try sim.playToEnd()
        let result = sim.result
        try sim.playerLeft(sim[0])
        XCTAssertEqual(sim.state.phase, .gameOver)
        XCTAssertFalse(sim.state.endedEarly)
        XCTAssertEqual(sim.result?.headline, result?.headline)
    }

    func testLeavingTwiceOrAsAStrangerIsIgnored() throws {
        var sim = Sim(playerCount: 4)
        try sim.playerLeft(sim[0])
        let before = sim.state
        try sim.playerLeft(sim[0])
        try sim.playerLeft(PlayerID("nobody"))
        XCTAssertEqual(sim.state, before)
    }

    func testALeaverCannotAct() throws {
        var sim = Sim(playerCount: 4)
        try sim.playerLeft(sim[0])
        assertRejected(&sim, .votePack(.mix), as: sim[0])
    }

    func testDroppingBelowThreeEndsInEveryPhase() throws {
        for phase in [WhoSaidIt.Phase.packVote, .writing, .guessing, .reveal, .roundEnd] {
            var sim = Sim(playerCount: 3, seed: 21)
            var steps = 0
            while sim.state.phase != phase && steps < 50 {
                steps += 1
                switch sim.state.phase {
                case .packVote: try sim.voteAll(.mix)
                case .writing: try sim.answerAll()
                case .guessing: try sim.guessAll()
                case .reveal, .roundEnd: try sim.readyAll()
                case .gameOver: break
                }
            }
            XCTAssertEqual(sim.state.phase, phase)
            try sim.playerLeft(sim[1])
            XCTAssertEqual(sim.state.phase, .gameOver, "\(phase)")
            XCTAssertTrue(sim.state.endedEarly)
            XCTAssertNotNil(sim.result)
            _ = try sim.codableRoundTrip()
        }
    }
}
