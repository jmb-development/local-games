import Foundation

/// Plays whole matches between computer players headlessly, synchronously and deterministically, on a fake
/// clock. Use it to test bots ("higher skill beats lower skill", "the bot never stalls", "it survives a player
/// leaving"):
///
///     @MainActor func testExpertBeatsEasy() async throws {
///         var expertWins = 0
///         for seed in 1...40 as ClosedRange<UInt64> {
///             let arena = BotArena<TicTacToe>(skills: [.expert, .easy], seed: seed)
///             let result = try XCTUnwrap(arena.run())
///             if result.winners == [arena.ids[0]] { expertWins += 1 }
///         }
///         XCTAssertGreaterThan(expertWins, 20)
///     }
///
/// Like the host, it applies every action through `reduce`, sends each seat only its own views (as JSON, so view
/// coding is exercised too), runs every seat's `autoActions`, honours `.scheduleTick` and, for real-time games,
/// ticks at `GameInfo.tickRate`. Bots run exactly as in the app (same `BotDriver`, same think delays) except that
/// time is fake, off-main bots compute inline and `prepare` gets `wake: nil`. Nothing touches the network.
@MainActor
public final class BotArena<G: BotPlayable> {
    /// Who sits in a seat.
    public enum Seat {
        /// The game's own bot (`G.makeBot`) at this skill.
        case bot(BotSkill)
        /// Any bot for this game, e.g. a `ScriptedBot` playing randomly or following a script.
        case custom(any GameBot<G>)
        /// Runs only `autoActions` (protocol steps) and never moves: a player who went quiet.
        case idle
    }

    public let players: [PlayerInfo]
    /// The authoritative state (inspect it in assertions).
    public private(set) var state: G.State
    /// The fake clock every bot and timer runs on.
    public let clock = ManualBotClock()
    /// Every effect the game emitted, in order.
    public private(set) var effects: [GameEffect] = []
    /// Actions the reducer accepted, per player.
    public private(set) var acceptedActions: [PlayerID: Int] = [:]
    /// Actions the reducer rejected: who sent them and the message.
    public private(set) var rejections: [(player: PlayerID, message: String)] = []
    /// Players who left (`playerLeft`).
    public private(set) var departed: Set<PlayerID> = []

    private var drivers: [PlayerID: any BotRuntime] = [:]
    private var inbox: [(PlayerID, Data)] = []
    private var lastPublic: Data?
    private var lastPrivate: [PlayerID: Data] = [:]
    private var scheduledTickAt: TimeInterval?
    private var scheduledTickDelay: TimeInterval = 0
    private var nextGameTick: TimeInterval?
    private var lastGameTick: TimeInterval = 0
    private let tickInterval: TimeInterval?

    /// A match with these players and seats (players without a seat are `.idle`). `botSeed` seeds the bots
    /// (defaults to a value derived from `seed`). `settings`: lobby picks (`GameSetting`), resolved as the host
    /// resolves them. `setUp` adjusts the starting state before anyone sees it (say, a game setting a test pins).
    public init(players: [PlayerInfo], seats: [PlayerID: Seat], seed: UInt64 = 1, botSeed: UInt64? = nil,
                settings: GameSettingValues = [:], setUp: (inout G.State) -> Void = { _ in }) {
        self.players = players
        var start = G.initialState(players: players, seed: seed,
                                   settings: GameSetting.resolve(settings, for: G.settings))
        setUp(&start)
        self.state = start
        if let rate = G.info.tickRate, rate > 0 {
            tickInterval = 1 / rate
            nextGameTick = 1 / rate
        } else {
            tickInterval = nil
        }
        lastPublic = encode(G.publicView(state))
        let base = botSeed ?? (seed &* 0x9E37_79B9_7F4A_7C15 &+ 0xB07)
        for (index, p) in players.enumerated() {
            lastPrivate[p.id] = encode(G.privateView(state, for: p.id))
            let botSeedForSeat = base &+ UInt64(index + 1) &* 0xD1B5_4A32_D192_ED03
            let driver: any BotRuntime
            switch seats[p.id] ?? .idle {
            case let .bot(skill):
                driver = makeDriver(G.makeBot(me: p.id, players: players, skill: skill, seed: botSeedForSeat),
                                    player: p.id, skill: skill)
            case let .custom(bot):
                driver = makeDriver(bot, player: p.id, skill: .expert)
            case .idle:
                driver = makeDriver(IdleBot<G>(), player: p.id, skill: .expert)
            }
            let id = p.id
            driver.sendAction = { [weak self] data in self?.inbox.append((id, data)) }
            drivers[p.id] = driver
        }
        for p in players { drivers[p.id]?.start() }
        deliver(G.initialEffects(state))
        drain()
    }

    /// Every seat is the game's own bot, with `skills[i]` for seat `i` (players are `[PlayerInfo].sample`, marked
    /// as bots).
    public convenience init(skills: [BotSkill], seed: UInt64 = 1, botSeed: UInt64? = nil,
                            settings: GameSettingValues = [:], setUp: (inout G.State) -> Void = { _ in }) {
        var players = [PlayerInfo].sample(skills.count)
        for i in players.indices { players[i].isBot = true }
        var seats: [PlayerID: Seat] = [:]
        for (p, s) in zip(players, skills) { seats[p.id] = .bot(s) }
        self.init(players: players, seats: seats, seed: seed, botSeed: botSeed, settings: settings, setUp: setUp)
    }

