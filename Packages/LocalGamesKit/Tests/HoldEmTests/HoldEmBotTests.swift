import XCTest
import GameCore
import Cards
import MentalPoker
@testable import HoldEm

/// Thread-safe seeded randomness for `ScriptedBot` closures (which must be `@Sendable`).
final class HoldEmRNGBox: @unchecked Sendable {
    private var rng: GameRNG
    private let lock = NSLock()
    init(seed: UInt64) { rng = GameRNG(seed: seed) }
    func int(in range: ClosedRange<Int>) -> Int {
        lock.lock(); defer { lock.unlock() }
        return rng.int(in: range)
    }
}

final class HoldEmBotTests: XCTestCase {
    override func setUp() {
        super.setUp()
        HoldEm.configuration = .fast
        HoldEm.testSecretsSeed = 0x5EED
    }

    override func tearDown() {
        HoldEm.testSecretsSeed = nil
        super.tearDown()
    }

    /// A player who picks a random legal betting action (check/call most of the time).
    static func randomPlayer(seed: UInt64) -> ScriptedBot<HoldEm> {
        let box = HoldEmRNGBox(seed: seed)
        return ScriptedBot { ctx in
            guard ctx.publicView.actor == ctx.me, let legal = ctx.privateView.legal else { return .wait }
            let roll = box.int(in: 0...99)
            let action: HoldEm.Action
            if roll < 15 && !legal.canCheck {
                action = .fold
            } else if roll < 75 || !legal.canRaise {
                action = legal.canCheck ? .check : .call
            } else if roll < 95 {
                action = .raise(to: box.int(in: legal.minRaiseTo...max(legal.minRaiseTo, min(legal.maxRaiseTo, legal.minRaiseTo * 3))))
            } else {
                action = .allIn
            }
            return .play(action, after: 0.5)
        }
    }

    // MARK: - Odds engine

    func testEvaluatorOrdersHandsLikePokerHandEvaluator() {
        var rng = GameRNG(seed: 11)
        for _ in 0..<3000 {
            let n = rng.int(in: 5...7)
            let a = Array(rng.shuffled(Array(0..<52)).prefix(n)), b = Array(rng.shuffled(Array(0..<52)).prefix(n))
            let fa = HoldEmOdds.score(HoldEmOdds.Hand(a)), fb = HoldEmOdds.score(HoldEmOdds.Hand(b))
            let pa = PokerHandEvaluator.evaluate(a.compactMap { Card(index: $0) })
            let pb = PokerHandEvaluator.evaluate(b.compactMap { Card(index: $0) })
            XCTAssertEqual(fa < fb, pa < pb, "\(pa) vs \(pb)")
            XCTAssertEqual(fa == fb, pa == pb, "\(pa) vs \(pb)")
            XCTAssertEqual(HoldEmOdds.category(of: fa).rawValue, min(pa.category.rawValue, PokerHandCategory.straightFlush.rawValue),
                           "\(pa)")
        }
    }

    func testStartingHandStrength() throws {
        func s(_ text: String) throws -> Double {
            let cards = try XCTUnwrap(Card.list(text))
            return HoldEmOdds.strength(cards[0].index, cards[1].index)
        }
        XCTAssertGreaterThan(try s("AS AH"), 0.99)
        XCTAssertGreaterThan(try s("AS AH"), try s("KS KH"))
        XCTAssertGreaterThan(try s("AS KS"), try s("AS KD"))
        XCTAssertGreaterThan(try s("AS KD"), try s("9S 8S"))
        XCTAssertGreaterThan(try s("9S 8S"), try s("9D 4C"))
        XCTAssertLessThan(try s("7D 2C"), 0.05)
    }

