import XCTest
@testable import GameCore
import TicTacToe

// MARK: - Test games

/// Turn-based "race to 10": players alternately add 1 or 2; whoever reaches 10 wins. Each turn starts with a
/// protocol step: the player to move must `ack` the turn number (sent by `autoActions`) before adding.
enum RaceToTen: GameDefinition, GameUI, BotPlayable {
    struct State: Codable, Sendable {
        var players: [PlayerID]
        var total = 0
        var turn = 0
        var turnNumber = 0
        var acked = false
        var winner: PlayerID?
    }
    enum Action: Codable, Sendable, Hashable { case ack(Int), add(Int) }
    struct PublicView: Codable, Equatable, Sendable {
        var total: Int
        var current: PlayerID?
        var acked: Bool
    }
    struct PrivateView: Codable, Equatable, Sendable { var mustAck: Int? }
    struct LocalState: Sendable { var acks = 0 }

    static let target = 10
    static let info = GameInfo(id: "race-to-ten", title: "Race to Ten", tagline: "", rules: "Add 1 or 2.",
                               symbol: "star", categories: [.party], minPlayers: 2, maxPlayers: 4)

    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { State(players: players.map(\.id)) }

    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            guard state.winner == nil else { throw GameError.gameOver }
            guard state.players.firstIndex(of: player) == state.turn else { throw GameError.notYourTurn }
            switch action {
            case let .ack(n):
                guard !state.acked, n == state.turnNumber else { throw GameError("Bad ack") }
                state.acked = true
            case let .add(n):
                guard state.acked else { throw GameError("Ack first") }
                guard n == 1 || n == 2 else { throw GameError("Add 1 or 2") }
                state.total += n
                if state.total >= target { state.winner = player; return [] }
                state.turn = (state.turn + 1) % state.players.count
                state.turnNumber += 1
                state.acked = false
            }
            return []
        case .tick:
            return []
        case let .playerLeft(p):
            guard state.winner == nil, let i = state.players.firstIndex(of: p) else { return [] }
            state.players.remove(at: i)
            if state.players.count == 1 { state.winner = state.players[0]; return [] }
            if state.turn >= i { state.turn = (state.turn - (state.turn > i ? 1 : 0)) % state.players.count }
            state.acked = false
            state.turnNumber += 1
            return []
        }
    }

    static func publicView(_ s: State) -> PublicView {
        PublicView(total: s.total, current: s.winner == nil ? s.players[s.turn] : nil, acked: s.acked)
    }
    static func privateView(_ s: State, for player: PlayerID) -> PrivateView {
        let mine = s.winner == nil && s.players.indices.contains(s.turn) && s.players[s.turn] == player && !s.acked
        return PrivateView(mustAck: mine ? s.turnNumber : nil)
    }
    static func result(_ s: State) -> GameResult? {
        s.winner.map { GameResult.winner($0, among: s.players, headline: "win") }
    }
    static func makeLocalState(me: PlayerID, players: [PlayerInfo]) -> LocalState { LocalState() }
    static func autoActions(local: inout LocalState, me: PlayerID, publicView: PublicView,
                            privateView: PrivateView) -> [Action] {
        guard let n = privateView.mustAck, local.acks <= n else { return [] }
        local.acks = n + 1
        return [.ack(n)]
    }

    /// Optimal play leaves the total at 1, 4 or 7; skill decides how often it bothers.
    struct Bot: GameBot {
        typealias Game = RaceToTen
        let me: PlayerID
        let skill: BotSkill
        var rng: GameRNG
        mutating func act(_ ctx: BotContext<RaceToTen>) -> BotDecision<Action> {
            guard ctx.publicView.current == me, ctx.publicView.acked else { return .wait }
            let total = ctx.publicView.total
            let smart = (total + 1) % 3 == 1 ? 1 : (total + 2) % 3 == 1 ? 2 : 1
            let n = skill.blunders(&rng, weakest: 1, strongest: 0) ? rng.int(in: 1...2) : smart
            return .play(.add(n), after: BotThinkTime.delay(using: &rng))
        }
    }
    static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> Bot {
        Bot(me: me, skill: skill, rng: GameRNG(seed: seed))
    }
}

