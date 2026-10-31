import Foundation

// MARK: - Computer players
//
// A game opts in to computer opponents by conforming to `BotPlayable` and providing a `GameBot`. A bot is just
// another seat: it sees exactly what a real player sees (its public view, its private view and its own
// `LocalState`), runs the game's `autoActions` like any client, and sends ordinary actions that go through the
// same validating reducer as a human's. It never sees `State`.
//
// The session layer drives bots through the type-erased `BotRuntime` (`BotDriver` is the one implementation);
// tests drive whole matches headlessly and deterministically with `BotArena`.

/// How well a computer player plays, from 0 (clueless) to 1 (as strong as the bot can be).
///
/// Bots should treat `level` as a continuous dial (adaptive difficulty moves it in small steps), not as four
/// buckets. The helpers below turn it into the usual knobs: a mistake rate, a search depth, a reaction time.
public struct BotSkill: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    /// 0...1. Always clamped (NaN becomes 0).
    public var level: Double {
        didSet { level = Self.clamp(level) }
    }

    /// Creates a skill; `level` is clamped to 0...1.
    public init(level: Double) {
        self.level = Self.clamp(level)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        self.init(level: try c.decode(Double.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(level)
    }

    /// Plays often-random moves; a small child can beat it.
    public static let easy = BotSkill(level: 0.15)
    /// Plays sensibly with regular slips.
    public static let medium = BotSkill(level: 0.45)
    /// Rarely slips.
    public static let hard = BotSkill(level: 0.75)
    /// The bot's best play.
    public static let expert = BotSkill(level: 1)

    /// Linear in `level`: `weakest` at level 0, `strongest` at level 1. For example
    /// `skill.scaled(weakest: 0.6, strongest: 0)` is a mistake rate and
    /// `skill.scaled(weakest: 0.9, strongest: 0.25)` a reaction time in seconds.
    public func scaled(weakest: Double, strongest: Double) -> Double {
        weakest + (strongest - weakest) * level
    }

    /// Rounded `scaled(weakest:strongest:)`, e.g. a search depth: `skill.scaled(weakest: 1, strongest: 6)`.
    public func scaled(weakest: Int, strongest: Int) -> Int {
        Int((Double(weakest) + Double(strongest - weakest) * level).rounded())
    }

    /// True with probability `scaled(weakest:strongest:)` (clamped to 0...1), drawn from `rng`: the usual way
    /// to decide "make a deliberate mistake this move". With `strongest: 0` it is never true at level 1.
    public func blunders<R: RandomNumberGenerator>(_ rng: inout R, weakest: Double = 0.6, strongest: Double = 0) -> Bool {
        let p = min(1, max(0, scaled(weakest: weakest, strongest: strongest)))
        guard p > 0 else { return false }
        return Double.random(in: 0..<1, using: &rng) < p
    }

    public static func < (a: BotSkill, b: BotSkill) -> Bool { a.level < b.level }

    public var description: String { String(format: "BotSkill(%.2f)", level) }

    private static func clamp(_ x: Double) -> Double { x.isNaN ? 0 : min(1, max(0, x)) }
}

/// Everything a bot may look at when deciding. Identical to what a human player's phone has.
public struct BotContext<G: GameDefinition>: Sendable {
    /// The bot's own seat.
    public let me: PlayerID
    /// Everyone in the match, in seat order (bots have `isBot == true`).
    public let players: [PlayerInfo]
    /// The latest public view.
    public let publicView: G.PublicView
    /// The bot's latest private view.
    public let privateView: G.PrivateView
    /// The bot's client-side state after `autoActions` ran (e.g. Hold'em hole cards). A copy: read only.
    public let localState: G.LocalState
    /// The bot's strength (the same value `makeBot` received).
    public let skill: BotSkill
    /// Seconds since the bot started (the session clock; a fake clock in `BotArena`).
    public let now: TimeInterval
    /// Real-time games: the host tick's elapsed time when this call comes from a tick, else 0.
    public let tickElapsed: TimeInterval
    /// Bumps every time new views arrive. Equal values mean "same views as the previous call".
    public let viewGeneration: Int
    /// The host's message if the bot's last action was rejected since the views last changed, else `nil`.
    /// Don't send the same action again.
    public let lastRejection: String?

    public init(me: PlayerID, players: [PlayerInfo], publicView: G.PublicView, privateView: G.PrivateView,
                localState: G.LocalState, skill: BotSkill, now: TimeInterval, tickElapsed: TimeInterval = 0,
                viewGeneration: Int = 0, lastRejection: String? = nil) {
        self.me = me
        self.players = players
        self.publicView = publicView
        self.privateView = privateView
        self.localState = localState
        self.skill = skill
        self.now = now
        self.tickElapsed = tickElapsed
        self.viewGeneration = viewGeneration
        self.lastRejection = lastRejection
    }
}

/// What a bot wants to do: some actions, sent after a human-feeling pause.
public struct BotDecision<Action: Sendable>: Sendable {
    /// Sent in order once the delay is over. Empty means "nothing to do right now".
    public var actions: [Action]
    /// Seconds of "thinking" before the actions are sent, counted from when the bot first started on this
    /// decision (a re-decision after new views does not restart the wait). 0 = at once.
    public var delay: TimeInterval

    public init(actions: [Action], delay: TimeInterval = 0) {
        self.actions = actions
        self.delay = delay.isFinite ? max(0, delay) : 0
    }

    /// Nothing to do until something changes.
    public static var wait: BotDecision { BotDecision(actions: []) }

    /// One action after `delay` seconds.
    public static func play(_ action: Action, after delay: TimeInterval = 0) -> BotDecision {
        BotDecision(actions: [action], delay: delay)
    }
}

/// Typical human-feeling pauses. Turn-based bots should pass every move through one of these; real-time
/// bots send input at once (delay 0) and model reaction time inside their own logic.
public enum BotThinkTime {
    /// The default range for a turn in a board or card game.
    public static let turn: ClosedRange<TimeInterval> = 0.5...1.6
    /// A forced or obvious move (only one legal option, a protocol acknowledgement the player would tap).
    public static let obvious: ClosedRange<TimeInterval> = 0.35...0.7

    /// A random delay in `range` drawn from `rng`. Pass `weight` in 0...1 to lean toward the slow end
    /// (e.g. how hard the position is).
    public static func delay<R: RandomNumberGenerator>(_ range: ClosedRange<TimeInterval> = turn, using rng: inout R,
                                                       weight: Double = 0.5) -> TimeInterval {
        let w = min(1, max(0, weight.isNaN ? 0.5 : weight))
        let jitter = Double.random(in: -0.25...0.25, using: &rng)
        let t = min(1, max(0, w + jitter))
        return range.lowerBound + (range.upperBound - range.lowerBound) * t
    }
}

/// A computer player for one game. A value type the runtime owns; it may keep memory between calls (opponent
/// modelling, a transposition table) and should keep its own `GameRNG` (seeded from `makeBot`'s `seed`) so
/// headless matches are reproducible. Never use `SystemRandomNumberGenerator` in a bot.
///
/// When `act` is called:
/// - turn-based games (`GameInfo.tickRate == nil`): after every change to the bot's views, after one of its
///   actions was rejected, and when `prepare`'s `wake` is called;
/// - real-time games: once per host tick, after that tick's views were delivered (not on view changes).
///
/// Each call's decision replaces any decision still waiting to be sent, so a bot always acts on its newest
/// views. Return `.wait` when it is not your move.
public protocol GameBot<Game>: Sendable {
    associatedtype Game: GameDefinition

    /// When true the runtime calls `act` on a background task and applies the result on the main actor
    /// (decisions computed for views that changed meanwhile are dropped and `act` runs again). Set it for any
    /// bot whose `act` can take more than about 2 ms (game-tree search, equity simulation). Default: false.
    static var computesOffMainActor: Bool { get }

    /// Called once, on the main actor, before the bot sees any views. Use it to configure `LocalState` helpers
    /// that a game's view would normally configure, e.g. to move heavy `autoActions` work off the main actor.
    /// Call `wake` (from any thread) when such work finishes: the runtime runs `autoActions` and `act` again.
    /// `wake` is `nil` in headless runs (`BotArena`): then do everything inline so the match stays
    /// deterministic. Default: does nothing.
    mutating func prepare(local: inout Game.LocalState, wake: (@Sendable () -> Void)?)

    /// Decide what to do. Must be pure apart from mutating the bot itself: no I/O, no global state.
    mutating func act(_ context: BotContext<Game>) -> BotDecision<Game.Action>
}

public extension GameBot {
    static var computesOffMainActor: Bool { false }
    mutating func prepare(local: inout Game.LocalState, wake: (@Sendable () -> Void)?) {}
}

/// How many computer opponents a vs-computer match of a game can have.
public struct BotSupport: Hashable, Codable, Sendable {
    /// Allowed opponent counts (not counting the human).
    public var opponents: ClosedRange<Int>
    /// What the setup screen starts with.
    public var defaultOpponents: Int
    /// False when one shared level for every bot can't track how well the person plays: team games where
    /// some bots are the person's teammates (Werewolf), so losing would weaken the person's own side. Such
    /// games offer fixed difficulties only.
    public var adaptsLevel: Bool
    /// Scales adaptive difficulty's per-game step (0...1). Below 1 for luck-heavy games, where one result
    /// says little about the player, so the level moves less after each match.
    public var adaptiveGain: Double

    /// Creates a support description; `defaultOpponents` is clamped into `opponents`, `adaptiveGain` into 0...1.
    public init(opponents: ClosedRange<Int>, defaultOpponents: Int, adaptsLevel: Bool = true, adaptiveGain: Double = 1) {
        self.opponents = opponents
        self.defaultOpponents = min(max(defaultOpponents, opponents.lowerBound), opponents.upperBound)
        self.adaptsLevel = adaptsLevel
        self.adaptiveGain = adaptiveGain.isNaN ? 1 : min(1, max(0, adaptiveGain))
    }

    private enum CodingKeys: String, CodingKey { case opponents, defaultOpponents, adaptsLevel, adaptiveGain }

    /// Lenient: `adaptsLevel` and `adaptiveGain` may be missing (data from before they existed).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(opponents: try c.decode(ClosedRange<Int>.self, forKey: .opponents),
                  defaultOpponents: try c.decode(Int.self, forKey: .defaultOpponents),
                  adaptsLevel: try c.decodeIfPresent(Bool.self, forKey: .adaptsLevel) ?? true,
                  adaptiveGain: try c.decodeIfPresent(Double.self, forKey: .adaptiveGain) ?? 1)
    }


    /// The standard choice for a game: from `minPlayers - 1` (at least 1) to `maxPlayers - 1` opponents,
    /// defaulting to 1 for two-player games and 3 otherwise (clamped), or to `defaultOpponents` when given.
    /// `nil` for solo-only games.
    public static func standard(for info: GameInfo, defaultOpponents: Int = 3, adaptsLevel: Bool = true,
                                adaptiveGain: Double = 1) -> BotSupport? {
        let low = max(1, info.minPlayers - 1), high = info.maxPlayers - 1
        guard high >= low else { return nil }
        return BotSupport(opponents: low...high, defaultOpponents: defaultOpponents, adaptsLevel: adaptsLevel,
                          adaptiveGain: adaptiveGain)
    }
}

