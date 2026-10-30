import XCTest
import GameCore
import Cards
@testable import CrazyEights

final class CrazyEightsBotTests: XCTestCase {
    /// A seat that plays a uniformly random legal move (any playable card, a random suit for an 8; else draw or pass).
    static func randomPlayer(seed: UInt64) -> ScriptedBot<C8> {
        let box = C8RNGBox(seed: seed)
        return ScriptedBot { ctx in
            guard ctx.publicView.currentPlayer == ctx.me, !ctx.publicView.isOver else { return .wait }
            guard let action = randomLegal(ctx.privateView, box) else { return .wait }
            return .play(action, after: 0.3)
        }
    }

    static func randomLegal(_ mine: C8.PrivateView, _ box: C8RNGBox) -> C8.Action? {
        if let card = box.pick(mine.playable) {
            return .play(card, declaredSuit: card.rank == .eight ? box.pick(Suit.allCases) : nil)
        }
        if mine.canDraw { return .draw }
        if mine.canPass { return .pass }
        return nil
    }

    // MARK: Decisions

    func testGoesOutWhenItCan() {
        var bot = CrazyEightsBot(me: PlayerID("p1"), skill: .expert, seed: 1)
        let state = craftedState(hands: ["5H", "2C 3C 4C"], top: "9H")
        let action = bot.choose(C8.publicView(state), C8.privateView(state, for: state.seats[0]), rejected: false)
        XCTAssertEqual(action, .play(card("5H"), declaredSuit: nil))
    }

    func testExpertKeepsItsEightAndNamesItsLongSuit() {
        let state = craftedState(hands: ["8S 4H 2D 5D 9D KD", "2C 3C 4C 5C 6C"], top: "4C")
        var bot = CrazyEightsBot(me: state.seats[0], skill: .expert, seed: 1)
        let pub = C8.publicView(state), priv = C8.privateView(state, for: state.seats[0])
        // 4H switches by rank; spending the 8 this early would waste it.
        XCTAssertEqual(bot.choose(pub, priv, rejected: false), .play(card("4H"), declaredSuit: nil))

        // Only the 8 fits: it names diamonds, the suit the bot holds most of.
        let forced = craftedState(hands: ["8S 2D 5D 9D KH", "2C 3C 4C 5C 6C"], top: "4C")
        let action = bot.choose(C8.publicView(forced), C8.privateView(forced, for: forced.seats[0]), rejected: false)
        XCTAssertEqual(action, .play(card("8S"), declaredSuit: .diamonds))
    }

    func testExpertSteersAwayFromTheNextPlayersSuitWhenTheyAreAboutToGoOut() {
        // The next player drew on spades earlier (so is probably out of spades) and has one card left.
        var bot = CrazyEightsBot(me: PlayerID("p1"), skill: .expert, seed: 1)
        var state = craftedState(hands: ["3S 3H 6H KH QH", "9H 2C"], top: "3H", drawPile: "4D 5D 6D 7D", turn: 1)
        state.currentSuit = .spades
        state.discardPile = [card("10S")]
        _ = bot.act(context(state, for: state.seats[0]))
        _ = try? act(&state, .draw, as: state.seats[1])                 // p2 can't follow spades: draws 4D, passes
        _ = bot.act(context(state, for: state.seats[0]))
        XCTAssertEqual(bot.voids[state.seats[1]], [.spades])
        // Now p2 is down to one card... (hand-crafted) and it's the bot's turn on a 3♥/3♠ choice.
        state.hands[state.seats[1]] = cards("9H")
        state.discardPile = [card("3D")]
        state.currentSuit = .diamonds
        state.turn = 0
        let action = bot.choose(C8.publicView(state), C8.privateView(state, for: state.seats[0]), rejected: false)
        XCTAssertEqual(action, .play(card("3S"), declaredSuit: nil), "switch to the suit the next player lacks")
    }

