import Foundation
import GameCore

/// The difficulty picked for computer opponents.
public enum BotDifficulty: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    /// Follows the player's stored level and adjusts it after every vs-computer match.
    case adaptive
    case easy, medium, hard, expert

    public var id: String { rawValue }

    /// "Adaptive", "Easy"…
    public var title: String {
        switch self {
        case .adaptive: return "Adaptive"
        case .easy: return "Easy"
        case .medium: return "Medium"
        case .hard: return "Hard"
        case .expert: return "Expert"
        }
    }

    /// SF Symbol for pickers.
    public var symbol: String {
        switch self {
        case .adaptive: return "wand.and.stars"
        case .easy: return "tortoise.fill"
        case .medium: return "figure.walk"
        case .hard: return "figure.run"
        case .expert: return "flame.fill"
        }
    }

    /// The fixed skill for a preset; `nil` for `.adaptive` (use the player's stored level).
    public var presetSkill: BotSkill? {
        switch self {
        case .adaptive: return nil
        case .easy: return .easy
        case .medium: return .medium
        case .hard: return .hard
        case .expert: return .expert
        }
    }

    /// A short name for a bot's strength: the preset's title when it is one, otherwise "Level N".
    public static func label(for skill: BotSkill) -> String {
        if let preset = allCases.first(where: { $0.presetSkill == skill }) { return preset.title }
        return "Level \(AdaptiveDifficulty.displayLevel(skill.level))"
    }

    /// The skill to seat bots at, given the player's adaptive `level` for the game.
    public func skill(adaptiveLevel level: Double) -> BotSkill {
        presetSkill ?? BotSkill(level: level)
    }

    /// The level a preset matches on the 1–20 "Computer level" scale (`nil` for `.adaptive`).
    public var displayLevel: Int? { presetSkill.map { AdaptiveDifficulty.displayLevel($0.level) } }

    /// The difficulties a game offers: every case, minus `.adaptive` when the game's `BotSupport.adaptsLevel`
    /// is false (team games where some bots are the person's teammates).
    public static func choices(for info: GameInfo?) -> [BotDifficulty] {
        info?.botSupport?.adaptsLevel == false ? allCases.filter { $0 != .adaptive } : allCases
    }

    /// What a game falls back to when `.adaptive` isn't offered.
    public static let fixedFallback: BotDifficulty = .hard

    /// `self` if `info` offers it, otherwise `fixedFallback`.
    public func offered(by info: GameInfo?) -> BotDifficulty {
        Self.choices(for: info).contains(self) ? self : Self.fixedFallback
    }

    /// Where a level sits among the presets: "Easy", "between Easy and Medium", "harder than Expert"...
    public static func relativeName(of level: Double) -> String {
        let presets = allCases.compactMap { d in d.presetSkill.map { (d, $0.level) } }
        if let same = presets.first(where: { abs($0.1 - level) < 0.0001 }) { return same.0.title }
        guard let first = presets.first, level > first.1 else { return "gentler than Easy" }
        for (lower, upper) in zip(presets, presets.dropFirst()) where level < upper.1 {
            return "between \(lower.0.title) and \(upper.0.title)"
        }
        return presets.last?.0.title ?? "Expert"
    }
}

/// A player's history against the computer in one game, plus their adaptive level.
public struct ComputerRecord: Codable, Hashable, Sendable {
    /// Adaptive bot level, `AdaptiveDifficulty.levelRange`.
    public var level: Double
    /// Matches finished against the computer (any difficulty).
    public var games: Int
    /// Matches the player won: first place (alone, or with their team) with someone placed below them.
    public var wins: Int
    /// Matches where the player was not in first place, or that they quit before the end.
    public var losses: Int
    /// Matches where everyone shared first place.
    public var draws: Int
    /// Adaptive matches played (drives the calibration step size).
    public var adaptiveGames: Int
    /// The difficulty last picked for this game, so the setup sheet remembers it.
    public var lastDifficulty: BotDifficulty
    /// The opponent count last picked, if any.
    public var lastOpponents: Int?

    public init(level: Double = AdaptiveDifficulty.startingLevel, games: Int = 0, wins: Int = 0, losses: Int = 0,
                draws: Int = 0, adaptiveGames: Int = 0, lastDifficulty: BotDifficulty = .adaptive,
                lastOpponents: Int? = nil) {
        self.level = AdaptiveDifficulty.clamp(level)
        self.games = games
        self.wins = wins
        self.losses = losses
        self.draws = draws
        self.adaptiveGames = adaptiveGames
        self.lastDifficulty = lastDifficulty
        self.lastOpponents = lastOpponents
    }