/// Real-time: 10 Hz for 5 seconds; every `.push` scores a point (at most one per player per tick).
enum PushRace: GameDefinition, BotPlayable {
    struct State: Codable, Sendable {
        var players: [PlayerID]
        var scores: [Int]
        var pushedThisTick: Set<Int> = []
        var time: Double = 0
    }
    enum Action: Codable, Sendable { case push }
    struct PublicView: Codable, Equatable, Sendable { var scores: [Int]; var time: Double }
    struct PrivateView: Codable, Equatable, Sendable {}

    static let info = GameInfo(id: "push-race", title: "Push", tagline: "", rules: "Push.", symbol: "star",
                               categories: [.realtime], minPlayers: 1, maxPlayers: 4, tickRate: 10,
                               sendsViewsUnreliably: true)
    static let length = 5.0

    static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        State(players: players.map(\.id), scores: Array(repeating: 0, count: players.count))
    }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.push, from: p):
            guard state.time < length else { throw GameError.gameOver }
            guard let i = state.players.firstIndex(of: p) else { throw GameError.unknownPlayer }
            guard !state.pushedThisTick.contains(i) else { throw GameError("Too fast") }
            state.pushedThisTick.insert(i)
            state.scores[i] += 1
        case let .tick(elapsed):
            state.time += elapsed
            state.pushedThisTick = []
        case .playerLeft:
            break
        }
        return []
    }
    static func publicView(_ s: State) -> PublicView { PublicView(scores: s.scores, time: s.time) }
    static func privateView(_ s: State, for player: PlayerID) -> PrivateView { PrivateView() }
    static func result(_ s: State) -> GameResult? {
        guard s.time >= length - 1e-9 else { return nil }
        return .ranked(byScore: Dictionary(uniqueKeysWithValues: zip(s.players, s.scores)))
    }

    struct Bot: GameBot {
        typealias Game = PushRace
        let skill: BotSkill
        var rng: GameRNG
        var ticksSeen = 0
        mutating func act(_ ctx: BotContext<PushRace>) -> BotDecision<Action> {
            ticksSeen += 1
            guard ctx.tickElapsed > 0 else { return .wait }
            return Double.random(in: 0..<1, using: &rng) < skill.level ? .play(.push) : .wait
        }
    }
    static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> Bot {
        Bot(skill: skill, rng: GameRNG(seed: seed))
    }
}

// MARK: - Tests

final class BotSkillTests: XCTestCase {
    func testClampsAndCodesAsANumber() throws {
        XCTAssertEqual(BotSkill(level: 3).level, 1)
        XCTAssertEqual(BotSkill(level: -1).level, 0)
        XCTAssertEqual(BotSkill(level: .nan).level, 0)
        var s = BotSkill.medium
        s.level = 9
        XCTAssertEqual(s.level, 1)
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(BotSkill(level: 0.5)), as: UTF8.self), "0.5")
        XCTAssertEqual(try JSONDecoder().decode(BotSkill.self, from: Data("7".utf8)).level, 1)
        XCTAssertTrue(BotSkill.easy < .medium && BotSkill.medium < .hard && BotSkill.hard < .expert)
    }

    func testScalingAndBlunders() {
        XCTAssertEqual(BotSkill(level: 0).scaled(weakest: 0.8, strongest: 0.2), 0.8, accuracy: 1e-9)
        XCTAssertEqual(BotSkill(level: 1).scaled(weakest: 0.8, strongest: 0.2), 0.2, accuracy: 1e-9)
        XCTAssertEqual(BotSkill(level: 0.5).scaled(weakest: 1, strongest: 6), 4)
        var rng = GameRNG(seed: 1)
        XCTAssertFalse((0..<1000).contains { _ in BotSkill.expert.blunders(&rng) })
        XCTAssertTrue((0..<1000).allSatisfy { _ in BotSkill(level: 0).blunders(&rng, weakest: 1) })
    }

    func testThinkTimeStaysInRange() {
        var rng = GameRNG(seed: 3)
        for w in [0.0, 0.5, 1.0, .nan] {
            for _ in 0..<200 {
                XCTAssertTrue(BotThinkTime.turn.contains(BotThinkTime.delay(using: &rng, weight: w)))
            }
        }
    }

    func testBotDecisionSanitisesDelay() {
        XCTAssertEqual(BotDecision<Int>.play(1, after: -3).delay, 0)
        XCTAssertEqual(BotDecision<Int>(actions: [1], delay: .infinity).delay, 0)
        XCTAssertTrue(BotDecision<Int>.wait.actions.isEmpty)
    }
}

