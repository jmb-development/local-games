import XCTest
import GameCore
import Cards
import MentalPoker
@testable import HoldEm

/// Learning a person's poker habits from the public views, and bots exploiting them.
final class HoldEmLearningTests: XCTestCase {
    override func setUp() {
        super.setUp()
        HoldEm.configuration = .fast
        HoldEm.testSecretsSeed = 0x5EED
    }

    override func tearDown() {
        HoldEm.testSecretsSeed = nil
        super.tearDown()
    }

    /// Makes the smallest bet or raise whenever it may, otherwise calls; never folds.
    static let maniac = ScriptedBot<HoldEm> { ctx in
        guard ctx.publicView.actor == ctx.me, let legal = ctx.privateView.legal else { return .wait }
        if legal.canRaise, legal.minRaiseTo < legal.maxRaiseTo {
            return .play(.raise(to: legal.minRaiseTo), after: 0.5)
        }
        return .play(legal.canCheck ? .check : .call, after: 0.5)
    }

    /// Checks or calls everything; never raises, never folds.
    static let station = ScriptedBot<HoldEm> { ctx in
        guard ctx.publicView.actor == ctx.me, let legal = ctx.privateView.legal else { return .wait }
        return .play(legal.canCheck ? .check : .call, after: 0.5)
    }

    /// The "always bluffs" person: limps in, bets half the pot whenever it is checked to them after the flop
    /// whatever they hold, and gives up (folds) to any bet or raise after the flop.
    static let bluffer = ScriptedBot<HoldEm> { ctx in
        guard ctx.publicView.actor == ctx.me, let legal = ctx.privateView.legal else { return .wait }
        let view = ctx.publicView
        if view.community.isEmpty { return .play(legal.canCheck ? .check : .call, after: 0.5) }
        if legal.canCheck {
            guard legal.canRaise else { return .play(.check, after: 0.5) }
            let to = min(legal.maxRaiseTo, max(legal.minRaiseTo, view.pot / 2))
            return .play(to >= legal.maxRaiseTo ? .allIn : .raise(to: to), after: 0.5)
        }
        return .play(.fold, after: 0.5)
    }

    /// Plays `arena` until hand `hands` is over (or the match ends), feeding every public view to `watch`.
    @MainActor static func play(_ arena: BotArena<HoldEm>, hands: Int, watch: (HoldEm.PublicView) -> Void) {
        watch(arena.publicView())
        while !arena.isOver, arena.state.handNumber <= hands, arena.step(until: 6 * 3600) {
            watch(arena.publicView())
        }
    }

    @MainActor static func table(_ a: BotArena<HoldEm>.Seat, _ b: BotArena<HoldEm>.Seat, seed: UInt64,
                                 personSeat: Int = 0) -> BotArena<HoldEm> {
        var players = [PlayerInfo].sample(2)
        players[1 - personSeat].isBot = true
        return BotArena<HoldEm>(players: players, seats: [players[0].id: a, players[1].id: b], seed: seed)
    }

    // MARK: Tracker

    /// A maniac and a calling station read exactly as you would expect from the public views alone.
    @MainActor func testTrackerReadsAManiacAndACallingStation() async throws {
        let arena = Self.table(.custom(Self.maniac), .custom(Self.station), seed: 3)
        var tracker = HoldEmHabitTracker()
        Self.play(arena, hands: 20) { tracker.observe($0) }
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        let maniac = try XCTUnwrap(tracker.habits[arena.ids[0]]), station = try XCTUnwrap(tracker.habits[arena.ids[1]])
        XCTAssertGreaterThan(maniac.vpip.trials, 5)
        XCTAssertEqual(maniac.pfr.raw ?? 0, 1, accuracy: 0.01, "raises every hand")
        XCTAssertGreaterThan(maniac.aggression.raw ?? 0, 0.95)
        XCTAssertGreaterThan(maniac.aggressionFactor, 2)
        XCTAssertGreaterThan(maniac.bluffs.trials, 2, "the station sees their hands")
        XCTAssertEqual(station.vpip.raw ?? 0, 1, accuracy: 0.01, "plays every hand")
        XCTAssertEqual(station.pfr.raw ?? 1, 0)
        XCTAssertEqual(station.aggression.raw ?? 1, 0, "only calls")
        XCTAssertGreaterThan(station.foldToBet.trials, 3)
        XCTAssertEqual(station.foldToBet.raw ?? 1, 0, "never folds")
        XCTAssertLessThan(station.foldsToBets, HoldEmHabits.Prior.foldToBet)
        XCTAssertNotNil(HoldEm.habitInsight(before: HoldEmHabits(), after: maniac))
    }