    private enum CodingKeys: String, CodingKey {
        case level, games, wins, losses, draws, adaptiveGames, lastDifficulty, lastOpponents
    }

    /// Lenient: any missing or unreadable field falls back to its default, so stored records survive app updates.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        self.init(level: v(.level, AdaptiveDifficulty.startingLevel), games: max(0, v(.games, 0)),
                  wins: max(0, v(.wins, 0)), losses: max(0, v(.losses, 0)), draws: max(0, v(.draws, 0)),
                  adaptiveGames: max(0, v(.adaptiveGames, 0)), lastDifficulty: v(.lastDifficulty, .adaptive),
                  lastOpponents: v(.lastOpponents, Int?.none))
    }

    /// The user-facing level, 1–20.
    public var displayLevel: Int { AdaptiveDifficulty.displayLevel(level) }

    /// "3 wins, 2 losses" (with draws when there were any), or "No games yet".
    public var summary: String {
        guard games > 0 else { return "No games yet" }
        var parts = ["\(wins) win\(wins == 1 ? "" : "s")", "\(losses) loss\(losses == 1 ? "" : "es")"]
        if draws > 0 { parts.append("\(draws) draw\(draws == 1 ? "" : "s")") }
        return parts.joined(separator: ", ")
    }
}

/// What one finished vs-computer match did to the player's record (shown on the results screen).
public struct ComputerMatchOutcome: Hashable, Sendable {
    public var gameID: String
    public var difficulty: BotDifficulty
    /// The player's placement score in 0...1 (`nil` if they were not in the standings).
    public var performance: Double?
    public var before: ComputerRecord
    public var after: ComputerRecord
    /// One line about what the computer learned about the player's style this match, when it changed in a way
    /// worth mentioning ("The computer noticed you bluff a lot.").
    public var learningInsight: String? = nil

    /// True when the adaptive level moved.
    public var levelChanged: Bool { before.displayLevel != after.displayLevel }

    /// "Level 7 to Level 8", "Level 7 (no change)"; `nil` for fixed difficulties.
    public var levelText: String? {
        guard difficulty == .adaptive else { return nil }
        let a = before.displayLevel, b = after.displayLevel
        return a == b ? "Level \(a) (no change)" : "Level \(a) to Level \(b)"
    }
}

/// Adaptive difficulty: keeps the player winning about half the time (or, with several opponents, finishing
/// about mid-table). Pure functions, unit-tested.
///
/// After each adaptive match the player's `performance` (placement in 0...1) is compared with `target` (0.5)
/// and the bot level moves by `gain(afterGames:) * 2 * (performance - target)`: a 1v1 win raises it by the
/// full gain, a loss lowers it as much, a draw leaves it. The gain starts large so the first few games calibrate
/// quickly and shrinks toward `minimumGain` so a settled level doesn't swing.
public enum AdaptiveDifficulty {
    /// Allowed bot levels.
    public static let levelRange: ClosedRange<Double> = 0.05...1
    /// Where a new player starts (Level 6, a gentle "medium-easy").
    public static let startingLevel = 0.3
    /// Normalised placement the player should average. With N players average placement is exactly the middle.
    public static let target = 0.5
    /// Step for the first adaptive game.
    public static let initialGain = 0.15
    /// Step after many games.
    public static let minimumGain = 0.04
    /// How quickly the step shrinks (games).
    public static let calibrationGames = 4.0
    /// Share of the way an adaptive level moves toward a level suggested by the player's measured ability (e.g.
    /// their racing pace, `HabitLearner.suggestedLevel`) after each match, on top of the placement step.
    public static let suggestedLevelPull = 0.25

    /// Clamps (and repairs NaN) into `levelRange`.
    public static func clamp(_ level: Double) -> Double {
        level.isNaN ? startingLevel : min(levelRange.upperBound, max(levelRange.lowerBound, level))
    }

    /// The player's placement in `result` as 0...1: alone in 1st = 1, alone in last = 0, linear in between;
    /// tied players share the average of the places they cover (a two-player draw is 0.5). `nil` when the
    /// player is not in the standings or nobody else is.
    public static func performance(of player: PlayerID, in result: GameResult) -> Double? {
        var seen = Set<PlayerID>()
        let standings = result.standings.filter { seen.insert($0.playerID).inserted }
        let n = standings.count
        guard n > 1, let mine = standings.first(where: { $0.playerID == player }) else { return nil }
        // Places are 0-based positions in rank order; a tie group of k starting after `better` players covers
        // positions better ..< better + k.
        let better = standings.filter { $0.rank < mine.rank }.count
        let tied = standings.filter { $0.rank == mine.rank }.count
        let position = Double(better) + Double(tied - 1) / 2
        return 1 - position / Double(n - 1)
    }

