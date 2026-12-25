import XCTest
import GameCore
@testable import WhoSaidIt

final class WhoSaidItRulesTests: XCTestCase {
    // MARK: Setup

    func testInfo() {
        let info = WhoSaidIt.info
        XCTAssertEqual(info.id, "who-said-it")
        XCTAssertEqual(info.minPlayers, 3)
        XCTAssertLessThanOrEqual(info.maxPlayers, PlayerPalette.count)
        XCTAssertTrue(info.categories.contains(.party))
        XCTAssertFalse(GameCategory.allCases.map(\.symbol).contains(info.symbol))
        XCTAssertNil(info.tickRate)
        XCTAssertFalse(info.rules.isEmpty)
        XCTAssertTrue(info.rules.unicodeScalars.allSatisfy { $0.isASCII }, "no emoji or fancy glyphs in rules")
        XCTAssertTrue(info.tagline.unicodeScalars.allSatisfy { $0.isASCII })
    }

    func testInitialStateAndFirstTimer() {
        let sim = Sim(playerCount: 4, seed: 3)
        XCTAssertEqual(sim.state.phase, .packVote)
        XCTAssertEqual(sim.state.active, sim.ids)
        XCTAssertEqual(sim.state.roundCount, 3)
        XCTAssertEqual(sim.scheduledTick, WhoSaidIt.Timing.packVote)
        XCTAssertNil(sim.result)
        XCTAssertEqual(sim.publicView().scores.map(\.score), [0, 0, 0, 0])
    }