    /// A person's watcher (what the host runs) counts only that person.
    @MainActor func testWatcherOnlyCountsItsPerson() async {
        let arena = Self.table(.custom(Self.bluffer), .bot(.medium), seed: 5)
        var watcher = HoldEmHabitWatcher(player: arena.ids[0])
        var tracker = HoldEmHabitTracker()
        Self.play(arena, hands: 12) { watcher.observe($0); tracker.observe($0) }
        XCTAssertEqual(watcher.observed, tracker.habits[arena.ids[0]])
        XCTAssertGreaterThan(watcher.observed.evidence, 0)
    }

    func testSmoothedReadsStartAtThePopulationDefaults() {
        let h = HoldEmHabits()
        XCTAssertEqual(h.playsHands, HoldEmHabits.Prior.vpip, accuracy: 1e-9)
        XCTAssertEqual(h.foldsToBets, HoldEmHabits.Prior.foldToBet, accuracy: 1e-9)
        XCTAssertEqual(h.bluffiness, HoldEmHabits.Prior.bluffs, accuracy: 1e-9)
        XCTAssertEqual(h.evidence, 0)
        XCTAssertNil(HoldEm.habitInsight(before: h, after: h))
        var b = HoldEmHabits()
        for _ in 0..<6 { b.bigBetBluffs.record(true); b.bluffs.record(true) }
        for _ in 0..<6 { b.smallBetBluffs.record(false); b.bluffs.record(false) }
        XCTAssertGreaterThan(b.bluffiness(forBet: 1), b.bluffiness(forBet: 0.3), "bluffs with big bets, not small ones")
        // Round trip, decay and merge keep every counter.
        let decoded = try? JSONDecoder().decode(HoldEmHabits.self, from: JSONEncoder().encode(b))
        XCTAssertEqual(decoded, b)
        XCTAssertEqual(b.scaled(by: 0.5).adding(b.scaled(by: 0.5)), b)
    }

    // MARK: Exploiting

    /// Heads-up against the always-bluffing person: an expert that learned their habits in earlier matches (and
    /// keeps learning) wins more chips than an expert that doesn't learn.
    @MainActor func testLearningBotExploitsAnAlwaysBluffingPerson() async throws {
        let hands = 20
        // Earlier matches, as the app would have stored them.
        var known: HoldEmHabits?
        for seed in 700...UInt64(701) {
            let arena = Self.table(.custom(Self.bluffer), .bot(.expert), seed: seed)
            var watcher = HoldEmHabitWatcher(player: arena.ids[0])
            Self.play(arena, hands: hands) { watcher.observe($0) }
            known = HabitLearning.merged(known, match: watcher.observed)
        }
        let learned = try XCTUnwrap(known)
        XCTAssertEqual(learned.foldToBet.raw ?? 0, 1, accuracy: 1e-9, "folds to every bet")
        XCTAssertGreaterThan(learned.aggressiveShare, 0.8)

        func botChips(learning: Bool) throws -> Double {
            var total = 0.0
            let seeds = 1...UInt64(10)
            for seed in seeds {
                var players = [PlayerInfo].sample(2)
                players[1].isBot = true
                let person = players[0].id, botID = players[1].id
                let bot = HoldEmBot(me: botID, skill: .expert, seed: seed &* 7 &+ 1,
                                    known: [person: learned], learns: learning)
                let arena = BotArena<HoldEm>(players: players,
                                             seats: [person: .custom(Self.bluffer), botID: .custom(bot)], seed: seed)
                Self.play(arena, hands: hands) { _ in }
                XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
                let chips = Double(arena.state.table.seats.first { $0.id == botID }?.chips ?? 0)
                total += chips
            }
            return total / Double(seeds.count)
        }
        let plain = try botChips(learning: false), learning = try botChips(learning: true)
        print("Hold'em vs an always-bluffer after \(hands) hands: plain expert \(plain) chips, learning expert \(learning)")
        // Tuning run (seeds 1...10, 20 hands): plain 1130, learning 1938 of the 2000 chips in play.
        XCTAssertGreaterThan(learning, plain + 300)
    }

    /// Weak bots play their own game: `.easy` ignores what it knows entirely.
    func testWeakBotsDoNotExploit() {
        let person = PlayerID("p")
        var folder = HoldEmHabits()
        for _ in 0..<40 { folder.foldToBet.record(true) }
        let easy = HoldEmBot(me: PlayerID("b"), skill: .easy, seed: 1, known: [person: folder])
        XCTAssertEqual(easy.exploitation, 0)
        let expert = HoldEmBot(me: PlayerID("b"), skill: .expert, seed: 1, known: [person: folder])
        XCTAssertEqual(expert.exploitation, 1)
        XCTAssertGreaterThan(expert.habits(person).foldsToBets, 0.8)
        let unlearning = HoldEmBot(me: PlayerID("b"), skill: .expert, seed: 1, known: [person: folder], learns: false)
        XCTAssertEqual(unlearning.exploitation, 0)
        XCTAssertEqual(unlearning.habits(person), HoldEmHabits(), "ignores what it was told")
    }
}
