import XCTest
import GameCore
@testable import Sketch

final class SketchTests: XCTestCase {
    typealias Sim = GameSimulator<Sketch>

    // MARK: Helpers

    private func drawer(_ sim: Sim) -> PlayerID { sim.publicView().drawer! }
    private func guessers(_ sim: Sim) -> [PlayerID] {
        let v = sim.publicView()
        return v.seats.filter { $0 != v.drawer && !v.departed.contains($0) }
    }
    private func word(_ sim: Sim) -> String { sim.state.word!.word }
    /// The page as a phone still in the game puts it together from its two views.
    private func sheet(_ sim: Sim) -> Sketch.Sheet {
        let viewer = sim.ids.first { !sim.state.departed.contains($0) }!
        return Sketch.Sheet(sim.publicView(), sim.privateView(for: viewer))
    }

    /// Fires scheduled ticks until `seconds` have passed (or no tick is pending).
    private func advance(_ sim: inout Sim, _ seconds: Double) throws {
        var passed = 0.0
        while passed < seconds - 1e-9, let next = sim.scheduledTick {
            let step = min(next, seconds - passed)
            try sim.tick(step)
            passed += step
        }
    }

    /// Asserts `action` is refused and leaves the state byte-for-byte unchanged.
    private func assertRejected(_ sim: inout Sim, _ action: Sketch.Action, as player: PlayerID,
                                file: StaticString = #filePath, line: UInt = #line) throws {
        let before = try GameCoding.encode(sim.state)
        XCTAssertThrowsError(try sim.send(action, as: player), file: file, line: line)
        XCTAssertEqual(try GameCoding.encode(sim.state), before, "state changed after a rejected \(action)", file: file, line: line)
    }

    private func chunk(_ id: Int, _ points: [(Int, Int)], ends: Bool = false, ink: SketchInk = .black) -> Sketch.Action {
        .ink(StrokeChunk(strokeID: id, ink: ink, brush: .medium,
                         points: points.map { SketchPoint(x: Int16($0.0), y: Int16($0.1)) }, ends: ends))
    }

    // MARK: Setup

    func testInitialStateOffersOneWordPerTierToTheDrawerOnly() throws {
        let sim = Sim(playerCount: 4, seed: 3)
        let v = sim.publicView()
        XCTAssertEqual(v.phase, .choosing)
        XCTAssertEqual(v.totalRounds, 8, "four players draw twice")
        XCTAssertEqual(v.round, 1)
        XCTAssertEqual(v.secondsLeft, 15)
        XCTAssertFalse(v.isCoop)
        let d = drawer(sim)
        let mine = sim.privateView(for: d)
        XCTAssertTrue(mine.isDrawer)
        XCTAssertEqual(mine.options.map(\.tier), [.easy, .medium, .hard])
        XCTAssertNil(mine.word)
        for g in guessers(sim) {
            XCTAssertFalse(sim.privateView(for: g).isDrawer)
            XCTAssertTrue(sim.privateView(for: g).options.isEmpty)
        }
        XCTAssertEqual(sim.scheduledTick, 1)
        XCTAssertNil(sim.result)
    }

    func testRoundCountsByTableSize() {
        XCTAssertEqual(Sim(playerCount: 2).publicView().totalRounds, 6)
        XCTAssertEqual(Sim(playerCount: 3).publicView().totalRounds, 6)
        XCTAssertEqual(Sim(playerCount: 5).publicView().totalRounds, 5)
        XCTAssertEqual(Sim(playerCount: 8).publicView().totalRounds, 8)
    }

    func testSinglePlayerEndsAtOnce() {
        let sim = Sim(playerCount: 1)
        XCTAssertNotNil(sim.result)
        XCTAssertEqual(sim.publicView().phase, .gameOver)
    }

    func testDeterministicBySeed() throws {
        func script(_ seed: UInt64) throws -> [String] {
            var sim = Sim(playerCount: 3, seed: seed)
            var out: [String] = []
            for _ in 0..<6 {
                guard sim.result == nil else { break }
                let d = drawer(sim)
                out.append(d.rawValue + ":" + sim.privateView(for: d).options.map(\.word).joined(separator: ","))
                try advance(&sim, 15)   // time out the choice: a random pick
                out.append(word(sim))
                try advance(&sim, Sketch.Timing.drawing + Sketch.Timing.reveal)
            }
            return out
        }
        XCTAssertEqual(try script(11), try script(11))
        XCTAssertNotEqual(try script(11), try script(12))
    }

    // MARK: A whole game

