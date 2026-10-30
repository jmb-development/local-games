import XCTest
import GameCore
import Cards
@testable import Cheat

final class CheatBotTests: XCTestCase {
    /// A seat that makes uniformly random legal moves: 1–4 random cards on its turn, and in a window it calls a
    /// third of the time and otherwise believes.
    static func randomPlayer(seed: UInt64) -> ScriptedBot<Cheat> {
        let box = CheatRNGBox(seed: seed)
        return ScriptedBot { ctx in
            let mine = ctx.privateView
            if mine.isMyPlay, !mine.hand.isEmpty {
                let count = box.int(1...min(Cheat.maxCardsPerPlay, mine.hand.count))
                return .play(.play(box.shuffled(mine.hand).prefix(count).map { $0 }), after: 0.8)
            }
            if mine.canPass {
                return .play(box.int(0...2) == 0 ? .callCheat : .pass, after: 1.5)
            }
            return .wait
        }
    }

    // MARK: Decisions

    func testCallsAnImpossibleClaim() {
        // Ben holds three aces; Ava claims two aces: at most one can be real.
        var t = RiggedTable(hands: ["2C 3C 4C 5C", "AH AD AC 9S 9D"], turn: 0, rank: .ace)
        var bot = CheatBot(me: t[1], skill: .expert, seed: 1)
        _ = bot.act(ctx(t, 1))
        try! t.play("2C 3C", as: 0)
        let decision = bot.act(ctx(t, 1))
        XCTAssertEqual(decision.actions, [.callCheat])
        XCTAssertLessThan(decision.delay, Double(Cheat.challengeSeconds) - 1)
    }

    func testRemembersItsOwnCardsOnThePile() {
        // Ava plays two real aces; later Ben claims three aces: impossible, Ava knows two are in the pile.
        var t = RiggedTable(hands: ["AH AD 7C 8C 9C", "AS 2D 3D 4D 5D"], turn: 0, rank: .ace)
        var bot = CheatBot(me: t[0], skill: .expert, seed: 1)
        _ = bot.act(ctx(t, 0))
        try! t.play("AH AD", as: 0)
        _ = bot.act(ctx(t, 0))
        XCTAssertEqual(bot.pileKnown, Set(Card.list("AH AD")!))
        try! t.tick()                                         // nobody calls; Ben's turn, twos
        t.state.rank = .ace                                    // (rig: Ben claims aces)
        _ = bot.act(ctx(t, 0))
        try! t.play("2D 3D 4D", as: 1)
        XCTAssertEqual(bot.act(ctx(t, 0)).actions, [.callCheat])
    }

    func testAlwaysCallsSomeonesLastCards() {
        var t = RiggedTable(hands: ["KC 2C", "AH 9S 9D 4C"], turn: 0, rank: .king)
        var bot = CheatBot(me: t[1], skill: .expert, seed: 1)
        _ = bot.act(ctx(t, 1))
        try! t.play("KC 2C", as: 0)
        XCTAssertEqual(bot.act(ctx(t, 1)).actions, [.callCheat])
    }

    func testTellsTheTruthWithTheRightCardsAndBluffsWithSpareOnes() {
        let t = RiggedTable(hands: ["7H 7D 2C 9S", "AH 9D 4C"], turn: 0, rank: .seven)
        var bot = CheatBot(me: t[0], skill: .expert, seed: 3)
        let play = bot.choosePlay(t.view, hand: t.hand(0))
        XCTAssertTrue(Set(Card.list("7H 7D")!).isSubset(of: Set(play)))

        // No sevens: one card, and not the rank it is about to be asked for (2 players: its next rank is nine).
        let u = RiggedTable(hands: ["9H 2C 3C KD", "AH 9D 4C"], turn: 0, rank: .seven)
        var bot2 = CheatBot(me: u[0], skill: .expert, seed: 3)
        let bluff = bot2.choosePlay(u.view, hand: u.hand(0))
        XCTAssertEqual(bluff.count, 1)
        XCTAssertNotEqual(bluff.first?.rank, .nine)
    }

