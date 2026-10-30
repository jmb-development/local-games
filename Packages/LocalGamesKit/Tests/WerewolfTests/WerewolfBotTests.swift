import XCTest
import GameCore
@testable import Werewolf

final class WerewolfBotTests: XCTestCase {
    /// A seat that does everything a phone asks, at random: "Got it", a random night pick, a random vote, and as
    /// host it calls the vote after a few seconds.
    static func randomPlayer(seed: UInt64) -> ScriptedBot<Werewolf> {
        let box = WolfRNGBox(seed: seed)
        return ScriptedBot { ctx in
            let view = ctx.publicView, mine = ctx.privateView
            guard view.winner == nil, !mine.isDead else { return .wait }
            switch view.phase {
            case .roleReveal where !mine.hasActed: return .play(.ready, after: 2)
            case .night where !mine.hasActed && !mine.allowedTargets.isEmpty:
                return .play(.pick(box.pick(mine.allowedTargets)), after: 3)
            case .voting where !mine.hasActed && !mine.allowedTargets.isEmpty:
                return .play(.vote(box.pick(mine.allowedTargets)), after: 3)
            case .discussion where view.hostID == ctx.me: return .play(.endDiscussion, after: 5)
            default: return .wait
            }
        }
    }

    /// Bots of `village` skill on the village side and `wolves` skill (or random players) on the werewolf side.
    @MainActor
    static func teamMatch(players count: Int, seed: UInt64, village: BotSkill?, wolves: BotSkill?) -> BotArena<Werewolf> {
        var players = [PlayerInfo].sample(count)
        for i in players.indices { players[i].isBot = true }
        let roles = Werewolf.initialState(players: players, seed: seed).roles
        var seats: [PlayerID: BotArena<Werewolf>.Seat] = [:]
        for (i, p) in players.enumerated() {
            let skill = roles[p.id] == .werewolf ? wolves : village
            seats[p.id] = skill.map { .bot($0) } ?? .custom(randomPlayer(seed: seed &* 13 &+ UInt64(i)))
        }
        return BotArena<Werewolf>(players: players, seats: seats, seed: seed)
    }

    @MainActor
    static func villageWins(players count: Int, games: Int, village: BotSkill?, wolves: BotSkill?) throws -> Int {
        var wins = 0
        for seed in 1...UInt64(games) {
            let arena = teamMatch(players: count, seed: seed &* 7 &+ UInt64(count), village: village, wolves: wolves)
            XCTAssertNotNil(arena.run(timeLimit: 3600), "seed \(seed)")
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
            if arena.state.winner == .village { wins += 1 }
        }
        return wins
    }

    // MARK: Decisions

    func testSeerVotesForTheWerewolfItFound() throws {
        var sim = Sim(players: .sample(6), seed: 3)
        try sim.readyAll()
        let seer = try XCTUnwrap(sim.seer), wolf = sim.wolves[0]
        try sim.send(.pick(wolf), as: seer)
        let victim = sim.livingVillageMember(excluding: [seer])
        try sim.night { _, role in role == .werewolf ? victim : nil }
        try sim.timeOut()                       // dawn
        try sim.toVoting()
        var bot = WerewolfBot(me: seer, players: .sample(6), skill: .expert, seed: 1)
        let decision = bot.act(context(sim, seer))
        XCTAssertEqual(decision.actions, [.vote(wolf)])
        XCTAssertGreaterThanOrEqual(decision.delay, 4)
    }

    func testWerewolfFollowsAHumanPackmate() throws {
        var sim = Sim(players: .sample(8), seed: 11)
        try sim.readyAll()
        let human = sim.wolves[0], botWolf = sim.wolves[1]
        let pickedPlayers = sim.players.map { p -> PlayerInfo in
            var p = p
            p.isBot = p.id != human
            return p
        }
        let victim = try XCTUnwrap(sim.livingVillageMember())
        try sim.send(.pick(victim), as: human)
        var bot = WerewolfBot(me: botWolf, players: pickedPlayers, skill: .expert, seed: 2)
        XCTAssertEqual(bot.act(context(sim, botWolf, players: pickedPlayers)).actions, [.pick(victim)])
        // After the bot voted for someone else, it still moves to the human's choice.
        let other = try XCTUnwrap(sim.livingVillageMember(excluding: [victim]))
        try sim.send(.pick(other), as: botWolf)
        XCTAssertEqual(bot.act(context(sim, botWolf, players: pickedPlayers)).actions, [.pick(victim)])
    }

