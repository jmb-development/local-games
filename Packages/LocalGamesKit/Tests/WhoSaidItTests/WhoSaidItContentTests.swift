import XCTest
import GameCore
@testable import WhoSaidIt

/// Prompts, answer sanitising and presentation text.
final class WhoSaidItContentTests: XCTestCase {
    // MARK: Prompts

    func testPromptPacksAreWellFormed() {
        let all = WhoSaidItPrompts.catchUp + WhoSaidItPrompts.family + WhoSaidItPrompts.spicy
        XCTAssertGreaterThanOrEqual(all.count, 300)
        XCTAssertGreaterThanOrEqual(WhoSaidItPrompts.catchUp.count, 100)
        XCTAssertGreaterThanOrEqual(WhoSaidItPrompts.family.count, 100)
        XCTAssertGreaterThanOrEqual(WhoSaidItPrompts.spicy.count, 75)
        XCTAssertEqual(WhoSaidItPrompts.mix.count, WhoSaidItPrompts.catchUp.count + WhoSaidItPrompts.family.count)
        let lowered = all.map { $0.text.lowercased() }
        XCTAssertEqual(Set(lowered).count, lowered.count, "duplicate prompts")
        for prompt in all {
            XCTAssertFalse(prompt.text.isEmpty)
            XCTAssertLessThanOrEqual(prompt.text.count, 80, prompt.text)
            XCTAssertEqual(prompt.suggestions.count, 3, prompt.text)
            for s in prompt.suggestions {
                XCTAssertFalse(s.isEmpty, prompt.text)
                XCTAssertLessThanOrEqual(s.count, WhoSaidIt.maxAnswerLength, s)
                XCTAssertEqual(AnswerText.sanitize(s), s, "quick picks are already clean: \(s)")
            }
            let text = ([prompt.text] + prompt.suggestions).joined(separator: " ")
            XCTAssertTrue(text.unicodeScalars.allSatisfy { $0.isASCII }, "ASCII only (no emoji): \(prompt.text)")
            XCTAssertFalse(text.contains("|"))
        }
    }

    func testNoTrademarkedGameNames() {
        let banned = ["battleship", "minesweeper", "pictionary", "codenames", "jackbox", "quiplash", "draw something",
                      "cards against", "apples to apples", "scattergories", "taboo"]
        let all = WhoSaidItPrompts.catchUp + WhoSaidItPrompts.family + WhoSaidItPrompts.spicy
        let corpus = (all.flatMap { [$0.text] + $0.suggestions } + [WhoSaidIt.info.title, WhoSaidIt.info.rules,
                                                                  WhoSaidIt.info.tagline]).joined(separator: "\n").lowercased()
        for word in banned { XCTAssertFalse(corpus.contains(word), word) }
    }

    func testEveryPackHasAPool() {
        for pack in WhoSaidIt.Pack.allCases {
            XCTAssertFalse(WhoSaidItPrompts.pool(for: pack).isEmpty, pack.rawValue)
            XCTAssertFalse(pack.title.isEmpty)
            XCTAssertFalse(pack.blurb.isEmpty)
            XCTAssertFalse(pack.symbol.isEmpty)
        }
    }

    // MARK: Sanitising

    func testSanitizeTrimsCollapsesAndStripsControls() {
        XCTAssertEqual(AnswerText.sanitize("  hello   world  "), "hello world")
        XCTAssertEqual(AnswerText.sanitize("line one\nline two\r\nthree\tfour"), "line one line two three four")
        XCTAssertEqual(AnswerText.sanitize("bell\u{07}ring"), "bell ring")
        XCTAssertEqual(AnswerText.sanitize("a\u{0000}b"), "a b")
        XCTAssertEqual(AnswerText.sanitize("\u{202E}reversed\u{202C}"), "reversed")
        XCTAssertEqual(AnswerText.sanitize("\u{FEFF}bom"), "bom")
        XCTAssertEqual(AnswerText.sanitize("para\u{2029}sep\u{2028}x"), "para sep x")
        XCTAssertEqual(AnswerText.sanitize("private\u{E000}use"), "privateuse")
        XCTAssertEqual(AnswerText.sanitize("\n\n\t "), "")
        XCTAssertEqual(AnswerText.sanitize(""), "")
    }

