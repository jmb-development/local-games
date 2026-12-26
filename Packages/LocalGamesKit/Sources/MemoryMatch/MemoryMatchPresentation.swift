import Foundation
import GameCore
import AppUI

/// Display text and layout numbers for the Memory Match screen. Pure Swift so it is tested on Linux;
/// `MemoryMatchView` only arranges what this returns.
public enum MemoryMatchPresentation {
    /// Seconds a card takes to flip over (the faces swap half-way, when it is edge-on).
    public static let cardFlipDuration: Double = 0.4

    /// What the turn banner says.
    public enum Banner: Hashable, Sendable {
        case myTurn(firstCardUp: Bool, solo: Bool)
        /// I just found a pair and keep the turn.
        case goAgain(solo: Bool)
        case theirTurn(PlayerID)
        case flippingBack(mine: Bool)
        /// Someone else's mismatch is showing and the turn comes to me when it flips back.
        case youreNext
        case allFound
        case waiting

        /// Banner text; `name` resolves display names.
        public func text(name: (PlayerID) -> String) -> String {
            switch self {
            case let .myTurn(firstCardUp, solo):
                if firstCardUp { return "Now find its partner" }
                return solo ? "Find a pair" : "Your turn: find a pair"
            case let .goAgain(solo): return solo ? "A pair. Find another" : "A pair. Go again"
            case let .theirTurn(player): return "\(name(player))'s turn. Watch closely"
            case let .flippingBack(mine): return mine ? "Not a match. Remember them" : "Not a match. Turning back over"
            case .youreNext: return "Not a match. You're next"
            case .allFound: return "All pairs found"
            case .waiting: return "Waiting…"
            }
        }

        /// SF Symbol for the banner.
        public var systemImage: String {
            switch self {
            case .myTurn: return "hand.tap.fill"
            case .goAgain: return "sparkles"
            case .theirTurn: return "eye.fill"
            case .flippingBack: return "hourglass"
            case .youreNext: return "hand.raised.fill"
            case .allFound: return "checkmark.seal.fill"
            case .waiting: return "hourglass"
            }
        }

        /// True when the banner should be tinted as "your move".
        public var isMyTurn: Bool {
            switch self {
            case .myTurn, .goAgain: return true
            default: return false
            }
        }
    }

    /// The banner for `me` looking at `view`.
    public static func banner(_ view: MemoryMatch.PublicView, me: PlayerID, isSolo: Bool) -> Banner {
        if view.isComplete { return .allFound }
        guard let current = view.currentPlayer else { return .waiting }
        if view.pendingFlipBack {
            if current != me && view.nextPlayer == me { return .youreNext }
            return .flippingBack(mine: current == me)
        }
        guard current == me else { return .theirTurn(current) }
        if view.faceUpCount == 0, let event = view.lastEvent, event.kind == .match, event.player == me {
            return .goAgain(solo: isSolo)
        }
        // Two up without a mismatch: the second is still turning over (`MemoryOutcomeHold`), so the line stays.
        return .myTurn(firstCardUp: view.faceUpCount >= 1, solo: isSolo)
    }