    func testEquityIsSensible() throws {
        var rng = GameRNG(seed: 3)
        func eq(_ hole: String, _ board: String, _ ranges: [HoldEmOdds.Range] = [.any]) throws -> Double {
            let h = try XCTUnwrap(Card.list(hole)).map(\.index)
            let b = board.isEmpty ? [] : try XCTUnwrap(Card.list(board)).map(\.index)
            return HoldEmOdds.equity(hole: h, board: b, ranges: ranges, iterations: 3000, using: &rng)
        }
        XCTAssertEqual(try eq("AS AH", ""), 0.85, accuracy: 0.03)
        XCTAssertEqual(try eq("7D 2C", ""), 0.35, accuracy: 0.04)
        XCTAssertLessThan(try eq("AS AH", "", [.any, .any, .any]), try eq("AS AH", ""))
        // The nut flush on the flop.
        XCTAssertGreaterThan(try eq("AS KS", "2S 7S 9S"), 0.9)
        // A pair of aces is weaker against a range that keeps betting.
        let caller = HoldEmOdds.Range(minStrength: 0.5, looseness: 0.2, postflopAggression: 0, bluffiness: 0.35)
        let raiser = HoldEmOdds.Range(minStrength: 0.5, looseness: 0.2, postflopAggression: 2, bluffiness: 0.35)
        XCTAssertLessThan(try eq("AS 4D", "AH 9C 8C 2D", [raiser]), try eq("AS 4D", "AH 9C 8C 2D", [caller]))
    }

    func testDrawsAndTexture() throws {
        func idx(_ s: String) throws -> [Int] { try XCTUnwrap(Card.list(s)).map(\.index) }
        XCTAssertTrue(HoldEmOdds.hasFlushDraw(hole: try idx("AS 4S"), board: try idx("2S 9S KD")))
        XCTAssertFalse(HoldEmOdds.hasFlushDraw(hole: try idx("AD 4C"), board: try idx("2S 9S KS 5S")))
        XCTAssertTrue(HoldEmOdds.hasStraightDraw(hole: try idx("9C 8D"), board: try idx("7S 6H 2D")))
        XCTAssertFalse(HoldEmOdds.hasStraightDraw(hole: try idx("AC KD"), board: try idx("7S 6H 2D")))
        XCTAssertGreaterThan(HoldEmOdds.wetness(try idx("9S 8S 7S")), HoldEmOdds.wetness(try idx("KD 7S 2C")))
    }

    func testPersonalitiesDifferBySeed() {
        let styles = Set((1...24 as ClosedRange<UInt64>).map { HoldEm.makeBot(me: PlayerID("p"), players: [], skill: .hard, seed: $0).personality.style })
        XCTAssertEqual(styles.count, 4, "\(styles)")
    }

    // MARK: - Whole matches

    /// Seats in a fixed order with the given seats; every player is marked as a bot unless `human` is its index.
    @MainActor
    static func arena(_ seats: [BotArena<HoldEm>.Seat], seed: UInt64, human: Int? = nil) -> BotArena<HoldEm> {
        var players = [PlayerInfo].sample(seats.count)
        for i in players.indices where i != human { players[i].isBot = true }
        var map: [PlayerID: BotArena<HoldEm>.Seat] = [:]
        for (p, seat) in zip(players, seats) { map[p.id] = seat }
        return BotArena<HoldEm>(players: players, seats: map, seed: seed)
    }

