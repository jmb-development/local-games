import Foundation
import GameCore

/// Display text and layout numbers for the Memory Match screen. Pure Swift so it is tested on Linux;
/// `MemoryMatchView` only arranges what this returns.
public enum MemoryMatchPresentation {
    /// Seconds a card takes to flip over (the faces swap half-way, when it is edge-on).
    public static let cardFlipDuration: Double = 0.4

    /// What the turn banner says.
    public enum Banner: Hashable, Sendable {
        case myTurn(firstCardUp: Bool, solo: Bool)
        case theirTurn(PlayerID)
        case flippingBack(mine: Bool)
        case allFound
        case waiting

        /// Banner text; `name` resolves display names.
        public func text(name: (PlayerID) -> String) -> String {
            switch self {
            case let .myTurn(firstCardUp, solo):
                if firstCardUp { return "Now find its partner!" }
                return solo ? "Find a pair!" : "Your turn — find a pair!"
            case let .theirTurn(player): return "\(name(player))'s turn — watch closely!"
            case let .flippingBack(mine): return mine ? "Not a match! Remember them…" : "Not a match! Flipping back…"
            case .allFound: return "All pairs found! 🎉"
            case .waiting: return "Waiting…"
            }
        }

        /// SF Symbol for the banner.
        public var systemImage: String {
            switch self {
            case .myTurn: return "hand.tap.fill"
            case .theirTurn: return "eye.fill"
            case .flippingBack: return "hourglass"
            case .allFound: return "party.popper.fill"
            case .waiting: return "hourglass"
            }
        }

        /// True when the banner should be tinted as "your move".
        public var isMyTurn: Bool {
            if case .myTurn = self { return true }
            return false
        }
    }

    /// The banner for `me` looking at `view`.
    public static func banner(_ view: MemoryMatch.PublicView, me: PlayerID, isSolo: Bool) -> Banner {
        if view.isComplete { return .allFound }
        guard let current = view.currentPlayer else { return .waiting }
        if view.pendingFlipBack { return .flippingBack(mine: current == me) }
        if current == me { return .myTurn(firstCardUp: view.faceUpCount == 1, solo: isSolo) }
        return .theirTurn(current)
    }

    /// "What just happened", or `nil` before anything has.
    public static func eventText(_ view: MemoryMatch.PublicView, me: PlayerID, name: (PlayerID) -> String) -> String? {
        guard let event = view.lastEvent else { return nil }
        let who = event.player == me ? "You" : name(event.player)
        switch event.kind {
        case .match:
            let picture = event.emoji.map { " of \($0)" } ?? ""
            return "\(who) found a pair\(picture)!"
        case .miss:
            return event.player == me ? "No match this time." : "No match for \(who)."
        case .left:
            return "\(who) left — their pairs still count."
        }
    }

    /// The `PlayerStrip` badge: "0 pairs", "1 pair", "Left · 3".
    public static func badge(_ score: MemoryMatch.Score) -> String {
        score.hasLeft ? "Left · \(score.pairs)" : MemoryMatch.pairsText(score.pairs)
    }

    /// Badges for every seated player.
    public static func badges(_ view: MemoryMatch.PublicView) -> [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for s in view.scores { out[s.player] = badge(s) }
        return out
    }

    /// Whether `me` may tap the card at `index` right now. `inFlight` are cards already sent but not yet confirmed.
    public static func canFlip(_ view: MemoryMatch.PublicView, index: Int, me: PlayerID, inFlight: [Int]) -> Bool {
        guard view.cells.indices.contains(index), !view.isComplete, !view.pendingFlipBack,
              view.currentPlayer == me else { return false }
        let cell = view.cells[index]
        guard !cell.showsFace, !inFlight.contains(index) else { return false }
        return view.faceUpCount + inFlight.count < 2
    }

    /// Side of a square card so `columns × rows` cards with `spacing` fit in `width × height` (whole points).
    public static func cardSide(width: Double, height: Double, columns: Int, rows: Int, spacing: Double) -> Double {
        guard columns > 0, rows > 0, width.isFinite, height.isFinite else { return 0 }
        let w = (width - spacing * Double(columns - 1)) / Double(columns)
        let h = (height - spacing * Double(rows - 1)) / Double(rows)
        let side = min(w, h).rounded(.down)
        return side.isFinite ? max(0, side) : 0
    }

    /// Accessibility label for a card.
    public static func cardLabel(_ cell: MemoryMatch.Cell, index: Int, columns: Int, name: (PlayerID) -> String) -> String {
        let cols = max(1, columns)
        let position = "Row \(index / cols + 1), card \(index % cols + 1)"
        if let by = cell.matchedBy { return "\(position), \(cell.emoji ?? "picture"), found by \(name(by))" }
        if cell.faceUp { return "\(position), \(cell.emoji ?? "picture")" }
        return "\(position), face down"
    }

    /// Solo footer: "Best: 14 moves", or `nil` when there is no best yet.
    public static func bestText(_ best: Int?) -> String? {
        guard let best, best > 0 else { return nil }
        return "Best: \(MemoryMatch.movesText(best))"
    }

    /// `UserDefaults` key for the solo best on a grid of `cellCount` cards (view only; never game state).
    public static func bestMovesKey(cellCount: Int) -> String { "MemoryMatch.bestMoves.\(cellCount)" }
}
