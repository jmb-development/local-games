import Foundation

// MARK: - Computer players that learn a person's habits
//
// A game whose bots can learn how a particular person plays conforms to `HabitLearningGame` (on top of
// `BotPlayable`). It provides:
// - `Habits`: a small Codable stats blob about one person (counts, not raw history), built from decayable
//   `HabitRate` / `HabitMean` counters so old matches fade and few samples don't swing anything;
// - `Watcher`: turns the stream of *public* views into this match's `Habits` for one player. It sees exactly what
//   anyone at the table sees (public actions, cards shown at a showdown), never hidden state;
// - `makeBot(..., habits:)`: a bot that starts the match knowing what was learned before (bots usually keep a
//   watcher of their own too, so they also learn during the match);
// - `habitInsight`: one short, friendly line for the results card when the picture changed meaningfully.
//
// The session layer (`HostSession`) runs a watcher per person it learns about and hands the merged result to the
// app, which stores it per game and per profile (`LearnedHabits`, versioned with `habitsVersion`). Everything is
// pure and deterministic, so `BotArena` tests can script a person and check that learning bots exploit them.

/// How often something happened: `hits` out of `trials`, both real numbers so old evidence can decay.
public struct HabitRate: Codable, Hashable, Sendable {
    public var hits: Double
    public var trials: Double

    public init(hits: Double = 0, trials: Double = 0) {
        self.trials = max(0, trials.isFinite ? trials : 0)
        self.hits = min(self.trials, max(0, hits.isFinite ? hits : 0))
    }

    /// Adds one observation (`weight` 1 by default).
    public mutating func record(_ hit: Bool, weight: Double = 1) {
        guard weight.isFinite, weight > 0 else { return }
        trials += weight
        if hit { hits += weight }
    }

    /// The smoothed rate: a Beta prior worth `strength` observations at `prior`, so a handful of samples only nudge
    /// the estimate away from the population default.
    public func estimate(prior: Double, strength: Double) -> Double {
        let s = max(0, strength)
        let total = trials + s
        guard total > 0 else { return prior }
        return (hits + prior * s) / total
    }

    /// The raw share, `nil` with no observations.
    public var raw: Double? { trials > 0 ? hits / trials : nil }

    /// Every count times `factor` (0...1).
    public func scaled(by factor: Double) -> HabitRate {
        let f = HabitLearning.clampFactor(factor)
        return HabitRate(hits: hits * f, trials: trials * f)
    }

    public static func + (a: HabitRate, b: HabitRate) -> HabitRate {
        HabitRate(hits: a.hits + b.hits, trials: a.trials + b.trials)
    }
}

/// A running average of a measurement (a pace, a hand strength), with decayable weight.
public struct HabitMean: Codable, Hashable, Sendable {
    public var total: Double
    public var weight: Double

    public init(total: Double = 0, weight: Double = 0) {
        self.weight = max(0, weight.isFinite ? weight : 0)
        self.total = self.weight > 0 && total.isFinite ? total : 0
    }

    /// Adds one measurement with `weight`.
    public mutating func record(_ value: Double, weight: Double = 1) {
        guard value.isFinite, weight.isFinite, weight > 0 else { return }
        total += value * weight
        self.weight += weight
    }

    /// The smoothed mean: `prior` counts as `strength` measurements.
    public func estimate(prior: Double, strength: Double) -> Double {
        let s = max(0, strength)
        let w = weight + s
        guard w > 0 else { return prior }
        return (total + prior * s) / w
    }

    /// The plain mean, `nil` with no measurements.
    public var raw: Double? { weight > 0 ? total / weight : nil }

    public func scaled(by factor: Double) -> HabitMean {
        let f = HabitLearning.clampFactor(factor)
        return HabitMean(total: total * f, weight: weight * f)
    }

    public static func + (a: HabitMean, b: HabitMean) -> HabitMean {
        HabitMean(total: a.total + b.total, weight: a.weight + b.weight)
    }
}

/// What a game learns about one person: a small value of decayable counters.
public protocol PlayerHabits: Codable, Sendable, Equatable {
    /// Nothing learned yet.
    init()
    /// Every counter times `factor` (0...1): how older matches fade.
    func scaled(by factor: Double) -> Self
    /// Counters added together (older evidence plus a new match).
    func adding(_ other: Self) -> Self
    /// How many observations it holds in all (decayed). 0 means nothing learned.
    var evidence: Double { get }
}