    func testFullGameToResult() throws {
        var sim = Sim(playerCount: 3, seed: 5)
        var rounds = 0
        while sim.result == nil {
            let d = drawer(sim)
            try sim.send(.choose(1), as: d)
            XCTAssertEqual(sim.publicView().phase, .drawing)
            XCTAssertEqual(sim.publicView().tier, .medium)
            let w = word(sim)
            let gs = guessers(sim)
            try sim.send(chunk(rounds * 10, [(100, 100), (200, 200), (300, 100)]), as: d)
            try sim.send(chunk(rounds * 10, [(400, 400)], ends: true), as: d)
            try advance(&sim, 5)
            try sim.send(.award(gs[0]), as: d)
            XCTAssertEqual(sim.publicView().solved, [gs[0]])
            try advance(&sim, 5)
            try sim.send(.guess("  " + w.uppercased() + " "), as: gs[1])
            let v = sim.publicView()
            XCTAssertEqual(v.phase, .reveal)
            XCTAssertEqual(v.summary?.word, w)
            XCTAssertEqual(v.summary?.drawer, d)
            XCTAssertEqual(v.summary?.drawerPoints, 35)
            XCTAssertEqual(v.summary?.solves.map(\.saidOutLoud), [true, false])
            XCTAssertEqual(sheet(sim).strokes.count, 1, "the drawing stays up for the reveal")
            try advance(&sim, Sketch.Timing.reveal)
            rounds += 1
        }
        XCTAssertEqual(rounds, 6)
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.count, 3)
        XCTAssertEqual(sim.publicView().phase, .gameOver)
        XCTAssertNil(sim.publicView().drawer)
        let total = sim.state.scores.values.reduce(0, +)
        XCTAssertEqual(result.standings.compactMap(\.score).reduce(0, +), total)
        XCTAssertThrowsError(try sim.send(.guess("x"), as: sim[0]))
        _ = try sim.codableRoundTrip()
    }

    func testCoopTwoPlayersSharesTheWin() throws {
        var sim = Sim(playerCount: 2, seed: 8)
        XCTAssertTrue(sim.publicView().isCoop)
        while sim.result == nil {
            let d = drawer(sim)
            try sim.send(.choose(0), as: d)
            try sim.send(.award(guessers(sim)[0]), as: d)
            try advance(&sim, Sketch.Timing.reveal)
        }
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners.count, 2)
        let total = sim.state.scores.values.reduce(0, +)
        XCTAssertEqual(result.headline, "Team score: \(total). 5 of 5 stars")
        XCTAssertEqual(Sketch.Rules.teamStars(total: 0, rounds: 6), 0)
        XCTAssertEqual(Sketch.Rules.teamStars(total: 300, rounds: 6), 2)
        XCTAssertEqual(total, 6 * (100 + 25), "an instant easy guess scores 100, the drawer 25")
    }

    func testRevealWaitsForEveryoneToTapNext() throws {
        var sim = Sim(playerCount: 3, seed: 12)
        let d = drawer(sim)
        try sim.send(.choose(0), as: d)
        try sim.send(.giveUp, as: d)
        XCTAssertEqual(sim.publicView().phase, .reveal)
        try advance(&sim, 10)
        XCTAssertEqual(sim.publicView().phase, .reveal, "no rush: the story about the drawing gets time")
        try sim.send(.next, as: sim[0])
        try sim.send(.next, as: sim[0])   // a second tap changes nothing
        XCTAssertEqual(sim.publicView().ready, [sim[0]])
        try sim.send(.next, as: sim[1])
        XCTAssertEqual(sim.publicView().phase, .reveal)
        // The last one who hasn't tapped leaves: everyone left is ready.
        try sim.playerLeft(sim[2])
        XCTAssertEqual(sim.publicView().phase, .choosing)
        XCTAssertThrowsError(try sim.send(.next, as: sim[0]), "Next only during the reveal")
    }

    func testRevealBackstopStillMovesOn() throws {
        var sim = Sim(playerCount: 3, seed: 13)
        try sim.send(.choose(0), as: drawer(sim))
        try sim.send(.giveUp, as: drawer(sim))
        try advance(&sim, Sketch.Timing.reveal)
        XCTAssertEqual(sim.publicView().phase, .choosing)
    }

    /// The worst page for size: the most short strokes allowed, a full feed, eight players with realistic IDs.
    func testPublicViewStaysSmallWithTheMostStrokes() throws {
        let players = (0..<8).map { PlayerInfo(id: PlayerID("player-\(String(repeating: "y", count: 11))\($0)"), name: "Player \($0)") }
        var sim = Sim(players: players, seed: 5)
        let d = drawer(sim)
        try sim.send(.choose(2), as: d)
        for g in guessers(sim) { for n in 0..<3 { try sim.send(.guess("a long and silly guess \(n)"), as: g) } }
        var rng = GameRNG(seed: 3)
        for stroke in 0..<(SketchLimits.strokesPerDrawing + 20) {
            var pts: [(Int, Int)] = []
            var x = rng.int(in: 0...4095), y = rng.int(in: 0...4095)
            for _ in 0..<7 {
                x = min(max(x + rng.int(in: -300...300), 0), 4095)
                y = min(max(y + rng.int(in: -300...300), 0), 4095)
                pts.append((x, y))
            }
            do { try sim.send(chunk(stroke, pts, ends: true, ink: SketchInk.colours[stroke % 8]), as: d) } catch {}
        }
        let size = try GameCoding.encode(sim.publicView()).count
        let largestPrivate = try sim.ids.map { try GameCoding.encode(sim.privateView(for: $0)).count }.max() ?? 0
        print("Sketch: with the most strokes the public view is \(size) bytes, the largest private view \(largestPrivate)")
        XCTAssertLessThan(size, 2_000, "finished strokes are not in the public view")
        XCTAssertLessThan(largestPrivate, 16_000)
    }

    // MARK: Timers, hints and scoring

    func testChoosingTimesOutWithARandomPick() throws {
        var sim = Sim(playerCount: 3, seed: 2)
        let options = sim.privateView(for: drawer(sim)).options.map(\.word)
        try advance(&sim, 14)
        XCTAssertEqual(sim.publicView().phase, .choosing)
        XCTAssertEqual(sim.publicView().secondsLeft, 1)
        try advance(&sim, 1)
        XCTAssertEqual(sim.publicView().phase, .drawing)
        XCTAssertTrue(options.contains(word(sim)))
        XCTAssertEqual(sim.publicView().secondsLeft, 75)
    }

    func testDrawingTimesOutAndHintsAppear() throws {
        var sim = Sim(playerCount: 3, seed: 4)
        let d = drawer(sim)
        let hard = sim.privateView(for: d).options[2]
        try sim.send(.choose(2), as: d)
        let letters = GuessMatcher.letterIndices(hard.word).count
        let blanks = { (s: String) in s.filter { $0 == "_" }.count }
        XCTAssertEqual(blanks(sim.publicView().pattern!), letters)
        try advance(&sim, 37)
        XCTAssertEqual(blanks(sim.publicView().pattern!), letters)
        try advance(&sim, 1)
        XCTAssertEqual(blanks(sim.publicView().pattern!), letters - Sketch.hintCount(letters: letters) + (letters >= 7 ? 1 : 0))
        try advance(&sim, 19)
        XCTAssertEqual(blanks(sim.publicView().pattern!), letters - Sketch.hintCount(letters: letters))
        try advance(&sim, 18)
        let v = sim.publicView()
        XCTAssertEqual(v.phase, .reveal)
        XCTAssertNil(v.pattern)
        XCTAssertEqual(v.summary?.note, "Time's up")
        XCTAssertEqual(v.summary?.drawerPoints, 0)
        XCTAssertTrue(sim.state.scores.values.allSatisfy { $0 == 0 })
    }

    func testFasterGuessesScoreMoreAndHardWordsAddABonus() throws {
        XCTAssertEqual(Sketch.Rules.guessPoints(remaining: 75, duration: 75, tier: .easy), 100)
        XCTAssertEqual(Sketch.Rules.guessPoints(remaining: 0, duration: 75, tier: .easy), 50)
        XCTAssertEqual(Sketch.Rules.guessPoints(remaining: 37.5, duration: 75, tier: .hard), 95)
        XCTAssertEqual(Sketch.Rules.drawerPoints(solvers: 0), 0)
        XCTAssertEqual(Sketch.Rules.drawerPoints(solvers: 3), 45)

        var sim = Sim(playerCount: 4, seed: 6)
        let d = drawer(sim)
        try sim.send(.choose(0), as: d)
        let gs = guessers(sim)
        try advance(&sim, 10)
        try sim.send(.award(gs[0]), as: d)
        try advance(&sim, 40)
        try sim.send(.award(gs[1]), as: d)
        let scores = sim.publicView().scores
        XCTAssertGreaterThan(scores[gs[0]]!, scores[gs[1]]!)
        XCTAssertEqual(scores[d], 35, "live scores include the drawer's share")
        XCTAssertEqual(sim.state.scores[d], 0, "nothing banked until the round ends")
    }

    func testRevokeTakesAnAwardBack() throws {
        var sim = Sim(playerCount: 3, seed: 1)
        let d = drawer(sim)
        try sim.send(.choose(0), as: d)
        let g = guessers(sim)[0]
        try sim.send(.award(g), as: d)
        XCTAssertTrue(sim.privateView(for: g).hasSolved)
        XCTAssertNotNil(sim.privateView(for: g).word)
        try sim.send(.revoke(g), as: d)
        XCTAssertFalse(sim.privateView(for: g).hasSolved)
        XCTAssertNil(sim.privateView(for: g).word)
        XCTAssertEqual(sim.publicView().scores[g], 0)
        XCTAssertEqual(sim.publicView().feed.last?.kind, .revoke)
        XCTAssertEqual(sim.publicView().phase, .drawing)
    }

    func testDrawerCanGiveUp() throws {
        var sim = Sim(playerCount: 3, seed: 1)
        let d = drawer(sim)
        try sim.send(.choose(0), as: d)
        try sim.send(.giveUp, as: d)
        XCTAssertEqual(sim.publicView().phase, .reveal)
        XCTAssertEqual(sim.publicView().summary?.note, "\(sim.state.names[d]!) gave up")
    }

    // MARK: Typed guesses

    func testTypedGuessesWrongCloseAndCorrect() throws {
        var sim = Sim(playerCount: 4, seed: 9)
        let d = drawer(sim)
        try sim.send(.choose(1), as: d)
        let w = word(sim)
        let gs = guessers(sim)

        try sim.send(.guess("definitely not it"), as: gs[0])
        XCTAssertEqual(sim.privateView(for: gs[0]).feedback?.match, .wrong)
        XCTAssertEqual(sim.publicView().feed.last?.text, "definitely not it")
        XCTAssertEqual(sim.publicView().feed.last?.kind, .guess)

        // One letter off: private "So close!", and the feed hides the text.
        var typo = Array(w)
        let i = GuessMatcher.letterIndices(w)[1]
        typo[i] = typo[i] == "z" ? "y" : "z"
        try sim.send(.guess(String(typo)), as: gs[1])
        XCTAssertEqual(sim.privateView(for: gs[1]).feedback?.match, .close)
        XCTAssertEqual(sim.publicView().feed.last?.kind, .close)
        XCTAssertNil(sim.publicView().feed.last?.text)
        XCTAssertNil(sim.privateView(for: gs[0]).feedback.flatMap { $0.match == .close ? $0 : nil })

        try sim.send(.guess(w.uppercased()), as: gs[1])
        XCTAssertEqual(sim.publicView().feed.last?.kind, .correct)
        XCTAssertEqual(sim.privateView(for: gs[1]).word, w)
        XCTAssertNil(sim.privateView(for: gs[0]).word, "others still don't see the word")
        XCTAssertFalse(sim.publicView().feed.contains { $0.text?.lowercased() == w.lowercased() })
        XCTAssertEqual(sim.publicView().phase, .drawing)
    }

    func testFeedIsCapped() throws {
        var sim = Sim(playerCount: 3, seed: 9)
        try sim.send(.choose(0), as: drawer(sim))
        let g = guessers(sim)[0]
        for n in 0..<20 { try sim.send(.guess("nope \(n)"), as: g) }
        XCTAssertEqual(sim.publicView().feed.count, Sketch.Rules.feedLength)
        XCTAssertEqual(sim.publicView().feed.last?.text, "nope 19")
    }

    func testGuessMatcher() {
        XCTAssertEqual(GuessMatcher.match("  Ice   CREAM!", word: "ice cream"), .correct)
        XCTAssertEqual(GuessMatcher.match("icecream", word: "ice cream"), .correct)
        XCTAssertEqual(GuessMatcher.match("Yo yo", word: "yo-yo"), .correct)
        XCTAssertEqual(GuessMatcher.match("caf\u{e9}", word: "cafe"), .correct)
        XCTAssertEqual(GuessMatcher.match("bananna", word: "banana"), .close)
        XCTAssertEqual(GuessMatcher.match("bananas", word: "banana"), .correct, "plurals count")
        XCTAssertEqual(GuessMatcher.match("lighthose", word: "lighthouse"), .close)
        XCTAssertEqual(GuessMatcher.match("lightouse", word: "lighthouse"), .close)
        XCTAssertEqual(GuessMatcher.match("bat", word: "cat"), .wrong, "short words get no allowance")
        // Articles and plurals never leak the word into the public feed.
        for (guess, word) in [("the sun", "sun"), ("suns", "sun"), ("a sun", "sun"), ("The Umbrella", "umbrella"),
                              ("umbrellas", "umbrella"), ("an umbrella", "umbrella"), ("buses", "bus"), ("the ice cream", "ice cream")] {
            XCTAssertEqual(GuessMatcher.match(guess, word: word), .correct, guess)
        }
        XCTAssertEqual(GuessMatcher.match("sunhat", word: "sun"), .close, "containing the word is hidden")
        XCTAssertEqual(GuessMatcher.match("my big umbrella", word: "umbrella"), .close)
        XCTAssertEqual(GuessMatcher.match("the moon", word: "sun"), .wrong)
        XCTAssertEqual(GuessMatcher.match("apple", word: "banana"), .wrong)
        XCTAssertEqual(GuessMatcher.match("!!!", word: "banana"), .wrong)
        XCTAssertEqual(GuessMatcher.normalise("  Don't   STOP-now "), "dont stop now")
        XCTAssertEqual(GuessMatcher.pattern(for: "yo-yo", revealed: [1]), "_o-__")
        XCTAssertEqual(GuessMatcher.pattern(for: "ice cream", revealed: []), "___ _____")
    }

    // MARK: Illegal actions

    func testIllegalActionsAreRejectedWithoutMutation() throws {
        var sim = Sim(playerCount: 3, seed: 21)
        let d = drawer(sim)
        let g = guessers(sim)[0], g2 = guessers(sim)[1]

        // Choosing phase.
        try assertRejected(&sim, .choose(0), as: g)
        try assertRejected(&sim, .choose(3), as: d)
        try assertRejected(&sim, .choose(-1), as: d)
        try assertRejected(&sim, chunk(0, [(1, 1)]), as: d)
        try assertRejected(&sim, .guess("cat"), as: g)
        try assertRejected(&sim, .award(g), as: d)
        try assertRejected(&sim, .giveUp, as: d)
        try assertRejected(&sim, .choose(0), as: PlayerID("stranger"))

        try sim.send(.choose(0), as: d)
        try assertRejected(&sim, .choose(0), as: d)
        try assertRejected(&sim, chunk(0, [(1, 1)]), as: g)
        try assertRejected(&sim, chunk(0, [(5000, 1)]), as: d)
        try assertRejected(&sim, chunk(0, []), as: d)
        try assertRejected(&sim, chunk(0, Array(repeating: (1, 1), count: SketchLimits.pointsPerChunk + 1)), as: d)
        try assertRejected(&sim, .undo(strokeID: 0), as: d)
        try assertRejected(&sim, .clear, as: d)
        try sim.send(chunk(4, [(1, 1), (9, 9)], ends: true), as: d)
        try assertRejected(&sim, chunk(4, [(1, 1)]), as: d)            // finished stroke
        try assertRejected(&sim, chunk(2, [(1, 1)]), as: d)            // older id
        try assertRejected(&sim, .undo(strokeID: 4), as: g)
        try assertRejected(&sim, .clear, as: g)
        try assertRejected(&sim, .guess(word(sim)), as: d)
        try assertRejected(&sim, .guess("   "), as: g)
        try assertRejected(&sim, .guess(String(repeating: "a", count: Sketch.Rules.guessLength + 1)), as: g)
        try assertRejected(&sim, .award(d), as: d)
        try assertRejected(&sim, .award(PlayerID("stranger")), as: d)
        try assertRejected(&sim, .award(g), as: g2)
        try assertRejected(&sim, .revoke(g), as: d)
        try assertRejected(&sim, .giveUp, as: g)
        try sim.send(.award(g), as: d)
        try assertRejected(&sim, .award(g), as: d)
        try assertRejected(&sim, .guess("anything"), as: g)
        try assertRejected(&sim, .revoke(g), as: g2)

        // Guess limit.
        for n in 0..<Sketch.Rules.guessesPerRound { try sim.send(.guess("nope \(n)"), as: g2) }
        try assertRejected(&sim, .guess("one more"), as: g2)

        // Reveal phase.
        try sim.send(.giveUp, as: d)
        XCTAssertEqual(sim.publicView().phase, .reveal)
        try assertRejected(&sim, chunk(9, [(1, 1)]), as: d)
        try assertRejected(&sim, .guess("x"), as: g)
        try assertRejected(&sim, .choose(0), as: d)

        // A player who left can't act.
        try sim.playerLeft(g2)
        try assertRejected(&sim, .guess("x"), as: g2)
    }

    // MARK: Drawing data

    func testUndoAndClearOnlyTouchThisPage() throws {
        var sim = Sim(playerCount: 3, seed: 2)
        let d = drawer(sim)
        try sim.send(.choose(0), as: d)
        try sim.send(chunk(1, [(10, 10), (500, 900)], ends: true), as: d)
        try sim.send(chunk(2, [(30, 30), (40, 40)], ink: .red), as: d)
        XCTAssertEqual(sim.publicView().liveStrokeID, 2)
        try sim.send(chunk(2, [(80, 30)], ends: true, ink: .red), as: d)
        XCTAssertNil(sim.publicView().liveStrokeID)
        XCTAssertEqual(sheet(sim).strokes.map(\.id), [1, 2])
        try sim.send(.undo(strokeID: 2), as: d)
        XCTAssertEqual(sheet(sim).strokes.map(\.id), [1])
        try sim.send(.clear, as: d)
        XCTAssertTrue(sheet(sim).strokes.isEmpty)
        XCTAssertEqual(sim.publicView().lastStrokeID, 2)
        XCTAssertEqual(sim.publicView().inkLeft, 100)

        // The next round's page starts blank but stroke ids keep counting up.
        try sim.send(chunk(3, [(1, 1)]), as: d)
        try sim.send(.giveUp, as: d)
        XCTAssertNil(sim.publicView().liveStrokeID, "the live stroke is finished at the reveal")
        try advance(&sim, Sketch.Timing.reveal)
        XCTAssertTrue(sheet(sim).strokes.isEmpty)
        let d2 = drawer(sim)
        try sim.send(.choose(0), as: d2)
        try assertRejected(&sim, chunk(3, [(1, 1)]), as: d2)
        try sim.send(chunk(4, [(1, 1)]), as: d2)
    }

    /// A long scribble streamed as real chunks keeps the public view far below SharePlay's 32 KB message size
    /// (views travel base64-encoded inside a JSON envelope, so the wire size is about 4/3 of this).
    func testPublicViewStaysSmallDuringALongScribble() throws {
        var sim = Sim(playerCount: 8, seed: 31)
        let d = drawer(sim)
        try sim.send(.choose(2), as: d)
        for g in guessers(sim) {
            for n in 0..<6 { try sim.send(.guess("a long and silly guess \(n)"), as: g) }
        }
        var rng = GameRNG(seed: 7)
        var x = 2000, y = 2000
        var largest = 0, largestPrivate = 0
        for stroke in 0..<200 {
            let chunks = 1 + stroke % 30
            for c in 0..<chunks {
                var pts: [(Int, Int)] = []
                for _ in 0..<10 {
                    x = min(max(x + rng.int(in: -120...120), 0), 4095)
                    y = min(max(y + rng.int(in: -120...120), 0), 4095)
                    pts.append((x, y))
                }
                let action = chunk(stroke, pts, ends: c == chunks - 1, ink: SketchInk.colours[stroke % 8])
                do { try sim.send(action, as: d) } catch { /* a full page refuses new strokes */ }
                if c == chunks - 1 || c % 4 == 0 {
                    largest = max(largest, try GameCoding.encode(sim.publicView()).count)
                    largestPrivate = max(largestPrivate, try GameCoding.encode(sim.privateView(for: d)).count)
                }
            }
        }
        print("Sketch: largest views during the scribble: public \(largest) bytes, private \(largestPrivate) bytes")
        XCTAssertLessThan(largest, 4_000, "the public view carries only the stroke in progress (\(largest) bytes)")
        XCTAssertLessThan(largestPrivate, 16_000, "largest private view was \(largestPrivate) bytes")
        XCTAssertLessThanOrEqual(sim.state.page.pointCount, SketchLimits.pointsPerDrawing)
        // A typical chunk action is tiny.
        let action = chunk(999, Array(repeating: (4095, 4095), count: 8))
        XCTAssertLessThan(try GameCoding.encode(action).count, 120)
    }

    /// While a stroke is drawn only the public view changes, and it holds just the newest strokes, so the host
    /// (which re-sends a view only when its bytes change) no longer re-sends the whole drawing with every chunk.
    func testDrawingSendsOnlyWhatChanged() throws {
        var sim = Sim(playerCount: 6, seed: 8)
        let d = drawer(sim)
        try sim.send(.choose(1), as: d)
        var rng = GameRNG(seed: 11)
        var lastPublic = try GameCoding.encode(sim.publicView())
        var lastPrivate = try Dictionary(uniqueKeysWithValues: sim.ids.map { ($0, try GameCoding.encode(sim.privateView(for: $0))) })
        var sent = 0, wholePageEveryTime = 0, privateResends = 0
        // About 1,000 points: a busy drawing that still fits the page without compacting.
        for stroke in 0..<30 {
            var x = rng.int(in: 400...3600), y = rng.int(in: 400...3600)
            for c in 0..<6 {
                var pts: [(Int, Int)] = []
                for _ in 0..<6 {
                    x = min(max(x + rng.int(in: -90...90), 0), 4095)
                    y = min(max(y + rng.int(in: -90...90), 0), 4095)
                    pts.append((x, y))
                }
                try sim.send(chunk(stroke, pts, ends: c == 5), as: d)
                // What the host sends: each view whose bytes changed, to everyone else.
                let pub = try GameCoding.encode(sim.publicView())
                if pub != lastPublic { sent += pub.count * (sim.ids.count - 1) }
                lastPublic = pub
                var privateChanged = false
                for p in sim.ids where p != sim.ids[0] {
                    let priv = try GameCoding.encode(sim.privateView(for: p))
                    if priv != lastPrivate[p] { sent += priv.count; privateChanged = true }
                    lastPrivate[p] = priv
                }
                if privateChanged { privateResends += 1 }
                // The old way: the whole page in the public view with every chunk.
                var old = sim.publicView()
                old.strokes = sim.state.page.strokes
                wholePageEveryTime += try GameCoding.encode(old).count * (sim.ids.count - 1)
                if privateChanged { XCTAssertEqual(c, 5, "the private views change only when a stroke ends") }
                XCTAssertLessThan(pub.count, 3_000, "the public view holds only the newest strokes")
            }
        }
        print("Sketch: drawing sent \(sent) bytes; re-sending the whole page would have sent \(wholePageEveryTime)")
        XCTAssertGreaterThan(privateResends, 0)
        XCTAssertLessThan(privateResends, 20, "strokes settle into the private views a few at a time")
        XCTAssertLessThan(sent * 4, wholePageEveryTime)
    }

    /// Every phone, including one that joins late with just the latest pair of views, sees the host's page.
    func testSheetMatchesTheHostsPageAtEveryStep() throws {
        var sim = Sim(playerCount: 3, seed: 21)
        let d = drawer(sim)
        try sim.send(.choose(0), as: d)
        func check(_ note: String, line: UInt = #line) {
            for p in sim.ids {
                let sheet = Sketch.Sheet(sim.publicView(), sim.privateView(for: p))
                XCTAssertEqual(sheet.strokes, sim.state.page.strokes, note, line: line)
                XCTAssertEqual(sheet.liveStrokeID, sim.state.page.liveStrokeID, note, line: line)
                XCTAssertEqual(sheet.lastStrokeID, sim.state.page.lastStrokeID, note, line: line)
            }
        }
        check("blank page")
        try sim.send(chunk(0, [(10, 10), (900, 400)]), as: d)
        check("one live stroke")
        try sim.send(chunk(0, [(1200, 1200)], ends: true), as: d)
        try sim.send(chunk(1, [(5, 5), (60, 60)], ink: .red), as: d)
        check("one finished, one live")
        try sim.send(.undo(strokeID: 1), as: d)
        check("live stroke undone")
        try sim.send(chunk(2, [(5, 5), (60, 60)], ends: true), as: d)
        try sim.send(.giveUp, as: d)
        check("reveal")
        XCTAssertEqual(sheet(sim).strokes.map(\.id), [0, 2])
    }

    /// The host sends the private view before the public one, so strokes that just settled can briefly be in both.
    func testSheetShowsAStrokeOnceWhileTheViewsCatchUp() throws {
        var sim = Sim(playerCount: 3, seed: 22)
        let d = drawer(sim)
        let g = guessers(sim)[0]
        try sim.send(.choose(0), as: d)
        var id = 0
        while sim.privateView(for: g).page.isEmpty {
            try sim.send(chunk(id, [(10, 10), (900, 400 + id * 20)]), as: d)
            let stalePublic = sim.publicView()
            try sim.send(chunk(id, [(1200, 1200)], ends: true), as: d)
            let between = Sketch.Sheet(stalePublic, sim.privateView(for: g))
            XCTAssertEqual(between.strokes.map(\.id), Array(0...id), "each stroke shows once")
            id += 1
        }
        // The settled copies (from the newer private view) win over the stale public view's.
        XCTAssertEqual(Sketch.Sheet(sim.publicView(), sim.privateView(for: g)).strokes, sim.state.page.strokes)
        XCTAssertNil(Sketch.Sheet(sim.publicView(), sim.privateView(for: g)).liveStrokeID)
        XCTAssertTrue(sim.publicView().strokes.isEmpty)
    }

    // MARK: Leaving

    func testDrawerLeavesWhileChoosing() throws {
        var sim = Sim(playerCount: 3, seed: 12)
        let d = drawer(sim)
        try sim.playerLeft(d)
        let v = sim.publicView()
        XCTAssertEqual(v.phase, .choosing)
        XCTAssertNotEqual(v.drawer, d)
        XCTAssertEqual(v.round, 2)
        XCTAssertTrue(sim.effects.contains(.announce("\(sim.state.names[d]!) left, so the next player draws.")))
    }

    func testDrawerLeavesWhileDrawingEndsTheRoundAndIsSkippedLater() throws {
        var sim = Sim(playerCount: 3, seed: 12)
        let d = drawer(sim)
        try sim.send(.choose(0), as: d)
        try sim.send(chunk(0, [(1, 1), (2, 2)]), as: d)
        let g = guessers(sim)[0]
        try sim.send(.award(g), as: d)
        try sim.playerLeft(d)
        let v = sim.publicView()
        XCTAssertEqual(v.phase, .reveal)
        XCTAssertEqual(v.summary?.drawerPoints, 0)
        XCTAssertEqual(sim.state.scores[g], 100, "the guesser keeps their points")
        XCTAssertNil(v.liveStrokeID)
        // Play on: the leaver never draws again.
        while sim.result == nil {
            try advance(&sim, Sketch.Timing.reveal)
            guard sim.result == nil else { break }
            XCTAssertNotEqual(drawer(sim), d)
            try sim.send(.choose(0), as: drawer(sim))
            try sim.send(.giveUp, as: drawer(sim))
        }
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.standings.first { $0.playerID == d }?.detail, "Left")
    }

    func testLastUnsolvedGuesserLeavingEndsTheRound() throws {
        var sim = Sim(playerCount: 4, seed: 14)
        let d = drawer(sim)
        try sim.send(.choose(0), as: d)
        let gs = guessers(sim)
        try sim.send(.award(gs[0]), as: d)
        try sim.send(.award(gs[1]), as: d)
        XCTAssertEqual(sim.publicView().phase, .drawing)
        try sim.playerLeft(gs[2])
        XCTAssertEqual(sim.publicView().phase, .reveal)
        XCTAssertEqual(sim.publicView().summary?.note, "Everyone got it!")
    }

    func testGuesserLeavingWithNobodySolvedKeepsDrawing() throws {
        var sim = Sim(playerCount: 4, seed: 14)
        let d = drawer(sim)
        try sim.send(.choose(0), as: d)
        try sim.playerLeft(guessers(sim)[0])
        XCTAssertEqual(sim.publicView().phase, .drawing)
        XCTAssertEqual(guessers(sim).count, 2)
    }

    func testLeavingDuringRevealAndDownToOnePlayer() throws {
        var sim = Sim(playerCount: 3, seed: 15)
        let d = drawer(sim)
        try sim.send(.choose(0), as: d)
        try sim.send(.giveUp, as: d)
        let gs = guessers(sim)
        try sim.playerLeft(gs[0])
        XCTAssertEqual(sim.publicView().phase, .reveal)
        XCTAssertNil(sim.result)
        try sim.playerLeft(gs[1])
        XCTAssertEqual(sim.publicView().phase, .gameOver)
        XCTAssertNotNil(sim.result)
        // Leaving again or a stray tick changes nothing.
        let before = try GameCoding.encode(sim.state)
        try sim.playerLeft(gs[1])
        try sim.tick(5)
        XCTAssertEqual(try GameCoding.encode(sim.state), before)
    }

    func testCoopPartnerLeavingEndsTheGame() throws {
        var sim = Sim(playerCount: 2, seed: 15)
        try sim.send(.choose(0), as: drawer(sim))
        try sim.playerLeft(guessers(sim)[0])
        XCTAssertNotNil(sim.result)
    }

    func testStrayTicksAreHarmless() throws {
        var sim = Sim(playerCount: 3, seed: 3)
        try sim.tick(.nan)
        try sim.tick(-4)
        XCTAssertEqual(sim.publicView().secondsLeft, 15)
        try sim.tick(.infinity)
        XCTAssertEqual(sim.publicView().phase, .drawing)
        _ = try sim.codableRoundTrip()
    }

    // MARK: Coding

    func testCodableRoundTripAtEveryPhase() throws {
        var sim = Sim(playerCount: 3, seed: 40)
        _ = try sim.codableRoundTrip()
        try sim.send(.choose(0), as: drawer(sim))
        try sim.send(chunk(0, [(1, 1), (300, 300)]), as: drawer(sim))
        try sim.send(.guess("hello"), as: guessers(sim)[0])
        let mid = try sim.codableRoundTrip()
        XCTAssertEqual(Sketch.publicView(mid), sim.publicView())
        try sim.send(.giveUp, as: drawer(sim))
        _ = try sim.codableRoundTrip()
        for p in sim.ids {
            let pv = sim.privateView(for: p)
            XCTAssertEqual(try GameCoding.decode(Sketch.PrivateView.self, from: GameCoding.encode(pv)), pv)
        }
        let pub = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(Sketch.PublicView.self, from: GameCoding.encode(pub)), pub)
        for action: Sketch.Action in [.choose(1), chunk(3, [(1, 2)], ends: true), .undo(strokeID: 3), .clear,
                                      .award(PlayerID("p1")), .revoke(PlayerID("p2")), .giveUp, .guess("hi")] {
            XCTAssertEqual(try GameCoding.decode(Sketch.Action.self, from: GameCoding.encode(action)), action)
        }
    }

    // MARK: Words

    func testWordList() {
        let all = SketchWords.easy + SketchWords.medium + SketchWords.hard
        XCTAssertGreaterThanOrEqual(all.count, 400)
        XCTAssertEqual(Set(all).count, all.count, "duplicates: \(Dictionary(grouping: all, by: { $0 }).filter { $1.count > 1 }.keys)")
        for w in all {
            XCTAssertTrue(w.allSatisfy { ($0 >= "a" && $0 <= "z") || $0 == " " || $0 == "-" }, w)
            XCTAssertEqual(w, w.trimmingCharacters(in: .whitespaces), w)
            XCTAssertLessThanOrEqual(w.count, 22, w)
            XCTAssertEqual(GuessMatcher.match(w, word: w), .correct, w)
        }
        XCTAssertGreaterThanOrEqual(SketchWords.easy.count, 120)
        XCTAssertGreaterThanOrEqual(SketchWords.hard.count, 80)
    }

    func testWordsDoNotRepeatWithinAMatch() throws {
        var sim = Sim(playerCount: 8, seed: 50)
        var offered: [String] = []
        while sim.result == nil {
            let d = drawer(sim)
            offered += sim.privateView(for: d).options.map(\.word)
            try sim.send(.choose(0), as: d)
            try sim.send(.giveUp, as: d)
            try advance(&sim, Sketch.Timing.reveal)
        }
        XCTAssertEqual(Set(offered).count, offered.count)
    }
}
