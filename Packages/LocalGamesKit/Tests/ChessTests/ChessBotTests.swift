import XCTest
import GameCore
@testable import Chess

/// The computer opponent. Arena matches use a small node budget (`nodeScale`) so debug builds stay quick; the
/// relative strength of the levels is the same.
final class ChessBotTests: XCTestCase {
    /// Node budget multiplier for single decisions: expert gets 30 thousand nodes a move.
    static let scale = 0.01
    /// Node budget multiplier for whole arena games (debug builds search about 90 thousand nodes a second):
    /// expert gets 6 thousand nodes a move, about four plies.
    static let arenaScale = 0.002
    /// `CHESS_BOT_TOURNAMENT=1` plays many more games at a bigger budget (run it in release:
    /// `CHESS_BOT_TOURNAMENT=1 swift test -c release -Xswiftc -enable-testing --filter ChessBotTests`).
    static let tournament = ProcessInfo.processInfo.environment["CHESS_BOT_TOURNAMENT"] == "1"

    final class RNGBox: @unchecked Sendable {
        private var rng: GameRNG
        private let lock = NSLock()
        init(seed: UInt64) { rng = GameRNG(seed: seed) }
        func pick<T>(_ items: [T]) -> T? {
            lock.lock(); defer { lock.unlock() }
            return items.randomElement(using: &rng)
        }
    }

    /// A seat that plays a uniformly random legal move and ignores draw offers (its move declines them).
    static func randomPlayer(seed: UInt64) -> ScriptedBot<Chess> {
        let box = RNGBox(seed: seed)
        return ScriptedBot { ctx in
            guard ctx.publicView.currentPlayer == ctx.me else { return .wait }
            guard let move = box.pick(ChessPresentation.position(ctx.publicView).legalMoves()) else { return .wait }
            return .play(.move(move), after: 0.3)
        }
    }

    static func bot(_ level: Double, _ id: PlayerID, seed: UInt64, scale: Double = arenaScale) -> ChessBot {
        ChessBot(me: id, skill: BotSkill(level: level), seed: seed, nodeScale: scale)
    }

    /// Plays `a` against `b` (`a` in seat 0 of the player list; colours come from the match seed).
    @MainActor
    static func match(_ a: Double, _ b: Double, seed: UInt64,
                      scale: Double = arenaScale) -> (arena: BotArena<Chess>, a: PlayerID, b: PlayerID) {
        let players = [PlayerInfo].sample(2)
        let arena = BotArena<Chess>(players: players,
                                    seats: [players[0].id: .custom(bot(a, players[0].id, seed: seed &* 31 &+ 1, scale: scale)),
                                            players[1].id: .custom(bot(b, players[1].id, seed: seed &* 31 &+ 2, scale: scale))],
                                    seed: seed)
        arena.run(timeLimit: 4 * 3600)
        return (arena, players[0].id, players[1].id)
    }

    /// Points for `player`: 1 a win, 0.5 a draw.
    static func points(_ result: GameResult, _ player: PlayerID) -> Double {
        guard result.winners.contains(player) else { return 0 }
        return result.winners.count == 1 ? 1 : 0.5
    }

    // MARK: Settings

    func testSettingsScaleWithLevel() {
        let levels = stride(from: 0.0, through: 1.0, by: 0.05).map { ChessBot.settings(for: $0) }
        for (a, b) in zip(levels, levels.dropFirst()) {
            XCTAssertLessThanOrEqual(a.maxNodes!, b.maxNodes!)
            XCTAssertLessThanOrEqual(a.maxDepth, b.maxDepth)
            XCTAssertGreaterThanOrEqual(a.temperature, b.temperature)
            XCTAssertGreaterThanOrEqual(a.blunderChance, b.blunderChance)
            XCTAssertLessThanOrEqual(b.maxTime, 1.2 + 1e-9)
        }
        XCTAssertGreaterThan(levels.first!.blunderChance, 0)
        XCTAssertEqual(levels.last!.temperature, 0)
        XCTAssertEqual(levels.last!.blunderChance, 0)
        XCTAssertGreaterThanOrEqual(levels.last!.maxNodes!, 2_500_000)
        XCTAssertEqual(ChessBot.settings(for: 1, nodeScale: 0.01).maxNodes, 30_000)
        XCTAssertTrue(ChessBot.computesOffMainActor)
    }