/// A game that offers computer players.
///
///     extension TicTacToe: BotPlayable {
///         public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> TicTacToeBot {
///             TicTacToeBot(me: me, skill: skill, seed: seed)
///         }
///     }
///
/// `AnyGame(MyGame.self)` detects the conformance by itself (no catalog change needed) and sets
/// `GameInfo.botSupport`.
public protocol BotPlayable: GameDefinition {
    associatedtype Bot: GameBot where Bot.Game == Self

    /// A fresh bot for seat `me`. `players` is the match's seat order. Seed the bot's own `GameRNG` from `seed`.
    static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> Bot

    /// How many opponents a vs-computer match may have. Default: `BotSupport.standard(for: info)`
    /// (override, e.g., to cap a game whose bots are slow, or to raise the default count).
    static var botSupport: BotSupport { get }
}

public extension BotPlayable {
    static var botSupport: BotSupport {
        BotSupport.standard(for: info) ?? BotSupport(opponents: 1...max(1, info.maxPlayers - 1), defaultOpponents: 1)
    }
}

/// A bot that only runs the game's `autoActions` and never decides anything: an absent player who still
/// answers protocol steps. Handy as a passive seat in `BotArena`.
public struct IdleBot<G: GameDefinition>: GameBot {
    public typealias Game = G
    public init() {}
    public mutating func act(_ context: BotContext<G>) -> BotDecision<G.Action> { .wait }
}