    func testSanitizeCapsLengthAndBytes() {
        let long = String(repeating: "abc ", count: 50)
        let capped = AnswerText.sanitize(long)
        XCTAssertLessThanOrEqual(capped.count, WhoSaidIt.maxAnswerLength)
        XCTAssertFalse(capped.hasSuffix(" "))
        // One "character" carrying hundreds of combining marks is cut down to the byte cap.
        let zalgo = "a" + String(repeating: "\u{0301}", count: 1_500)
        XCTAssertLessThanOrEqual(AnswerText.sanitize(zalgo).utf8.count, AnswerText.maxBytes)
        // Accented and non-Latin text is kept as typed.
        XCTAssertEqual(AnswerText.sanitize("Caf\u{00E9} con le\u{00F1}a"), "Caf\u{00E9} con le\u{00F1}a")
        XCTAssertEqual(AnswerText.sanitize("\u{3053}\u{3093}\u{306B}\u{3061}\u{306F}"), "\u{3053}\u{3093}\u{306B}\u{3061}\u{306F}")
        // Emoji typed on the keyboard (with joiners and variation selectors) survive.
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        XCTAssertEqual(AnswerText.sanitize("us " + family), "us " + family)
        let emojiWall = AnswerText.sanitize(String(repeating: family, count: 100))
        XCTAssertLessThanOrEqual(emojiWall.count, WhoSaidIt.maxAnswerLength)
        XCTAssertLessThanOrEqual(emojiWall.utf8.count, AnswerText.maxBytes)
        XCTAssertGreaterThan(emojiWall.count, 40)
    }

    func testLimitKeepsTrailingSpaceWhileTyping() {
        XCTAssertEqual(AnswerText.limit("hello "), "hello ")
        XCTAssertEqual(AnswerText.limit("two\nlines"), "two lines")
        XCTAssertEqual(AnswerText.limit(String(repeating: "x", count: 100)).count, WhoSaidIt.maxAnswerLength)
    }

    func testTheHostStoresTheSanitisedAnswer() throws {
        var sim = Sim(playerCount: 3)
        try sim.voteAll(.catchUp)
        try sim.send(.submit("\u{202E}  sneaky\n\nanswer " + String(repeating: "z", count: 200)), as: sim[0])
        let stored = try XCTUnwrap(sim.state.written[sim[0]])
        XCTAssertTrue(stored.hasPrefix("sneaky answer z"))
        XCTAssertEqual(stored.count, WhoSaidIt.maxAnswerLength)
    }

    // MARK: Presentation

    private func reveal(right: Int, wrong: Int, missed: Int = 0) -> WhoSaidIt.Reveal {
        let author = PlayerID("a")
        var lines: [WhoSaidIt.GuessLine] = []
        for i in 0..<right { lines.append(.init(guesser: PlayerID("r\(i)"), picked: author, isCorrect: true)) }
        for i in 0..<wrong { lines.append(.init(guesser: PlayerID("w\(i)"), picked: PlayerID("x"), isCorrect: false)) }
        return WhoSaidIt.Reveal(author: author, text: "Tacos", guesses: lines, authorPoints: wrong,
                                missed: (0..<missed).map { PlayerID("m\($0)") })
    }

    func testPicksGroupGuessersByWhoTheyPicked() {
        let r = reveal(right: 2, wrong: 1)
        let picks = WhoSaidIt.picks(r, candidates: [PlayerID("x"), PlayerID("a"), PlayerID("z")])
        XCTAssertEqual(picks.map(\.player), [PlayerID("x"), PlayerID("a"), PlayerID("z")])
        XCTAssertEqual(picks[0].pickedBy, [PlayerID("w0")])
        XCTAssertEqual(picks[1].pickedBy, [PlayerID("r0"), PlayerID("r1")])
        XCTAssertEqual(picks[2].pickedBy, [])
        XCTAssertNil(WhoSaidIt.pickCount(0))
        XCTAssertEqual(WhoSaidIt.pickCount(1), "1 pick")
        XCTAssertEqual(WhoSaidIt.pickCount(3), "3 picks")
    }