    func testQuietDiscussionWhenAtMostOnePersonIsAlive() throws {
        var players = [PlayerInfo].sample(5)
        for i in players.indices.dropFirst() { players[i].isBot = true }
        var sim = Sim(players: players, seed: 4)
        try sim.readyAll()
        try sim.night()
        try sim.timeOut()
        XCTAssertEqual(sim.phase, .discussion)
        XCTAssertEqual(sim.publicView().phaseDuration, Werewolf.Timing.quietDiscussion)

        // Two people (and computers): the full discussion.
        var two = players
        two[1].isBot = false
        var sim2 = Sim(players: two, seed: 4)
        try sim2.readyAll()
        try sim2.night()
        try sim2.timeOut()
        XCTAssertEqual(sim2.publicView().phaseDuration, Werewolf.Timing.discussion)
    }

    func testTieBreakIsStable() {
        let a = WerewolfBot.tieBreak(PlayerID("bot-abc"), round: 2)
        XCTAssertEqual(a, WerewolfBot.tieBreak(PlayerID("bot-abc"), round: 2))
        XCTAssertNotEqual(a, WerewolfBot.tieBreak(PlayerID("bot-abc"), round: 3))
        XCTAssertTrue((0..<1).contains(a))
    }

    // MARK: Arena

    @MainActor
    func testAllBotMatchesFinishWithoutRejections() async throws {
        let skills: [BotSkill] = [.easy, .medium, .hard, .expert, BotSkill(level: 0.6)]
        for count in 4...8 {
            for seed in 1...UInt64(5) {
                let table = (0..<count).map { skills[(Int(seed) + $0) % skills.count] }
                let arena = BotArena<Werewolf>(skills: table, seed: seed &* 3 &+ UInt64(count))
                let result = try XCTUnwrap(arena.run(timeLimit: 3600), "\(count) players, seed \(seed)")
                XCTAssertEqual(result.standings.count, count)
                XCTAssertTrue(arena.rejections.isEmpty, "\(count) players, seed \(seed): \(arena.rejections)")
            }
        }
    }

    @MainActor
    func testExpertVillageBeatsEasyVillage() async throws {
        let games = 60
        let strong = try Self.villageWins(players: 6, games: games, village: .expert, wolves: .easy)
        let weak = try Self.villageWins(players: 6, games: games, village: .easy, wolves: .expert)
        print("Werewolf 6p: village wins \(strong)/\(games) as expert vs easy wolves, \(weak)/\(games) as easy vs expert wolves")
        XCTAssertGreaterThan(strong, weak + games / 5)
    }

    @MainActor
    func testExpertBeatsRandomOnBothSides() async throws {
        let games = 60
        let expertVillage = try Self.villageWins(players: 6, games: games, village: .expert, wolves: nil)
        let randomBoth = try Self.villageWins(players: 6, games: games, village: nil, wolves: nil)
        let expertWolves = try Self.villageWins(players: 6, games: games, village: nil, wolves: .expert)
        print("Werewolf 6p village wins: expert village vs random wolves \(expertVillage)/\(games), random vs random \(randomBoth)/\(games), random village vs expert wolves \(expertWolves)/\(games)")
        XCTAssertGreaterThan(expertVillage, randomBoth + games / 6)
        XCTAssertLessThan(expertWolves, randomBoth)
    }