/// A bot whose decisions come from a closure (tests: scripted or random players in `BotArena`).
public struct ScriptedBot<G: GameDefinition>: GameBot {
    public typealias Game = G
    private let decide: @Sendable (BotContext<G>) -> BotDecision<G.Action>

    /// `decide` is called like `GameBot.act`.
    public init(_ decide: @escaping @Sendable (BotContext<G>) -> BotDecision<G.Action>) {
        self.decide = decide
    }

    public mutating func act(_ context: BotContext<G>) -> BotDecision<G.Action> { decide(context) }
}

/// Names and avatars for computer players, and their reserved ID prefix.
public enum BotRoster {
    /// Every bot's `PlayerID` starts with this.
    public static let idPrefix = "bot-"
    /// Short, friendly names (none collides with `[PlayerInfo].sample` names).
    public static let names: [String] = [
        "Robo", "Bleep", "Sprocket", "Gizmo", "Widget", "Pixel", "Bolt", "Nova",
        "Chip", "Blip", "Cog", "Zippy", "Byte", "Dot", "Echo", "Rivet",
    ]
    /// Avatars bots pick from (all in `PlayerAvatar.symbols`).
    public static let avatars: [String] = [
        "gamecontroller.fill", "atom", "bolt.fill", "sparkles", "puzzlepiece.fill", "dice.fill",
        "star.fill", "moon.fill", "snowflake", "music.note", "trophy.fill", "balloon.fill",
    ]