    func testRevealHeadlines() {
        XCTAssertEqual(WhoSaidIt.revealHeadline(reveal(right: 0, wrong: 0, missed: 2)), "Nobody guessed in time")
        XCTAssertEqual(WhoSaidIt.revealHeadline(reveal(right: 0, wrong: 3)), "Fooled everyone")
        XCTAssertEqual(WhoSaidIt.revealHeadline(reveal(right: 0, wrong: 1)), "Fooled them")
        XCTAssertEqual(WhoSaidIt.revealHeadline(reveal(right: 3, wrong: 0)), "Everyone knew it")
        XCTAssertEqual(WhoSaidIt.revealHeadline(reveal(right: 1, wrong: 0)), "Spotted")
        XCTAssertEqual(WhoSaidIt.revealHeadline(reveal(right: 1, wrong: 2)), "Only 1 got it right")
        XCTAssertEqual(WhoSaidIt.revealHeadline(reveal(right: 2, wrong: 2)), "2 of 4 got it right")
    }

    func testAuthorLineAndTalkingPoint() {
        let name: (PlayerID) -> String = { $0 == PlayerID("a") ? "Ava" : $0.rawValue }
        XCTAssertEqual(WhoSaidIt.authorLine(reveal(right: 2, wrong: 0), name: name), "Ava wrote it, and fooled nobody")
        XCTAssertEqual(WhoSaidIt.authorLine(reveal(right: 0, wrong: 1), name: name), "Ava wrote it, and fooled 1 player (+1)")
        XCTAssertEqual(WhoSaidIt.authorLine(reveal(right: 0, wrong: 3), name: name), "Ava wrote it, and fooled 3 players (+3)")
        XCTAssertEqual(WhoSaidIt.talkingPoint(reveal(right: 2, wrong: 0), name: name), "What gave it away?")
        XCTAssertTrue(WhoSaidIt.talkingPoint(reveal(right: 0, wrong: 2), name: name).contains("Ava"))
        let mixed = reveal(right: 1, wrong: 1)
        XCTAssertEqual(WhoSaidIt.talkingPoint(mixed, name: name), WhoSaidIt.talkingPoint(mixed, name: name))
    }

    func testStatusLinesAndNeedsAction() throws {
        var sim = Sim(playerCount: 3)
        XCTAssertEqual(WhoSaidIt.statusLine(sim.publicView(), sim.privateView(for: sim[0])), "Vote for a pack")
        XCTAssertTrue(WhoSaidIt.needsAction(sim.publicView(), sim.privateView(for: sim[0])))
        try sim.send(.votePack(.mix), as: sim[0])
        XCTAssertEqual(WhoSaidIt.statusLine(sim.publicView(), sim.privateView(for: sim[0])), "Waiting for 2 players\u{2026}")
        let names = sim.state.names
        XCTAssertEqual(WhoSaidIt.statusLine(sim.publicView(), sim.privateView(for: sim[0]), name: { names[$0] ?? "" }),
                       "Waiting for \(names[sim[1]]!) and \(names[sim[2]]!)\u{2026}")
        XCTAssertFalse(WhoSaidIt.needsAction(sim.publicView(), sim.privateView(for: sim[0])))
        try sim.voteAll(.mix)
        XCTAssertEqual(WhoSaidIt.phaseTitle(sim.publicView()), "Round 1 of 4")
        XCTAssertEqual(WhoSaidIt.statusLine(sim.publicView(), sim.privateView(for: sim[0])), "Write your answer")
        try sim.send(.pass, as: sim[1])
        XCTAssertEqual(WhoSaidIt.statusLine(sim.publicView(), sim.privateView(for: sim[1])), "Skipped. Waiting for 2 players\u{2026}")
        try sim.answerAll(except: [sim[1]])
        // Two cards: sim[0] and sim[2] each have one to guess, sim[1] (who skipped) has both.
        XCTAssertEqual(WhoSaidIt.phaseTitle(sim.publicView()), "Round 1 · Who wrote what?")
        for p in sim.ids {
            XCTAssertEqual(WhoSaidIt.statusLine(sim.publicView(), sim.privateView(for: p)), "Tap who you think wrote each answer")
            XCTAssertTrue(WhoSaidIt.needsAction(sim.publicView(), sim.privateView(for: p)))
        }
        XCTAssertEqual(WhoSaidIt.guessesLeft(sim.publicView(), sim.privateView(for: sim[0])), 1, "your own card doesn't count")
        XCTAssertEqual(WhoSaidIt.guessesLeft(sim.publicView(), sim.privateView(for: sim[1])), 2)
        let first = sim.state.answers[0]
        try sim.send(.guess(answer: first.id, writer: first.author), as: sim[1])
        XCTAssertEqual(WhoSaidIt.statusLine(sim.publicView(), sim.privateView(for: sim[1])), "1 answer left to guess")
        let second = sim.state.answers[1]
        try sim.send(.guess(answer: second.id, writer: second.author), as: sim[1])
        XCTAssertFalse(WhoSaidIt.needsAction(sim.publicView(), sim.privateView(for: sim[1])))
        XCTAssertEqual(WhoSaidIt.statusLine(sim.publicView(), sim.privateView(for: sim[1])),
                       "Guesses in. Waiting for 2 players\u{2026}")
        try sim.guessAll()
        XCTAssertEqual(WhoSaidIt.phaseTitle(sim.publicView()), "Round 1 · Answer 1 of 2")
        XCTAssertTrue(WhoSaidIt.answerAccessibilityLabel(sim.publicView()).hasPrefix("Answer 1 of 2. "))
        try sim.playerLeft(sim[2])
        XCTAssertEqual(WhoSaidIt.statusLine(sim.publicView(), sim.privateView(for: sim[2])), "Game over")
    }