    func testDrawsOrPassesWhenNothingFits() {
        var bot = CrazyEightsBot(me: PlayerID("p1"), skill: .expert, seed: 1)
        var state = craftedState(hands: ["2C 3C", "4D"], top: "9H", drawPile: "5S")
        XCTAssertEqual(bot.choose(C8.publicView(state), C8.privateView(state, for: state.seats[0]), rejected: false), .draw)
        state.drawPile = Deck(cards: [])
        XCTAssertEqual(bot.choose(C8.publicView(state), C8.privateView(state, for: state.seats[0]), rejected: false), .pass)
    }

    func testRandomMoveChanceFallsWithSkill() {
        let p = PlayerID("p")
        XCTAssertEqual(CrazyEightsBot(me: p, skill: .expert, seed: 1).randomMoveChance, 0)
        XCTAssertGreaterThan(CrazyEightsBot(me: p, skill: .easy, seed: 1).randomMoveChance,
                             CrazyEightsBot(me: p, skill: .hard, seed: 1).randomMoveChance)
    }

    // MARK: Arena

    @MainActor
    func testAllBotMatchesFinishWithoutRejections() async throws {
        let skills: [BotSkill] = [.easy, .medium, .hard, .expert, BotSkill(level: 0.6)]
        var games = 0
        for count in 2...6 {
            for seed in 1...UInt64(8) {
                let table = (0..<count).map { skills[(Int(seed) + $0) % skills.count] }
                let arena = BotArena<C8>(skills: table, seed: seed &* 31 &+ UInt64(count))
                let result = try XCTUnwrap(arena.run(timeLimit: 1800), "\(count) players, seed \(seed)")
                XCTAssertEqual(result.standings.count, count)
                XCTAssertTrue(arena.rejections.isEmpty, "\(count) players, seed \(seed): \(arena.rejections)")
                // Human-paced: about a second per move, never a stall.
                let moves = arena.acceptedActions.values.reduce(0, +)
                XCTAssertGreaterThanOrEqual(arena.now, Double(moves) * BotThinkTime.obvious.lowerBound - 0.01)
                games += 1
            }
        }
        XCTAssertEqual(games, 40)
    }

    @MainActor
    func testExpertBeatsEasyHeadToHead() async throws {
        let wins = try headToHead(.expert, vs: .easy, games: 160)
        print("Crazy Eights 2p: expert beat easy in \(wins) of 160")
        XCTAssertGreaterThan(wins, 100)          // about 74% over 600 games
    }

