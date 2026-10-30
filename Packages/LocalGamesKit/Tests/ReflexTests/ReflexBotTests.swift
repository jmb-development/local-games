import XCTest
import GameCore
@testable import Reflex

/// Computer players for Reflex, in headless `BotArena` matches on a fake clock. The host's reaction-time clock
/// (`Reflex.clock`) follows the arena's fake clock, so reported reaction times are checked like in a real match.
final class ReflexBotTests: XCTestCase {
    private var savedClock: (() -> Double)?

    override func setUp() {
        super.setUp()
        savedClock = Reflex.clock
    }

    override func tearDown() {
        if let savedClock { Reflex.clock = savedClock }
        super.tearDown()
    }

    /// One round's micro-game and how it ended.
    struct Round {
        var game: Reflex.MicroGame
        var results: [Reflex.ResultLine]
    }

    /// An arena whose host clock is the arena's fake clock.
    @MainActor
    func arena(players: [PlayerInfo], seats: [PlayerID: BotArena<Reflex>.Seat], seed: UInt64) -> BotArena<Reflex> {
        let arena = BotArena<Reflex>(players: players, seats: seats, seed: seed)
        Reflex.clock = { [weak arena] in MainActor.assumeIsolated { 100 + (arena?.now ?? 0) } }
        return arena
    }

    @MainActor
    func arena(skills: [BotSkill], seed: UInt64) -> BotArena<Reflex> {
        var players = [PlayerInfo].sample(skills.count)
        for i in players.indices { players[i].isBot = true }
        var seats: [PlayerID: BotArena<Reflex>.Seat] = [:]
        for (p, s) in zip(players, skills) { seats[p.id] = .bot(s) }
        return arena(players: players, seats: seats, seed: seed)
    }

    /// Plays the match to its end, recording every round's results.
    @MainActor
    func play(_ arena: BotArena<Reflex>, limit: TimeInterval = 300) -> [Round] {
        var rounds: [Round] = []
        var lastStage = -1
        while arena.step(until: limit) {
            let view = arena.publicView()
            if view.phase == .results && view.stage != lastStage {
                rounds.append(Round(game: view.game, results: view.results))
                lastStage = view.stage
            }
        }
        return rounds
    }

    // MARK: - Matches

    /// All-bot matches at every preset and several table sizes always finish five rounds, without one rejected
    /// action.
    @MainActor
    func testBotOnlyMatchesAlwaysFinish() async throws {
        let tables: [[BotSkill]] = [
            [.easy, .easy], [.expert, .expert], [.easy, .medium, .hard, .expert],
            [BotSkill(level: 0), .medium, .medium, .hard, .expert, .easy, .hard, BotSkill(level: 0.6)],
        ]
        for (t, skills) in tables.enumerated() {
            for seed: UInt64 in 1...4 {
                let a = arena(skills: skills, seed: seed * 10 + UInt64(t))
                let rounds = play(a)
                let result = try XCTUnwrap(a.result, "table \(t) seed \(seed) stalled at \(a.now) s")
                XCTAssertEqual(rounds.count, Reflex.roundCount, "table \(t) seed \(seed)")
                XCTAssertEqual(result.standings.count, skills.count)
                XCTAssertTrue(a.rejections.isEmpty, "table \(t) seed \(seed): \(a.rejections.map(\.message))")
                XCTAssertLessThan(a.now, 120, "a five-round match takes about a minute")
            }
        }
    }

    /// Every micro-game is played by the bots, and an expert scores in each of them.
    @MainActor
    func testEveryMicroGameIsCovered() async throws {
        var scoredIn: Set<Reflex.MicroGame> = []
        var played: Set<Reflex.MicroGame> = []
        for seed: UInt64 in 1...6 {
            let a = arena(skills: [.expert, .easy, .easy], seed: seed)
            for round in play(a) {
                played.insert(round.game)
                if round.results.first(where: { $0.player == a.ids[0] })?.place != nil { scoredIn.insert(round.game) }
            }
            XCTAssertTrue(a.rejections.isEmpty)
        }
        XCTAssertEqual(played, Set(Reflex.MicroGame.allCases))
        XCTAssertEqual(scoredIn, Set(Reflex.MicroGame.allCases), "the expert places in every micro-game")
    }

    // MARK: - Strength