    /// Heads-up tournaments between `a` and `b`, alternating seats. Returns `a`'s share of wins.
    @MainActor
    static func duel(_ a: BotArena<HoldEm>.Seat, _ b: BotArena<HoldEm>.Seat, seeds: ClosedRange<UInt64>,
                     file: StaticString = #filePath, line: UInt = #line) throws -> Double {
        var wins = 0
        for seed in seeds {
            let aFirst = seed % 2 == 0
            let arena = Self.arena(aFirst ? [a, b] : [b, a], seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 6 * 3600), "seed \(seed)", file: file, line: line)
            XCTAssertEqual(arena.rejections.count, 0, "seed \(seed): \(arena.rejections)", file: file, line: line)
            if result.standings.first?.playerID == arena.ids[aFirst ? 0 : 1] { wins += 1 }
        }
        return Double(wins) / Double(seeds.count)
    }

    /// (a) Bot-only tournaments at many skill mixes, table sizes and seeds always finish, with no rejected action.
    @MainActor func testBotOnlyTournamentsAlwaysFinish() async throws {
        let tables: [[BotSkill]] = [
            [.easy, .expert], [.medium, .hard], [.easy, .easy],
            [.easy, .medium, .expert],
            [.easy, .medium, .hard, .expert],
            [BotSkill(level: 0.05), BotSkill(level: 0.3), BotSkill(level: 0.6), BotSkill(level: 0.9), .expert],
        ]
        for (i, skills) in tables.enumerated() {
            let seed = UInt64(100 + i)
            let arena = BotArena<HoldEm>(skills: skills, seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 6 * 3600), "\(skills) did not finish (hand \(arena.state.handNumber))")
            XCTAssertEqual(arena.rejections.count, 0, "\(skills): \(arena.rejections)")
            XCTAssertEqual(Set(result.standings.map(\.playerID)), Set(arena.ids))
            XCTAssertEqual(arena.state.table.totalChips, BettingTable.startingStack * skills.count, "chips are conserved")
            XCTAssertTrue(result.headline.contains("wins the tournament"), result.headline)
        }
    }

    /// A full six-handed table (the most protocol traffic) finishes too.
    @MainActor func testSixBotTableFinishes() async throws {
        let arena = BotArena<HoldEm>(skills: [.easy, .medium, .hard, .expert, .easy, .medium], seed: 61)
        let result = try XCTUnwrap(arena.run(timeLimit: 6 * 3600), "hand \(arena.state.handNumber)")
        XCTAssertEqual(arena.rejections.count, 0, "\(arena.rejections)")
        XCTAssertEqual(result.standings.count, 6)
    }

    /// (b) Strength scales with skill: heads-up freeze-outs, seats alternating. Matches are deterministic
    /// (`testSecretsSeed`). Longer runs while tuning (seeds 1001...1040/1030): expert beat easy 85%, hard beat
    /// easy 73%, medium beat easy 57%, expert beat medium 67% and hard 63%.
    @MainActor func testHigherSkillWinsMoreOften() async throws {
        let expertVsEasy = try Self.duel(.bot(.expert), .bot(.easy), seeds: 1001...1020)
        print("Hold'em bot win rate: expert vs easy \(expertVsEasy)")
        XCTAssertGreaterThanOrEqual(expertVsEasy, 0.7)
    }

    /// (c) The expert beats a player who picks random legal actions.
    @MainActor func testExpertBeatsARandomPlayer() async throws {
        let rate = try Self.duel(.bot(.expert), .custom(Self.randomPlayer(seed: 4)), seeds: 1001...1012)
        print("Hold'em expert vs random: \(rate)")
        XCTAssertGreaterThanOrEqual(rate, 0.8)
    }

    /// (e) A human seat (driven by the test, like a phone) plays alongside bots; the bots wait for it.
    @MainActor func testHumanSeatPlaysWithBots() async throws {
        let arena = Self.arena([.idle, .bot(.medium), .bot(.expert)], seed: 7, human: 0)
        let human = arena.ids[0]
        var humanMoves = 0
        while !arena.isOver, arena.now < 6 * 3600 {
            let view = arena.publicView()
            if view.actor == human, let legal = arena.privateView(for: human).legal {
                // The test waits a little, like a person, then calls anything up to a quarter of its stack.
                arena.advance(by: 2)
                guard arena.publicView().actor == human else { continue }
                let action: HoldEm.Action = legal.canCheck ? .check
                    : legal.callAmount * 4 <= legal.stack ? .call : .fold
                try arena.send(action, as: human)
                humanMoves += 1
            } else if !arena.step() {
                break
            }
        }
        XCTAssertTrue(arena.isOver, "phase \(arena.publicView().phase), hand \(arena.state.handNumber)")
        XCTAssertGreaterThan(humanMoves, 0)
        XCTAssertEqual(arena.rejections.count, 0, "\(arena.rejections)")
    }

    /// Players leaving mid-match (between and during hands) never stall the bots.
    @MainActor func testBotsSurvivePlayersLeaving() async throws {
        for seed in [UInt64(21), 22] {
            let arena = BotArena<HoldEm>(skills: [.medium, .expert, .easy, .hard], seed: seed)
            // An all-bot table deals its first hand after firstDealDelayVsBots (3 s), not 8 s; the leave times
            // keep the same distance from that first deal as before (22 s and 69 s in).
            arena.advance(by: 25)                                 // first hand under way
            arena.playerLeft(arena.ids[2])
            arena.advance(by: 47)
            arena.playerLeft(arena.ids[0])
            let result = try XCTUnwrap(arena.run(timeLimit: 6 * 3600), "seed \(seed)")
            XCTAssertEqual(arena.rejections.count, 0, "\(arena.rejections)")
            // Players who left rank last.
            XCTAssertEqual(Set(result.standings.suffix(2).map(\.playerID)), [arena.ids[0], arena.ids[2]])
        }
    }

    /// The same seeds replay the same match (deck secrets come from `testSecretsSeed` in tests).
    @MainActor func testSameSeedSameMatch() async throws {
        func play() throws -> (GameResult, Int, [Int]) {
            let arena = BotArena<HoldEm>(skills: [.medium, .expert, .easy], seed: 77)
            let result = try XCTUnwrap(arena.run(timeLimit: 6 * 3600))
            return (result, arena.state.handNumber, arena.state.table.seats.map(\.chips))
        }
        let a = try play(), b = try play()
        XCTAssertEqual(a.0, b.0)
        XCTAssertEqual(a.1, b.1)
        XCTAssertEqual(a.2, b.2)
    }

    // MARK: - Single decisions

    /// A context for `player` in `state`, with hole cards read the way the phone would (tests only).
    static func context(_ sim: Sim, _ player: PlayerID, skill: BotSkill = .expert) -> BotContext<HoldEm> {
        BotContext(me: player, players: sim.players, publicView: sim.publicView(), privateView: sim.privateView(for: player),
                   localState: sim.localState(for: player), skill: skill, now: 0)
    }

    func testWaitsWhenItIsNotItsTurnAndSitsBackIn() throws {
        var sim = makeSim(3, seed: 5)
        try sim.deal()
        sim.runAutoActionsUntilQuiescent()
        XCTAssertEqual(sim.phase, .preflop)
        let actor = try XCTUnwrap(sim.publicView().actor)
        for p in sim.ids where p != actor {
            var bot = HoldEm.makeBot(me: p, players: sim.players, skill: .expert, seed: 1)
            XCTAssertTrue(bot.act(Self.context(sim, p)).actions.isEmpty, "only the actor acts")
        }
        var bot = HoldEm.makeBot(me: actor, players: sim.players, skill: .expert, seed: 1)
        let decision = bot.act(Self.context(sim, actor))
        XCTAssertEqual(decision.actions.count, 1)
        XCTAssertGreaterThan(decision.delay, 0.3)
        try sim.send(decision.actions[0], as: actor)          // legal

        // A seat that was sat out (its phone stopped answering) sits back in.
        var state = sim.state
        let other = sim.ids.first { $0 != actor }!
        let seat = try XCTUnwrap(state.table.index(of: other))
        state.table.seats[seat].isGone = true
        let ctx = BotContext<HoldEm>(me: other, players: sim.players, publicView: HoldEm.publicView(state),
                                     privateView: HoldEm.privateView(state, for: other),
                                     localState: sim.localState(for: other), skill: .easy, now: 0)
        var sitter = HoldEm.makeBot(me: other, players: sim.players, skill: .easy, seed: 2)
        XCTAssertEqual(sitter.act(ctx).actions, [.sitIn])
    }

    func testPremiumHandsNeverFoldPreflopAndTrashFoldsToAShove() throws {
        // Heads-up, the dealer (small blind) acts first.
        for seed in UInt64(1)...40 {
            var sim = makeSim(2, seed: seed)
            try sim.deal()
            sim.runAutoActionsUntilQuiescent()
            let actor = try XCTUnwrap(sim.publicView().actor)
            let hole = try XCTUnwrap(sim.hole(actor))
            let strength = HoldEmOdds.strength(hole[0].index, hole[1].index)
            var bot = HoldEm.makeBot(me: actor, players: sim.players, skill: .expert, seed: seed)
            let open = try XCTUnwrap(bot.act(Self.context(sim, actor)).actions.first)
            if strength > 0.9 { XCTAssertNotEqual(open, .fold, "\(hole)") }
            // The opponent shoves; the expert in the big blind decides.
            try sim.send(.allIn, as: actor)
            let bb = try XCTUnwrap(sim.publicView().actor)
            let bbHole = try XCTUnwrap(sim.hole(bb))
            let bbStrength = HoldEmOdds.strength(bbHole[0].index, bbHole[1].index)
            var defender = HoldEm.makeBot(me: bb, players: sim.players, skill: .expert, seed: seed)
            let answer = try XCTUnwrap(defender.act(Self.context(sim, bb)).actions.first)
            if bbStrength > 0.985 { XCTAssertEqual(answer, .call, "\(bbHole)") }
            if bbStrength < 0.15 { XCTAssertEqual(answer, .fold, "\(bbHole)") }
        }
    }

    // MARK: - Main-actor cost of a bot seat's protocol work

    /// With the production 1024-bit group and the shuffle and lock rounds moved to the background (what
    /// `HoldEmBot.prepare` does), what is left for the main actor per `autoActions` call is small. Prints the numbers.
    @MainActor func testMainActorProtocolWorkPerHandOnThe1024BitGroup() async throws {
        HoldEm.configuration = .standard
        HoldEm.testSecretsSeed = nil
        defer { HoldEm.configuration = .fast }
        let players = [PlayerInfo].sample(3)
        var state = HoldEm.initialState(players: players, seed: 3)
        var locals: [PlayerID: HoldEm.LocalState] = [:]
        for p in players {
            var local = HoldEm.makeLocalState(me: p.id, players: players)
            var bot = HoldEm.makeBot(me: p.id, players: players, skill: .expert, seed: 1)
            bot.prepare(local: &local, wake: {})
            locals[p.id] = local
        }
        _ = try HoldEm.reduce(&state, .action(.deal, from: players[0].id))
        var total: TimeInterval = 0, worst: TimeInterval = 0, calls = 0
        var idleRounds = 0
        while idleRounds < 400 {
            if state.phase == .handComplete { _ = try HoldEm.reduce(&state, .tick(elapsed: 6)) }
            if state.phase == .waiting { break }
            var sent = false
            for p in players {
                let pub = HoldEm.publicView(state), priv = HoldEm.privateView(state, for: p.id)
                let start = Date()
                let actions = HoldEm.autoActions(local: &locals[p.id]!, me: p.id, publicView: pub, privateView: priv)
                let spent = Date().timeIntervalSince(start)
                total += spent
                worst = max(worst, spent)
                calls += 1
                for a in actions {
                    _ = try HoldEm.reduce(&state, .action(a, from: p.id))
                    sent = true
                }
            }
            let view = HoldEm.publicView(state)
            if let actor = view.actor, let legal = view.legal {
                _ = try HoldEm.reduce(&state, .action(legal.canCheck ? .check : .call, from: actor))
                sent = true
            }
            if sent {
                idleRounds = 0
            } else {
                idleRounds += 1
                try await Task.sleep(nanoseconds: 20_000_000)      // a background round is computing
            }
        }
        XCTAssertEqual(state.phase, .waiting, "the hand finished and was verified")
        print(String(format: "Hold'em 1024-bit, 3 bot seats, one hand: main-actor autoActions %.0f ms total over %d calls, worst call %.0f ms (debug build)",
                     total * 1000, calls, worst * 1000))
        // Generous bound for debug builds on a loaded machine; a single shuffle round inline would take far longer.
        XCTAssertLessThan(worst, 1.5)
    }
}