/// Shared tuning and math for habit learning.
public enum HabitLearning {
    /// After each match, what was known before is multiplied by this, so recent matches weigh more (a match from
    /// ten games ago counts about a tenth as much as the last one).
    public static let matchDecay = 0.8
    /// Largest encoded `Habits` kept (bytes). Bigger blobs are a bug and are dropped rather than stored.
    public static let maxPayloadBytes = 8 * 1024

    /// What is known after a match: the old habits faded by `decay`, plus everything this match showed.
    public static func merged<H: PlayerHabits>(_ old: H?, match: H, decay: Double = matchDecay) -> H {
        guard let old else { return match }
        return old.scaled(by: decay).adding(match)
    }

    /// How sure a learned rate is, 0...1, from its (decayed) number of observations: `n / (n + halfAt)`.
    public static func confidence(_ observations: Double, halfAt: Double) -> Double {
        guard observations.isFinite, observations > 0 else { return 0 }
        return observations / (observations + max(0.001, halfAt))
    }

    static func clampFactor(_ f: Double) -> Double { f.isFinite ? min(1, max(0, f)) : 0 }
}

public extension BotSkill {
    /// How much a bot exploits what it learned about a person: 0 up to about `.easy`-`.medium` (weak bots play
    /// their own game), rising to 1 at `.expert`. Medium is about 0.2, hard about 0.65.
    var exploitation: Double { min(1, max(0, (level - 0.3) / 0.7)) }
}

/// Watches one player in a match through the public views and reports what this match showed about them.
public protocol HabitWatcher<Game>: Sendable {
    associatedtype Game: HabitLearningGame
    /// Every new public view, in order.
    mutating func observe(_ view: Game.PublicView)
    /// This match's evidence about the watched player (not decayed, not merged with older matches).
    var observed: Game.Habits { get }
}

/// A game whose computer players learn the people they play against. See the top of this file.
public protocol HabitLearningGame: BotPlayable {
    associatedtype Habits: PlayerHabits
    associatedtype Watcher: HabitWatcher where Watcher.Game == Self

    /// Bump when `Habits` changes meaning: stored habits from another version are discarded.
    static var habitsVersion: Int { get }
    /// A watcher learning about `player` from public views.
    static func makeHabitWatcher(watching player: PlayerID, players: [PlayerInfo]) -> Watcher
    /// A bot that already knows `habits` about some of the people at the table (missing ones: nothing learned).
    static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64,
                        habits: [PlayerID: Habits]) -> Bot
    /// One short line for the results card when what the computer believes about the person changed in a way
    /// worth telling them ("The computer noticed you bluff a lot"), else `nil`. `before` is empty the first time.
    static func habitInsight(before: Habits, after: Habits) -> String?
    /// A bot level (0...1) that would match the person's measured ability, when the game can tell (Racing: their
    /// pace). Adaptive difficulty leans toward it. Default `nil`.
    static func suggestedLevel(for habits: Habits) -> Double?
}

public extension HabitLearningGame {
    static func suggestedLevel(for habits: Habits) -> Double? { nil }
}

/// What the app stores per game and per person: a versioned, encoded `Habits` and how many matches fed it.
public struct LearnedHabits: Codable, Hashable, Sendable {
    /// `HabitLearningGame.habitsVersion` it was written with.
    public var version: Int
    /// Matches it learned from.
    public var matches: Int
    /// The encoded `Habits`.
    public var payload: Data

    public init(version: Int, matches: Int, payload: Data) {
        self.version = version
        self.matches = max(0, matches)
        self.payload = payload
    }
}

// MARK: - Type erasure (used through `AnyGame.habitLearner`)

/// A game's habit learning without its types: what the session and app layers use.
public final class HabitLearner: @unchecked Sendable {
    /// The game's `habitsVersion`.
    public let version: Int
    private let _makeWatcher: @MainActor (PlayerID, [PlayerInfo]) -> AnyHabitWatcher
    private let _merge: (LearnedHabits?, Data) -> LearnedHabits?
    private let _insight: (LearnedHabits?, LearnedHabits) -> String?
    private let _suggestedLevel: (LearnedHabits) -> Double?
    private let _evidence: (LearnedHabits) -> Double?
    private let _makeBot: @MainActor (AnyGame.BotSeat, any BotClock, Bool, Data, Data) throws -> any BotRuntime