final class BotPlayerInfoTests: XCTestCase {
    func testIsBotIsOptionalOnTheWireAndOnlyWrittenWhenTrue() throws {
        let old = #"{"id":"p1","name":"Ava","avatar":"cat.fill","colorIndex":2}"#
        let human = try JSONDecoder().decode(PlayerInfo.self, from: Data(old.utf8))
        XCTAssertFalse(human.isBot)
        XCTAssertFalse(String(decoding: try GameCoding.encode(human), as: UTF8.self).contains("isBot"))
        let bot = PlayerInfo(id: PlayerID("bot-x"), name: "Robo", avatar: "atom", colorIndex: 1, isBot: true)
        XCTAssertEqual(try GameCoding.decode(PlayerInfo.self, from: GameCoding.encode(bot)), bot)
    }

    func testRosterMakesDistinctValidBots() {
        var rng = GameRNG(seed: 9)
        var players = [PlayerInfo].sample(2)
        for _ in 0..<6 {
            let bot = BotRoster.makePlayer(avoiding: players, using: &rng)
            XCTAssertTrue(bot.isBot)
            XCTAssertTrue(BotRoster.isBotID(bot.id))
            XCTAssertTrue(PlayerAvatar.isValid(bot.avatar))
            XCTAssertFalse(players.contains { $0.name == bot.name || $0.avatar == bot.avatar || $0.id == bot.id })
            players.append(bot)
        }
        XCTAssertTrue(BotRoster.avatars.allSatisfy(PlayerAvatar.isValid))
        // Runs out of fresh names gracefully.
        for _ in 0..<40 { players.append(BotRoster.makePlayer(avoiding: players, using: &rng)) }
        XCTAssertEqual(Set(players.map(\.id)).count, players.count)
    }

    func testRosterSkipsNamesSharingAWordWithAPlayer() {
        // Every roster name but one appears as a word in someone's name, in any case.
        let keep = "Rivet"
        let taken = BotRoster.names.filter { $0 != keep }
        let people = taken.enumerated().map { i, name in
            PlayerInfo(id: PlayerID("p\(i)"), name: i.isMultiple(of: 2) ? "\(name.uppercased()) Dad" : "Mom-\(name)",
                       avatar: "cat.fill")
        }
        for seed in 0..<20 {
            var rng = GameRNG(seed: UInt64(seed))
            XCTAssertEqual(BotRoster.makePlayer(avoiding: people, using: &rng).name, keep)
        }
    }
}

final class AnyGameBotTests: XCTestCase {
    func testConformanceIsDetected() {
        let ttt = AnyGame(TicTacToe.self)
        XCTAssertTrue(ttt.supportsBots)
        XCTAssertEqual(ttt.info.botSupport, BotSupport(opponents: 1...1, defaultOpponents: 1))
        XCTAssertTrue(ttt.info.supportsBots)
        let race = AnyGame(RaceToTen.self)
        XCTAssertEqual(race.info.botSupport?.opponents, 1...3)
        XCTAssertEqual(race.info.botSupport?.defaultOpponents, 3)
        XCTAssertFalse(AnyGame(KickoffGameUI.self).supportsBots)
        XCTAssertNil(AnyGame(KickoffGameUI.self).info.botSupport)
        XCTAssertNil(TicTacToe.info.botSupport, "the static info is untouched")
    }

    func testStandardSupport() {
        let solo = GameInfo(id: "s", title: "S", tagline: "", rules: "", symbol: "a", categories: [], minPlayers: 1, maxPlayers: 1)
        XCTAssertNil(BotSupport.standard(for: solo))
        let big = GameInfo(id: "b", title: "B", tagline: "", rules: "", symbol: "a", categories: [], minPlayers: 4, maxPlayers: 8)
        XCTAssertEqual(BotSupport.standard(for: big), BotSupport(opponents: 3...7, defaultOpponents: 3))
        XCTAssertEqual(BotSupport(opponents: 2...4, defaultOpponents: 9).defaultOpponents, 4)
    }