    @MainActor
    func testSameSeedSameGame() async throws {
        func play() throws -> (Werewolf.Team?, [Werewolf.Death]) {
            let arena = BotArena<Werewolf>(skills: [.medium, .hard, .easy, .expert, .medium], seed: 8)
            _ = try XCTUnwrap(arena.run(timeLimit: 3600))
            return (arena.state.winner, arena.state.deaths)
        }
        let a = try play(), b = try play()
        XCTAssertEqual(a.0, b.0)
        XCTAssertEqual(a.1, b.1)
    }

    @MainActor
    func testSurvivesPlayersLeaving() async throws {
        for seed in 1...UInt64(6) {
            let arena = BotArena<Werewolf>(skills: [.expert, .easy, .medium, .hard, .expert, .easy, .medium], seed: seed)
            arena.advance(by: 70 + Double(seed) * 9)
            arena.playerLeft(arena.ids[Int(seed) % 7])
            arena.advance(by: 40)
            arena.playerLeft(arena.ids[(Int(seed) + 3) % 7])
            XCTAssertNotNil(arena.run(timeLimit: 3600), "seed \(seed)")
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
        }
    }

    /// A vs-computer table: one person (seat 0, the host) driven by the test, five computers. The person reads
    /// their role, picks at night, waits out or calls the discussion, and votes; the match always finishes, the
    /// bots never act for a dead seat and never send anything illegal, and a lone person gets the short day.
    @MainActor
    func testOnePersonWithComputers() async throws {
        for seed in 1...UInt64(8) {
            var players = [PlayerInfo].sample(6)
            for i in players.indices.dropFirst() { players[i].isBot = true }
            let human = players[0].id
            var seats: [PlayerID: BotArena<Werewolf>.Seat] = [:]
            for p in players.dropFirst() { seats[p.id] = .bot(seed % 2 == 0 ? .expert : .medium) }
            let arena = BotArena<Werewolf>(players: players, seats: seats, seed: seed)
            var steps = 0, humanActs = 0
            var lastSerial = -1
            while !arena.isOver, steps < 50_000 {
                steps += 1
                let view = arena.publicView(), mine = arena.privateView(for: human)
                if view.phaseSerial != lastSerial {
                    lastSerial = view.phaseSerial
                    if view.phase == .discussion, mine.isDead {
                        XCTAssertEqual(view.phaseDuration, Werewolf.Timing.quietDiscussion)
                    }
                }
                let action: Werewolf.Action?
                switch view.phase {
                case .roleReveal where !mine.hasActed && !mine.isDead: action = .ready
                case .night where !mine.hasActed && !mine.isDead: action = .pick(mine.allowedTargets.first)
                case .voting where !mine.hasActed && !mine.isDead: action = .vote(mine.allowedTargets.last)
                case .discussion where seed % 3 == 0: action = .endDiscussion     // sometimes the host calls it
                default: action = nil
                }
                if let action {
                    arena.advance(by: 5)
                    if arena.publicView().phaseSerial == view.phaseSerial {
                        try arena.send(action, as: human)
                        humanActs += 1
                    }
                } else if !arena.step() {
                    XCTFail("stalled on seed \(seed)")
                    break
                }
            }
            XCTAssertTrue(arena.isOver, "seed \(seed)")
            XCTAssertGreaterThan(humanActs, 0)
            XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
            // A match with five computers moves along: well under an hour of game time.
            XCTAssertLessThan(arena.now, 1800, "seed \(seed)")
        }
    }

    // MARK: Helpers

    func context(_ sim: Sim, _ me: PlayerID, players: [PlayerInfo]? = nil) -> BotContext<Werewolf> {
        BotContext(me: me, players: players ?? .sample(sim.ids.count), publicView: sim.publicView(),
                   privateView: sim.privateView(for: me), localState: Werewolf.LocalState(), skill: .expert, now: 0)
    }
}

/// Shared, lock-protected RNG for `ScriptedBot` closures.
final class WolfRNGBox: @unchecked Sendable {
    private var rng: GameRNG
    private let lock = NSLock()
    init(seed: UInt64) { rng = GameRNG(seed: seed) }
    func pick<T>(_ items: [T]) -> T? {
        lock.lock(); defer { lock.unlock() }
        return rng.element(of: items)
    }
}