    func testBotSupportIsOneOpponent() {
        XCTAssertEqual(Chess.botSupport.opponents, 1...1)
        XCTAssertEqual(Chess.botSupport.defaultOpponents, 1)
    }

    // MARK: Single decisions

    /// A context for `me` in the position after `san` (from the start), with an optional draw offer.
    static func context(after san: [String], me: PlayerID, seats: [PlayerID], drawOfferBy: PlayerID? = nil,
                        level: Double = 1) throws -> BotContext<Chess> {
        let players = seats.map { PlayerInfo(id: $0, name: $0.rawValue, avatar: "star.fill", colorIndex: 0) }
        var state = Chess.initialState(players: players, seed: 1)
        state.seats = seats
        for s in san { _ = try Chess.reduce(&state, .action(.move(try XCTUnwrap(state.position.move(fromSAN: s))),
                                                                from: seats[state.position.sideToMove.rawValue])) }
        state.drawOfferBy = drawOfferBy
        return BotContext(me: me, players: players, publicView: Chess.publicView(state),
                          privateView: Chess.privateView(state, for: me), localState: NoLocalState(),
                          skill: BotSkill(level: level), now: 0)
    }

    func testWaitsWhenItIsNotItsMove() throws {
        let w = PlayerID("w"), b = PlayerID("b")
        var bot = ChessBot(me: b, skill: .expert, seed: 1, nodeScale: Self.scale)
        let ctx = try Self.context(after: [], me: b, seats: [w, b])
        XCTAssertTrue(bot.act(ctx).actions.isEmpty)
    }

    func testRecapturesAtOnceAndQuickly() throws {
        // 1. e4 d5 2. exd5 Qxd5 is the natural line; after 1. e4 d5 2. exd5 Black recaptures.
        let w = PlayerID("w"), b = PlayerID("b")
        var bot = ChessBot(me: b, skill: .expert, seed: 3, nodeScale: Self.scale)
        let decision = bot.act(try Self.context(after: ["e4", "d5", "exd5", "Nf6", "c4", "c6", "dxc6"], me: b,
                                                seats: [w, b]))
        guard case let .move(move)? = decision.actions.last else { return XCTFail("no move") }
        XCTAssertEqual(move.to.name, "c6")
        XCTAssertLessThanOrEqual(decision.delay, BotThinkTime.obvious.upperBound)
    }

    func testThinkTimeStaysHumanAndBounded() throws {
        let w = PlayerID("w"), b = PlayerID("b")
        for level in [0.0, 0.5, 1.0] {
            var bot = ChessBot(me: w, skill: BotSkill(level: level), seed: 5, nodeScale: Self.scale)
            for san in [[], ["e4", "e5", "Nf3", "Nc6", "Bc4", "Bc5", "c3", "Nf6", "d4", "exd4"]] {
                let d = bot.act(try Self.context(after: san, me: w, seats: [w, b]))
                XCTAssertFalse(d.actions.isEmpty)
                XCTAssertGreaterThanOrEqual(d.delay, 0.35)
                XCTAssertLessThanOrEqual(d.delay, 3)
            }
        }
    }

