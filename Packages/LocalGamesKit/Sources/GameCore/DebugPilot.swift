#if DEBUG
import Foundation

// DEBUG only, for looking at screens (`-LGDebugScreen watch:<game>` and `over:<game>`, docs/SCREENSHOTS.md): plays
// this phone's own seat with a computer player, and plays a whole match out in a moment to get a real result.

/// A game without computer players that can still show itself being played: a simple scripted player for any seat.
public protocol DebugDemoGame: GameDefinition {
    static func makeDebugPlayer(me: PlayerID, players: [PlayerInfo]) -> ScriptedBot<Self>
}

/// What `DebugPilot` needs from a phone's running game; `GameViewContext` is the one implementation.
@MainActor
public protocol DebugPilotable: ClientGameRuntime {
    /// Goes up with every view that arrives.
    var updateCount: Int { get }
    func debugViews() throws -> (publicView: Data, privateView: Data)
    /// A computer player for this phone's own seat; `nil` when the game has none.
    func makeDebugPlayer(clock: any BotClock) -> (any BotRuntime)?
    /// The result of a whole match between computer players in these seats; made-up scores for a game without them, or
    /// when the match takes too long.
    func debugPlayedOutResult(seed: UInt64) -> GameResult
}

extension GameViewContext: DebugPilotable {
    public func debugViews() throws -> (publicView: Data, privateView: Data) {
        (try GameCoding.encode(publicView), try GameCoding.encode(privateView))
    }

    public func makeDebugPlayer(clock: any BotClock) -> (any BotRuntime)? {
        if let game = G.self as? any BotPlayable.Type { return driver(game, clock: clock) }
        if let game = G.self as? any DebugDemoGame.Type { return demoDriver(game, clock: clock) }
        return nil
    }

    private func driver<B: BotPlayable>(_ game: B.Type, clock: any BotClock) -> (any BotRuntime)? {
        guard let publicView = publicView as? B.PublicView, let privateView = privateView as? B.PrivateView else { return nil }
        return BotDriver(bot: B.makeBot(me: me, players: players, skill: .hard, seed: 1), me: me, players: players,
                         skill: .hard, clock: clock, publicView: publicView, privateView: privateView)
    }

    private func demoDriver<D: DebugDemoGame>(_ game: D.Type, clock: any BotClock) -> (any BotRuntime)? {
        guard let publicView = publicView as? D.PublicView, let privateView = privateView as? D.PrivateView else { return nil }
        return BotDriver(bot: D.makeDebugPlayer(me: me, players: players), me: me, players: players,
                         skill: .hard, clock: clock, publicView: publicView, privateView: privateView)
    }

    public func debugPlayedOutResult(seed: UInt64) -> GameResult {
        if let game = G.self as? any BotPlayable.Type, let result = playOut(game, seed: seed) { return result }
        let scores = Dictionary(uniqueKeysWithValues: players.enumerated().map { ($1.id, 12 - 3 * $0) })
        return .ranked(byScore: scores, names: Dictionary(uniqueKeysWithValues: players.map { ($0.id, $0.name) }))
    }

    /// Gives up after a few seconds (a long Chess game), as the app stands still meanwhile.
    private func playOut<B: BotPlayable>(_ game: B.Type, seed: UInt64) -> GameResult? {
        let seats = Dictionary(uniqueKeysWithValues: players.map { ($0.id, BotArena<B>.Seat.bot($0.id == me ? .medium : .easy)) })
        let arena = BotArena<B>(players: players, seats: seats, seed: seed)
        let deadline = ContinuousClock.now + .seconds(15)
        while arena.step(), ContinuousClock.now < deadline {}
        return arena.result
    }
}

/// Plays this phone's seat in a running match with a computer player. The screen's own input is ignored meanwhile.
@MainActor
public final class DebugPilot {
    private let runtime: any DebugPilotable
    private let player: any BotRuntime
    private let clock: PausableBotClock
    private var seen: Int
    private var loop: Task<Void, Never>?
    private var played: TimeInterval = 0
    /// Called with every whole second played.
    public var onSecond: ((Int) -> Void)?
    /// While true the player does nothing and no time passes for it.
    public var isHeld = false {
        didSet { isHeld ? clock.pause() : clock.resume() }
    }

    /// `nil` when the game has no player for the seat.
    public init?(_ runtime: any ClientGameRuntime) {
        guard let runtime = runtime as? any DebugPilotable else { return nil }
        let clock = PausableBotClock(base: LiveBotClock(), rate: runtime.info.clockRate)
        guard let player = runtime.makeDebugPlayer(clock: clock) else { return nil }
        self.runtime = runtime
        self.player = player
        self.clock = clock
        seen = runtime.updateCount
        let send = runtime.sendAction
        player.sendAction = { send($0) }
        runtime.sendAction = { _ in }
        player.start()
        let interval = 1 / (runtime.info.tickRate ?? 30)
        loop = Task { [weak self] in
            let wall = LiveBotClock()
            var last = wall.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard let self else { return }
                // Time as the host counts it: a long stall is one ordinary step (`HostSession.clampedTickElapsed`).
                let gap = wall.now - last
                last += gap
                if !self.isHeld { self.step(elapsed: gap > 0.5 ? interval : gap) }
            }
        }
    }

    /// Hands the player any new views, then a tick.
    func step(elapsed: TimeInterval) {
        if runtime.updateCount != seen, let views = try? runtime.debugViews() {
            seen = runtime.updateCount
            try? player.receive(publicView: views.publicView, privateView: views.privateView)
        }
        player.tick(elapsed: elapsed)
        let before = Int(played)
        played += elapsed
        if Int(played) > before { onSecond?(Int(played)) }
    }

    public func stop() {
        loop?.cancel()
        player.stop()
    }
}
#endif
