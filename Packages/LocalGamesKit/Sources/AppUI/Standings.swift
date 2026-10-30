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
    /// 🥇🥈🥉 for ranks 1–3, else `nil`.
    public let medal: String?
    /// Display name (a placeholder if the player already left the session).
    public let name: String
    /// Emoji avatar.
    public let avatar: String
    /// Palette index for the player's colour.
    public let colorIndex: Int
    /// "12 pts", or `nil` when the game reports no score.
    public let scoreText: String?
    /// The game's short label, e.g. "Werewolf" or "1:42.3".
    public let detail: String?
    /// True for this device's player.
    public let isMe: Bool
    /// True for rank 1.
    public var isWinner: Bool { rank == 1 }
    /// Identity for lists.
    public var id: PlayerID { playerID }
}

/// Turns a `GameResult` into display rows, a podium and friendly text.
public enum StandingsFormatter {
    /// Name shown for a player who is no longer known (left before the results).
    public static let departedName = "Player who left"

    /// English ordinal: 1st, 2nd, 3rd, 4th, 11th, 12th, 13th, 21st, 102nd.
    public static func ordinal(_ n: Int) -> String {
        let mod100 = abs(n) % 100, mod10 = abs(n) % 10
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

    /// 🥇 / 🥈 / 🥉 for ranks 1–3.
    public static func medal(forRank rank: Int) -> String? {
        switch rank {
        case 1: return "🥇"
        case 2: return "🥈"
        case 3: return "🥉"
        default: return nil
        }
    }

    /// "1 pt", "12 pts", "-3 pts"; `nil` for no score.
    public static func scoreText(_ score: Int?) -> String? {
        guard let score else { return nil }
        return "\(score) \(abs(score) == 1 ? "pt" : "pts")"
    }

    /// Display rows in rank order. `players` should include everyone who played (lobby plus anyone remembered
    /// from the match); unknown IDs get `departedName`. Tied ranks are prefixed with "=".
    public static func rows(for result: GameResult, players: [PlayerInfo], me: PlayerID) -> [StandingRow] {
        var byID: [PlayerID: PlayerInfo] = [:]
        for p in players where byID[p.id] == nil { byID[p.id] = p }
        var rankCounts: [Int: Int] = [:]
        for s in result.standings { rankCounts[s.rank, default: 0] += 1 }
        let sorted = result.standings.enumerated().sorted { a, b in
            a.element.rank == b.element.rank ? a.offset < b.offset : a.element.rank < b.element.rank
        }.map(\.element)
        return sorted.enumerated().map { index, s in
            let info = byID[s.playerID]
            let tied = (rankCounts[s.rank] ?? 0) > 1
            return StandingRow(playerID: s.playerID, rank: s.rank,
                               rankText: (tied ? "=" : "") + ordinal(s.rank),
                               medal: medal(forRank: s.rank),
                               name: info?.name ?? departedName,
                               avatar: info?.avatar ?? "👤",
                               colorIndex: info?.colorIndex ?? PlayerTint.wrappedIndex(index),
                               scoreText: scoreText(s.score),
                               detail: s.detail.map { PlayerNameResolver.replacingIDs(in: $0, players: players) },
                               isMe: s.playerID == me)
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
    public static func replacingIDs(in text: String, players: [PlayerInfo]) -> String {
        let candidates = players.filter { !$0.id.rawValue.isEmpty && $0.id.rawValue != $0.name }
            .sorted { $0.id.rawValue.count > $1.id.rawValue.count }
        guard !candidates.isEmpty else { return text }
        var result = text
        for p in candidates {
            result = replaceTokens(p.id.rawValue, with: p.name, in: result)
        }
        return result
    }

    private static func isTokenChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "-" || c == "_" }

    private static func replaceTokens(_ token: String, with replacement: String, in text: String) -> String {
        var out = ""
        var cursor = text.startIndex
        var searchStart = text.startIndex
        while searchStart < text.endIndex, let range = text.range(of: token, range: searchStart..<text.endIndex) {
            let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : nil
            let after = range.upperBound < text.endIndex ? text[range.upperBound] : nil
            if (before.map { !isTokenChar($0) } ?? true) && (after.map { !isTokenChar($0) } ?? true) {
                out += text[cursor..<range.lowerBound]
                out += replacement
                cursor = range.upperBound
            }
            searchStart = range.upperBound
        }
        out += text[cursor...]
        return out
    }
}