    /// The lobby needs three players, but if a match ever starts with two it ends at once and says why.
    func testTwoPlayersEndAtOnceWithAClearReason() throws {
        var sim = Sim(playerCount: 2, seed: 3)
        XCTAssertEqual(sim.state.phase, .gameOver)
        XCTAssertNil(sim.scheduledTick)
        XCTAssertTrue(WhoSaidIt.initialEffects(sim.state).isEmpty)
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.headline, "Who Said It? needs at least 3 players. Invite one more and play again.")
        XCTAssertEqual(result.standings.count, 2)
        XCTAssertThrowsError(try sim.send(.votePack(.family), as: sim[0]))
        XCTAssertEqual(sim.publicView().phase, .gameOver)
        _ = try sim.codableRoundTrip()
        XCTAssertTrue(WhoSaidIt.info.tagline.hasPrefix("For 3 or more"))
    }

    func testRoundCounts() {
        XCTAssertEqual(WhoSaidIt.roundCount(forPlayers: 3), 4)
        XCTAssertEqual(WhoSaidIt.roundCount(forPlayers: 4), 3)
        XCTAssertEqual(WhoSaidIt.roundCount(forPlayers: 5), 3)
        XCTAssertEqual(WhoSaidIt.roundCount(forPlayers: 6), 2)
        XCTAssertEqual(WhoSaidIt.roundCount(forPlayers: 8), 2)
    }

    // MARK: Pack vote

    func testMajorityPicksThePackAndStartsWriting() throws {
        var sim = Sim(playerCount: 3)
        try sim.send(.votePack(.spicy), as: sim[0])
        try sim.send(.votePack(.family), as: sim[1])
        XCTAssertEqual(sim.publicView().packVotes.map(\.pack), [.spicy, .family])
        XCTAssertEqual(sim.privateView(for: sim[0]).packVote, .spicy)
        try sim.send(.votePack(.family), as: sim[0]) // change of mind
        try sim.send(.votePack(.catchUp), as: sim[2])
        XCTAssertEqual(sim.state.pack, .family)
        XCTAssertEqual(sim.state.phase, .writing)
        XCTAssertEqual(sim.state.round, 1)
        XCTAssertEqual(sim.scheduledTick, WhoSaidIt.Timing.writing)
        let prompt = try XCTUnwrap(sim.publicView().prompt)
        XCTAssertTrue(WhoSaidItPrompts.family.contains { $0.text == prompt })
        XCTAssertEqual(sim.privateView(for: sim[1]).suggestions.count, 3)
        XCTAssertTrue(sim.effects.contains(.announce("Family prompts it is")))
    }

    func testNoVotesMeansMixAndTimeoutStartsTheGame() throws {
        var sim = Sim(playerCount: 3)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state.pack, .mix)
        XCTAssertEqual(sim.state.phase, .writing)
    }

    func testTiedVoteGoesToTheMilderPack() throws {
        var s = Sim(playerCount: 4, seed: 3)
        try s.send(.votePack(.catchUp), as: s[0])
        try s.send(.votePack(.catchUp), as: s[1])
        try s.send(.votePack(.family), as: s[2])
        try s.send(.votePack(.family), as: s[3])
        XCTAssertEqual(s.state.pack, .family)
        XCTAssertEqual(WhoSaidIt.choosePack(votes: [.mix, .catchUp], players: 3), .mix)
        XCTAssertEqual(WhoSaidIt.choosePack(votes: [], players: 3), .mix)
    }

    func testEmbarrassingNeedsEveryVote() {
        XCTAssertEqual(WhoSaidIt.choosePack(votes: [.spicy, .spicy, .spicy, .catchUp], players: 4), .catchUp,
                       "three kids can't outvote a parent into it")
        XCTAssertEqual(WhoSaidIt.choosePack(votes: [.spicy, .spicy, .spicy], players: 4), .mix, "a missing vote keeps it off")
        XCTAssertEqual(WhoSaidIt.choosePack(votes: [.spicy, .spicy, .spicy, .spicy], players: 4), .spicy)
    }

    func testEmbarrassingIsOffWithoutEveryVote() {
        // Two kids can't outvote a parent who wants Family.
        XCTAssertEqual(WhoSaidIt.choosePack(votes: [.spicy, .spicy, .family], players: 3), .family)
        // Half the table isn't enough.
        XCTAssertEqual(WhoSaidIt.choosePack(votes: [.spicy, .spicy, .catchUp, .catchUp], players: 4), .catchUp)
        XCTAssertEqual(WhoSaidIt.choosePack(votes: [.spicy], players: 3), .mix, "one keen voter isn't a majority")
        XCTAssertEqual(WhoSaidIt.choosePack(votes: [.spicy, .spicy, .catchUp], players: 3), .catchUp)
        XCTAssertEqual(WhoSaidIt.choosePack(votes: [.spicy, .spicy, .spicy], players: 3), .spicy)
    }

    func testIdenticalAnswersShareOneCardAndEitherWriterCounts() throws {
        var sim = Sim(playerCount: 4, seed: 9)
        try sim.voteAll(.catchUp)
        try sim.send(.submit("Sleep until noon"), as: sim[0])
        try sim.send(.submit("  sleep UNTIL noon! "), as: sim[1])
        try sim.send(.submit("Go hiking"), as: sim[2])
        try sim.send(.submit("Bake bread"), as: sim[3])
        XCTAssertEqual(sim.state.phase, .guessing)
        XCTAssertEqual(sim.state.answers.count, 3, "the two identical answers are one card")
        let jinx = try XCTUnwrap(sim.state.answers.firstIndex { !$0.coAuthors.isEmpty })
        let card = sim.state.answers[jinx]
        XCTAssertEqual(Set(card.authors), [sim[0], sim[1]])
        for writer in card.authors {
            XCTAssertEqual(sim.privateView(for: writer).myCards, [card.id])
            assertRejected(&sim, .guess(answer: card.id, writer: sim[2]), as: writer)
        }
        // sim[2] picks the co-author (right), sim[3] picks a non-writer (fooled).
        try sim.send(.guess(answer: card.id, writer: card.coAuthors[0]), as: sim[2])
        try sim.send(.guess(answer: card.id, writer: sim[2]), as: sim[3])
        // Everyone guesses the other cards, then the reveals run up to the jinx card.
        var before = sim.state.scores
        try sim.guessAll()
        while sim.state.answerIndex < jinx {
            before = sim.state.scores
            try sim.readyAll()
        }
        XCTAssertEqual(sim.state.phase, .reveal)
        for writer in card.authors { XCTAssertTrue(sim.privateView(for: writer).isMyAnswer) }
        let reveal = try XCTUnwrap(sim.state.reveal)
        XCTAssertEqual(Set(reveal.authors), Set(card.authors))
        XCTAssertEqual(reveal.correctGuessers, [sim[2]])
        XCTAssertEqual(reveal.authorPoints, 1)
        XCTAssertEqual(sim.state.scores[sim[2]], (before[sim[2]] ?? 0) + WhoSaidIt.Points.correctGuess)
        for writer in card.authors { XCTAssertEqual(sim.state.scores[writer], (before[writer] ?? 0) + 1) }
        XCTAssertTrue(WhoSaidIt.authorLine(reveal, name: { $0.rawValue }).hasPrefix("Jinx."))
    }

    func testWhenEveryoneWroteTheSameThingTheRevealComesAtOnce() throws {
        var sim = Sim(playerCount: 3, seed: 9)
        try sim.voteAll(.catchUp)
        for p in sim.ids { try sim.send(.submit("Pizza"), as: p) }
        XCTAssertEqual(sim.state.phase, .reveal, "nobody has a card to guess, so nobody waits for the timer")
        let reveal = try XCTUnwrap(sim.publicView().reveal)
        XCTAssertEqual(Set(reveal.authors), Set(sim.ids))
        XCTAssertTrue(reveal.guesses.isEmpty)
        XCTAssertEqual(reveal.authorPoints, 0)
    }

    func testAJinxThatLeavesSomeoneOutStillWaitsForTheirGuess() throws {
        var sim = Sim(playerCount: 4, seed: 9)
        try sim.voteAll(.catchUp)
        try sim.send(.pass, as: sim[3])
        for p in sim.ids.prefix(3) { try sim.send(.submit("Pizza"), as: p) }
        XCTAssertEqual(sim.state.phase, .guessing, "the one who skipped has a card to guess")
        XCTAssertEqual(sim.publicView().done, Array(sim.ids.prefix(3)))
        try sim.guessAll()
        XCTAssertEqual(sim.state.phase, .reveal)
    }

    // MARK: Writing

    func testAnswersPassesAndEditsUntilEveryoneIsDone() throws {
        var sim = Sim(playerCount: 4)
        try sim.voteAll(.catchUp)
        try sim.send(.submit("  First\nanswer  "), as: sim[0])
        XCTAssertEqual(sim.privateView(for: sim[0]).myAnswer, "First answer")
        XCTAssertNil(sim.privateView(for: sim[1]).myAnswer)
        try sim.send(.pass, as: sim[1])
        XCTAssertTrue(sim.privateView(for: sim[1]).passed)
        try sim.send(.submit("Changed my mind"), as: sim[1])
        XCTAssertFalse(sim.privateView(for: sim[1]).passed)
        try sim.send(.submit("Edited"), as: sim[0])
        XCTAssertEqual(sim.publicView().done, [sim[0], sim[1]])
        XCTAssertEqual(sim.state.phase, .writing)
        try sim.send(.pass, as: sim[2])
        try sim.send(.submit("Last one"), as: sim[3])
        XCTAssertEqual(sim.state.phase, .guessing)
        XCTAssertEqual(Set(sim.state.answers.map(\.author)), [sim[0], sim[1], sim[3]])
        XCTAssertEqual(Set(sim.state.answers.map(\.text)), ["Edited", "Changed my mind", "Last one"])
        XCTAssertEqual(Set(sim.publicView().cards.map(\.text)), ["Edited", "Changed my mind", "Last one"])
    }

    func testWritingTimeoutSkipsSilentPlayers() throws {
        var sim = Sim(playerCount: 4)
        try sim.voteAll(.catchUp)
        try sim.send(.submit("one"), as: sim[0])
        try sim.send(.submit("two"), as: sim[2])
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state.phase, .guessing)
        XCTAssertEqual(Set(sim.state.answers.map(\.author)), [sim[0], sim[2]])
        // The silent players still guess.
        XCTAssertEqual(sim.publicView().active.count, 4)
    }

    func testTooFewAnswersSkipsTheRound() throws {
        var sim = Sim(playerCount: 3)
        try sim.voteAll(.family)
        let firstPrompt = sim.publicView().prompt
        try sim.send(.submit("only me"), as: sim[0])
        try sim.send(.pass, as: sim[1])
        try sim.send(.pass, as: sim[2])
        XCTAssertEqual(sim.state.phase, .writing)
        XCTAssertEqual(sim.state.round, 2)
        XCTAssertNotEqual(sim.publicView().prompt, firstPrompt)
        XCTAssertNil(sim.privateView(for: sim[0]).myAnswer, "a new round starts blank")
        XCTAssertTrue(sim.effects.contains(.announce("Not enough answers for that one. Next prompt!")))
    }

    func testEveryoneSkippingEveryRoundStillEnds() throws {
        var sim = Sim(playerCount: 3)
        try sim.voteAll(.spicy)
        for _ in 0..<sim.state.roundCount {
            for p in sim.ids { try sim.send(.pass, as: p) }
        }
        XCTAssertEqual(sim.state.phase, .gameOver)
        try sim.seeFinalScores()
    }

    // MARK: Guessing and reveal

    func testEveryoneGuessesEveryOtherCardThenTheWritersAreRevealedAndScored() throws {
        var sim = Sim(playerCount: 4, seed: 9)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        let author = sim[0]
        let card = try XCTUnwrap(sim.card(by: author))
        let others = sim.ids.filter { $0 != author }
        let pub = sim.publicView()
        XCTAssertEqual(Set(pub.cards.map(\.id)), Set(sim.state.answers.map(\.id)), "every card shows at once")
        XCTAssertTrue(pub.cards.contains { $0.id == card.id && $0.text == "Answer from \(author.rawValue)" })
        XCTAssertNil(pub.reveal, "no names while guessing")
        XCTAssertNil(pub.answerText)
        XCTAssertEqual(sim.scheduledTick, WhoSaidIt.Timing.guessing(answers: pub.cards.count))

        // others[0] right; others[1] and others[2] fooled.
        try sim.send(.guess(answer: card.id, writer: author), as: others[0])
        try sim.send(.guess(answer: card.id, writer: others[0]), as: others[1])
        try sim.send(.guess(answer: card.id, writer: others[0]), as: others[2])
        XCTAssertEqual(sim.privateView(for: others[1]).myPicks, [WhoSaidIt.Pick(answer: card.id, writer: others[0])])
        // A pick can be changed until guessing ends.
        try sim.send(.guess(answer: card.id, writer: others[2]), as: others[1])
        try sim.send(.guess(answer: card.id, writer: others[0]), as: others[1])
        // Everyone else (the writer too) picks for the cards they didn't write.
        for p in others {
            for c in sim.state.answers where c.id != card.id && !c.authors.contains(p) {
                try sim.send(.guess(answer: c.id, writer: sim.pick(for: c, by: p, correct: true)), as: p)
            }
        }
        XCTAssertEqual(sim.state.phase, .guessing, "the writer still has to guess the others")
        XCTAssertFalse(sim.publicView().done.contains(author))
        var before = sim.state.scores
        let effectsBefore = sim.effects.count
        try sim.guessAll()
        XCTAssertEqual(sim.state.phase, .reveal)
        XCTAssertEqual(sim.publicView().answerNumber, 1)
        XCTAssertEqual(sim.publicView().answerCount, 4)
        var effectsAtReveal = Array(sim.effects[effectsBefore...])
        while sim.currentAuthor != author {
            before = sim.state.scores
            let count = sim.effects.count
            try sim.readyAll()
            effectsAtReveal = Array(sim.effects[count...])
        }

        let reveal = try XCTUnwrap(sim.publicView().reveal)
        XCTAssertEqual(reveal.author, author)
        XCTAssertEqual(reveal.guesses.count, 3)
        XCTAssertEqual(reveal.correctGuessers, [others[0]])
        XCTAssertEqual(reveal.authorPoints, 2)
        XCTAssertEqual(reveal.fooledCount, 2)
        func gained(_ p: PlayerID) -> Int { (sim.state.scores[p] ?? 0) - (before[p] ?? 0) }
        XCTAssertEqual(gained(others[0]), WhoSaidIt.Points.correctGuess)
        XCTAssertEqual(gained(author), 2 * WhoSaidIt.Points.perPlayerFooled)
        XCTAssertEqual(gained(others[1]), 0)
        // Nothing buzzes as the reveal starts (it would give the answer away); each phone does when it shows the writer.
        XCTAssertEqual(effectsAtReveal, [.scheduleTick(after: WhoSaidIt.Timing.reveal)])
        for p in sim.ids {
            XCTAssertEqual(WhoSaidIt.revealHaptic(reveal, me: p), [others[0], author].contains(p) ? .success : .medium)
        }
    }

    func testGuessingTimeoutCountsMissingGuessesAsMissed() throws {
        var sim = Sim(playerCount: 3)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        let guesser = sim[0]
        let card = try XCTUnwrap(sim.state.answers.first { !$0.authors.contains(guesser) })
        try sim.send(.guess(answer: card.id, writer: card.author), as: guesser)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state.phase, .reveal)
        var reveals: [WhoSaidIt.Reveal] = []
        while sim.state.phase == .reveal {
            reveals.append(try XCTUnwrap(sim.publicView().reveal))
            try sim.readyAll()
        }
        XCTAssertEqual(reveals.count, 3, "every card is revealed, guessed or not")
        for reveal in reveals {
            XCTAssertEqual(reveal.authorPoints, 0, "a missing guess fools nobody")
            if reveal.author == card.author {
                XCTAssertEqual(reveal.correctGuessers, [guesser])
                XCTAssertEqual(reveal.missed.count, 1)
            } else {
                XCTAssertTrue(reveal.guesses.isEmpty)
                XCTAssertEqual(reveal.missed.count, 2)
            }
        }
    }

    func testRevealWaitsForEveryonesNextOrTheTimer() throws {
        var sim = Sim(playerCount: 3)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        try sim.guessAll()
        XCTAssertEqual(sim.state.phase, .reveal)
        XCTAssertEqual(sim.scheduledTick, WhoSaidIt.Timing.reveal)
        try sim.send(.ready, as: sim[0])
        XCTAssertTrue(sim.privateView(for: sim[0]).isReady)
        try sim.send(.ready, as: sim[0]) // idempotent
        XCTAssertEqual(sim.state.phase, .reveal)
        XCTAssertEqual(sim.publicView().answerNumber, 1)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state.phase, .reveal)
        XCTAssertEqual(sim.publicView().answerNumber, 2)
        XCTAssertFalse(sim.privateView(for: sim[0]).isReady, "Next starts over for each writer")
    }

    func testRoundEndThenNextRoundThenGameOver() throws {
        var sim = Sim(playerCount: 3, seed: 5)
        try sim.voteAll(.catchUp)
        try sim.playRound()
        XCTAssertEqual(sim.state.phase, .roundEnd)
        XCTAssertNotNil(sim.publicView().prompt)
        try sim.readyAll()
        XCTAssertEqual(sim.state.round, 2)
        XCTAssertEqual(sim.state.phase, .writing)
        try sim.playToEnd()
        XCTAssertEqual(sim.state.phase, .gameOver)
        let result = try XCTUnwrap(sim.result)
        // Everyone guessed right every time: 2 points per answer they didn't write.
        let answers = 3 * sim.state.roundCount
        for p in sim.ids {
            XCTAssertEqual(sim.state.scores[p], 2 * (answers - sim.state.roundCount))
        }
        XCTAssertEqual(result.winners.count, 3)
        XCTAssertEqual(result.headline, "It's a tie!")
        XCTAssertEqual(result.standings.first?.detail, "8 right, fooled 0")
    }

    func testFullMatchesForEveryTableSize() throws {
        for count in 3...8 {
            var sim = Sim(playerCount: count, seed: UInt64(count))
            try sim.playToEnd(pack: .mix)
            XCTAssertEqual(sim.state.phase, .gameOver, "\(count) players")
            let result = try XCTUnwrap(sim.result)
            XCTAssertEqual(result.standings.count, count)
        }
    }

    func testFoolingWinsTheGame() throws {
        var sim = Sim(playerCount: 3, seed: 2)
        try sim.voteAll(.family)
        // Ava's answers always fool both others; everyone else guesses right.
        let ava = sim[0]
        while sim.state.phase != .gameOver {
            switch sim.state.phase {
            case .writing: try sim.answerAll()
            case .guessing: try sim.guessAll { _, card in !card.authors.contains(ava) }
            case .reveal, .roundEnd: try sim.readyAll()
            default: XCTFail("unexpected phase")
            }
        }
        try sim.seeFinalScores()
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.count, 3)
        XCTAssertGreaterThanOrEqual(sim.state.playersFooled[sim[0]] ?? 0, 8)
    }

    // MARK: Timers

    func testEarlyAndStrangeTicksAreHarmless() throws {
        var sim = Sim(playerCount: 3)
        try sim.tick(5)
        XCTAssertEqual(sim.state.phase, .packVote)
        XCTAssertEqual(sim.scheduledTick, WhoSaidIt.Timing.packVote - 5)
        try sim.tick(.nan)
        try sim.tick(-3)
        XCTAssertEqual(sim.state.phase, .packVote)
        XCTAssertEqual(sim.state.phaseRemaining, WhoSaidIt.Timing.packVote - 5)
        try sim.tick(.infinity)
        XCTAssertEqual(sim.state.phase, .writing)
        XCTAssertTrue(sim.state.phaseRemaining.isFinite)
        _ = try sim.codableRoundTrip()
    }

    func testGuessingTimeGrowsWithTheCardsAndHasAFloor() {
        let times = (0...8).map { WhoSaidIt.Timing.guessing(answers: $0) }
        XCTAssertEqual(times, times.sorted(), "more cards never means less time")
        XCTAssertTrue(times.allSatisfy { $0 >= WhoSaidIt.Timing.guessingMinimum })
        XCTAssertGreaterThan(times[8], times[2], "a big table gets more time than a small one")
    }

    func testTicksAfterGameOverDoNothing() throws {
        var sim = Sim(playerCount: 3)
        try sim.playToEnd()
        let before = sim.state
        try sim.tick(100)
        XCTAssertEqual(sim.state, before)
    }

    func testEveryPhaseTimesOutOnItsOwn() throws {
        var sim = Sim(playerCount: 4, seed: 11)
        var steps = 0
        while sim.state.phase != .gameOver && steps < 200 {
            steps += 1
            if sim.state.phase == .writing && sim.state.written.isEmpty {
                // Two answers so the round is played rather than skipped.
                try sim.send(.submit("a"), as: sim[0])
                try sim.send(.submit("b"), as: sim[1])
            }
            try sim.fireScheduledTick()
        }
        XCTAssertEqual(sim.state.phase, .gameOver)
        try sim.seeFinalScores()
    }
}
