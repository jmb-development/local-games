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

    func testLeavingWhileGuessingDropsTheirCardAndHandsBackPicksOfThem() throws {
        var sim = Sim(playerCount: 5, seed: 4)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        XCTAssertEqual(sim.state.phase, .guessing)
        let leaver = sim[4], guesser = sim[0], bystander = sim[1]
        let leaversCard = try XCTUnwrap(sim.card(by: leaver))
        // The guesser blames the leaver for one card and picks a stayer for another.
        let blamed = try XCTUnwrap(sim.state.answers.first { !$0.authors.contains(guesser) && !$0.authors.contains(leaver) })
        let kept = try XCTUnwrap(sim.state.answers.first {
            $0.id != blamed.id && !$0.authors.contains(guesser) && !$0.authors.contains(leaver) })
        try sim.send(.guess(answer: blamed.id, writer: leaver), as: guesser)
        try sim.send(.guess(answer: kept.id, writer: sim.pick(for: kept, by: guesser, correct: true)), as: guesser)
        // The bystander picks for every card, the leaver's included.
        for card in sim.state.answers where !card.authors.contains(bystander) {
            try sim.send(.guess(answer: card.id, writer: sim.pick(for: card, by: bystander, correct: false)), as: bystander)
        }
        let bystanderPicks = sim.state.guesses[bystander] ?? [:]
        XCTAssertFalse(bystanderPicks.values.contains(leaver), "the setup needs the bystander not to blame the leaver")
        let otherIDs = sim.state.answers.map(\.id).filter { $0 != leaversCard.id }

        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.state.phase, .guessing)
        XCTAssertNil(sim.card(by: leaver), "the leaver's card is dropped")
        XCTAssertEqual(sim.state.answers.map(\.id), otherIDs, "the other cards keep their ids, so picks don't move")
        XCTAssertFalse(sim.publicView().cards.contains { $0.id == leaversCard.id })
        XCTAssertNil(sim.state.guesses[leaver], "the leaver's own picks are gone")
        let picks = sim.privateView(for: guesser).myPicks
        XCTAssertFalse(picks.contains { $0.answer == blamed.id }, "their pick pointed at the leaver")
        XCTAssertTrue(picks.contains { $0.answer == kept.id }, "a pick of someone still here stays")
        for id in otherIDs {
            XCTAssertEqual(sim.state.guesses[bystander]?[id], bystanderPicks[id], "picks for other cards are unchanged")
        }
        XCTAssertFalse(sim.state.guesses.values.contains { $0.values.contains(leaver) }, "nobody's pick names the leaver")
        // Nobody can pick the leaver or guess their card any more.
        assertRejected(&sim, .guess(answer: blamed.id, writer: leaver), as: guesser)
        assertRejected(&sim, .guess(answer: leaversCard.id, writer: sim[2]), as: guesser)
        try sim.guessAll()
        XCTAssertEqual(sim.state.phase, .reveal)
        XCTAssertEqual(sim.publicView().reveal?.guesses.count, sim.state.active.count - 1)
    }

    func testTheLastGuesserLeavingStartsTheReveals() throws {
        var sim = Sim(playerCount: 5, seed: 8)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        let leaver = sim[2]
        for p in sim.active where p != leaver {
            for card in sim.state.answers where !card.authors.contains(p) {
                try sim.send(.guess(answer: card.id, writer: sim.pick(for: card, by: p, correct: true)), as: p)
            }
        }
        XCTAssertEqual(sim.state.phase, .guessing, "still waiting for one player")
        XCTAssertEqual(sim.publicView().done.count, 4)
        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.state.phase, .reveal)
        XCTAssertEqual(sim.state.answers.count, 4)
        XCTAssertFalse(sim.state.answers.contains { $0.authors.contains(leaver) })
        XCTAssertEqual(sim.publicView().answerNumber, 1)
    }

    func testTheLastWritersLeavingWhileGuessingEndsTheRound() throws {
        var sim = Sim(playerCount: 5, seed: 8)
        try sim.voteAll(.catchUp)
        let writers = [sim[3], sim[4]]
        try sim.answerOnly(writers)
        XCTAssertEqual(sim.state.phase, .guessing)
        let round = sim.state.round
        try sim.playerLeft(writers[0])
        XCTAssertEqual(sim.state.phase, .guessing, "one card is still there to guess")
        try sim.playerLeft(writers[1])
        XCTAssertEqual(sim.state.phase, .roundEnd, "no cards left")
        XCTAssertEqual(sim.state.round, round)
        XCTAssertFalse(sim.state.endedEarly)
    }

    func testTheLastWritersLeavingInTheLastRoundEndsTheGame() throws {
        var sim = Sim(playerCount: 6, seed: 8)
        try sim.voteAll(.catchUp)
        while !(sim.state.round == sim.state.roundCount && sim.state.phase == .writing) {
            try sim.playRound()
            try sim.readyAll()
        }
        let writers = [sim[4], sim[5]]
        try sim.answerOnly(writers)
        XCTAssertEqual(sim.state.phase, .guessing)
        for w in writers { try sim.playerLeft(w) }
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
        XCTAssertEqual(sim.publicView().answerNumber, 1)
        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.state.phase, .reveal, "everyone left had tapped Next")
        XCTAssertEqual(sim.publicView().answerNumber, 2)
        XCTAssertNotEqual(sim.currentAuthor, leaver)
        XCTAssertFalse(sim.state.answers.contains { $0.author == leaver })
        XCTAssertTrue(sim.state.answers.contains { $0.author == author })
        XCTAssertEqual(sim.state.answers.count, 4)
    }

    func testAPickOfSomeoneWhoLeftDuringTheRevealsStillScores() throws {
        var sim = Sim(playerCount: 4, seed: 12)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        let a = sim[0], leaver = sim[3]
        // B wrote a card revealed after the first one, so the leaver goes before it comes up.
        let laterCards = sim.state.answers.dropFirst()
        let bCard = try XCTUnwrap(laterCards.first { $0.author == sim[1] || $0.author == sim[2] })
        let b = bCard.author
        try sim.send(.guess(answer: bCard.id, writer: leaver), as: a) // wrong
        try sim.guessAll()
        XCTAssertEqual(sim.state.phase, .reveal)
        XCTAssertEqual(sim.publicView().answerNumber, 1)
        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.state.guesses[a]?[bCard.id], leaver, "guessing is over: the pick stays as made")
        var before = sim.state.scores
        while sim.currentAuthor != b {
            before = sim.state.scores
            try sim.readyAll()
        }
        let reveal = try XCTUnwrap(sim.publicView().reveal)
        XCTAssertTrue(reveal.guesses.contains(.init(guesser: a, picked: leaver, isCorrect: false)))
        XCTAssertFalse(reveal.missed.contains(a))
        XCTAssertEqual(reveal.fooledCount, 1)
        XCTAssertEqual((sim.state.scores[b] ?? 0) - (before[b] ?? 0), WhoSaidIt.Points.perPlayerFooled,
                       "B still fooled A")
    }

    func testARightPickOfAJinxWriterWhoLeftDuringTheRevealsStillScores() throws {
        // Search for a deal where the jinx card is revealed after the first card, so the leaver goes before it.
        var found: Sim?
        for seed in 1...200 as ClosedRange<UInt64> {
            var sim = Sim(playerCount: 4, seed: seed)
            try sim.voteAll(.catchUp)
            try sim.send(.submit("Answer from A"), as: sim[0])
            try sim.send(.submit("Answer from C"), as: sim[1])
            try sim.send(.submit("Same here"), as: sim[2])
            try sim.send(.submit("same here!"), as: sim[3])
            if let i = sim.state.answers.firstIndex(where: { !$0.coAuthors.isEmpty }), i > 0 { found = sim; break }
        }
        var sim = try XCTUnwrap(found, "no deal put the jinx card after the first")
        let a = sim[0], leaver = sim[3]
        let jinx = try XCTUnwrap(sim.state.answers.first { !$0.coAuthors.isEmpty })
        XCTAssertTrue(jinx.authors.contains(leaver))
        try sim.send(.guess(answer: jinx.id, writer: leaver), as: a) // right: the leaver co-wrote it
        try sim.guessAll()
        XCTAssertEqual(sim.state.phase, .reveal)
        try sim.playerLeft(leaver)
        XCTAssertTrue(sim.state.answers.contains { $0.id == jinx.id }, "the other writer is still here to tell it")
        var before = sim.state.scores
        while sim.state.answers[sim.state.answerIndex].id != jinx.id {
            before = sim.state.scores
            try sim.readyAll()
        }
        let reveal = try XCTUnwrap(sim.publicView().reveal)
        XCTAssertTrue(reveal.correctGuessers.contains(a))
        XCTAssertEqual((sim.state.scores[a] ?? 0) - (before[a] ?? 0), WhoSaidIt.Points.correctGuess)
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
        XCTAssertEqual(sim.state.phase, .reveal)
        XCTAssertEqual(sim.publicView().answerNumber, 2)
    }

    func testLeavingDuringRoundEnd() throws {
        var sim = Sim(playerCount: 4, seed: 1)
        try sim.voteAll(.catchUp)
        try sim.playRound()
        XCTAssertEqual(sim.state.phase, .roundEnd)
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

    func testLeavingOverTheFinalScoresKeepsThemAndTheResults() throws {
        var sim = Sim(playerCount: 4)
        var played = sim
        try played.playToEnd()
        while sim.state.phase != .gameOver {
            switch sim.state.phase {
            case .packVote: try sim.voteAll(.catchUp)
            case .writing: try sim.answerAll()
            case .guessing: try sim.guessAll()
            default: try sim.readyAll()
            }
        }
        try sim.playerLeft(sim[0])
        XCTAssertNil(sim.result, "the three still here go on looking")
        for p in [sim[1], sim[2]] {
            try sim.playerLeft(p)
            // At once, or the host would make a winner of whoever is still there.
            XCTAssertFalse(sim.state.endedEarly)
            XCTAssertEqual(sim.result?.headline, played.result?.headline)
            XCTAssertEqual(sim.result?.winners, played.result?.winners)
        }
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
            XCTAssertNotNil(sim.result, "at once: nobody waits over a match that broke off")
            _ = try sim.codableRoundTrip()
        }
    }
}