    func testHypergeometric() {
        XCTAssertEqual(CheatBot.atLeast(0, successes: 4, draws: 5, population: 40), 1)
        XCTAssertEqual(CheatBot.atLeast(3, successes: 2, draws: 5, population: 40), 0)
        // Drawing every card guarantees every success.
        XCTAssertEqual(CheatBot.atLeast(2, successes: 2, draws: 10, population: 10), 1, accuracy: 1e-9)
        let one = CheatBot.atLeast(1, successes: 4, draws: 10, population: 40)
        XCTAssertEqual(one, 1 - (30.0 / 40 * 29 / 39 * 28 / 38 * 27 / 37), accuracy: 1e-9)
    }

    // MARK: Arena

    @MainActor
    func testAllBotMatchesFinishWithoutRejections() async throws {
        let skills: [BotSkill] = [.easy, .medium, .hard, .expert, BotSkill(level: 0.3)]
        for count in [2, 3, 4, 6, 8] {
            for seed in 1...UInt64(5) {
                let table = (0..<count).map { skills[(Int(seed) + $0) % skills.count] }
                let arena = BotArena<Cheat>(skills: table, seed: seed &* 17 &+ UInt64(count))
                let result = try XCTUnwrap(arena.run(timeLimit: 7200), "\(count) players, seed \(seed)")
                XCTAssertEqual(result.standings.count, count)
                XCTAssertTrue(arena.rejections.isEmpty, "\(count) players, seed \(seed): \(arena.rejections)")
            }
        }
    }

    @MainActor
    func testExpertBeatsEasyHeadToHead() async throws {
        let wins = try headToHead(.expert, vs: .easy, games: 60)
        print("Cheat 2p: expert beat easy in \(wins) of 60")
        XCTAssertGreaterThan(wins, 40)
    }

    @MainActor
    func testHardBeatsMedium() async throws {
        let wins = try headToHead(.hard, vs: .medium, games: 60)
        print("Cheat 2p: hard beat medium in \(wins) of 60")
        XCTAssertGreaterThan(wins, 30)
    }

    @MainActor
    func testExpertCrushesRandom() async throws {
        let wins = try headToHead(.expert, vsRandom: true, games: 40)
        print("Cheat 2p: expert beat random in \(wins) of 40")
        XCTAssertGreaterThanOrEqual(wins, 36)
    }

