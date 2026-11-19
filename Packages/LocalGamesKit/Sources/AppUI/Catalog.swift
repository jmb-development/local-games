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

/// The home screen's sections, top to bottom. Membership is by game id, so it lives here (not in each game) and
/// is easy to rearrange. Unknown ids land in `.more`. `.labs` holds experimental games, hidden unless the player
/// turns on "Show experimental games".
public enum HomeSection: String, CaseIterable, Sendable, Hashable, Identifiable {
    case featured
    case cardsAndTable
    case call
    case quick
    case more
    case labs

    public var id: String { rawValue }

    /// The section heading.
    public var title: String {
        switch self {
        case .featured: return "Featured"
        case .cardsAndTable: return "Table games"
        case .call: return "Call games"
        case .quick: return "Quick games"
        case .more: return "More games"
        case .labs: return "Labs"
        }
    }

    /// SF Symbol shown beside the heading.
    public var symbol: String {
        switch self {
        case .featured: return "star.fill"
        case .cardsAndTable: return "suit.spade.fill"
        case .call: return "phone.fill"
        case .quick: return "bolt.fill"
        case .more: return "square.grid.2x2.fill"
        case .labs: return "flask.fill"
        }
    }

    /// One line under the heading, or `nil`.
    public var subtitle: String? {
        switch self {
        case .labs: return "Still being tested. Expect rough edges."
        default: return nil
        }
    }

    /// The game ids in this section, in display order (`.more` is whatever no other section names).
    public var gameIDs: [String] {
        switch self {
        case .featured: return ["racing", "splat-pack", "party-board", "bumper", "baseball", "football"]
        case .cardsAndTable: return ["chess", "memory-match"]
        case .call: return ["sketch", "who-said-it"]
        case .quick: return []
        case .more: return []
        // Not in 1.0: kept playable behind "Show experimental games" until each is ready.
        case .labs: return ["werewolf", "hold-em", "crazy-eights", "cheat", "minefield", "reflex", "tic-tac-toe"]
        }
    }

    /// Ids of experimental games (the Labs section).
    public static let experimentalIDs: Set<String> = Set(HomeSection.labs.gameIDs)

    /// The section a game id belongs to.
    public static func section(for id: String) -> HomeSection {
        allCases.first { $0.gameIDs.contains(id) } ?? .more
    }

    /// `games` grouped into non-empty sections in display order, each in its listed order (unknown games keep
    /// their catalog order in `.more`). Labs appears only when `showExperimental` is on.
    public static func group(_ games: [AnyGame], showExperimental: Bool) -> [HomeSectionGroup] {
        allCases.compactMap { section in
            if section == .labs && !showExperimental { return nil }
            let members: [AnyGame]
            if section == .more {
                members = games.filter { Self.section(for: $0.id) == .more }
            } else {
                members = section.gameIDs.compactMap { id in games.first { $0.id == id } }
            }
            return members.isEmpty ? nil : HomeSectionGroup(section: section, games: members)
        }
    }
}

/// One Home section and its games.
public struct HomeSectionGroup: Identifiable {
    public var section: HomeSection
    public var games: [AnyGame]
    public var id: HomeSection { section }
}

public extension GameInfo {
    /// True for games still being tested; they're hidden from Home and hosting unless experimental games are on.
    var isExperimental: Bool { HomeSection.experimentalIDs.contains(id) }
}