    /// True for IDs created by `makePlayer`.
    public static func isBotID(_ id: PlayerID) -> Bool { id.rawValue.hasPrefix(idPrefix) }

    /// A new bot player whose name, avatar and ID differ from everyone in `existing` (names and avatars are
    /// reused only when every one is taken). A name that matches any word of someone's name is skipped too,
    /// so "Pixel" never plays "Pixel Dad". `colorIndex` is left at 0: the lobby assigns colours.
    public static func makePlayer<R: RandomNumberGenerator>(avoiding existing: [PlayerInfo], using rng: inout R) -> PlayerInfo {
        var usedNames = Set(existing.map { $0.name.lowercased() })
        for player in existing {
            for word in player.name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
                usedNames.insert(String(word))
            }
        }
        let usedAvatars = Set(existing.map(\.avatar))
        let usedIDs = Set(existing.map(\.id))
        let freeNames = names.filter { !usedNames.contains($0.lowercased()) }
        let freeAvatars = avatars.filter { !usedAvatars.contains($0) }
        let name = (freeNames.isEmpty ? names : freeNames).randomElement(using: &rng)!
        let avatar = (freeAvatars.isEmpty ? avatars : freeAvatars).randomElement(using: &rng)!
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")
        var id: PlayerID
        repeat {
            id = PlayerID(idPrefix + String((0..<8).map { _ in alphabet.randomElement(using: &rng)! }))
        } while usedIDs.contains(id)
        return PlayerInfo(id: id, name: name, avatar: avatar, colorIndex: 0, isBot: true)
    }
}