    @MainActor
    func testExpertWinsMoreThanItsShareAtAFourPlayerTable() async throws {
        var wins = 0
        let games = 40
        for seed in 1...UInt64(games) {
            let seat = Int(seed % 4)
            let skills = (0..<4).map { $0 == seat ? BotSkill.expert : .easy }
            let arena = BotArena<Cheat>(skills: skills, seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 7200))
            XCTAssertTrue(arena.rejections.isEmpty)
            if result.winners == [arena.ids[seat]] { wins += 1 }
        }
        print("Cheat 4p: expert won \(wins) of \(games) against three easy bots")
        XCTAssertGreaterThan(wins, 18)
    }

    @MainActor
    func testUsesTheChallengeWindowLikeAPerson() async throws {
        // Bots answer inside the window, not instantly: every window closes after someone reacted, and the match
        // takes a human-like while.
        let arena = BotArena<Cheat>(skills: [.medium, .hard, .expert], seed: 5)
        XCTAssertNotNil(arena.run(timeLimit: 7200))
        let plays = arena.state.playCount
        XCTAssertGreaterThan(plays, 5)
        XCTAssertGreaterThan(arena.now, Double(plays) * 1.2)
        XCTAssertLessThan(arena.now, Double(plays) * 12)
    }

    @MainActor
    func testSameSeedSameGame() async throws {
        func play() throws -> (GameResult, Int) {
            let arena = BotArena<Cheat>(skills: [.medium, .hard, .easy], seed: 21)
            return (try XCTUnwrap(arena.run(timeLimit: 7200)), arena.state.playCount)
        }
        let a = try play(), b = try play()
        XCTAssertEqual(a.0, b.0)
        XCTAssertEqual(a.1, b.1)
    }

    @MainActor
    func testSurvivesPlayersLeavingMidGame() async throws {
        for seed in 1...UInt64(6) {
            let arena = BotArena<Cheat>(skills: [.expert, .easy, .medium, .hard], seed: seed)
            arena.advance(by: 10 + Double(seed))
            arena.playerLeft(arena.ids[Int(seed) % 4])
            arena.advance(by: 7)
            arena.playerLeft(arena.ids[(Int(seed) + 2) % 4])
            XCTAssertNotNil(arena.run(timeLimit: 7200), "seed \(seed)")
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
        }
    }

    /// One seat is a "human" driven by the test: it plays one card (true if it can) and never calls. The bots
    /// wait for it, judge its claims, and the match ends.
    @MainActor
    func testPlaysAlongsideAHumanSeat() async throws {
        for seed in 1...UInt64(4) {
            var players = [PlayerInfo].sample(3)
            players[1].isBot = true
            players[2].isBot = true
            let human = players[0].id
            let arena = BotArena<Cheat>(players: players,
                                        seats: [players[1].id: .bot(.expert), players[2].id: .bot(.medium)], seed: seed)
            var humanPlays = 0, steps = 0
            while !arena.isOver, steps < 20_000 {
                steps += 1
                let mine = arena.privateView(for: human)
                if mine.isMyPlay {
                    arena.advance(by: 1.5)
                    let rank = arena.publicView().currentRank
                    let card = mine.hand.first { $0.rank == rank } ?? mine.hand[0]
                    try arena.send(.play([card]), as: human)
                    humanPlays += 1
                } else if !arena.step() {
                    XCTFail("stalled on seed \(seed)")
                    break
                }
            }
            XCTAssertTrue(arena.isOver, "seed \(seed)")
            XCTAssertGreaterThan(humanPlays, 0)
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
        }
    }

    // MARK: Helpers

    @MainActor
    func headToHead(_ a: BotSkill, vs b: BotSkill = .easy, vsRandom: Bool = false, games: Int) throws -> Int {
        var wins = 0
        for seed in 1...UInt64(games) {
            var players = [PlayerInfo].sample(2)
            for i in players.indices { players[i].isBot = true }
            let first = seed % 2 == 0
            let mine = players[first ? 0 : 1].id, theirs = players[first ? 1 : 0].id
            let seats: [PlayerID: BotArena<Cheat>.Seat] = [
                mine: .bot(a),
                theirs: vsRandom ? .custom(Self.randomPlayer(seed: seed &+ 500)) : .bot(b),
            ]
            let arena = BotArena<Cheat>(players: players, seats: seats, seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 7200), "seed \(seed)")
            if !vsRandom { XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)") }
            if result.winners == [mine] { wins += 1 }
        }
        return wins
    }

    func ctx(_ t: RiggedTable, _ i: Int, skill: BotSkill = .expert) -> BotContext<Cheat> {
        BotContext(me: t[i], players: .sample(t.state.seats.count), publicView: t.view, privateView: t.priv(i),
                   localState: NoLocalState(), skill: skill, now: 0)
    }
}

/// Shared, lock-protected RNG for `ScriptedBot` closures.
final class CheatRNGBox: @unchecked Sendable {
    private var rng: GameRNG
    private let lock = NSLock()
    init(seed: UInt64) { rng = GameRNG(seed: seed) }
    func int(_ range: ClosedRange<Int>) -> Int {
        lock.lock(); defer { lock.unlock() }
        return rng.int(in: range)
    }
    func shuffled<T>(_ items: [T]) -> [T] {
        lock.lock(); defer { lock.unlock() }
        return rng.shuffled(items)
    }
}