    @MainActor
    func testExpertBeatsRandomAtAFourPlayerTable() async throws {
        // One expert and three random players: a fair share would be 25% of wins.
        var wins = 0
        let games = 80
        for seed in 1...UInt64(games) {
            var players = [PlayerInfo].sample(4)
            for i in players.indices { players[i].isBot = true }
            let seat = Int(seed % 4)
            var seats: [PlayerID: BotArena<C8>.Seat] = [:]
            for (i, p) in players.enumerated() {
                seats[p.id] = i == seat ? .bot(.expert) : .custom(Self.randomPlayer(seed: seed &* 7 &+ UInt64(i)))
            }
            let arena = BotArena<C8>(players: players, seats: seats, seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 1800))
            if result.winners == [players[seat].id] { wins += 1 }
            XCTAssertTrue(arena.rejections.isEmpty)
        }
        print("Crazy Eights 4p: expert won \(wins) of \(games) against three random players")
        XCTAssertGreaterThan(wins, 24)
    }

    @MainActor
    func testStrengthGrowsWithSkill() async throws {
        let easyVsRandom = try headToHead(.easy, vsRandom: true, games: 160)
        let expertVsRandom = try headToHead(.expert, vsRandom: true, games: 160)
        print("Crazy Eights 2p vs random: easy \(easyVsRandom)/160, expert \(expertVsRandom)/160")
        // Crazy Eights is mostly luck: over 600 games expert wins about 59% against random play, easy about 36%.
        XCTAssertGreaterThan(expertVsRandom, easyVsRandom + 20)
        XCTAssertGreaterThan(expertVsRandom, 80)
    }

    @MainActor
    func testSameSeedSameGame() async throws {
        func play() throws -> (GameResult, Int) {
            let arena = BotArena<C8>(skills: [.medium, .hard, .easy], seed: 99)
            let result = try XCTUnwrap(arena.run(timeLimit: 1800))
            return (result, arena.acceptedActions.values.reduce(0, +))
        }
        let a = try play(), b = try play()
        XCTAssertEqual(a.0, b.0)
        XCTAssertEqual(a.1, b.1)
    }

    @MainActor
    func testSurvivesPlayersLeavingMidGame() async throws {
        for seed in 1...UInt64(6) {
            let arena = BotArena<C8>(skills: [.expert, .easy, .medium, .hard], seed: seed)
            arena.advance(by: 6)
            arena.playerLeft(arena.ids[Int(seed) % 4])
            arena.advance(by: 4)
            arena.playerLeft(arena.ids[(Int(seed) + 1) % 4])
            XCTAssertNotNil(arena.run(timeLimit: 1800), "seed \(seed)")
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
        }
    }

    /// One seat is a "human" driven by the test (it plays the first legal option after the bots); the bots wait
    /// for it, never act out of turn, and the match ends normally.
    @MainActor
    func testPlaysAlongsideAHumanSeat() async throws {
        for seed in 1...UInt64(6) {
            var players = [PlayerInfo].sample(3)
            players[1].isBot = true
            players[2].isBot = true
            let human = players[0].id
            let arena = BotArena<C8>(players: players,
                                     seats: [players[1].id: .bot(.hard), players[2].id: .bot(.easy)], seed: seed)
            var humanMoves = 0
            var guardSteps = 0
            while !arena.isOver, guardSteps < 5000 {
                guardSteps += 1
                if arena.publicView().currentPlayer == human {
                    let mine = arena.privateView(for: human)
                    let action: C8.Action = mine.playable.first.map {
                        .play($0, declaredSuit: $0.rank == .eight ? .hearts : nil)
                    } ?? (mine.canDraw ? .draw : .pass)
                    arena.advance(by: 2)        // a human takes a moment; the bots must sit still meanwhile
                    XCTAssertEqual(arena.publicView().currentPlayer, human)
                    try arena.send(action, as: human)
                    humanMoves += 1
                } else if !arena.step() {
                    XCTFail("stalled on seed \(seed)")
                    break
                }
            }
            XCTAssertTrue(arena.isOver, "seed \(seed)")
            XCTAssertGreaterThan(humanMoves, 0)
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
        }
    }

    // MARK: Helpers

    /// Two-player games with alternating seats: how many `a` won.
    @MainActor
    func headToHead(_ a: BotSkill, vs b: BotSkill = .easy, vsRandom: Bool = false, games: Int) throws -> Int {
        var wins = 0
        for seed in 1...UInt64(games) {
            var players = [PlayerInfo].sample(2)
            for i in players.indices { players[i].isBot = true }
            let first = seed % 2 == 0
            let mine = players[first ? 0 : 1].id, theirs = players[first ? 1 : 0].id
            let seats: [PlayerID: BotArena<C8>.Seat] = [
                mine: .bot(a),
                theirs: vsRandom ? .custom(Self.randomPlayer(seed: seed &+ 1000)) : .bot(b),
            ]
            let arena = BotArena<C8>(players: players, seats: seats, seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 1800), "seed \(seed)")
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
            if result.winners == [mine] { wins += 1 }
        }
        return wins
    }

    func context(_ state: C8.State, for player: PlayerID, skill: BotSkill = .expert) -> BotContext<C8> {
        BotContext(me: player, players: .sample(state.seats.count), publicView: C8.publicView(state),
                   privateView: C8.privateView(state, for: player), localState: NoLocalState(), skill: skill, now: 0)
    }
}

/// Shared, lock-protected RNG for `ScriptedBot` closures.
final class C8RNGBox: @unchecked Sendable {
    private var rng: GameRNG
    private let lock = NSLock()
    init(seed: UInt64) { rng = GameRNG(seed: seed) }
    func pick<T>(_ items: [T]) -> T? {
        lock.lock(); defer { lock.unlock() }
        return rng.element(of: items)
    }
}