    @MainActor
    func testFactoryBuildsAWorkingBot() async throws {
        let game = AnyGame(TicTacToe.self)
        let players = [PlayerInfo].sample(2)
        let host = game.makeHostRuntime(players: players, seed: 1)
        let current = try GameCoding.decode(TicTacToe.PublicView.self, from: host.publicViewData()).currentPlayer!
        let clock = ManualBotClock()
        let bot = try XCTUnwrap(game.makeBotRuntime(.init(me: current, players: players, skill: .expert, seed: 5),
                                                    clock: clock, publicView: host.publicViewData(),
                                                    privateView: host.privateViewData(for: current)))
        var sent: [Data] = []
        bot.sendAction = { sent.append($0) }
        bot.start()
        XCTAssertTrue(sent.isEmpty, "waits its think time")
        clock.advance(by: BotThinkTime.turn.upperBound + 0.01)
        XCTAssertEqual(sent.count, 1)
        _ = try host.apply(.action(sent[0], from: current))
        let none = try AnyGame(KickoffGameUI.self).makeBotRuntime(.init(me: current, players: players, skill: .easy, seed: 1),
                                                                  clock: clock, publicView: Data(), privateView: Data())
        XCTAssertNil(none)
    }
}

final class ManualBotClockTests: XCTestCase {
    @MainActor
    func testRunsInTimeOrderAndHonoursCancel() async {
        let clock = ManualBotClock()
        var log: [String] = []
        _ = clock.schedule(after: 2) { log.append("b") }
        _ = clock.schedule(after: 1) { log.append("a") }
        let c = clock.schedule(after: 1.5) { log.append("cancelled") }
        _ = clock.schedule(after: 2) { log.append("b2") }
        c.cancel()
        clock.advance(by: 1.9)
        XCTAssertEqual(log, ["a"])
        XCTAssertEqual(clock.now, 1.9, accuracy: 1e-9)
        clock.advance(by: 5)
        XCTAssertEqual(log, ["a", "b", "b2"])
        var value = 0
        clock.runOffMainActor({ 41 + 1 }, completion: { value = $0 })
        XCTAssertEqual(value, 0, "completion is queued, not re-entrant")
        clock.runNext()
        XCTAssertEqual(value, 42)
    }
}

final class BotDriverTests: XCTestCase {
    typealias View = RaceToTen.PublicView

    @MainActor
    private func driver(_ bot: ScriptedBot<RaceToTen>, clock: ManualBotClock,
                        view: View = View(total: 0, current: PlayerID("p1"), acked: true)) -> BotDriver<ScriptedBot<RaceToTen>> {
        BotDriver(bot: bot, me: PlayerID("p1"), players: .sample(2), skill: .medium, clock: clock,
                  publicView: view, privateView: .init(mustAck: nil), background: false)
    }

    private func data(_ v: View) -> Data { try! GameCoding.encode(v) }

    @MainActor
    func testThinkDelayIsNotRestartedByNewViews() async throws {
        let clock = ManualBotClock()
        let d = driver(ScriptedBot { ctx in .play(.add(1), after: 1.0) }, clock: clock)
        var sentAt: [Double] = []
        d.sendAction = { _ in sentAt.append(clock.now) }
        d.start()
        clock.advance(by: 0.6)
        try d.receive(publicView: data(View(total: 0, current: PlayerID("p1"), acked: true)), privateView: nil)
        XCTAssertEqual(d.decisions, 2)
        clock.advance(by: 0.5)
        XCTAssertEqual(sentAt.count, 1)
        XCTAssertEqual(sentAt[0], 1.0, accuracy: 1e-9, "fires 1 s after it started thinking, not 1.6 s")
    }

    @MainActor
    func testNewViewCancelsAStaleDecision() async throws {
        let clock = ManualBotClock()
        let d = driver(ScriptedBot { ctx in
            ctx.publicView.current == ctx.me ? .play(.add(1), after: 1.0) : .wait
        }, clock: clock)
        var sent = 0
        d.sendAction = { _ in sent += 1 }
        d.start()
        clock.advance(by: 0.5)
        // Not our turn any more (e.g. we were skipped): the pending move is dropped.
        try d.receive(publicView: data(View(total: 3, current: PlayerID("p2"), acked: true)), privateView: nil)
        clock.advance(by: 5)
        XCTAssertEqual(sent, 0)
    }

