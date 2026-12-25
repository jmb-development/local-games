import XCTest
import GameCore
@testable import WhoSaidIt

/// Illegal actions, serialisation, determinism, secrecy and view sizes.
final class WhoSaidItIntegrityTests: XCTestCase {
    /// A simulator advanced to `phase` (round 1 unless said otherwise).
    private func sim(at phase: WhoSaidIt.Phase, players: Int = 4, seed: UInt64 = 7) throws -> Sim {
        var sim = Sim(playerCount: players, seed: seed)
        var steps = 0
        while sim.state.phase != phase && steps < 300 {
            steps += 1
            switch sim.state.phase {
            case .packVote: try sim.voteAll(.catchUp)
            case .writing: try sim.answerAll()
            case .guessing: try sim.guessAll()
            case .reveal, .roundEnd: try sim.readyAll()
            case .gameOver: break
            }
        }
        XCTAssertEqual(sim.state.phase, phase)
        return sim
    }

    // MARK: Illegal actions

    func testIllegalActionsInEveryPhaseAreRejectedWithoutChanges() throws {
        var s = try sim(at: .packVote)
        assertRejected(&s, .submit("hi"), as: s[0])
        assertRejected(&s, .pass, as: s[0])
        assertRejected(&s, .guess(answer: 0, writer: s[1]), as: s[0])
        assertRejected(&s, .ready, as: s[0])

        s = try sim(at: .writing)
        assertRejected(&s, .votePack(.spicy), as: s[0])
        assertRejected(&s, .guess(answer: 0, writer: s[1]), as: s[0])
        assertRejected(&s, .ready, as: s[0])
        assertRejected(&s, .submit(""), as: s[0])
        assertRejected(&s, .submit("   \n\t  "), as: s[0])
        assertRejected(&s, .submit("\u{202E}\u{2066}"), as: s[0])

        s = try sim(at: .guessing)
        assertRejected(&s, .votePack(.spicy), as: s[0])
        assertRejected(&s, .submit("late"), as: s[0])
        assertRejected(&s, .pass, as: s[0])
        assertRejected(&s, .ready, as: s[0])
        let mine = try XCTUnwrap(s.card(by: s[0]))
        let theirs = try XCTUnwrap(s.card(by: s[1]))
        assertRejected(&s, .guess(answer: mine.id, writer: s[1]), as: s[0])
        assertRejected(&s, .guess(answer: theirs.id, writer: s[0]), as: s[0])
        assertRejected(&s, .guess(answer: theirs.id, writer: PlayerID("stranger")), as: s[0])
        assertRejected(&s, .guess(answer: s.state.answers.map(\.id).max()! + 1, writer: s[1]), as: s[0])

        s = try sim(at: .reveal)
        assertRejected(&s, .guess(answer: 0, writer: s[1]), as: s[0])
        assertRejected(&s, .submit("late"), as: s[0])
        assertRejected(&s, .votePack(.mix), as: s[0])

        s = try sim(at: .roundEnd)
        assertRejected(&s, .guess(answer: 0, writer: s[1]), as: s[0])
        assertRejected(&s, .pass, as: s[0])

        s = try sim(at: .gameOver, players: 3)
        for action in [WhoSaidIt.Action.votePack(.mix), .submit("x"), .pass, .guess(answer: 0, writer: s[1]), .ready] {
            assertRejected(&s, action, as: s[0])
        }
    }

    func testStrangersAreRejected() throws {
        var s = try sim(at: .writing)
        assertRejected(&s, .submit("hello"), as: PlayerID("intruder"))
        XCTAssertThrowsError(try WhoSaidIt.validate(.ready, from: PlayerID("x"), in: s.state)) { error in
            XCTAssertEqual(error as? GameError, .unknownPlayer)
        }
    }

    // MARK: Serialisation and determinism

    func testCodableRoundTripInEveryPhase() throws {
        for phase in WhoSaidIt.Phase.allCases {
            let s = try sim(at: phase, players: 3)
            let decoded = try s.codableRoundTrip()
            XCTAssertEqual(decoded, s.state, "\(phase)")
            let pub = try GameCoding.decode(WhoSaidIt.PublicView.self, from: GameCoding.encode(s.publicView()))
            XCTAssertEqual(pub, s.publicView())
            let priv = try GameCoding.decode(WhoSaidIt.PrivateView.self, from: GameCoding.encode(s.privateView(for: s[0])))
            XCTAssertEqual(priv, s.privateView(for: s[0]))
        }
        for action in [WhoSaidIt.Action.submit("A \"quoted\" answer"), .guess(answer: 3, writer: PlayerID("p1"))] {
            XCTAssertEqual(try GameCoding.decode(WhoSaidIt.Action.self, from: GameCoding.encode(action)), action)
        }
    }

    func testSameSeedSameGameDifferentSeedDifferentDeal() throws {
        var a = Sim(playerCount: 5, seed: 99)
        var b = Sim(playerCount: 5, seed: 99)
        try a.playToEnd(pack: .mix)
        try b.playToEnd(pack: .mix)
        XCTAssertEqual(a.state, b.state)
        XCTAssertEqual(a.result, b.result)

        var prompts: Set<String> = []
        var orders: Set<[PlayerID]> = []
        for seed in 1...10 as ClosedRange<UInt64> {
            var s = Sim(playerCount: 5, seed: seed)
            try s.voteAll(.mix)
            prompts.insert(s.publicView().prompt ?? "")
            try s.answerAll()
            orders.insert(s.state.answers.map(\.author))
        }
        XCTAssertGreaterThan(prompts.count, 5)
        XCTAssertGreaterThan(orders.count, 5)
    }

