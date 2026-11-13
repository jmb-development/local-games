import Foundation
import GameCore

/// Display logic for the Minefield screen, kept out of SwiftUI so it is tested on Linux.
public enum MinefieldPresentation {
    /// The turn banner's text for `me`.
    public static func status(_ view: Minefield.PublicView, me: PlayerID, role: Minefield.Role,
                              name: (PlayerID) -> String) -> String {
        let planter = view.planter.map(name) ?? "The Planter"
        switch view.phase {
        case .planting:
            return role == .planter ? "Bury \(view.mineCount) mines and the treasure" : "\(planter) is burying mines\u{2026}"
        case .sweeping:
            guard let current = view.currentSweeper else { return "Digging" }
            if current == me { return "Your dig" }
            if role == .planter { return "\(name(current)) is digging your field" }
            return "\(name(current)) is digging"
        case .roundOver:
            let last = view.history.last
            if let finder = last?.finder {
                return finder == me ? "You found the treasure" : "\(name(finder)) found the treasure"
            }
            return view.planter == me ? "Your treasure stayed hidden" : "\(planter) kept the treasure"
        case .finished:
            return "Game over"
        }
    }

    /// The SF Symbol for the banner.
    public static func statusSymbol(_ view: Minefield.PublicView, me: PlayerID, role: Minefield.Role) -> String {
        switch view.phase {
        case .planting: return role == .planter ? "hand.point.down.fill" : "eye.slash.fill"
        case .sweeping: return view.currentSweeper == me ? "hand.point.down.fill" : role == .planter ? "eye.fill" : "hourglass"
        case .roundOver: return "diamond.fill"
        case .finished: return "flag.checkered"
        }
    }

    /// Score badges for the player strip.
    public static func badges(_ view: Minefield.PublicView) -> [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for (i, p) in view.seats.enumerated() {
            var text = "\(view.scores[i]) pts"
            if view.phase == .sweeping, let lives = view.livesLeft(p) { text += lives == 0 ? " · out" : " · \(lives) \(lives == 1 ? "life" : "lives")" }
            if view.planter == p, view.phase != .finished { text = "Planter · \(view.scores[i])" }
            out[p] = text
        }
        return out
    }

    /// One line about what just happened, or `nil`.
    public static func eventLine(_ view: Minefield.PublicView, me: PlayerID, name: (PlayerID) -> String) -> String? {
        guard let e = view.lastEvent else { return nil }
        let who = e.player == me ? "You" : name(e.player)
        switch e.kind {
        case .planted:
            return "Free landing tile dug. Treasure is worth \(view.treasureValue)"
        case .safe:
            guard let t = e.tile, view.tiles.indices.contains(t), let count = view.tiles[t].count else { return nil }
            let what = count == 0 ? "no mines around" : count == 1 ? "1 mine around" : "\(count) mines around"
            let sparkle = view.tiles[t].sparkles ? ", and it sparkles" : ""
            return "\(who) dug \(spot(t, view)): \(what)\(sparkle)"
        case .mine:
            return "\(who) hit a mine at \(spot(e.tile ?? 0, view)). +\(e.points) for \(view.planter.map(name) ?? "the Planter")"
        case .treasure:
            return "\(who) found the treasure: +\(e.points)"
        case .timeout:
            return "\(who) ran out of time"
        }
    }

    /// "B3": column letter, row number (row 1 at the top).
    public static func coordinate(_ tile: Int, columns: Int) -> String {
        guard columns > 0, tile >= 0 else { return "?" }
        let letters = Array("ABCDEFGHIJKLMNOP")
        let c = tile % columns, r = tile / columns
        return "\(c < letters.count ? String(letters[c]) : "\(c + 1)-")\(r + 1)"
    }

    private static func spot(_ tile: Int, _ view: Minefield.PublicView) -> String {
        coordinate(tile, columns: view.columns)
    }

    /// The VoiceOver label for a tile.
    public static func tileLabel(_ view: Minefield.PublicView, tile: Int, me: PlayerID, plannedMines: Set<Int>,
                                 plannedTreasure: Int?, name: (PlayerID) -> String) -> String {
        guard view.tiles.indices.contains(tile) else { return "" }
        var parts = [coordinate(tile, columns: view.columns)]
        switch view.tiles[tile] {
        case .hidden:
            parts.append("hidden")
            if plannedMines.contains(tile) { parts.append("your mine") }
            if plannedTreasure == tile { parts.append("your treasure") }
        case let .safe(count, sparkle):
            parts.append(count == 0 ? "safe, no mines around" : "safe, \(count) \(count == 1 ? "mine" : "mines") around")
            if sparkle { parts.append("sparkles: treasure next door") }
        case let .mine(exposed):
            if exposed { parts.append("mine") } else {
                let by = view.hits.first { $0.tile == tile }.map { $0.player == me ? "you" : name($0.player) } ?? "someone"
                parts.append("mine, hit by \(by)")
            }
        case .treasure:
            parts.append("treasure")
        }
        let marks = view.marks.filter { $0.tile == tile }.map { $0.player == me ? "you" : name($0.player) }
        if !marks.isEmpty { parts.append("flagged by \(marks.joined(separator: " and "))") }
        let pointing = view.pointers.filter { $0.tile == tile }.map { $0.player == me ? "you" : name($0.player) }
        if !pointing.isEmpty { parts.append("\(pointing.joined(separator: " and ")) pointing here") }
        return parts.joined(separator: ", ")
    }