    @MainActor
    func testRejectionsRetryABoundedNumberOfTimes() async throws {
        let clock = ManualBotClock()
        let d = driver(ScriptedBot { _ in .play(.add(5)) }, clock: clock)
        var sent = 0
        d.sendAction = { _ in sent += 1 }
        d.start()
        XCTAssertEqual(sent, 1)
        for _ in 0..<10 {
            d.actionRejected("Add 1 or 2")
            clock.advance(by: 1)
        }
        XCTAssertEqual(sent, 1 + BotDriver<ScriptedBot<RaceToTen>>.maxRejectionRetries)
        // New views reset the streak.
        try d.receive(publicView: data(View(total: 1, current: PlayerID("p1"), acked: true)), privateView: nil)
        XCTAssertEqual(sent, 2 + BotDriver<ScriptedBot<RaceToTen>>.maxRejectionRetries)
    }

    @MainActor
    func testContextCarriesTheRejection() async throws {
        let clock = ManualBotClock()
        let seen = Box<[String?]>([])
        let d = driver(ScriptedBot { ctx in seen.value.append(ctx.lastRejection); return .play(.add(1)) }, clock: clock)
        d.start()
        d.actionRejected("nope")
        clock.advance(by: 1)
        XCTAssertEqual(seen.value, [nil, "nope"])
    }

    @MainActor
    func testStopSilencesTheBot() async throws {
        let clock = ManualBotClock()
        let d = driver(ScriptedBot { _ in .play(.add(1), after: 1) }, clock: clock)
        var sent = 0
        d.sendAction = { _ in sent += 1 }
        d.start()
        d.stop()
        clock.advance(by: 5)
        try d.receive(publicView: data(View(total: 1, current: PlayerID("p1"), acked: true)), privateView: nil)
        clock.advance(by: 5)
        XCTAssertEqual(sent, 0)
    }

    @MainActor
    func testOffMainDecisionsForStaleViewsAreDropped() async throws {
        let clock = ManualBotClock()
        let d = BotDriver(bot: SlowBot(), me: PlayerID("p1"), players: .sample(2), skill: .hard, clock: clock,
                          publicView: View(total: 0, current: PlayerID("p1"), acked: true),
                          privateView: .init(mustAck: nil), background: false)
        var sent: [RaceToTen.Action] = []
        d.sendAction = { sent.append(try! GameCoding.decode(RaceToTen.Action.self, from: $0)) }
        d.start()                       // computes (inline in the manual clock), completion queued
        try d.receive(publicView: data(View(total: 4, current: PlayerID("p1"), acked: true)), privateView: nil)
        clock.advance(by: 0)            // first completion: stale, dropped and recomputed
        clock.advance(by: 0)
        XCTAssertEqual(sent, [.add(4 % 2 + 1)], "only the decision for the newest views is sent")
        XCTAssertEqual(d.bot.searches, 1, "the dropped search's bot state was discarded")
    }

    @MainActor
    func testNewViewsDropAWaitingOffMainDecisionWhileRecomputing() async throws {
        let clock = SlowComputeClock(computeTime: 0.8)
        let d = BotDriver(bot: DelayedSlowBot(), me: PlayerID("p1"), players: .sample(2), skill: .hard, clock: clock,
                          publicView: View(total: 1, current: PlayerID("p1"), acked: true),
                          privateView: .init(mustAck: nil), background: false)
        var sent: [(RaceToTen.Action, Double)] = []
        d.sendAction = { sent.append((try! GameCoding.decode(RaceToTen.Action.self, from: $0), clock.now)) }
        d.start()                       // search finishes at 0.8, decision waits until 1.0
        clock.manual.advance(by: 0.9)
        XCTAssertTrue(sent.isEmpty)
        // New views at 0.9: the search for them finishes at 1.7. The old decision must not fire at 1.0.
        try d.receive(publicView: data(View(total: 4, current: PlayerID("p1"), acked: true)), privateView: nil)
        clock.manual.advance(by: 2)
        XCTAssertEqual(sent.map(\.0), [.add(4 % 2 + 1)], "only the decision for the newest views is sent")
        XCTAssertEqual(sent.first?.1 ?? 0, 1.7, accuracy: 1e-9, "sent once the fresh search is done (its think time had passed)")
    }