    /// Step size after `games` adaptive games: from `initialGain` down toward `minimumGain`.
    public static func gain(afterGames games: Int) -> Double {
        minimumGain + (initialGain - minimumGain) * exp(-Double(max(0, games)) / calibrationGames)
    }

    /// The next level after a match with this `performance`, given how many adaptive games came before.
    /// `gainScale` (0...1, `BotSupport.adaptiveGain`) slows the change for luck-heavy games.
    public static func nextLevel(from level: Double, performance: Double, gamesPlayed: Int,
                                 gainScale: Double = 1) -> Double {
        let p = performance.isNaN ? target : min(1, max(0, performance))
        let scale = gainScale.isNaN ? 1 : min(1, max(0, gainScale))
        return clamp(clamp(level) + scale * gain(afterGames: gamesPlayed) * 2 * (p - target))
    }

    /// User-facing level 1–20, monotonic in `level` (5% steps across `levelRange`).
    public static func displayLevel(_ level: Double) -> Int {
        let l = clamp(level)
        let t = (l - levelRange.lowerBound) / (levelRange.upperBound - levelRange.lowerBound)
        return min(20, max(1, 1 + Int((t * 19).rounded())))
    }

    /// The record after a match: always updates games and wins/losses/draws; moves the level only for
    /// `.adaptive`. `nil` performance (player missing from the standings) changes nothing but the game count.
    ///
    /// First place counts as a win when someone placed below the player, including a team win (Werewolf ranks
    /// the whole winning side first); it is a draw only when everyone shares first place.
    ///
    /// `suggestedLevel` (a level matching the player's measured ability, when the game can tell) pulls an adaptive
    /// level `suggestedLevelPull` of the way toward it, so the level follows how well they really play, not only
    /// where they placed.
    public static func record(_ record: ComputerRecord, after result: GameResult, for player: PlayerID,
                              difficulty: BotDifficulty, gainScale: Double = 1,
                              suggestedLevel: Double? = nil) -> ComputerRecord {
        var r = record
        r.games += 1
        r.lastDifficulty = difficulty
        let winners = Set(result.winners)
        if winners.contains(player) {
            if result.standings.contains(where: { !winners.contains($0.playerID) }) { r.wins += 1 } else { r.draws += 1 }
        } else if result.standings.contains(where: { $0.playerID == player }) {
            r.losses += 1
        }
        if difficulty == .adaptive, let p = performance(of: player, in: result) {
            r.level = nextLevel(from: r.level, performance: p, gamesPlayed: r.adaptiveGames, gainScale: gainScale)
            r.adaptiveGames += 1
            if let s = suggestedLevel, s.isFinite {
                r.level = clamp(r.level + suggestedLevelPull * (clamp(s) - r.level))
            }
        }
        return r
    }

    /// The record after the player quit a match before it ended: a loss, and for `.adaptive` the level moves as
    /// for last place, so someone who keeps quitting games they're losing gets an easier computer next time.
    public static func recordQuit(_ record: ComputerRecord, difficulty: BotDifficulty,
                                  gainScale: Double = 1) -> ComputerRecord {
        var r = record
        r.games += 1
        r.losses += 1
        r.lastDifficulty = difficulty
        if difficulty == .adaptive {
            r.level = nextLevel(from: r.level, performance: 0, gamesPlayed: r.adaptiveGames, gainScale: gainScale)
            r.adaptiveGames += 1
        }
        return r
    }
}

/// Persists each player's `ComputerRecord` per game.
@MainActor
public protocol ComputerRecordStore: AnyObject {
    /// The stored record, `nil` if this player never played this game against the computer.
    func record(gameID: String, player: PlayerID) -> ComputerRecord?
    /// Saves (replaces) a record.
    func save(_ record: ComputerRecord, gameID: String, player: PlayerID)
}

/// Keeps records in memory only. For tests and SwiftUI previews.
@MainActor
public final class InMemoryComputerRecordStore: ComputerRecordStore {
    public private(set) var records: [String: ComputerRecord] = [:]
    public private(set) var saveCount = 0

    public init() {}

    public func record(gameID: String, player: PlayerID) -> ComputerRecord? { records[Self.key(gameID, player)] }

    public func save(_ record: ComputerRecord, gameID: String, player: PlayerID) {
        records[Self.key(gameID, player)] = record
        saveCount += 1
    }

    static func key(_ gameID: String, _ player: PlayerID) -> String { "\(player.rawValue)|\(gameID)" }
}

/// Stores records as one JSON dictionary in `UserDefaults`.
@MainActor
public final class UserDefaultsComputerRecordStore: ComputerRecordStore {
    public let defaults: UserDefaults
    public let key: String
    private var cache: [String: ComputerRecord]?

