import Foundation
import GameCore
import Cards

/// Text and small decisions behind the Crazy Eights screen, kept free of SwiftUI so they are unit-tested on Linux.
enum CrazyEightsPresentation {

    /// "1 card", "5 cards".
    static func cardCountText(_ n: Int) -> String { n == 1 ? "1 card" : "\(n) cards" }

    /// Badge under each avatar in the player strip: cards left, or "Left" for players who are gone.
    static func badges(for view: CrazyEights.PublicView, players: [PlayerInfo]) -> [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for p in players {
            if let n = view.cardCount(of: p.id) {
                out[p.id] = view.winner == p.id ? "Winner!" : cardCountText(n)
            } else {
                out[p.id] = "Left"
            }
        }
        return out
    }

    /// The turn banner: who is playing, or who won.
    static func banner(view: CrazyEights.PublicView, me: PlayerID, name: (PlayerID) -> String) -> String {
        if let winner = view.winner {
            return winner == me ? "You win! 🎉" : "\(name(winner)) wins! 🎉"
        }
        if view.isOver { return "Game over" }
        guard let current = view.currentPlayer else { return "Waiting…" }
        return current == me ? "Your turn!" : "\(name(current))'s turn"
    }

    /// One line telling this player what they can do right now (nil when there is nothing to say).
    static func hint(view: CrazyEights.PublicView, mine: CrazyEights.PrivateView, me: PlayerID,
                     name: (PlayerID) -> String) -> String? {
        guard !view.isOver else { return nil }
        guard view.currentPlayer == me else {
            // The hand is sorted, so a card that just slid into it is easy to miss: say which one it was.
            if let missed = mine.missedDraw { return "You drew \(missed). No match, so your turn is over." }
            guard let current = view.currentPlayer else { return nil }
            return view.currentPlayerHasDrawn ? "\(name(current)) drew a card and is deciding…" : nil
        }
        if let drawn = mine.drawnCard, mine.playable.contains(drawn) {
            return "You drew \(drawn). Play it, or pass."
        }
        if !mine.playable.isEmpty {
            let n = mine.playable.count
            return n == 1 ? "Tap your glowing card to play it" : "Tap one of your \(n) glowing cards to play it"
        }
        if mine.canDraw { return "No match. Tap the draw pile." }
        if mine.canPass { return "No match and nothing left to draw. Tap Pass." }
        return nil
    }

    /// "Match ♥ or 7, or play an 8" for the table.
    static func matchText(view: CrazyEights.PublicView) -> String? {
        guard let suit = view.currentSuit, let top = view.topCard, !view.isOver else { return nil }
        if top.rank == .eight { return "Match \(suit.symbol) \(suit.name), or play an 8" }
        return "Match \(suit.symbol) or \(top.rank.short), or play an 8"
    }

    /// How many cards of each suit would stay in `hand` after playing `card` (helps pick a suit for an 8).
    static func suitCounts(in hand: [Card], excluding card: Card) -> [Suit: Int] {
        var counts: [Suit: Int] = [:]
        for suit in Suit.allCases { counts[suit] = 0 }
        for c in hand.removing(card) where c.rank != .eight { counts[c.suit, default: 0] += 1 }
        return counts
    }

    /// The suit with the most non-8 cards left, which the suit chooser highlights as a suggestion.
    static func suggestedSuit(in hand: [Card], excluding card: Card) -> Suit? {
        let counts = suitCounts(in: hand, excluding: card)
        let best = Suit.displayOrder.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) }
        guard let best, (counts[best] ?? 0) > 0 else { return nil }
        return best
    }

    /// What tapping `card` in the hand should do.
    enum TapOutcome: Equatable {
        /// Nothing (not my turn, or the card can't be played).
        case ignore
        /// Send `.play(card, declaredSuit:)` right away. The suit is nil except for an 8 that is your last card:
        /// you win with it, so asking for a suit would only get in the way (it names its own suit).
        case play(declaredSuit: Suit?)
        /// Ask which suit first.
        case chooseSuit
    }

    static func tapOutcome(for card: Card, view: CrazyEights.PublicView, mine: CrazyEights.PrivateView,
                           me: PlayerID) -> TapOutcome {
        guard view.currentPlayer == me, mine.playable.contains(card) else { return .ignore }
        guard card.rank == .eight else { return .play(declaredSuit: nil) }
        return mine.hand.count == 1 ? .play(declaredSuit: card.suit) : .chooseSuit
    }
}