    @MainActor
    func testLiveClockRunsOffMainBotsInTheBackground() async throws {
        let clock = LiveBotClock()
        let d = BotDriver(bot: SlowBot(), me: PlayerID("p1"), players: .sample(2), skill: .hard, clock: clock,
                          publicView: View(total: 1, current: PlayerID("p1"), acked: true),
                          privateView: .init(mustAck: nil))
        var sent: [RaceToTen.Action] = []
        d.sendAction = { sent.append(try! GameCoding.decode(RaceToTen.Action.self, from: $0)) }
        d.start()
        XCTAssertTrue(sent.isEmpty, "start returns before the search finishes")
        for _ in 0..<200 where sent.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(sent, [.add(1 % 2 + 1)])
        XCTAssertFalse(SlowBot.ranOnMainThread.value)
    }
}

/// An off-main bot that records where it ran.
struct SlowBot: GameBot {
    typealias Game = RaceToTen
    static var computesOffMainActor: Bool { true }
    static let ranOnMainThread = LockedFlag()
    var searches = 0
    mutating func act(_ ctx: BotContext<RaceToTen>) -> BotDecision<RaceToTen.Action> {
        if Thread.isMainThread { SlowBot.ranOnMainThread.set() }
        searches += 1
        return .play(.add(ctx.publicView.total % 2 + 1))
    }
}

/// An off-main bot that waits a second before each move.
struct DelayedSlowBot: GameBot {
    typealias Game = RaceToTen
    static var computesOffMainActor: Bool { true }
    mutating func act(_ ctx: BotContext<RaceToTen>) -> BotDecision<RaceToTen.Action> {
        .play(.add(ctx.publicView.total % 2 + 1), after: 1.0)
    }
}

/// A manual clock whose off-main work takes `computeTime` fake seconds to complete.
@MainActor
final class SlowComputeClock: BotClock {
    let manual = ManualBotClock()
    let computeTime: TimeInterval
    init(computeTime: TimeInterval) { self.computeTime = computeTime }
    var now: TimeInterval { manual.now }
    func schedule(after delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> BotTimer {
        manual.schedule(after: delay, work)
    }
    func runOffMainActor<T: Sendable>(_ work: @escaping @Sendable () -> T, completion: @escaping @MainActor (T) -> Void) {
        let value = work()
        _ = manual.schedule(after: computeTime) { completion(value) }
    }
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func set() { lock.lock(); flag = true; lock.unlock() }
}

final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

final class BotArenaTests: XCTestCase {
    @MainActor
    func testBotsRunProtocolStepsAndFinish() async throws {
        for seed in 1...10 as ClosedRange<UInt64> {
            let arena = BotArena<RaceToTen>(skills: [.medium, .easy, .hard], seed: seed)
            let result = try XCTUnwrap(arena.run(), "seed \(seed)")
            XCTAssertEqual(result.winners.count, 1)
            XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
            XCTAssertGreaterThan(arena.now, 1, "think delays use fake time")
        }
    }

    @MainActor
    func testDeterministicForASeed() async throws {
        func play() -> (GameResult?, TimeInterval) {
            let arena = BotArena<RaceToTen>(skills: [.medium, .medium], seed: 11)
            return (arena.run(), arena.now)
        }
        let a = play(), b = play()
        XCTAssertEqual(a.0, b.0)
        XCTAssertEqual(a.1, b.1)
    }

    @MainActor
    func testExpertBeatsEasyAtRaceToTen() async throws {
        var expertWins = 0
        for seed in 1...40 as ClosedRange<UInt64> {
            let expertFirst = seed % 2 == 0
            let arena = BotArena<RaceToTen>(skills: expertFirst ? [.expert, .easy] : [.easy, .expert], seed: seed)
            let result = try XCTUnwrap(arena.run())
            if result.winners == [arena.ids[expertFirst ? 0 : 1]] { expertWins += 1 }
        }
        XCTAssertGreaterThan(expertWins, 28)
    }