    /// Head to head, a stronger bot wins clearly more often, at every step of the dial. Seats alternate.
    @MainActor
    func testHigherSkillWinsMoreOften() async throws {
        let pairs: [(BotSkill, BotSkill, Int)] = [(.expert, .easy, 27), (.hard, .easy, 22), (.expert, .medium, 22),
                                                 (.medium, .easy, 17)]
        for (strong, weak, needed) in pairs {
            var wins = 0, losses = 0
            for seed: UInt64 in 1...30 {
                let strongFirst = seed % 2 == 0
                let a = arena(skills: strongFirst ? [strong, weak] : [weak, strong], seed: seed)
                _ = play(a)
                let result = try XCTUnwrap(a.result)
                let strongID = a.ids[strongFirst ? 0 : 1]
                if result.winners == [strongID] { wins += 1 } else if !result.winners.contains(strongID) { losses += 1 }
            }
            print("reflex \(strong) vs \(weak): \(wins) wins, \(losses) losses of 30")
            XCTAssertGreaterThanOrEqual(wins, needed, "\(strong) vs \(weak)")
        }
    }

    /// The expert crushes a player who taps random answers at random moments.
    @MainActor
    func testExpertBeatsRandomPlayer() async throws {
        var wins = 0
        for seed: UInt64 in 1...20 {
            let players = [PlayerInfo].sample(2)
            let rng = RNGBox(seed: seed &* 7)
            let a = arena(players: players, seats: [players[0].id: .bot(.expert), players[1].id: .custom(Self.randomPlayer(rng))],
                          seed: seed)
            _ = play(a)
            let result = try XCTUnwrap(a.result)
            if result.winners == [players[0].id] { wins += 1 }
            XCTAssertFalse(a.rejections.contains { $0.player == players[0].id }, "\(a.rejections)")
        }
        print("reflex expert vs random: \(wins) of 20")
        XCTAssertGreaterThanOrEqual(wins, 19)
    }

    /// Reaction times shown on the results screen fall as skill rises (Green Light).
    @MainActor
    func testGreenLightReactionTimesScale() async throws {
        var times: [BotSkill: [TimeInterval]] = [:]
        for seed: UInt64 in 1...40 {
            let skills: [BotSkill] = [.easy, .medium, .expert]
            let a = arena(skills: skills, seed: seed)
            for round in play(a) where round.game == .greenLight {
                for (i, id) in a.ids.enumerated() {
                    guard let line = round.results.first(where: { $0.player == id }), line.place != nil else { continue }
                    times[skills[i], default: []].append(Double(line.detail.dropLast(2)) ?? 0)
                }
            }
        }
        func mean(_ s: BotSkill) -> Double { (times[s] ?? []).reduce(0, +) / Double(max(1, times[s]?.count ?? 0)) }
        print("reflex green light mean reaction: easy \(mean(.easy)), medium \(mean(.medium)), expert \(mean(.expert))")
        XCTAssertLessThan(mean(.expert), 0.32)
        XCTAssertGreaterThan(mean(.easy), mean(.medium))
        XCTAssertGreaterThan(mean(.medium), mean(.expert))
    }

    // MARK: - Humans and bots together

    /// One seat is a person (driven by the test) who answers every round correctly but slowly; the bots play
    /// around them, the match finishes and the person's answers count.
    @MainActor
    func testMixedTableWithAPerson() async throws {
        let players = [PlayerInfo].sample(3)
        let human = players[0].id
        let a = arena(players: players, seats: [human: .idle, players[1].id: .bot(.easy), players[2].id: .bot(.medium)],
                      seed: 5)
        var answeredStage = -1
        var humanPoints = 0
        while a.step(until: 300) {
            let view = a.publicView()
            guard view.phase == .play, view.isLive, view.stage != answeredStage,
                  a.privateView(for: human).status == .waiting else { continue }
            answeredStage = view.stage
            a.advance(by: 1.5)
            guard a.publicView().stage == view.stage else { continue }
            switch a.state.spec {
            case .greenLight: try a.send(.timed(.tap, reaction: 1.5), as: human)
            case let .oddOneOut(grid): try a.send(.timed(.choose(grid.oddIndex), reaction: 1.5), as: human)
            case let .quickMath(p): try a.send(.timed(.choose(p.correctIndex!), reaction: 1.5), as: human)
            case let .colourWord(c): try a.send(.timed(.choose(c.correctIndex!), reaction: 1.5), as: human)
            case .tapFrenzy: try a.send(.tapProgress(30), as: human)
            case let .simon(s): try a.send(.timed(.sequence(s), reaction: 1.5), as: human)
            }
        }
        let result = try XCTUnwrap(a.result)
        humanPoints = result.standings.first { $0.playerID == human }?.score ?? 0
        XCTAssertGreaterThan(humanPoints, 0)
        XCTAssertTrue(a.rejections.isEmpty, "\(a.rejections)")
        XCTAssertEqual(result.standings.count, 3)
    }

