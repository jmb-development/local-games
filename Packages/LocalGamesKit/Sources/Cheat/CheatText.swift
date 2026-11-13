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
            if let w = view.winner { return w == me ? "You win" : "\(names[w] ?? "Someone") wins" }
            return "Game over"
        case .playing:
            guard let current = view.currentPlayer else { return "Get ready…" }
            if current == me { return "Your turn: play \(view.currentRank.pluralName)" }
            return "\(names[current] ?? "Someone") is picking cards…"
        case .challengeWindow:
            guard let last = view.lastPlay else { return "Anyone calling Cheat?" }
            if last.player == me { return "Fingers crossed…" }
            return "Do you believe \(names[last.player] ?? "them")?"
        case let .showdown(_, liar, _, _, _):
            guard let last = view.lastPlay else { return "Showdown" }
            let mine = last.player == me
            let who = names[last.player] ?? "Someone"
            if liar != nil { return mine ? "You got caught" : "\(who) was bluffing" }
            return mine ? "You told the truth" : "\(who) told the truth"
        }
    }

    /// Big headline of the showdown overlay.
    static func verdictTitle(_ showdown: Cheat.Showdown) -> String {
        showdown.liar != nil ? "Bluff" : "Truth"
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
            return "\(caller) caught \(bluffer). \(pile)"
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
        if have == 0 { return "No \(rank.pluralName). Time to bluff." }
        return "You have \(have) \(have == 1 ? rank.name : rank.pluralName)"
    }

    /// The hand's caption for every situation: on my turn how many of the rank I hold (or a nudge to bluff);
    /// while I may judge someone's play, how many of the claimed rank I hold — with a hint when that proves a
    /// bluff; when I'm up next, which rank to get ready; otherwise just the card count.
    static func handTitle(hand: [Card], view: Cheat.PublicView, me: PlayerID, isMyPlay: Bool,
                          canCall: Bool) -> String {
        if isMyPlay { return handTitle(hand: hand, rank: view.currentRank, isMyPlay: true) }
        if canCall, let play = view.lastPlay, play.player != me {
            return challengeHint(hand: hand, play: play)
        }
        if !view.phase.isFinished, nextSeat(after: view.currentPlayer, in: view.seats) == me {
            return "You're next: get your \(view.currentRank.next.pluralName) ready"
        }
        return handTitle(hand: hand, rank: view.currentRank, isMyPlay: false)
    }

    /// What my own cards say about someone's claim: "You hold 1 Seven" or, when the claim needs more of a rank
    /// than are left outside my hand, "You hold 3 Sevens — that claim can't be true!".
    static func challengeHint(hand: [Card], play: Cheat.LastPlay) -> String {
        let have = hand.count(of: play.rank)
        let held = have == 0 ? "You hold no \(play.rank.pluralName)" :
            "You hold \(have) \(have == 1 ? play.rank.name : play.rank.pluralName)"
        if have + play.count > 4 {
            return "\(held), so that claim can't be true"
        }
        return held
    }

    /// Who plays after `player` among the seated players (seat order, wrapping); nil when unknown.
    static func nextSeat(after player: PlayerID?, in seats: [Cheat.Seat]) -> PlayerID? {
        guard let player, let i = seats.firstIndex(where: { $0.id == player }), seats.count > 1 else { return nil }
        return seats[(i + 1) % seats.count].id
    }

    /// The line above my hand: what to do on my turn (`playInstruction`), what my cards say about a claim I may
    /// judge, or that I'm up next. Nil when there is nothing to add to the card count.
    static func handHint(hand: [Card], view: Cheat.PublicView, me: PlayerID, isMyPlay: Bool, canCall: Bool) -> String? {
        if view.phase.isFinished { return nil }
        if isMyPlay { return playInstruction(hand: hand, rank: view.currentRank) }
        let title = handTitle(hand: hand, view: view, me: me, isMyPlay: false, canCall: canCall)
        return title == handTitle(hand: hand, rank: view.currentRank, isMyPlay: false) ? nil : title
    }

    /// For the player being judged: "2 of 3 believe you".
    static func believers(view: Cheat.PublicView) -> String? {
        guard view.phase.challengeSeconds != nil, let play = view.lastPlay else { return nil }
        let judges = view.seats.filter { $0.id != play.player }.count
        guard judges > 0, !view.passed.isEmpty else { return nil }
        return "\(view.passed.count) of \(judges) believe you"
    }

    /// Shown under the CHEAT! button once I've said I believe the play.
    static func believed(_ play: Cheat.LastPlay?, me: PlayerID, names: [PlayerID: String]) -> String {
        guard let play else { return "You believe it" }
        return "You believe \(name(play.player, me: me, names: names)) — you can still call Cheat"
    }

    /// Badge under each avatar in the player strip: card count, plus "believes" once they said "I believe you".
    static func badge(cards n: Int, believes: Bool = false) -> String {
        believes ? "\(n) · believes" : "\(n) \(n == 1 ? "card" : "cards")"
    }

    /// The instruction in the CHEAT! button's spot while it's my turn to play: how many of the rank I hold and
    /// what to do with them, or how to bluff when I have none.
    static func playInstruction(hand: [Card], rank: Rank) -> String {
        let have = hand.count(of: rank)
        switch have {
        case 0: return "Pick 1–\(Cheat.maxCardsPerPlay) cards, then tap Play"
        case 1: return "You have 1 \(rank.name) — play it, or bluff with others"
        default: return "You have \(have) \(rank.pluralName) — play them, or bluff with others"
        }
    }
}