    @MainActor
    func testIdleSeatStillAnswersProtocolStepsAndLeaving() async throws {
        let players = [PlayerInfo].sample(2)
        let arena = BotArena<RaceToTen>(players: players, seats: [players[0].id: .bot(.expert)], seed: 2)
        arena.advance(by: 60)
        XCTAssertNil(arena.result)
        if arena.publicView().current == players[1].id {
            XCTAssertTrue(arena.publicView().acked, "the idle seat's autoActions ran")
        }
        arena.playerLeft(players[1].id)
        XCTAssertEqual(arena.result?.winners, [players[0].id])
    }

    @MainActor
    func testScriptedMovesAndManualSends() async throws {
        let players = [PlayerInfo].sample(2)
        let arena = BotArena<RaceToTen>(players: players, seats: [:], seed: 1)
        let first = try XCTUnwrap(arena.publicView().current)
        XCTAssertThrowsError(try arena.send(.add(3), as: first))
        try arena.send(.add(2), as: first)
        XCTAssertEqual(arena.publicView().total, 2)
    }

    @MainActor
    func testRealTimeBotsActEveryTick() async throws {
        let arena = BotArena<PushRace>(skills: [.expert, .easy], seed: 1)
        let result = try XCTUnwrap(arena.run(timeLimit: 10))
        let scores = arena.publicView().scores
        XCTAssertEqual(scores[0], 50 - 1, "one push per tick after the first tick")
        XCTAssertLessThan(scores[1], scores[0])
        XCTAssertEqual(result.winners, [arena.ids[0]])
        XCTAssertEqual(arena.now, PushRace.length, accuracy: 1e-6)
    }
}

/// The clock a match's bots think on stops with the match: `now` skips the pause, and work waits out only what
/// was left of its delay.
@MainActor
final class PausableBotClockTests: XCTestCase {
    func testNowSkipsThePauseAndWorkWaitsOutTheRestOfItsDelay() async {
        let base = ManualBotClock()
        let clock = PausableBotClock(base: base)
        var ran: [String] = []
        base.advance(to: 1)
        _ = clock.schedule(after: 0.5) { ran.append("swing at 1.5") }
        let cancelled = clock.schedule(after: 0.6) { ran.append("cancelled") }
        base.advance(to: 1.2)
        clock.pause()
        XCTAssertTrue(clock.isPaused)
        XCTAssertEqual(clock.now, 1.2, accuracy: 1e-12)
        _ = clock.schedule(after: 0) { ran.append("scheduled while paused") }
        clock.runOffMainActor({ 7 }) { value in ran.append("finished off-main \(value)") }
        base.advance(by: 45)
        XCTAssertEqual(clock.now, 1.2, accuracy: 1e-12, "stands still")
        XCTAssertEqual(ran, [], "nothing runs while paused")
        cancelled.cancel()

        clock.resume()
        XCTAssertEqual(clock.now, 1.2, accuracy: 1e-12, "carries on where it stopped")
        XCTAssertEqual(clock.pausedSeconds, 45, accuracy: 1e-12)
        base.advance(by: 0.01)
        XCTAssertEqual(ran, ["scheduled while paused", "finished off-main 7"])
        base.advance(by: 0.28)
        XCTAssertEqual(ran.count, 2, "not before its game time")
        base.advance(by: 0.02)
        XCTAssertEqual(ran.last, "swing at 1.5", "0.3 s of game time after the pause, as before it")
        XCTAssertEqual(clock.now, 1.51, accuracy: 1e-9)
        base.advance(by: 10)
        XCTAssertEqual(ran.count, 3, "the cancelled work never runs")
    }

    func testPauseAndResumeAreIdempotent() async {
        let base = ManualBotClock()
        let clock = PausableBotClock(base: base)
        base.advance(to: 2)
        clock.resume()
        XCTAssertEqual(clock.now, 2)
        clock.pause()
        base.advance(by: 3)
        clock.pause()
        base.advance(by: 3)
        clock.resume()
        clock.resume()
        XCTAssertEqual(clock.now, 2, accuracy: 1e-12)
        base.advance(by: 1)
        XCTAssertEqual(clock.now, 3, accuracy: 1e-12)
    }
}