    /// A player leaving mid-match does not stall the bots.
    @MainActor
    func testSurvivesAPlayerLeaving() async throws {
        let a = arena(skills: [.medium, .hard, .easy], seed: 3)
        a.advance(by: 20)
        a.playerLeft(a.ids[1])
        _ = play(a)
        let result = try XCTUnwrap(a.result)
        XCTAssertEqual(result.standings.count, 2)
        XCTAssertTrue(a.rejections.isEmpty)
    }

    /// The same seed plays the same match.
    @MainActor
    func testDeterministic() async throws {
        func once() -> [PlayerStanding] {
            let a = arena(skills: [.easy, .hard, .expert], seed: 42)
            _ = play(a)
            return a.result?.standings ?? []
        }
        XCTAssertEqual(once(), once())
    }

    // MARK: - Pieces

    func testSolvesQuickMath() {
        XCTAssertEqual(ReflexBot.solve("7 + 5"), 12)
        XCTAssertEqual(ReflexBot.solve("12 − 9"), 3)
        XCTAssertEqual(ReflexBot.solve("4 × 5"), 20)
        XCTAssertNil(ReflexBot.solve("what"))
        var rng = GameRNG(seed: 1)
        for _ in 0..<200 {
            let p = Reflex.makeMathProblem(rng: &rng)
            XCTAssertEqual(ReflexBot.solve(p.question), p.answer)
        }
    }

    func testSkillKnobsScale() {
        let weak = ReflexBot(me: PlayerID("a"), skill: BotSkill(level: 0), seed: 1)
        let strong = ReflexBot(me: PlayerID("a"), skill: .expert, seed: 1)
        for game in Reflex.MicroGame.allCases where game != .tapFrenzy {
            XCTAssertGreaterThan(weak.meanSolveTime(game), strong.meanSolveTime(game), "\(game)")
            XCTAssertGreaterThan(weak.mistakeChance(game), strong.mistakeChance(game), "\(game)")
        }
        XCTAssertLessThan(weak.tapRate, strong.tapRate)
        XCTAssertEqual(strong.falseStartChance, 0)
        XCTAssertEqual(strong.greenLightReaction, 0.24, accuracy: 1e-9)
    }

    // MARK: - A random player

    /// A thread-safe random source for `ScriptedBot` closures.
    final class RNGBox: @unchecked Sendable {
        private let lock = NSLock()
        private var rng: GameRNG
        init(seed: UInt64) { rng = GameRNG(seed: seed) }
        func int(_ range: ClosedRange<Int>) -> Int { lock.withLock { rng.int(in: range) } }
        func double(_ range: ClosedRange<Double>) -> Double { lock.withLock { Double.random(in: range, using: &rng) } }
    }

    /// Taps a random answer at a random moment once the round is on (Green Light: possibly on red).
    static func randomPlayer(_ rng: RNGBox) -> ScriptedBot<Reflex> {
        ScriptedBot { ctx in
            let view = ctx.publicView
            guard view.phase == .play, ctx.privateView.status == .waiting, let challenge = view.challenge else {
                return .wait
            }
            let delay = rng.double(0.3...4)
            switch challenge {
            case .greenLight: return .play(.tap, after: delay)
            case .oddOneOut: guard view.isLive else { return .wait }
                return .play(.choose(rng.int(0...(Reflex.gridCellCount - 1))), after: delay)
            case let .quickMath(_, options, _): guard view.isLive else { return .wait }
                return .play(.choose(rng.int(0...(options.count - 1))), after: delay)
            case let .colourWord(card): guard view.isLive else { return .wait }
                return .play(.choose(rng.int(0...(card.options.count - 1))), after: delay)
            case .tapFrenzy:
                guard view.isLive, ctx.privateView.taps == 0 else { return .wait }
                return .play(.tapProgress(rng.int(5...30)), after: 4.5)
            case let .simon(sequence): guard view.isLive else { return .wait }
                return .play(.sequence(sequence.map { _ in rng.int(0...(Reflex.simonPadCount - 1)) }), after: delay)
            }
        }
    }
}