    func testPromptsDoNotRepeatWithinAMatch() throws {
        var s = Sim(playerCount: 3, seed: 4)
        try s.voteAll(.spicy)
        var seen: [String] = []
        while s.state.phase != .gameOver {
            if s.state.phase == .writing, let prompt = s.publicView().prompt, seen.last != prompt { seen.append(prompt) }
            switch s.state.phase {
            case .writing: try s.answerAll()
            case .guessing: try s.guessAll()
            default: try s.readyAll()
            }
        }
        XCTAssertEqual(seen.count, s.state.roundCount)
        XCTAssertEqual(Set(seen).count, seen.count)
    }

    // MARK: Secrecy

    func testNobodyLearnsWhoWroteAnAnswerBeforeTheReveal() throws {
        var s = try sim(at: .guessing, players: 5)
        let pub = s.publicView()
        XCTAssertNil(pub.reveal)
        XCTAssertNil(pub.answerText)
        XCTAssertEqual(pub.done, [])
        XCTAssertEqual(pub.cards.count, s.state.answers.count)
        for p in s.ids {
            let view = s.privateView(for: p)
            XCTAssertFalse(view.isMyAnswer, "no writer is on show while guessing")
            XCTAssertEqual(view.myCards, [try XCTUnwrap(s.card(by: p)).id], "each phone only learns its own card")
            XCTAssertEqual(view.myAnswer, "Answer from \(p.rawValue)", "players only ever see their own answer privately")
            XCTAssertTrue(view.myPicks.isEmpty)
            XCTAssertTrue(view.suggestions.isEmpty)
        }
        // The public view's text never names a writer.
        let json = String(decoding: try GameCoding.encode(pub), as: UTF8.self)
        XCTAssertFalse(json.contains("author"))

        // Picks stay private: a guesser finishing changes only the public "done" list, never another phone's view.
        let guesser = s[0]
        let othersBefore = s.ids.filter { $0 != guesser }.map { s.privateView(for: $0) }
        for card in s.state.answers where !card.authors.contains(guesser) {
            try s.send(.guess(answer: card.id, writer: s.pick(for: card, by: guesser, correct: true)), as: guesser)
        }
        XCTAssertEqual(s.state.phase, .guessing)
        var expected = pub
        expected.done = [guesser]
        XCTAssertEqual(s.publicView(), expected)
        XCTAssertEqual(s.ids.filter { $0 != guesser }.map { s.privateView(for: $0) }, othersBefore)
        XCTAssertEqual(s.privateView(for: guesser).myPicks.count, pub.cards.count - 1)
    }

    func testWritingRevealsWhoIsDoneButNotWhoSkipped() throws {
        var s = try sim(at: .writing)
        try s.send(.pass, as: s[0])
        try s.send(.submit("yes"), as: s[1])
        let pub = s.publicView()
        XCTAssertEqual(pub.done, [s[0], s[1]])
        XCTAssertNil(pub.answerText)
        XCTAssertFalse(s.privateView(for: s[1]).passed)
        XCTAssertTrue(s.privateView(for: s[0]).passed)
        XCTAssertNil(s.privateView(for: s[2]).myAnswer)
    }

    func testNobodyGuessesTheirOwnCardAndDoneMeansEveryOtherCardPicked() throws {
        var s = try sim(at: .guessing)
        let me = s[0]
        let mine = try XCTUnwrap(s.card(by: me))
        assertRejected(&s, .guess(answer: mine.id, writer: s[1]), as: me)
        let toGuess = s.state.answers.filter { !$0.authors.contains(me) }
        XCTAssertEqual(toGuess.count, s.state.answers.count - 1)
        for (i, card) in toGuess.enumerated() {
            XCTAssertFalse(s.publicView().done.contains(me), "not done with \(toGuess.count - i) cards left")
            try s.send(.guess(answer: card.id, writer: s.pick(for: card, by: me, correct: false)), as: me)
        }
        XCTAssertEqual(s.publicView().done, [me])
        XCTAssertEqual(Set(s.privateView(for: me).myPicks.map(\.answer)), Set(toGuess.map(\.id)))
        XCTAssertNil(s.state.guesses[me]?[mine.id])
    }

    func testActionCountTracksAcceptedActionsOnly() throws {
        var s = try sim(at: .writing)
        let start = s.privateView(for: s[0]).actionCount
        try s.send(.submit("x"), as: s[0])
        XCTAssertEqual(s.privateView(for: s[0]).actionCount, start + 1)
        assertRejected(&s, .ready, as: s[0])
        XCTAssertEqual(s.privateView(for: s[0]).actionCount, start + 1)
    }

    // MARK: Size (SharePlay)

    func testViewsStaySmallWithEightPlayersAndLongAnswers() throws {
        var s = Sim(playerCount: 8, seed: 3)
        try s.voteAll(.catchUp)
        // Eight different long answers: eight cards at once while guessing.
        for (i, p) in s.ids.enumerated() { try s.send(.submit("\(i) " + String(repeating: "W", count: 200)), as: p) }
        XCTAssertEqual(s.state.answers.count, 8)
        XCTAssertEqual(s.state.answers.first?.text.count, WhoSaidIt.maxAnswerLength)
        XCTAssertEqual(s.state.phase, .guessing)
        // Guessing carries every card at once: the biggest public view of the game.
        XCTAssertLessThan(try GameCoding.encode(s.publicView()).count, 2_000)
        try s.guessAll()
        XCTAssertEqual(s.state.phase, .reveal)
        let pub = try GameCoding.encode(s.publicView())
        XCTAssertLessThan(pub.count, 2_000, "public reveal view should fit the unreliable SharePlay limit")
        for p in s.ids {
            XCTAssertLessThan(try GameCoding.encode(s.privateView(for: p)).count, 1_000)
        }
    }
}