    func testDeclinesADrawWhenBetterAndAcceptsWhenLost() throws {
        let w = PlayerID("w"), b = PlayerID("b")
        // White has won a queen for nothing (after 1. e4 e5 2. Qh5 Nc6 3. Qxe5+?? no: use a clean queen grab).
        // 1. e4 d5 2. exd5 Qxd5 3. Nc3 Qa5?? is fine; simplest: Black hangs the queen with 2... Qd6?? 3. Bb5+.
        let line = ["e4", "e5", "Nf3", "Qg5", "Nxg5"]
        // Black (down a queen) to move, White offered a draw: Black takes it.
        var black = ChessBot(me: b, skill: .expert, seed: 1, nodeScale: Self.scale)
        let accept = black.act(try Self.context(after: line, me: b, seats: [w, b], drawOfferBy: w))
        XCTAssertEqual(accept.actions, [.acceptDraw])
        // White (up a queen), Black offers after its move: White declines and plays on.
        var white = ChessBot(me: w, skill: .expert, seed: 1, nodeScale: Self.scale)
        let decline = white.act(try Self.context(after: line + ["d6"], me: w, seats: [w, b], drawOfferBy: b))
        XCTAssertEqual(decline.actions.first, .declineDraw)
        guard case .move? = decline.actions.last else { return XCTFail("no move after declining") }
        // Offer made while it's the offerer's own move (not the bot's): the bot answers without moving.
        var waiting = ChessBot(me: b, skill: .expert, seed: 1, nodeScale: Self.scale)
        let answer = waiting.act(try Self.context(after: line + ["d6"], me: b, seats: [w, b], drawOfferBy: w))
        XCTAssertEqual(answer.actions, [.acceptDraw])
        var winner = ChessBot(me: w, skill: .expert, seed: 1, nodeScale: Self.scale)
        let no = winner.act(try Self.context(after: line, me: w, seats: [w, b], drawOfferBy: b))
        XCTAssertEqual(no.actions, [.declineDraw])
    }

    func testFindsMateInOne() throws {
        // Scholar's mate set-up: 1. e4 e5 2. Bc4 Nc6 3. Qh5 Nf6?? 4. Qxf7#.
        let w = PlayerID("w"), b = PlayerID("b")
        var bot = ChessBot(me: w, skill: .expert, seed: 2, nodeScale: Self.scale)
        let d = bot.act(try Self.context(after: ["e4", "e5", "Bc4", "Nc6", "Qh5", "Nf6"], me: w, seats: [w, b]))
        XCTAssertEqual(d.actions, [.move(Move(uci: "h5f7")!)])
    }

    func testKnowsRepetitionHistoryFromTheMoveList() throws {
        // The FEN alone can't tell a repetition; the bot replays the SAN list. A queen up, it avoids the repeat.
        let w = PlayerID("w"), b = PlayerID("b")
        let line = ["e4", "e5", "Nf3", "Qg5", "Nxg5", "Nc6", "Nf3", "Nb8", "Ng1", "Nc6", "Nf3", "Nb8"]
        var bot = ChessBot(me: w, skill: .expert, seed: 2, nodeScale: Self.scale)
        let d = bot.act(try Self.context(after: line, me: w, seats: [w, b]))
        XCTAssertNotEqual(d.actions.last, .move(Move(uci: "f3g1")!))
    }

    // MARK: Arena matches

    @MainActor
    func testBotOnlyMatchesFinishCleanlyAtEveryLevel() async throws {
        let pairs: [(Double, Double)] = [(0, 0), (0.15, 0.45), (0.45, 0.75), (0.75, 1), (1, 1)]
        var plies: [Int] = []
        for (i, pair) in pairs.enumerated() {
            let seed = UInt64(i + 1)
            // The strongest pairings are the slow ones in debug; give them a smaller budget.
            let (arena, _, _) = Self.match(pair.0, pair.1, seed: seed, scale: pair.1 >= 1 ? 0.0005 : Self.arenaScale)
            let result = try XCTUnwrap(arena.result, "levels \(pair) seed \(seed) stalled at ply \(arena.publicView().moveNumber)")
            XCTAssertTrue(arena.rejections.isEmpty, "levels \(pair): \(arena.rejections)")
            XCTAssertFalse(result.headline.isEmpty)
            plies.append(arena.publicView().moveNumber)
            print("CHESSBOT \(pair): \(result.headline) after \(arena.publicView().moveNumber) plies")
        }
        print("CHESSBOT match lengths (plies): \(plies)")
    }