    /// The learner for a game type, `nil` if it doesn't learn.
    public static func make(for game: Any.Type) -> HabitLearner? {
        guard let learning = game as? any HabitLearningGame.Type else { return nil }
        return HabitLearner(learning)
    }

    init<G: HabitLearningGame>(_ game: G.Type) {
        let version = G.habitsVersion
        self.version = version
        func decode(_ stored: LearnedHabits?) -> G.Habits? {
            guard let stored, stored.version == version, stored.payload.count <= HabitLearning.maxPayloadBytes else { return nil }
            return try? JSONDecoder().decode(G.Habits.self, from: stored.payload)
        }
        _makeWatcher = { player, players in AnyHabitWatcher(G.makeHabitWatcher(watching: player, players: players)) }
        _merge = { stored, matchPayload in
            guard let match = try? JSONDecoder().decode(G.Habits.self, from: matchPayload) else { return nil }
            let old = decode(stored)
            let merged = HabitLearning.merged(old, match: match)
            guard let data = try? JSONEncoder().encode(merged), data.count <= HabitLearning.maxPayloadBytes else { return nil }
            return LearnedHabits(version: version, matches: (old == nil ? 0 : stored?.matches ?? 0) + 1, payload: data)
        }
        _insight = { before, after in
            guard let a = decode(after) else { return nil }
            return G.habitInsight(before: decode(before) ?? G.Habits(), after: a)
        }
        _suggestedLevel = { stored in decode(stored).flatMap { G.suggestedLevel(for: $0) } }
        _evidence = { stored in decode(stored)?.evidence }
        _makeBot = { seat, clock, background, pub, priv in
            var habits: [PlayerID: G.Habits] = [:]
            for (player, stored) in seat.habits { if let h = decode(stored) { habits[player] = h } }
            return BotDriver(bot: G.makeBot(me: seat.me, players: seat.players, skill: seat.skill, seed: seat.seed,
                                            habits: habits),
                             me: seat.me, players: seat.players, skill: seat.skill, clock: clock,
                             publicView: try GameCoding.decode(G.PublicView.self, from: pub),
                             privateView: try GameCoding.decode(G.PrivateView.self, from: priv),
                             background: background)
        }
    }

    /// A watcher learning about `player` this match.
    @MainActor public func makeWatcher(watching player: PlayerID, players: [PlayerInfo]) -> AnyHabitWatcher {
        _makeWatcher(player, players)
    }

    /// `stored` (faded) plus one match's observations (`AnyHabitWatcher.matchPayload`). Stored habits of another
    /// version are dropped. `nil` if the match payload doesn't decode.
    public func merge(_ stored: LearnedHabits?, matchPayload: Data) -> LearnedHabits? { _merge(stored, matchPayload) }

    /// The results-card line for this change, if any.
    public func insight(before: LearnedHabits?, after: LearnedHabits) -> String? { _insight(before, after) }

    /// The bot level matching the person's measured ability, if the game can tell.
    public func suggestedLevel(_ stored: LearnedHabits) -> Double? { _suggestedLevel(stored) }

    /// True when `stored` is readable by this version of the game.
    public func isCurrent(_ stored: LearnedHabits) -> Bool { _evidence(stored) != nil }

    /// A bot runtime that knows `seat.habits`.
    @MainActor func makeBotRuntime(_ seat: AnyGame.BotSeat, clock: any BotClock, background: Bool,
                                   publicView: Data, privateView: Data) throws -> any BotRuntime {
        try _makeBot(seat, clock, background, publicView, privateView)
    }
}

/// A type-erased `HabitWatcher` fed with encoded public views.
@MainActor
public final class AnyHabitWatcher {
    private let _observe: (Data) -> Void
    private let _payload: () -> Data?
    private let _evidence: () -> Double

    init<W: HabitWatcher>(_ watcher: W) {
        var w = watcher
        _observe = { data in
            guard let view = try? GameCoding.decode(W.Game.PublicView.self, from: data) else { return }
            w.observe(view)
        }
        _payload = { try? JSONEncoder().encode(w.observed) }
        _evidence = { w.observed.evidence }
    }

    /// The next public view (as the host encoded it).
    public func observe(publicView: Data) { _observe(publicView) }
    /// This match's observations, encoded (for `HabitLearner.merge`).
    public var matchPayload: Data? { _payload() }
    /// How much this match showed (0 = nothing yet).
    public var evidence: Double { _evidence() }
}
