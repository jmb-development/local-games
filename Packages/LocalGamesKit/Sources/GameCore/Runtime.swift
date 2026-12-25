import Foundation
import Observation

// MARK: - Type-erased runtimes
//
// The session layer (Networking) never knows concrete game types. It works with `AnyGame`, which produces a
// host runtime (owns the real `State`) and a client runtime (owns views + `LocalState`). Actions and views cross
// the wire as JSON `Data`.

/// Host-side game instance. Everything is @MainActor: the session layer delivers all events on the main actor.
@MainActor
public protocol HostGameRuntime: AnyObject {
    var info: GameInfo { get }
    var players: [PlayerInfo] { get }
    /// Apply an input whose action payload is JSON-encoded `Action`. Throws `GameError` for illegal actions
    /// and `DecodingError` for malformed payloads; state is unchanged in both cases.
    func apply(_ input: GameInput<Data>) throws -> [GameEffect]
    func publicViewData() throws -> Data
    func privateViewData(for player: PlayerID) throws -> Data
    var result: GameResult? { get }
    /// Full state snapshot (debugging / persistence).
    func stateData() throws -> Data
    /// Effects the game wants run immediately after creation (see `GameDefinition.initialEffects`).
    func initialEffects() -> [GameEffect]
    /// The result the game would reach if `players` left now, one after another, or nil if it would go on. Works
    /// on a copy; the match itself is untouched. (What "Keep playing without them" would do, said before it.)
    func resultIfPlayersLeave(_ players: [PlayerID]) -> GameResult?
}

/// Client-side game instance.
@MainActor
public protocol ClientGameRuntime: AnyObject {
    var info: GameInfo { get }
    var me: PlayerID { get }
    var players: [PlayerInfo] { get }
    /// Deliver new views. Either may be nil if unchanged. Returns JSON-encoded auto actions to send to the host.
    func receive(publicView: Data?, privateView: Data?) throws -> [Data]
    /// Host rejected one of our actions with this message.
    func actionRejected(_ message: String)
    /// Called by the UI/session to send an already-encoded action.
    var sendAction: (Data) -> Void { get set }
    /// The match's clocks stopped: a real-time match waits for a dropped phone, or the host's app left the
    /// foreground. The host sends no ticks and takes no input until `matchResumed()`.
    func matchPaused()
    /// The match's clocks run again. How long the pause lasted is measured here, on this phone's game clock
    /// (`GameViewContext.timeline`), never on the session's: the two count sleep differently.
    func matchResumed()
}

public extension ClientGameRuntime {
    func matchPaused() {}
    func matchResumed() {}
}

public final class HostRuntime<G: GameDefinition>: HostGameRuntime {
    public let info: GameInfo
    public let players: [PlayerInfo]
    public private(set) var state: G.State

    /// `settings`: the host's lobby picks; resolved against `G.settings` (unknown ones dropped, missing or invalid
    /// ones defaulted) before the game sees them.
    public init(players: [PlayerInfo], seed: UInt64, settings: GameSettingValues = [:]) {
        self.info = G.info
        self.players = players
        self.state = G.initialState(players: players, seed: seed,
                                    settings: GameSetting.resolve(settings, for: G.settings))
    }

    /// Goes on with a match another phone was hosting, from its `stateData()`.
    public init(players: [PlayerInfo], state: Data) throws {
        self.info = G.info
        self.players = players
        self.state = try GameCoding.decode(G.State.self, from: state)
    }

    public func apply(_ input: GameInput<Data>) throws -> [GameEffect] {
        let typed: GameInput<G.Action>
        switch input {
        case let .action(data, from):
            typed = .action(try GameCoding.decode(G.Action.self, from: data), from: from)
        case let .tick(elapsed):
            typed = .tick(elapsed: elapsed)
        case let .playerLeft(p):
            typed = .playerLeft(p)
        }
        return try apply(typed)
    }

    public func apply(_ input: GameInput<G.Action>) throws -> [GameEffect] {
        try G.reduce(&state, input)
    }

    public func publicViewData() throws -> Data { try GameCoding.encode(G.publicView(state)) }
    public func privateViewData(for player: PlayerID) throws -> Data { try GameCoding.encode(G.privateView(state, for: player)) }
    public var result: GameResult? { G.result(state) }
    public func stateData() throws -> Data { try GameCoding.encode(state) }
    public func initialEffects() -> [GameEffect] { G.initialEffects(state) }

    public func resultIfPlayersLeave(_ players: [PlayerID]) -> GameResult? {
        var copy = state
        for p in players {
            _ = try? G.reduce(&copy, .playerLeft(p))
            if let result = G.result(copy) { return result }
        }
        return nil
    }
}