    /// Side of a square tile so `columns` x `rows` tiles (with `spacing` between) fit `width` x `height`.
    public static func tileSide(width: Double, height: Double, columns: Int, rows: Int, spacing: Double) -> Double {
        guard columns > 0, rows > 0, width > 0, height > 0 else { return 0 }
        let w = (width - spacing * Double(columns - 1)) / Double(columns)
        let h = (height - spacing * Double(rows - 1)) / Double(rows)
        return max(0, floor(min(w, h)))
    }

    /// What sits on one square besides its tile: who is pointing at it (at most three, in pointer order), whether
    /// the sweeper whose turn it is is one of them, whose pencil flag is on it and who dug it up if it is a mine.
    public struct TileMarks: Hashable, Sendable {
        public var pointers: [PlayerID] = []
        public var diggerPointing = false
        public var flaggedBy: PlayerID?
        public var hitBy: PlayerID?
    }

    /// The marks on square `tile`. Flags only show on hidden squares (digging clears them anyway).
    public static func marks(_ view: Minefield.PublicView, tile: Int) -> TileMarks {
        var out = TileMarks()
        let pointing = view.pointers.filter { $0.tile == tile }.map(\.player)
        out.pointers = Array(pointing.prefix(3))
        out.diggerPointing = view.currentSweeper.map { pointing.contains($0) } ?? false
        if view.tiles.indices.contains(tile), view.tiles[tile].isHidden {
            out.flaggedBy = view.marks.first { $0.tile == tile }?.player
        }
        out.hitBy = view.hits.first { $0.tile == tile }?.player
        return out
    }

    /// Delay of square `tile` in the end-of-round reveal: the tiles lift off in a wave from the top-left corner,
    /// one 40 ms step per row and column, capped at six steps. Zero while a round is in play, so a dig answers at
    /// once.
    public static func revealDelay(_ view: Minefield.PublicView, tile: Int) -> Double {
        guard view.phase == .roundOver || view.phase == .finished, view.columns > 0, tile >= 0 else { return 0 }
        return Double(min(tile / view.columns + tile % view.columns, 6)) * 0.04
    }

    /// The round line: "Round 2 of 4".
    public static func roundLine(_ view: Minefield.PublicView) -> String {
        "Round \(min(view.round + 1, max(1, view.totalRounds))) of \(max(1, view.totalRounds))"
    }

    /// The Planter's main button while the field isn't ready: what is still left to do.
    public static func plantingTodo(mines: Int, of total: Int, treasureHidden: Bool) -> String {
        let left = max(0, total - mines)
        if left > 0 { return left == 1 ? "Bury 1 more mine" : "Bury \(left) more mines" }
        if mines > total { return "Too many mines: tap one to dig it up" }
        return treasureHidden ? "Lock in" : "Now hide the treasure"
    }

    /// The planting progress line sweepers see.
    public static func plantingProgress(_ view: Minefield.PublicView) -> String {
        "\(view.minesPlaced) of \(view.mineCount) mines buried" + (view.treasureHidden ? ", treasure hidden" : "")
    }

    /// The Next round button after tapping it, naming who the table is waiting for.
    public static func waitingLine(_ view: Minefield.PublicView, me: PlayerID, name: (PlayerID) -> String) -> String {
        let waiting = view.seats.filter { !view.departed.contains($0) && !view.ready.contains($0) && $0 != me }
        switch waiting.count {
        case 0: return "Starting\u{2026}"
        case 1: return "Waiting for \(name(waiting[0]))\u{2026}"
        case 2: return "Waiting for \(name(waiting[0])) and \(name(waiting[1]))\u{2026}"
        default: return "Waiting for \(waiting.count) more\u{2026}"
        }
    }

    /// The round-over summary: who scored what.
    public static func roundSummary(_ view: Minefield.PublicView, name: (PlayerID) -> String) -> String? {
        guard let s = view.history.last else { return nil }
        var parts: [String] = []
        if let f = s.finder { parts.append("\(name(f)) +\(s.treasurePoints) for the treasure") }
        if s.planterPoints > 0 { parts.append("\(name(s.planter)) +\(s.planterPoints) as Planter") }
        if parts.isEmpty { parts.append("No points this round") }
        return parts.joined(separator: " · ")
    }
}