    /// "What just happened", or `nil` before anything has.
    public static func eventText(_ view: MemoryMatch.PublicView, me: PlayerID, name: (PlayerID) -> String) -> String? {
        guard let event = view.lastEvent else { return nil }
        let who = event.player == me ? "You" : name(event.player)
        switch event.kind {
        case .match:
            guard let symbol = event.symbol else { return "\(who) found a pair" }
            return "\(who) found the \(MemoryMatch.pictureName(symbol)) pair"
        case .miss:
            return event.player == me ? "No match this time." : "No match for \(who)."
        case .left:
            return "\(who) left. Their pairs still count."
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
    /// Solo, a showing mismatch doesn't block: the tap turns it back over and flips this card (either of the
    /// mismatched cards included).
    public static func canFlip(_ view: MemoryMatch.PublicView, index: Int, me: PlayerID, inFlight: [Int]) -> Bool {
        guard view.cells.indices.contains(index), !view.isComplete, view.currentPlayer == me else { return false }
        let skipping = view.canSkipFlipBack
        guard !view.pendingFlipBack || skipping else { return false }
        let cell = view.cells[index]
        let hidden = skipping ? cell.matchedBy == nil : !cell.showsFace
        guard hidden, !inFlight.contains(index) else { return false }
        return (skipping ? 0 : view.faceUpCount) + inFlight.count < 2
    }

    /// A flip now (with `inFlight` already sent) turns the second card of a turn, not the first. A solo player
    /// flipping straight on from a showing mismatch starts a new turn, so that is a first card.
    public static func isSecondFlip(_ view: MemoryMatch.PublicView, inFlight: [Int]) -> Bool {
        !view.pendingFlipBack && view.faceUpCount + inFlight.count == 1
    }

    /// `event` is `player` finding a pair.
    public static func isPair(_ event: MemoryMatch.Event?, by player: PlayerID) -> Bool {
        event?.kind == .match && event?.player == player
    }

    /// The tap `me` feels as an outcome shows: a success for my pair (for everyone when the board is cleared), a light
    /// one for my miss, nothing for other people's turns.
    public static func outcomeHaptic(_ landed: MemoryOutcomeHold.Landed, me: PlayerID) -> HapticKind? {
        if landed.clearedBoard { return .success }
        guard landed.event.player == me else { return nil }
        return landed.event.kind == .match ? .success : .light
    }

    /// True while a mismatch locks `me` out of a turn that is theirs, so a tap can at least get a nudge.
    public static func isWaitingForFlipBack(_ view: MemoryMatch.PublicView, me: PlayerID) -> Bool {
        view.pendingFlipBack && !view.canSkipFlipBack && view.currentPlayer == me
    }

    /// The taps from `inFlight` that are still unanswered once `view` arrives: cards that now show their face
    /// were confirmed, and nothing stays pending once `me` may not flip any more (turn over, mismatch showing,
    /// board cleared). Clearing everything on every view instead would let a third card through when the views
    /// for a quick double tap arrive one at a time.
    public static func unconfirmed(_ inFlight: [Int], in view: MemoryMatch.PublicView, me: PlayerID) -> [Int] {
        guard !view.isComplete, !view.pendingFlipBack || view.canSkipFlipBack, view.currentPlayer == me else { return [] }
        var waiting: [Int] = []
        for index in inFlight where view.cells.indices.contains(index) && !view.cells[index].showsFace
            && !waiting.contains(index) {
            waiting.append(index)
        }
        let up = view.canSkipFlipBack ? 0 : view.faceUpCount // a skipped mismatch turns back over first
        return Array(waiting.prefix(max(0, 2 - up)))
    }

    /// The largest a card gets, in points. A phone's cards are at most about 100 pt, so this only matters on an
    /// iPad, where a 4 × 4 grid could otherwise grow to 245 pt tiles: big, easy targets for small hands, but not
    /// so big that a pair is a long reach apart or the grid swallows the table. The grid stays centred on the towel.
    public static let maxCardSide: Double = 180

    /// Side of a square card so `columns × rows` cards with `spacing` fit in `width × height` (whole points), never
    /// more than `maxCardSide`.
    public static func cardSide(width: Double, height: Double, columns: Int, rows: Int, spacing: Double) -> Double {
        guard columns > 0, rows > 0, width.isFinite, height.isFinite else { return 0 }
        let w = (width - spacing * Double(columns - 1)) / Double(columns)
        let h = (height - spacing * Double(rows - 1)) / Double(rows)
        let side = min(w, h, maxCardSide).rounded(.down)
        return side.isFinite ? max(0, side) : 0
    }

    /// The size of the tea towel (the grid plus `marginX` across and `marginY` down) in a space of `width × height`.
    ///
    /// On a phone the towel fills the space, as it always has (the cards fill one side of it and the towel shows
    /// round them on the other). On an iPad the cards stop at `maxCardSide`, which would leave a wide band of empty
    /// towel either side, so there the towel hugs the grid: exactly the grid plus its normal margin, never more than
    /// the space. The grid is sized by `cardSide` from the space less the margins, so the grid laid out on the
    /// hugging towel gets the same card side.
    public static func towelSize(width: Double, height: Double, columns: Int, rows: Int, spacing: Double,
                                 marginX: Double, marginY: Double,
                                 device: DeviceKind) -> (width: Double, height: Double) {
        guard device == .pad, columns > 0, rows > 0 else { return (width, height) }
        let side = cardSide(width: width - marginX, height: height - marginY, columns: columns, rows: rows,
                            spacing: spacing)
        guard side > 0 else { return (width, height) }
        let gridWidth = side * Double(columns) + spacing * Double(columns - 1)
        let gridHeight = side * Double(rows) + spacing * Double(rows - 1)
        return (min(width, gridWidth + marginX), min(height, gridHeight + marginY))
    }

    /// Accessibility label for a card.
    public static func cardLabel(_ cell: MemoryMatch.Cell, index: Int, columns: Int, name: (PlayerID) -> String) -> String {
        let cols = max(1, columns)
        let position = "Row \(index / cols + 1), card \(index % cols + 1)"
        if let by = cell.matchedBy { return "\(position), \(cell.symbol.map(MemoryMatch.pictureName) ?? "picture"), found by \(name(by))" }
        if cell.faceUp { return "\(position), \(cell.symbol.map(MemoryMatch.pictureName) ?? "picture")" }
        return "\(position), face down"
    }

    // MARK: - The table

    /// How a card sits on the table right now.
    public enum CardLook: Hashable, Sendable {
        /// Face down, waiting to be turned.
        case faceDown
        /// Turned up this turn.
        case faceUp
        /// Turned up this turn, and not the partner of the other one: it shows until it turns back over.
        case miss
        /// One of a found pair, set aside in the finder's colour.
        case matched
    }

    /// The look of `cell` while `view` is on screen.
    public static func cardLook(_ cell: MemoryMatch.Cell, in view: MemoryMatch.PublicView) -> CardLook {
        if cell.matchedBy != nil { return .matched }
        if cell.faceUp { return view.pendingFlipBack ? .miss : .faceUp }
        return .faceDown
    }

    /// The line under the banner before anything has happened.
    public static func introLine(isSolo: Bool) -> String {
        isSolo ? "Tap any card to turn it over." : "Watch every card that turns, even on other turns."
    }

    /// Delay of the card at `index` in the deal and in the cleared-board wave: one 40 ms step per row and column
    /// from the top-left corner, capped at six steps (the art direction's entrance stagger), so a big grid still
    /// lands in a quarter of a second.
    public static func waveDelay(index: Int, columns: Int) -> Double {
        let cols = max(1, columns)
        let steps = min(index / cols + index % cols, 6)
        return Double(max(0, steps)) * 0.04
    }

    /// The player to celebrate when the board is cleared: the one with the most pairs, or `nil` on a tie (or
    /// before anyone has a pair).
    public static func leader(_ view: MemoryMatch.PublicView) -> PlayerID? {
        guard let best = view.scores.map(\.pairs).max(), best > 0 else { return nil }
        let top = view.scores.filter { $0.pairs == best }
        return top.count == 1 ? top[0].player : nil
    }

    /// Height of the lip under a card of `side` points: the card's thickness seen from above the table.
    public static func cardLip(side: Double) -> Double {
        min(6, max(2, (side * 0.06).rounded()))
    }

    /// The caption under the solo move count: "Move" for exactly one, otherwise "Moves".
    public static func movesLabel(_ moves: Int) -> String { moves == 1 ? "Move" : "Moves" }

    /// Solo footer: "Best: 14 moves", or `nil` when there is no best yet.
    public static func bestText(_ best: Int?) -> String? {
        guard let best, best > 0 else { return nil }
        return "Best: \(MemoryMatch.movesText(best))"
    }

    /// `UserDefaults` key for the solo best on a grid of `cellCount` cards (view only; never game state).
    public static func bestMovesKey(cellCount: Int) -> String { "MemoryMatch.bestMoves.\(cellCount)" }
}