/// The client runtime *is* the observable context handed to the game's SwiftUI view. Views read `publicView`,
/// `privateView`, `localState` and call `send(_:)`. It is `@Observable`, so SwiftUI re-renders on change.
@MainActor
@Observable
public final class GameViewContext<G: GameDefinition>: ClientGameRuntime {
    public let info: GameInfo
    public let me: PlayerID
    public let players: [PlayerInfo]
    public let isHost: Bool
    public private(set) var publicView: G.PublicView
    public private(set) var privateView: G.PrivateView
    public private(set) var localState: G.LocalState
    /// Last rejection message from the host (cleared when the view changes). Show it as a toast.
    public var lastError: String?
    /// Incremented every time a view arrives; useful for driving animations.
    public private(set) var updateCount: Int = 0
    /// True while the match's clocks are stopped (`matchPaused()`). Controls ignore touches meanwhile.
    public private(set) var isPaused = false
    /// How long the last pause lasted on this phone's game clock, in seconds.
    public private(set) var lastPauseSpan: TimeInterval = 0
    /// Incremented each time play resumes.
    public private(set) var resumeCount = 0
    /// This phone's game time for the match: it stands still while paused and never counts paused time. A game
    /// that stamps local times reads its clock through it (`SystemClock(timeline:)` in RealtimeKit).
    @ObservationIgnored public let timeline = MatchTimeline()
    /// All the time this match spent paused, in seconds.
    public var pausedTotal: TimeInterval { timeline.pausedTotal }

    @ObservationIgnored public var sendAction: (Data) -> Void = { _ in }

    public init(me: PlayerID, players: [PlayerInfo], isHost: Bool,
                publicView: G.PublicView, privateView: G.PrivateView) {
        self.info = G.info
        self.me = me
        self.players = players
        self.isHost = isHost
        self.publicView = publicView
        self.privateView = privateView
        self.localState = G.makeLocalState(me: me, players: players)
    }

    public func player(_ id: PlayerID) -> PlayerInfo? { players.first { $0.id == id } }
    public func name(_ id: PlayerID) -> String { player(id)?.name ?? id.rawValue }
    public var isSolo: Bool { players.count == 1 }

    /// Send an action to the host.
    public func send(_ action: G.Action) {
        do { sendAction(try GameCoding.encode(action)) } catch { lastError = "Could not encode action: \(error)" }
    }

    public func receive(publicView: Data?, privateView: Data?) throws -> [Data] {
        if let publicView { self.publicView = try GameCoding.decode(G.PublicView.self, from: publicView) }
        if let privateView { self.privateView = try GameCoding.decode(G.PrivateView.self, from: privateView) }
        updateCount += 1
        lastError = nil
        return try runAutoActions().map { try GameCoding.encode($0) }
    }

    public func actionRejected(_ message: String) { lastError = message }

    public func matchPaused() {
        timeline.pause()   // first, so a touch ending in the same moment already sees the stopped clock
        if !isPaused { isPaused = true }
    }

    public func matchResumed() {
        guard isPaused else { return }
        lastPauseSpan = timeline.resume()
        isPaused = false
        resumeCount += 1
    }

    /// Runs `autoActions` until it returns nothing (bounded at 32 rounds).
    public func runAutoActions() -> [G.Action] {
        var out: [G.Action] = []
        for _ in 0..<32 {
            let batch = G.autoActions(local: &localState, me: me, publicView: publicView, privateView: privateView)
            if batch.isEmpty { break }
            out += batch
        }
        return out
    }
}

/// Type-erased game used by the catalog, lobby and session layer.
public final class AnyGame: Identifiable, @unchecked Sendable {
    public let info: GameInfo
    public var id: String { info.id }

    /// Arguments for `makeBotRuntime`.
    public struct BotSeat {
        public var me: PlayerID
        public var players: [PlayerInfo]
        public var skill: BotSkill
        public var seed: UInt64
        /// What was learned before about people at the table (games that learn, `HabitLearningGame`); by player.
        public var habits: [PlayerID: LearnedHabits] = [:]

        public init(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) {
            self.me = me
            self.players = players
            self.skill = skill
            self.seed = seed
        }
    }

    private typealias BotFactory = @MainActor (BotSeat, any BotClock, Bool, Data, Data) throws -> any BotRuntime

    private let _makeHost: @MainActor ([PlayerInfo], UInt64, GameSettingValues) -> any HostGameRuntime
    private let _resumeHost: @MainActor ([PlayerInfo], Data) throws -> any HostGameRuntime
    private let _makeClient: @MainActor (PlayerID, [PlayerInfo], Bool, Data, Data) throws -> any ClientGameRuntime
    private let _makeBot: BotFactory?
    /// The game's habit learning (`HabitLearningGame`), `nil` when its bots don't learn people's habits.
    public let habitLearner: HabitLearner?
    /// The choices the host makes in the lobby for this game (`GameDefinition.settings`); empty for most games.
    public let settings: [GameSetting]
    private let _phoneSettings: (GameSettingValues) -> [PhoneSetting]
    #if os(iOS)
    private let _makeView: @MainActor (any ClientGameRuntime) -> AnyView
    private let _makeLessonDemo: (@MainActor () -> AnyView)?
    #endif