    @MainActor
    func testExpertCrushesRandomMover() async throws {
        var wins = 0
        let games = Self.tournament ? 20 : 3
        for seed in 1...UInt64(games) {
            let players = [PlayerInfo].sample(2)
            let arena = BotArena<Chess>(players: players,
                                        seats: [players[0].id: .custom(Self.bot(1, players[0].id, seed: seed)),
                                                players[1].id: .custom(Self.randomPlayer(seed: seed))],
                                        seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 4 * 3600), "seed \(seed)")
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
            if result.winners == [players[0].id] { wins += 1 }
        }
        print("CHESSBOT expert vs random: \(wins)/\(games)")
        XCTAssertEqual(wins, games)
    }

    @MainActor
    func testHigherLevelsWinMore() async throws {
        func score(_ strong: Double, _ weak: Double, games: Int) -> Double {
            var total = 0.0
            for seed in 1...UInt64(games) {
                let (arena, a, _) = Self.match(strong, weak, seed: seed + 100,
                                               scale: Self.tournament ? 0.05 : Self.arenaScale)
                XCTAssertTrue(arena.rejections.isEmpty)
                if let r = arena.result { total += Self.points(r, a) }
            }
            return total
        }
        let games = Self.tournament ? 30 : 4
        let expertVsWeak = score(1, 0.2, games: games)
        let midVsWeak = score(0.6, 0.2, games: games)
        print("CHESSBOT expert vs 0.2: \(expertVsWeak)/\(games), 0.6 vs 0.2: \(midVsWeak)/\(games)")
        XCTAssertGreaterThanOrEqual(expertVsWeak, Double(games) * 0.9)
        XCTAssertGreaterThan(midVsWeak, Double(games) * 0.6)
        if Self.tournament {
            let expertVsMid = score(1, 0.6, games: games)
            let midVsZero = score(0.45, 0, games: games)
            print("CHESSBOT expert vs 0.6: \(expertVsMid)/\(games), 0.45 vs 0: \(midVsZero)/\(games)")
            XCTAssertGreaterThan(expertVsMid, Double(games) * 0.6)
        }
    }

    @MainActor
    func testSameSeedSameGame() async throws {
        let one = Self.match(0.3, 0.6, seed: 9).arena
        let two = Self.match(0.3, 0.6, seed: 9).arena
        XCTAssertEqual(one.publicView().sanMoves, two.publicView().sanMoves)
        XCTAssertEqual(one.result?.headline, two.result?.headline)
    }

    /// An expert that offers a draw on every move it may: the weak bot takes it once it is clearly losing.
    final class OfferingBox: @unchecked Sendable {
        private var bot: ChessBot
        private let lock = NSLock()
        init(_ bot: ChessBot) { self.bot = bot }
        func act(_ ctx: BotContext<Chess>) -> BotDecision<Chess.Action> {
            lock.lock(); defer { lock.unlock() }
            var d = bot.act(ctx)
            if ctx.publicView.currentPlayer == ctx.me, ctx.publicView.canOfferDraw[ctx.me] == true,
               case .move? = d.actions.last, !d.actions.contains(.offerDraw), ctx.lastRejection == nil {
                d.actions.insert(.offerDraw, at: d.actions.count - 1)
            }
            return d
        }
    }

    @MainActor
    func testLosingBotAcceptsADrawAndTheMatchEndsAgreed() async throws {
        var agreed = 0
        for seed in 1...3 as ClosedRange<UInt64> {
            let players = [PlayerInfo].sample(2)
            let box = OfferingBox(Self.bot(1, players[0].id, seed: seed))
            let arena = BotArena<Chess>(players: players,
                                        seats: [players[0].id: .custom(ScriptedBot { box.act($0) }),
                                                players[1].id: .custom(Self.bot(0, players[1].id, seed: seed))],
                                        seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 4 * 3600), "seed \(seed)")
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
            if result.headline == Chess.Outcome.agreement.title { agreed += 1 }
            XCTAssertEqual(result.winners.count, 2, "seed \(seed): \(result.headline)")
        }
        XCTAssertEqual(agreed, 3)
    }

    // MARK: A human seat next to a bot

    @MainActor
    func testHumanSeatAgainstBot() async throws {
        let players = [PlayerInfo].sample(2)
        let human = players[0].id, botID = players[1].id
        let arena = BotArena<Chess>(players: players,
                                    seats: [human: .idle, botID: .custom(Self.bot(0.5, botID, seed: 4))],
                                    seed: 4)
        let box = RNGBox(seed: 77)
        var humanMoves = 0
        var offered = false
        while !arena.isOver, arena.now < 3600 {
            let view = arena.publicView()
            if view.currentPlayer == human {
                // Early on, offer a draw once: the bot declines in an unclear opening.
                if !offered, view.moveNumber >= 4 {
                    try arena.send(.offerDraw, as: human)
                    offered = true
                }
                let p = ChessPresentation.position(arena.publicView())
                // The "human" grabs material when possible, else moves at random.
                let moves = p.legalMoves()
                let capture = moves.first { p.piece(at: $0.to) != nil }
                try arena.send(.move(try XCTUnwrap(capture ?? box.pick(moves))), as: human)
                humanMoves += 1
                if humanMoves == 30 { break }
            } else if !arena.step(until: arena.now + 10) {
                XCTFail("bot stalled at ply \(view.moveNumber)")
                break
            }
        }
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        XCTAssertTrue(offered)
        XCTAssertNotEqual(arena.result?.headline, "Draw agreed")
        XCTAssertGreaterThan(arena.acceptedActions[botID] ?? 0, 0)
        // The human leaves mid-game: the bot wins by forfeit and the arena stops cleanly.
        if !arena.isOver {
            arena.playerLeft(human)
            XCTAssertEqual(arena.result?.winners, [botID])
        }
    }

    /// The person resigns while the computer is thinking: it does nothing more, and the results still come.
    @MainActor
    func testBotKeepsStillOverTheFinalPosition() async throws {
        let players = [PlayerInfo].sample(2)
        var seed: UInt64 = 1
        while Chess.initialState(players: players, seed: seed).seats[0] != players[0].id { seed += 1 }
        let human = players[0].id, botID = players[1].id
        let arena = BotArena<Chess>(players: players,
                                    seats: [human: .idle, botID: .custom(Self.bot(1, botID, seed: 1))], seed: seed)
        try arena.send(.move(Move(uci: "e2e4")!), as: human)
        try arena.send(.resign, as: human)
        arena.advance(by: Chess.finalPositionDelay - 0.1)
        XCTAssertFalse(arena.isOver)
        XCTAssertEqual(arena.publicView().moveNumber, 1)
        arena.advance(by: 0.2)
        XCTAssertEqual(arena.result?.winners, [botID])
        XCTAssertEqual(arena.acceptedActions[botID] ?? 0, 0)
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
    }

    @MainActor
    func testBotAnswersAnOfferMadeDuringItsOwnThinking() async throws {
        // Human is White; after 1. e4 the bot (Black) is thinking when White offers a draw: it declines and moves.
        let players = [PlayerInfo].sample(2)
        var seed: UInt64 = 1
        // Find a match seed where players[0] gets White.
        while Chess.initialState(players: players, seed: seed).seats[0] != players[0].id { seed += 1 }
        let human = players[0].id, botID = players[1].id
        let arena = BotArena<Chess>(players: players,
                                    seats: [human: .idle, botID: .custom(Self.bot(1, botID, seed: 1))], seed: seed)
        try arena.send(.move(Move(uci: "e2e4")!), as: human)
        try arena.send(.offerDraw, as: human)
        arena.advance(by: 5)
        let view = arena.publicView()
        XCTAssertNil(view.drawOfferBy)
        XCTAssertNil(view.outcome)
        XCTAssertEqual(view.moveNumber, 2)
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
    }
}