    public var ids: [PlayerID] { players.map(\.id) }
    public var result: GameResult? { G.result(state) }
    public var isOver: Bool { result != nil }
    /// Fake seconds since the match started.
    public var now: TimeInterval { clock.now }
    public func publicView() -> G.PublicView { G.publicView(state) }
    public func privateView(for player: PlayerID) -> G.PrivateView { G.privateView(state, for: player) }

    /// Plays until the game has a result or `timeLimit` fake seconds have passed (or nothing can ever happen
    /// again: no bot wants to move and no timer is pending). Returns the result, `nil` if there is none.
    @discardableResult
    public func run(timeLimit: TimeInterval = 3600) -> GameResult? {
        while result == nil, step(until: timeLimit) {}
        return result
    }

    /// Advances to the next event (a bot's timer, a scheduled tick or a real-time tick) no later than `limit`
    /// and processes it. Returns false when nothing is left before `limit` or the game is over.
    @discardableResult
    public func step(until limit: TimeInterval = .infinity) -> Bool {
        drain()
        guard result == nil else { return false }
        let botTime = clock.nextDueTime
        let candidates = [botTime, scheduledTickAt, nextGameTick].compactMap { $0 }
        guard let next = candidates.min(), next <= limit else { return false }
        if let t = botTime, t == next {
            clock.runNext()
        } else if let t = scheduledTickAt, t == next {
            clock.advance(to: t)
            scheduledTickAt = nil
            apply(.tick(elapsed: scheduledTickDelay), from: nil)
        } else if let t = nextGameTick, let interval = tickInterval {
            clock.advance(to: t)
            let elapsed = t - lastGameTick
            lastGameTick = t
            nextGameTick = t + interval
            apply(.tick(elapsed: elapsed), from: nil)
            for p in players where !departed.contains(p.id) { drivers[p.id]?.tick(elapsed: elapsed) }
        }
        drain()
        return true
    }

    /// Moves the fake clock forward by `seconds`, processing everything due on the way.
    public func advance(by seconds: TimeInterval) {
        let end = clock.now + seconds
        while result == nil, step(until: end) {}
        if clock.now < end { clock.advance(to: end) }
    }

    /// Sends an action for a player directly (e.g. a scripted human move). Throws the reducer's error.
    public func send(_ action: G.Action, as player: PlayerID) throws {
        let effects = try G.reduce(&state, .action(action, from: player))
        acceptedActions[player, default: 0] += 1
        afterInput(effects)
        drain()
    }

    /// The player leaves: their bot stops and the game gets `.playerLeft`.
    public func playerLeft(_ player: PlayerID) {
        guard !departed.contains(player) else { return }
        departed.insert(player)
        drivers[player]?.stop()
        apply(.playerLeft(player), from: nil)
        drain()
    }

    // MARK: - Internals

    private func makeDriver<B: GameBot>(_ bot: B, player: PlayerID, skill: BotSkill) -> any BotRuntime
    where B.Game == G {
        BotDriver(bot: bot, me: player, players: players, skill: skill, clock: clock,
                  publicView: G.publicView(state), privateView: G.privateView(state, for: player), background: false)
    }

    /// Applies queued bot actions until none are left (bounded, so a bot loop cannot hang a test).
    private func drain() {
        var budget = 100_000
        while !inbox.isEmpty, budget > 0 {
            budget -= 1
            let (player, data) = inbox.removeFirst()
            guard !departed.contains(player), result == nil else { continue }
            do {
                apply(.action(try GameCoding.decode(G.Action.self, from: data), from: player), from: player)
            } catch {
                continue
            }
        }
    }

    private func apply(_ input: GameInput<G.Action>, from player: PlayerID?) {
        guard result == nil else { return }
        do {
            let new = try G.reduce(&state, input)
            if let player { acceptedActions[player, default: 0] += 1 }
            afterInput(new)
        } catch {
            guard let player else { return }
            let message = (error as? GameError)?.message ?? "\(error)"
            rejections.append((player, message))
            drivers[player]?.actionRejected(message)
        }
    }

    private func afterInput(_ new: [GameEffect]) {
        broadcast()
        deliver(new)
        if result != nil {
            for d in drivers.values { d.stop() }
        }
    }

    private func deliver(_ new: [GameEffect]) {
        effects += new
        for e in new {
            if case let .scheduleTick(after) = e {
                let d = after.isFinite ? max(0, after) : 86_400
                scheduledTickDelay = d
                scheduledTickAt = clock.now + d
            }
        }
    }

    /// Sends every seat its changed views, private first (like the host).
    private func broadcast() {
        let pub = encode(G.publicView(state))
        let pubChanged = pub != lastPublic
        lastPublic = pub
        for p in players where !departed.contains(p.id) {
            let priv = encode(G.privateView(state, for: p.id))
            let privChanged = priv != lastPrivate[p.id]
            lastPrivate[p.id] = priv
            guard pubChanged || privChanged else { continue }
            try? drivers[p.id]?.receive(publicView: pubChanged ? pub : nil, privateView: privChanged ? priv : nil)
        }
    }

    private func encode<T: Encodable>(_ value: T) -> Data { (try? GameCoding.encode(value)) ?? Data() }
}
