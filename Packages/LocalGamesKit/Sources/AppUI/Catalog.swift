import Foundation
import GameCore

/// Home-screen filtering: by category chip, "vs Computer" and/or by how many people want to play.
public struct CatalogFilter: Hashable, Sendable {
    /// Only games in this category (`nil` = all). `.solo` also matches any game one person can play, alone or
    /// against computer opponents (`GameInfo.canPlayAlone`).
    public var category: GameCategory?
    /// Only games that support exactly this many players (`nil` = any). 1 ("Just me") also matches games with
    /// computer opponents.
    public var playerCount: Int?
    /// Only games with computer opponents (`GameInfo.supportsBots`).
    public var computerOpponents: Bool

    /// Creates a filter; the defaults match every game.
    public init(category: GameCategory? = nil, playerCount: Int? = nil, computerOpponents: Bool = false) {
        self.category = category
        self.playerCount = playerCount
        self.computerOpponents = computerOpponents
    }

    /// True when no criteria are set.
    public var isEmpty: Bool { category == nil && playerCount == nil && !computerOpponents }

    /// True when `info` passes every criterion.
    public func matches(_ info: GameInfo) -> Bool {
        if computerOpponents && !info.supportsBots { return false }
        if let category {
            let inCategory = info.categories.contains(category) || (category == .solo && info.canPlayAlone)
            if !inCategory { return false }
        }
        // One person can play any game with computer opponents, whatever its own minimum.
        if playerCount == 1 { return info.canPlayAlone }
        // Plain comparisons, not a ClosedRange: a GameInfo mutated or decoded with min > max must not trap.
        if let n = playerCount, n < info.minPlayers || n > info.maxPlayers { return false }
        return true
    }

    /// True when the filter is about playing alone ("vs Computer", the Solo chip or "Just me") and `info` is
    /// only playable alone against the computer, so tapping its card should open the computer setup directly.
    public func wantsComputer(for info: GameInfo) -> Bool {
        let alone = computerOpponents || category == .solo || playerCount == 1
        return alone && info.supportsBots && !info.supportsSolo
    }

    /// The matching games, in their original order.
    public func apply(to games: [AnyGame]) -> [AnyGame] { games.filter { matches($0.info) } }

    /// The matching game infos, in their original order.
    public func apply(to infos: [GameInfo]) -> [GameInfo] { infos.filter(matches) }

    /// The categories worth showing as chips for `infos`: those that would match at least one game,
    /// in `GameCategory.allCases` order.
    public static func categories(in infos: [GameInfo]) -> [GameCategory] {
        GameCategory.allCases.filter { c in infos.contains { CatalogFilter(category: c).matches($0) } }
    }
}

public extension GameInfo {
    /// True when one person can play it (offers "Play solo").
    var supportsSolo: Bool { minPlayers == 1 }

    /// True when one person can play it on their own: solo, or against computer opponents.
    var canPlayAlone: Bool { supportsSolo || supportsBots }

    /// True when it can be hosted for several phones (offers "Host this game").
    var supportsMultiplayer: Bool { maxPlayers > 1 }

    /// "Solo", "2 players", "2–8 players" or "1–4 players".
    var playersText: String {
        if maxPlayers == 1 { return "Solo" }
        if minPlayers == maxPlayers { return "\(minPlayers) players" }
        return "\(minPlayers)–\(maxPlayers) players"
    }

    /// Compact player range for badges: "1", "2", "2–8".
    var playersShortText: String {
        minPlayers == maxPlayers ? "\(minPlayers)" : "\(minPlayers)–\(maxPlayers)"
    }

    /// "~10 min" (at least 1 minute).
    var minutesText: String { "~\(max(1, estimatedMinutes)) min" }

    /// Age badge, e.g. "7+".
    var ageText: String { "\(max(0, minimumAge))+" }

    /// `rules` split into trimmed, non-empty paragraphs (separated by blank lines).
    var rulesParagraphs: [String] {
        rules.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Why `playerCount` people can't play this right now, phrased for a lobby; `nil` when they can.
    func playerCountProblem(_ playerCount: Int) -> String? {
        if playerCount < minPlayers {
            let missing = minPlayers - playerCount
            return "Waiting for \(missing) more player\(missing == 1 ? "" : "s")"
        }
        if playerCount > maxPlayers {
            return "\(title) is for at most \(maxPlayers) player\(maxPlayers == 1 ? "" : "s")"
        }
        return nil
    }
}
