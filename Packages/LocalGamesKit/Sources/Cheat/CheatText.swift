import Foundation
import GameCore
import Cards

/// Every sentence the Cheat table shows, kept free of SwiftUI so it can be unit-tested on Linux.
/// Views pass a `[PlayerID: String]` of display names, so raw IDs never reach the screen.
enum CheatText {
    /// "1 card", "3 cards".
    static func cards(_ n: Int) -> String { n == 1 ? "1 card" : "\(n) cards" }

    /// "a" or "an" before a rank name ("an Ace", "an Eight", "a Seven").
    static func article(_ rank: Rank) -> String { rank == .ace || rank == .eight ? "an" : "a" }

    /// "3 cards as Sevens", "1 card as an Ace".
    static func claim(count: Int, rank: Rank) -> String {
        count == 1 ? "1 card as \(article(rank)) \(rank.name)" : "\(count) cards as \(rank.pluralName)"
    }

    /// Name lookup that never falls back to a raw ID.
    static func name(_ id: PlayerID, me: PlayerID, names: [PlayerID: String]) -> String {
        id == me ? "You" : (names[id] ?? "Someone")
    }

    /// "Ben played 3 cards as Sevens" / "You played 1 card as an Ace".
    static func lastPlay(_ play: Cheat.LastPlay, me: PlayerID, names: [PlayerID: String]) -> String {
        "\(name(play.player, me: me, names: names)) played \(claim(count: play.count, rank: play.rank))"
    }

    /// The hand's action button: "Play 2 as Sevens", "Play 1 as an Ace", or a hint when nothing is picked.
    /// Off turn it doesn't name a rank (yours will be a different one).
    static func playButton(selected: Int, rank: Rank, isMyPlay: Bool = true) -> String {
        if !isMyPlay {
            if selected > Cheat.maxCardsPerPlay { return "Too many — pick up to \(Cheat.maxCardsPerPlay)" }
            return selected == 0 ? "Wait for your turn" : "Play \(selected) on your turn"
        }
        switch selected {
        case 0: return "Pick cards to play as \(rank.pluralName)"
        case 1: return "Play 1 as \(article(rank)) \(rank.name)"
        case 2...Cheat.maxCardsPerPlay: return "Play \(selected) as \(rank.pluralName)"
        default: return "Too many — pick up to \(Cheat.maxCardsPerPlay)"
        }
    }

    /// True when the play button should be enabled.
    static func canPlay(selected: Int, isMyPlay: Bool) -> Bool {
        isMyPlay && (1...Cheat.maxCardsPerPlay).contains(selected)
    }

    /// The turn banner: whose turn it is and what is happening right now.
    static func banner(view: Cheat.PublicView, me: PlayerID, names: [PlayerID: String]) -> String {
        switch view.phase {
        case .finished:
            if let w = view.winner { return w == me ? "You win! 🎉" : "\(names[w] ?? "Someone") wins!" }
            return "Game over"
        case .playing:
            guard let current = view.currentPlayer else { return "Get ready…" }
            if current == me { return "Your turn! Play \(view.currentRank.pluralName)" }
            return "\(names[current] ?? "Someone") is picking cards…"
        case .challengeWindow:
            guard let last = view.lastPlay else { return "Anyone calling Cheat?" }
            if last.player == me { return "Fingers crossed… 🤞" }
            return "Do you believe \(names[last.player] ?? "them")? 🤔"
        case let .showdown(_, liar, _, _, _):
            guard let last = view.lastPlay else { return "Showdown!" }
            let mine = last.player == me
            let who = names[last.player] ?? "Someone"
            if liar != nil { return mine ? "You got caught! 😱" : "\(who) was bluffing! 😱" }
            return mine ? "You told the truth! 😇" : "\(who) told the truth! 😇"
        }
    }

    /// Big headline of the showdown overlay.
    static func verdictTitle(_ showdown: Cheat.Showdown) -> String {
        showdown.liar != nil ? "BLUFF!" : "TRUTH!"
    }

    /// The sentence under the revealed cards: who called, who was right, who takes the pile.
    static func verdictDetail(_ showdown: Cheat.Showdown, player: PlayerID?, me: PlayerID,
                              names: [PlayerID: String]) -> String {
        let taker = name(showdown.takesPile, me: me, names: names)
        let takes = showdown.takesPile == me ? "take" : "takes"
        let pile = "\(taker) \(takes) the pile (\(cards(showdown.pileSize)))."
        if let liar = showdown.liar {
            let caller = name(showdown.caller, me: me, names: names)
            let bluffer = liar == me ? "you" : name(liar, me: me, names: names)
            return "\(caller) caught \(bluffer)! \(pile)"
        }
        let honest = player.map { name($0, me: me, names: names) } ?? "They"
        let was = player == me || player == nil ? "were" : "was"
        let takerObject = showdown.takesPile == me ? "you" : taker
        return "\(honest) \(was) honest, so \(takerObject) \(takes) the pile (\(cards(showdown.pileSize)))."
    }

    /// A gentle hint above the hand on your turn: how many of the current rank you hold, or a nudge to bluff.
    static func handTitle(hand: [Card], rank: Rank, isMyPlay: Bool) -> String {
        guard isMyPlay else { return "Your hand · \(cards(hand.count))" }
        let have = hand.count(of: rank)
        if have == 0 { return "No \(rank.pluralName)… time to bluff! 🤫" }
        return "You have \(have) \(have == 1 ? rank.name : rank.pluralName)"
    }

    /// Badge under each avatar in the player strip.
    static func badge(cards n: Int) -> String { "\(n) 🃏" }
}
