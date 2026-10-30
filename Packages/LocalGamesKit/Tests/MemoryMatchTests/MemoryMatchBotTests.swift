import XCTest
import GameCore
@testable import MemoryMatch

/// Computer players for Memory Match, in headless `BotArena` matches on a fake clock.
final class MemoryMatchBotTests: XCTestCase {
    @MainActor
    func arena(skills: [BotSkill], seed: UInt64) -> BotArena<MemoryMatch> {
        BotArena<MemoryMatch>(skills: skills, seed: seed)
    }

    /// All-bot matches at every preset and table size reach a result with zero rejected flips and a sensible
    /// length.
    @MainActor
    func testBotOnlyMatchesAlwaysFinish() async throws {
        let tables: [[BotSkill]] = [
            [.easy, .easy], [.expert, .expert], [.easy, .hard, .medium],
            [BotSkill(level: 0), .medium, .hard, .expert], [.easy, .medium, .hard, .expert, .easy, BotSkill(level: 0.3)],
        ]
        for (t, skills) in tables.enumerated() {
            for seed: UInt64 in 1...4 {
                let a = arena(skills: skills, seed: seed * 13 + UInt64(t))
                let result = try XCTUnwrap(a.run(timeLimit: 1_800), "table \(t) seed \(seed) stalled at \(a.now) s")
                XCTAssertTrue(a.rejections.isEmpty, "table \(t) seed \(seed): \(a.rejections.map(\.message))")
                XCTAssertEqual(result.standings.count, skills.count)
                XCTAssertEqual(result.standings.reduce(0) { $0 + ($1.score ?? 0) }, a.state.tiles.count / 2)
                XCTAssertLessThan(a.now, 900, "table \(t) seed \(seed) took \(Int(a.now)) s")
            }
        }
    }

    /// Head to head (seats alternate), more skill wins more, at every step of the dial.
    @MainActor
    func testHigherSkillWinsMoreOften() async throws {
        let pairs: [(BotSkill, BotSkill, Int)] = [(.expert, .easy, 34), (.hard, .easy, 28), (.expert, .medium, 26),
                                                 (.medium, .easy, 20)]
        for (strong, weak, needed) in pairs {
            var wins = 0, losses = 0
            for seed: UInt64 in 1...40 {
                let strongFirst = seed % 2 == 0
                let a = arena(skills: strongFirst ? [strong, weak] : [weak, strong], seed: seed)
                let result = try XCTUnwrap(a.run(timeLimit: 1_800))
                XCTAssertTrue(a.rejections.isEmpty)
                let id = a.ids[strongFirst ? 0 : 1]
                if result.winners == [id] { wins += 1 } else if !result.winners.contains(id) { losses += 1 }
            }
            print("memory \(strong) vs \(weak): \(wins) wins, \(losses) losses of 40")
            XCTAssertGreaterThanOrEqual(wins, needed, "\(strong) vs \(weak)")
            XCTAssertGreaterThan(wins, 2 * losses, "\(strong) vs \(weak)")
        }
    }

    /// The expert beats a player who flips random cards almost every time.
    @MainActor
    func testExpertBeatsRandomPlayer() async throws {
        var wins = 0
        for seed: UInt64 in 1...30 {
            let players = [PlayerInfo].sample(2)
            let rng = RNGBox(seed: seed)
            let a = BotArena<MemoryMatch>(players: players,
                                          seats: [players[0].id: .bot(.expert), players[1].id: .custom(Self.randomPlayer(rng))],
                                          seed: seed)
            let result = try XCTUnwrap(a.run(timeLimit: 1_800))
            XCTAssertTrue(a.rejections.isEmpty, "\(a.rejections)")
            if result.winners == [players[0].id] { wins += 1 }
        }
        print("memory expert vs random: \(wins) of 30")
        XCTAssertGreaterThanOrEqual(wins, 28)
    }