    public init(defaults: UserDefaults = .standard, key: String = "LocalGames.computerRecords") {
        self.defaults = defaults
        self.key = key
    }

    public func record(gameID: String, player: PlayerID) -> ComputerRecord? {
        all()[InMemoryComputerRecordStore.key(gameID, player)]
    }

    public func save(_ record: ComputerRecord, gameID: String, player: PlayerID) {
        var everything = all()
        everything[InMemoryComputerRecordStore.key(gameID, player)] = record
        cache = everything
        guard let data = try? JSONEncoder().encode(everything) else { return }
        defaults.set(data, forKey: key)
    }

    private func all() -> [String: ComputerRecord] {
        if let cache { return cache }
        let loaded = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: ComputerRecord].self, from: $0) } ?? [:]
        cache = loaded
        return loaded
    }
}

// MARK: - What the computer learned about the player

/// Persists what computer players learned about each player's habits, per game (`LearnedHabits`, written by
/// `HostSession.learnedHabits(for:)`).
@MainActor
public protocol PlayerHabitStore: AnyObject {
    /// The stored habits, `nil` if nothing was learned (or it was reset).
    func habits(gameID: String, player: PlayerID) -> LearnedHabits?
    /// Saves (replaces) them.
    func save(_ habits: LearnedHabits, gameID: String, player: PlayerID)
    /// Forgets them: "Reset what the computer has learned about you".
    func removeHabits(gameID: String, player: PlayerID)
}

/// Keeps learned habits in memory only. For tests and SwiftUI previews.
@MainActor
public final class InMemoryPlayerHabitStore: PlayerHabitStore {
    public private(set) var entries: [String: LearnedHabits] = [:]

    public init() {}

    public func habits(gameID: String, player: PlayerID) -> LearnedHabits? { entries[InMemoryComputerRecordStore.key(gameID, player)] }

    public func save(_ habits: LearnedHabits, gameID: String, player: PlayerID) {
        guard habits.payload.count <= HabitLearning.maxPayloadBytes else { return }
        entries[InMemoryComputerRecordStore.key(gameID, player)] = habits
    }

    public func removeHabits(gameID: String, player: PlayerID) {
        entries[InMemoryComputerRecordStore.key(gameID, player)] = nil
    }
}

/// Stores learned habits as one versioned JSON document in `UserDefaults`, capped in size: a blob over
/// `HabitLearning.maxPayloadBytes` is never stored, and past `maxEntries` the entries of other profiles go first.
@MainActor
public final class UserDefaultsPlayerHabitStore: PlayerHabitStore {
    /// The document's format; a stored document of another format is ignored (and replaced on the next save).
    public static let formatVersion = 1
    /// Most (game, player) entries kept.
    public static let maxEntries = 48

    private struct Document: Codable {
        var format: Int
        var entries: [String: LearnedHabits]
    }

    public let defaults: UserDefaults
    public let key: String
    private var cache: [String: LearnedHabits]?

    public init(defaults: UserDefaults = .standard, key: String = "LocalGames.learnedHabits") {
        self.defaults = defaults
        self.key = key
    }

    public func habits(gameID: String, player: PlayerID) -> LearnedHabits? {
        all()[InMemoryComputerRecordStore.key(gameID, player)]
    }

    public func save(_ habits: LearnedHabits, gameID: String, player: PlayerID) {
        guard habits.payload.count <= HabitLearning.maxPayloadBytes else { return }
        var everything = all()
        let key = InMemoryComputerRecordStore.key(gameID, player)
        everything[key] = habits
        if everything.count > Self.maxEntries {
            let mine = "\(player.rawValue)|"
            let spare = everything.keys.filter { $0 != key }.sorted { a, b in
                (a.hasPrefix(mine) ? 1 : 0, a) < (b.hasPrefix(mine) ? 1 : 0, b)
            }
            for k in spare.prefix(everything.count - Self.maxEntries) { everything[k] = nil }
        }
        write(everything)
    }

    public func removeHabits(gameID: String, player: PlayerID) {
        var everything = all()
        guard everything.removeValue(forKey: InMemoryComputerRecordStore.key(gameID, player)) != nil else { return }
        write(everything)
    }

    private func write(_ everything: [String: LearnedHabits]) {
        cache = everything
        guard let data = try? JSONEncoder().encode(Document(format: Self.formatVersion, entries: everything)) else { return }
        defaults.set(data, forKey: key)
    }

    private func all() -> [String: LearnedHabits] {
        if let cache { return cache }
        let document = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Document.self, from: $0) }
        let loaded = document?.format == Self.formatVersion ? document?.entries ?? [:] : [:]
        cache = loaded
        return loaded
    }
}
