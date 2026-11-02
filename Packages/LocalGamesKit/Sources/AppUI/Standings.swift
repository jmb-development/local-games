import Foundation
import GameCore

/// One line of the game-over standings, ready to display.
public struct StandingRow: Identifiable, Hashable, Sendable {
    /// The player.
    public let playerID: PlayerID
    /// 1-based rank; tied players share it.
    public let rank: Int
    /// "1st", "2nd", "=3rd" for ties.
    public let rankText: String
    /// Medal tier for ranks 1–3 (gold, silver, bronze), else `nil`.
    public let medal: Medal?
    /// Display name (a placeholder if the player already left the session).
    public let name: String
    /// Avatar SF Symbol name.
    public let avatar: String
    /// Palette index for the player's colour.
    public let colorIndex: Int
    /// "12 pts", or `nil` when the game reports no score.
    public let scoreText: String?
    /// The game's short label, e.g. "Werewolf" or "1:42.3".
    public let detail: String?
    /// True for this device's player.
    public let isMe: Bool
    /// True for a computer player.
    public var isBot: Bool = false
    /// The player's chosen character (nil: draw the generated one).
    public var look: AvatarLook? = nil
    /// True for rank 1.
    public var isWinner: Bool { rank == 1 }
    /// Identity for lists.
    public var id: PlayerID { playerID }
}

/// A podium medal. Views draw it as a tinted `medal.fill` symbol.
public enum Medal: Int, Hashable, Sendable {
    case gold = 1, silver, bronze

    /// SF Symbol drawn for every medal.
    public static let symbol = "medal.fill"

    /// (red, green, blue) in 0...1.
    public var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .gold: return (0.96, 0.75, 0.16)
        case .silver: return (0.66, 0.70, 0.75)
        case .bronze: return (0.80, 0.50, 0.25)
        }
    }

    /// "Gold", "Silver", "Bronze" (for accessibility).
    public var name: String {
        switch self {
        case .gold: return "Gold"
        case .silver: return "Silver"
        case .bronze: return "Bronze"
        }
    }
}

/// Turns a `GameResult` into display rows, a podium and friendly text.
public enum StandingsFormatter {
    /// Name shown for a player who is no longer known (left before the results).
    public static let departedName = "Player who left"

