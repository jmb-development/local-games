import XCTest
import GameCore
import Cards
@testable import Cheat

/// Learning how a person bluffs and calls in Cheat, and bots exploiting it.
final class CheatLearningTests: XCTestCase {
    /// Counts a scripted person's plays.
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var _plays = 0
        var plays: Int { lock.lock(); defer { lock.unlock() }; return _plays }
        func play() { lock.lock(); _plays += 1; lock.unlock() }
    }

    /// A person who always bluffs (one card of the wrong rank whenever they have one) and never calls Cheat.
    static func alwaysBluffs(_ counter: Counter) -> ScriptedBot<Cheat> {
        ScriptedBot { ctx in
            let mine = ctx.privateView
            if mine.isMyPlay, !mine.hand.isEmpty {
                let rank = ctx.publicView.currentRank
                let card = mine.hand.first { $0.rank != rank } ?? mine.hand[0]
                counter.play()
                return .play(.play([card]), after: 1)
            }
            if mine.canPass { return .play(.pass, after: 2) }
            return .wait
        }
    }

    // MARK: Tracker

    func testTrackerCountsCalledBluffsCallsAndBeliefs() throws {
        var t = RiggedTable(hands: ["2S 3S 4S", "2H 3H 4H", "AS 5D 6D"], turn: 0, rank: .ace)
        var tracker = CheatHabitTracker()
        tracker.observe(t.view)
        try t.play("2S", as: 0)                                   // a lie
        tracker.observe(t.view)
        try t.apply(.action(.pass, from: t[2]))                   // Cleo believes it
        tracker.observe(t.view)
        try t.call(as: 1)                                         // Ben calls: caught
        tracker.observe(t.view)
        try t.tick(Double(Cheat.showdownSeconds))
        tracker.observe(t.view)

        var ava = tracker.habits[t[0]] ?? CheatHabits()
        XCTAssertEqual(ava.liesOne, HabitRate(hits: 1, trials: 1))
        XCTAssertEqual(ava.calls.trials, 0)
        let ben = tracker.habits[t[1]] ?? CheatHabits()
        XCTAssertEqual(ben.calls, HabitRate(hits: 1, trials: 1))
        XCTAssertEqual(ben.rightCalls, HabitRate(hits: 1, trials: 1))
        XCTAssertEqual(tracker.habits[t[2]]?.calls, HabitRate(hits: 0, trials: 1))

        // Ben's turn: an honest play nobody calls; the window runs out, so Ava and Cleo believed it.
        let turn = try XCTUnwrap(t.view.currentPlayer)
        let rank = t.view.currentRank
        let hand = t.state.hands[turn] ?? []
        let card = hand.first { $0.rank == rank } ?? hand[0]
        try t.apply(.action(.play([card]), from: turn))
        tracker.observe(t.view)
        try t.tick(Double(Cheat.challengeSeconds))
        tracker.observe(t.view)
        ava = tracker.habits[t[0]] ?? CheatHabits()
        let others = [t[0], t[1], t[2]].filter { $0 != turn }
        for id in others { XCTAssertGreaterThan(tracker.habits[id]?.calls.trials ?? 0, 0, "\(id)") }
        XCTAssertEqual(tracker.habits[t[2]]?.calls.hits, 0)
    }

    func testLieRateSmoothingAndInsight() {
        var h = CheatHabits()
        XCTAssertEqual(h.lieRate(claiming: 1), CheatHabits.Prior.lieBySize[0], accuracy: 1e-9)
        XCTAssertEqual(h.callRate, CheatHabits.Prior.calls, accuracy: 1e-9)
        for _ in 0..<10 { h.liesOne.record(true) }
        XCTAssertGreaterThan(h.lieRate(claiming: 1), 0.8)
        // No two-card claims called yet: leans on their overall record.
        XCTAssertGreaterThan(h.lieRate(claiming: 2), 0.6)
        XCTAssertEqual(Cheat.habitInsight(before: CheatHabits(), after: h), "The computer is starting to suspect your bluffs.")
        XCTAssertNil(Cheat.habitInsight(before: h, after: h), "said once")
        var quiet = CheatHabits()
        for _ in 0..<12 { quiet.calls.record(false) }
        XCTAssertEqual(Cheat.habitInsight(before: CheatHabits(), after: quiet), "The computer noticed you rarely call Cheat.")
    }

    /// Bots that know a person always bluffs (and never calls) call them far more, and bluff more boldly against
    /// them, than bots that don't learn: the person's claims get caught more often and they place worse.
    @MainActor func testLearningBotsExploitAnAlwaysBluffingPerson() async throws {
        func table(seed: UInt64, learning: Bool, known: CheatHabits?, counter: Counter)
            -> (arena: BotArena<Cheat>, person: PlayerID) {
            var players = [PlayerInfo].sample(4)
            for i in 1..<4 { players[i].isBot = true }
            let person = players[0].id
            var seats: [PlayerID: BotArena<Cheat>.Seat] = [person: .custom(Self.alwaysBluffs(counter))]
            for (i, p) in players.enumerated().dropFirst() {
                seats[p.id] = .custom(CheatBot(me: p.id, skill: .expert, seed: seed &* 31 &+ UInt64(i),
                                               known: known.map { [person: $0] } ?? [:], learns: learning))
            }
            return (BotArena<Cheat>(players: players, seats: seats, seed: seed), person)
        }

        // Earlier matches: what the app would have stored about this person.
        var known: CheatHabits?
        for seed in 900...UInt64(902) {
            let (arena, person) = table(seed: seed, learning: true, known: known, counter: Counter())
            var watcher = CheatHabitWatcher(player: person)
            watcher.observe(arena.publicView())
            while !arena.isOver, arena.step(until: 7200) { watcher.observe(arena.publicView()) }
            known = HabitLearning.merged(known, match: watcher.observed)
        }
        let learned = try XCTUnwrap(known)
        XCTAssertGreaterThan(learned.liesAll.raw ?? 0, 0.9, "every called claim was a lie")
        XCTAssertLessThan(learned.callRate, 0.1, "never calls")
        XCTAssertNotNil(Cheat.habitInsight(before: CheatHabits(), after: learned))

        func measure(learning: Bool) throws -> (caught: Double, placement: Double) {
            var called = 0.0, plays = 0.0, place = 0.0
            let seeds = 1...UInt64(16)
            for seed in seeds {
                let counter = Counter()
                let (arena, person) = table(seed: seed, learning: learning, known: learning ? learned : nil, counter: counter)
                var watcher = CheatHabitWatcher(player: person)
                watcher.observe(arena.publicView())
                while !arena.isOver, arena.step(until: 7200) { watcher.observe(arena.publicView()) }
                let result = try XCTUnwrap(arena.result, "seed \(seed)")
                XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
                called += watcher.observed.liesAll.trials
                plays += Double(counter.plays)
                place += 1 - (AdaptiveDifficultyProxy.performance(of: person, in: result) ?? 0)
            }
            return (called / plays, place / Double(seeds.count))
        }
        let plain = try measure(learning: false), learning = try measure(learning: true)
        print("Cheat vs an always-bluffer: plain bots caught \(plain.caught), learning bots \(learning.caught); "
              + "placement (0 best) \(plain.placement) vs \(learning.placement)")
        XCTAssertGreaterThan(learning.caught, plain.caught + 0.1)
        XCTAssertGreaterThanOrEqual(learning.placement, plain.placement)
    }
}

/// Placement in 0...1 (1 = alone in first), like `AdaptiveDifficulty.performance` (which lives in AppUI).
enum AdaptiveDifficultyProxy {
    static func performance(of player: PlayerID, in result: GameResult) -> Double? {
        let n = result.standings.count
        guard n > 1, let mine = result.standings.first(where: { $0.playerID == player }) else { return nil }
        let better = result.standings.filter { $0.rank < mine.rank }.count
        let tied = result.standings.filter { $0.rank == mine.rank }.count
        return 1 - (Double(better) + Double(tied - 1) / 2) / Double(n - 1)
    }
}