    private func badges(_ view: WhoSaidIt.PublicView, writerShown: Bool) -> [String?] {
        view.active.map { WhoSaidIt.badge(for: $0, in: view, writerShown: writerShown) }
    }

    /// Until a reveal shows its writer, the points on the strip are the ones from before it: a jump would give the
    /// writer, or your own guess, away.
    func testPointsDontGiveAwayTheWriter() throws {
        // Everyone right, everyone fooled, one of each, and a shared answer (two writers).
        for (seed, jinx) in [(1, false), (2, false), (3, false), (4, true)] as [(UInt64, Bool)] {
            var sim = Sim(playerCount: 5, seed: seed)
            try sim.voteAll(.catchUp)
            for p in sim.ids {
                let shared = jinx && (p == sim[0] || p == sim[1])
                try sim.send(.submit(shared ? "Pizza" : "Answer from \(p.rawValue)"), as: p)
            }
            var before = badges(sim.publicView(), writerShown: true)
            let first = sim[0]
            try sim.guessAll { p, _ in seed == 1 || (seed != 2 && p == first) }
            var reveals = 0
            while sim.state.phase == .reveal {
                reveals += 1
                let view = sim.publicView()
                XCTAssertEqual(badges(view, writerShown: false), before, "seed \(seed), reveal \(reveals)")
                let after = badges(view, writerShown: true)
                XCTAssertNotEqual(after, before, "and then they count")
                before = after
                try sim.readyAll()
            }
            XCTAssertEqual(reveals, jinx ? 4 : 5)
            XCTAssertEqual(badges(sim.publicView(), writerShown: true), before, "nothing is lost or counted twice")
        }
    }

    func testLeaderboardAndBadges() throws {
        var sim = Sim(playerCount: 4, seed: 6)
        try sim.voteAll(.catchUp)
        try sim.answerAll()
        try sim.guessAll { _, _ in false }
        let author = try XCTUnwrap(sim.currentAuthor)
        let view = sim.publicView()
        let board = WhoSaidIt.leaderboard(view)
        XCTAssertEqual(board.first?.player, author)
        XCTAssertEqual(board.first?.score, 3)
        XCTAssertEqual(WhoSaidIt.badge(for: author, in: view), "3 pts")
        try sim.send(.ready, as: sim[0])
        XCTAssertEqual(WhoSaidIt.badge(for: sim[0], in: sim.publicView()), "Done")
        try sim.playerLeft(sim[3])
        XCTAssertEqual(WhoSaidIt.badge(for: sim[3], in: sim.publicView()), "Left")
        XCTAssertEqual(WhoSaidIt.progressText(sim.publicView()), "1 of 3 done")
    }
}