    /// English ordinal: 1st, 2nd, 3rd, 4th, 11th, 12th, 13th, 21st, 102nd.
    public static func ordinal(_ n: Int) -> String {
        let mod100 = n.magnitude % 100, mod10 = n.magnitude % 10   // magnitude: abs(Int.min) traps
        let suffix: String
        if (11...13).contains(mod100) {
            suffix = "th"
        } else {
            switch mod10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        return "\(n)\(suffix)"
    }

    /// Gold / silver / bronze for ranks 1–3.
    public static func medal(forRank rank: Int) -> Medal? {
        switch rank {
        case 1: return .gold
        case 2: return .silver
        case 3: return .bronze
        default: return nil
        }
    }

    /// "1 pt", "12 pts", "-3 pts" (or the game's own unit: "2 rounds"); `nil` for no score.
    public static func scoreText(_ score: Int?, unit: ScoreUnit = .points) -> String? {
        guard let score else { return nil }
        return unit.format(score)
    }

    /// Display rows in rank order. `players` should include everyone who played (lobby plus anyone remembered
    /// from the match); unknown IDs get `departedName`. Tied ranks are prefixed with "=". A player listed more
    /// than once by the game keeps only their best (first) entry, so row IDs are unique for `ForEach`.
    public static func rows(for result: GameResult, players: [PlayerInfo], me: PlayerID) -> [StandingRow] {
        var byID: [PlayerID: PlayerInfo] = [:]
        for p in players where byID[p.id] == nil { byID[p.id] = p }
        var seen = Set<PlayerID>()
        let sorted = result.standings.enumerated().sorted { a, b in
            a.element.rank == b.element.rank ? a.offset < b.offset : a.element.rank < b.element.rank
        }.map(\.element).filter { seen.insert($0.playerID).inserted }
        var rankCounts: [Int: Int] = [:]
        for s in sorted { rankCounts[s.rank, default: 0] += 1 }
        return sorted.enumerated().map { index, s in
            let info = byID[s.playerID]
            let tied = (rankCounts[s.rank] ?? 0) > 1
            return StandingRow(playerID: s.playerID, rank: s.rank,
                               rankText: (tied ? "=" : "") + ordinal(s.rank),
                               medal: medal(forRank: s.rank),
                               name: info?.name ?? departedName,
                               avatar: info?.avatar ?? PlayerAvatar.fallback,
                               colorIndex: info?.colorIndex ?? PlayerTint.wrappedIndex(index),
                               scoreText: scoreText(s.score, unit: result.scoreUnit),
                               detail: s.detail.map { PlayerNameResolver.replacingIDs(in: $0, players: players) },
                               isMe: s.playerID == me,
                               isBot: info?.isBot ?? false,
                               look: info?.look)
        }
    }

    /// Up to three rows for the podium, in display order: 2nd place, 1st place, 3rd place (left to right).
    /// With fewer rows the winner stays in the middle slot where possible.
    public static func podium(_ rows: [StandingRow]) -> [StandingRow] {
        let top = Array(rows.prefix(3))
        switch top.count {
        case 3: return [top[1], top[0], top[2]]
        case 2: return [top[1], top[0]]
        default: return top
        }
    }

    /// The game's headline with any raw player IDs replaced by names.
    public static func headline(for result: GameResult, players: [PlayerInfo]) -> String {
        PlayerNameResolver.replacingIDs(in: result.headline, players: players)
    }

    /// The results headline as this device's player sees it: "You win!" when they won outright, otherwise the
    /// game's own headline (names resolved).
    public static func headline(for result: GameResult, players: [PlayerInfo], rows: [StandingRow]) -> String {
        isSoleWinnerMe(rows) ? "You win!" : headline(for: result, players: players)
    }

    /// The line under `headline(for:players:rows:)`: `personalSummary`, except when this player won outright,
    /// since the headline already says so.
    public static func subtitle(_ rows: [StandingRow]) -> String? {
        isSoleWinnerMe(rows) ? nil : personalSummary(rows)
    }

    /// True when this device's player is first, nobody shares first place, and there was someone to beat (a solo
    /// game keeps its own headline, e.g. a time).
    static func isSoleWinnerMe(_ rows: [StandingRow]) -> Bool {
        guard rows.count > 1, let mine = rows.first(where: \.isMe), mine.rank == 1 else { return false }
        return rows.filter { $0.rank == 1 }.count == 1
    }

    /// A short line about this device's player: "You won!", "You tied for 1st!", "You came 3rd", or `nil`
    /// if they are not in the standings.
    public static func personalSummary(_ rows: [StandingRow]) -> String? {
        guard let mine = rows.first(where: \.isMe) else { return nil }
        let tied = rows.filter { $0.rank == mine.rank }.count > 1
        if mine.rank == 1 { return tied ? "You tied for 1st!" : "You won!" }
        return tied ? "You tied for \(ordinal(mine.rank))" : "You came \(ordinal(mine.rank))"
    }
}

/// Replaces raw `PlayerID` strings in game-provided text (headlines, toasts, details) with player names.
/// Games are supposed to use names, but some print `rawValue`, which on device is an opaque ID.
public enum PlayerNameResolver {
    /// `text` with each whole-token occurrence of a player's raw ID replaced by their name. A token boundary is
    /// any character that is not a letter, digit, "-" or "_", so "p1" never matches inside "p12".
    /// One left-to-right pass (longest ID first at each position), so a name that happens to look like another
    /// player's ID is never substituted a second time.
    public static func replacingIDs(in text: String, players: [PlayerInfo]) -> String {
        var names: [String: String] = [:]
        for p in players where !p.id.rawValue.isEmpty && p.id.rawValue != p.name && names[p.id.rawValue] == nil {
            names[p.id.rawValue] = p.name
        }
        guard !names.isEmpty, !text.isEmpty else { return text }
        let ids = names.keys.map { Array($0) }.sorted { $0.count > $1.count }
        let chars = Array(text)
        var out = ""
        var i = 0
        while i < chars.count {
            if i == 0 || !isTokenChar(chars[i - 1]),
               let id = ids.first(where: { matches($0, in: chars, at: i) }) {
                out += names[String(id)]!
                i += id.count
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    private static func isTokenChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "-" || c == "_" }

    /// True when `id` occurs at `i` and is followed by a token boundary.
    private static func matches(_ id: [Character], in chars: [Character], at i: Int) -> Bool {
        guard !id.isEmpty, i + id.count <= chars.count else { return false }
        for k in 0..<id.count where chars[i + k] != id[k] { return false }
        let after = i + id.count
        return after == chars.count || !isTokenChar(chars[after])
    }
}