    /// The choices each player makes for their own phone (`GameDefinition.phoneSettings(lobby:)`) under the
    /// host's lobby picks `lobby` (resolved); empty for most games.
    public func phoneSettings(lobby: GameSettingValues) -> [PhoneSetting] { _phoneSettings(lobby) }

    /// Wraps a game. If `G` also conforms to `BotPlayable` its computer players are picked up automatically
    /// (`supportsBots`, `info.botSupport`, `makeBotRuntime`).
    public init<G: GameUI>(_ game: G.Type) {
        var info = G.info
        if let playable = G.self as? any BotPlayable.Type {
            _makeBot = Self.botFactory(playable)
            info.botSupport = Self.botSupport(playable)
        } else {
            _makeBot = nil
            info.botSupport = nil
        }
        self.info = info
        habitLearner = HabitLearner.make(for: G.self)
        settings = G.settings
        _phoneSettings = { G.phoneSettings(lobby: $0) }
        _makeHost = { players, seed, settings in HostRuntime<G>(players: players, seed: seed, settings: settings) }
        _resumeHost = { players, state in try HostRuntime<G>(players: players, state: state) }
        _makeClient = { me, players, isHost, pub, priv in
            GameViewContext<G>(me: me, players: players, isHost: isHost,
                               publicView: try GameCoding.decode(G.PublicView.self, from: pub),
                               privateView: try GameCoding.decode(G.PrivateView.self, from: priv))
        }
        #if os(iOS)
        _makeView = { runtime in
            guard let ctx = runtime as? GameViewContext<G> else {
                return AnyView(Text("Wrong runtime for \(G.info.title)"))
            }
            return AnyView(G.makeView(ctx))
        }
        _makeLessonDemo = Self.lessonDemoFactory(G.self)
        #endif
    }

    #if os(iOS)
    private static func lessonDemoFactory<G: GameUI>(_ game: G.Type) -> (@MainActor () -> AnyView)? {
        guard let demo = G.self as? any LessonDemoGame.Type else { return nil }
        return { lessonDemo(demo) }
    }

    @MainActor private static func lessonDemo<D: LessonDemoGame>(_ game: D.Type) -> AnyView {
        AnyView(D.makeLessonDemo())
    }

    /// The game's Learn walk-through (`LessonDemoGame`), `nil` for a game that learns in a match.
    @MainActor public func makeLessonDemo() -> AnyView? { _makeLessonDemo?() }
    public var hasLessonDemo: Bool { _makeLessonDemo != nil }
    #endif

    /// `settings`: the host's lobby picks for this game (`GameSetting`); validated before the game sees them.
    @MainActor public func makeHostRuntime(players: [PlayerInfo], seed: UInt64,
                                           settings: GameSettingValues = [:]) -> any HostGameRuntime {
        _makeHost(players, seed, settings)
    }

    /// A host runtime that goes on with a match another phone was hosting, from its `stateData()`.
    @MainActor public func makeHostRuntime(players: [PlayerInfo], state: Data) throws -> any HostGameRuntime {
        try _resumeHost(players, state)
    }

    /// Create a client runtime from the first public/private views the host sent.
    @MainActor public func makeClientRuntime(me: PlayerID, players: [PlayerInfo], isHost: Bool,
                                             publicView: Data, privateView: Data) throws -> any ClientGameRuntime {
        try _makeClient(me, players, isHost, publicView, privateView)
    }

    #if os(iOS)
    @MainActor public func makeView(for runtime: any ClientGameRuntime) -> AnyView { _makeView(runtime) }
    #endif

    /// True when the game offers computer players (`BotPlayable`).
    public var supportsBots: Bool { _makeBot != nil }

    /// A computer player for `seat`, from the first views the host computed for that seat (like
    /// `makeClientRuntime`). `nil` when the game has no bots. `background: false` runs the bot fully inline
    /// (headless tests); the app passes true.
    @MainActor public func makeBotRuntime(_ seat: BotSeat, clock: any BotClock, background: Bool = true,
                                          publicView: Data, privateView: Data) throws -> (any BotRuntime)? {
        guard let make = _makeBot else { return nil }
        if let habitLearner {
            return try habitLearner.makeBotRuntime(seat, clock: clock, background: background,
                                                   publicView: publicView, privateView: privateView)
        }
        return try make(seat, clock, background, publicView, privateView)
    }

    private static func botFactory<B: BotPlayable>(_ game: B.Type) -> BotFactory {
        { seat, clock, background, pub, priv in
            BotDriver(bot: B.makeBot(me: seat.me, players: seat.players, skill: seat.skill, seed: seat.seed),
                      me: seat.me, players: seat.players, skill: seat.skill, clock: clock,
                      publicView: try GameCoding.decode(B.PublicView.self, from: pub),
                      privateView: try GameCoding.decode(B.PrivateView.self, from: priv),
                      background: background)
        }
    }

    private static func botSupport<B: BotPlayable>(_ game: B.Type) -> BotSupport { B.botSupport }
}

#if os(iOS)
import SwiftUI
#endif