    /// One seat is a person (driven by the test) who flips the first face-down cards in order; the bots play
    /// around them and wait for their turns.
    @MainActor
    func testMixedTableWithAPerson() async throws {
        let players = [PlayerInfo].sample(3)
        let human = players[0].id
        let a = BotArena<MemoryMatch>(players: players,
                                      seats: [human: .idle, players[1].id: .bot(.medium), players[2].id: .bot(.hard)],
                                      seed: 8)
        var humanFlips = 0
        while a.result == nil && a.now < 1_800 {
            let view = a.publicView()
            if view.currentPlayer == human && !view.pendingFlipBack {
                let pick = view.cells.indices.first { !view.cells[$0].showsFace }!
                a.advance(by: 0.8)
                try a.send(.flip(pick), as: human)
                humanFlips += 1
            } else if !a.step(until: a.now + 60) {
                break
            }
        }
        let result = try XCTUnwrap(a.result)
        XCTAssertGreaterThan(humanFlips, 0)
        XCTAssertTrue(a.rejections.isEmpty, "\(a.rejections)")
        XCTAssertEqual(result.standings.count, 3)
    }

    /// Someone leaving mid-game doesn't stall anything; a bot left alone finishes the board.
    @MainActor
    func testSurvivesPlayersLeaving() async throws {
        let a = arena(skills: [.medium, .hard, .easy], seed: 4)
        a.advance(by: 15)
        a.playerLeft(a.ids[0])
        a.advance(by: 10)
        a.playerLeft(a.ids[2])
        let result = try XCTUnwrap(a.run(timeLimit: 1_800))
        XCTAssertTrue(a.rejections.isEmpty, "\(a.rejections)")
        XCTAssertEqual(result.standings.count, 3)
        XCTAssertTrue(MemoryMatch.isComplete(a.state))
    }

    /// The same seed plays the same game.
    @MainActor
    func testDeterministic() async throws {
        func once() -> [PlayerStanding] {
            let a = arena(skills: [.easy, .hard, .medium], seed: 21)
            return a.run(timeLimit: 1_800)?.standings ?? []
        }
        XCTAssertEqual(once(), once())
    }

    /// An expert with perfect memory never flips a card it has already seen unless it completes a pair or no
    /// unseen card is left, so it finds every pair in a solo-length game far quicker than chance.
    @MainActor
    func testExpertMemoryIsEfficient() async throws {
        var moves: [Int] = []
        for seed: UInt64 in 1...10 {
            let a = arena(skills: [.expert, .expert], seed: seed)
            _ = try XCTUnwrap(a.run(timeLimit: 1_800))
            moves.append(a.state.moves)
        }
        let average = Double(moves.reduce(0, +)) / Double(moves.count)
        print("memory expert vs expert, average moves for 8 pairs: \(average)")
        XCTAssertLessThan(average, 16)
    }

    func testSkillKnobsScale() {
        let weak = MemoryMatchBot(me: PlayerID("a"), skill: BotSkill(level: 0), seed: 1)
        let strong = MemoryMatchBot(me: PlayerID("a"), skill: .expert, seed: 1)
        XCTAssertLessThan(weak.noticeChance, strong.noticeChance)
        XCTAssertLessThan(weak.capacity, strong.capacity)
        XCTAssertGreaterThan(weak.forgetChance, strong.forgetChance)
        XCTAssertEqual(strong.forgetChance, 0)
        XCTAssertEqual(strong.slipChance, 0)
        XCTAssertEqual(strong.noticeChance, 1)
    }

    // MARK: - A random player

    final class RNGBox: @unchecked Sendable {
        private let lock = NSLock()
        private var rng: GameRNG
        init(seed: UInt64) { rng = GameRNG(seed: seed) }
        func element(of xs: [Int]) -> Int? { lock.withLock { rng.element(of: xs) } }
    }

    /// Flips random legal cards on its turn.
    static func randomPlayer(_ rng: RNGBox) -> ScriptedBot<MemoryMatch> {
        ScriptedBot { ctx in
            let v = ctx.publicView
            guard v.currentPlayer == ctx.me, !v.pendingFlipBack || v.canSkipFlipBack else { return .wait }
            let options = v.cells.indices.filter { v.cells[$0].matchedBy == nil && (v.pendingFlipBack || !v.cells[$0].faceUp) }
            guard let pick = rng.element(of: options) else { return .wait }
            return .play(.flip(pick), after: 0.8)
        }
    }
}
