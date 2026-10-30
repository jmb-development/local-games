import Foundation
import GameCore
import Cards

// Rule helpers for the reducer. Every `validate…` function only reads; every `apply…` function assumes the
// input was validated and may mutate freely.
extension CrazyEights {

    // MARK: - Queries

    /// Whose turn it is, or nil once the game has a winner or has ended.
    static func currentPlayer(_ state: State) -> PlayerID? {
        guard !isOver(state), state.seats.indices.contains(state.turn) else { return nil }
        return state.seats[state.turn]
    }

    /// True once someone has won (even during the celebration pause) or the game has ended.
    static func isOver(_ state: State) -> Bool { state.isFinished || state.winner != nil }

    /// A player's display name (never a raw ID).
    static func displayName(_ player: PlayerID, in state: State) -> String {
        state.names[player] ?? "A player"
    }

    /// True if `card` may go on the discard pile: any 8, the current suit, or the top card's rank.
    public static func isPlayable(_ card: Card, on top: Card?, currentSuit: Suit?) -> Bool {
        if card.rank == .eight { return true }
        guard let top else { return true }
        return card.suit == (currentSuit ?? top.suit) || card.rank == top.rank
    }

    static func isPlayable(_ card: Card, in state: State) -> Bool {
        isPlayable(card, on: state.discardPile.last, currentSuit: state.currentSuit)
    }

    /// The cards `player` may play right now: nothing when it is not their turn; only the drawn card after
    /// drawing; otherwise every matching card in their hand.
    static func playableCards(for player: PlayerID, in state: State) -> [Card] {
        guard currentPlayer(state) == player, let hand = state.hands[player] else { return [] }
        if state.hasDrawnThisTurn {
            guard let drawn = state.drawnCard, hand.contains(drawn) else { return [] }
            return [drawn]
        }
        return hand.filter { isPlayable($0, in: state) }
    }

    /// True when a card can still be drawn, directly or after reshuffling the discard pile under its top card.
    static func canDraw(_ state: State) -> Bool {
        !state.drawPile.isEmpty || state.discardPile.count > 1
    }

    /// `player` may end their turn without playing: after drawing, or when there is nothing left to draw and
    /// nothing they can play (a forced pass). Someone who can play and can't draw must play, as in the real game;
    /// this also means a table where nobody can draw always makes progress or ends as `blocked`.
    static func canPass(_ state: State, _ player: PlayerID) -> Bool {
        guard currentPlayer(state) == player else { return false }
        if state.hasDrawnThisTurn { return true }
        return !canDraw(state) && playableCards(for: player, in: state).isEmpty
    }

    /// Nobody can ever move again: nothing to draw and no player holds a playable card.
    static func isBlocked(_ state: State) -> Bool {
        guard !canDraw(state) else { return false }
        return state.seats.allSatisfy { seat in
            !(state.hands[seat] ?? []).contains { isPlayable($0, in: state) }
        }
    }

    // MARK: - Validation

    static func validateTurn(_ state: State, _ player: PlayerID) throws {
        guard !isOver(state) else { throw GameError.gameOver }
        guard state.seats.contains(player) else { throw GameError("You're not playing in this game") }
        guard currentPlayer(state) == player else { throw GameError.notYourTurn }
    }

    static func validatePlay(_ state: State, card: Card, declaredSuit: Suit?, player: PlayerID) throws {
        try validateTurn(state, player)
        guard let hand = state.hands[player], hand.contains(card) else {
            throw GameError("You don't have the \(card) in your hand")
        }
        if state.hasDrawnThisTurn {
            guard let drawn = state.drawnCard else { throw GameError("You already drew this turn. Tap Pass.") }
            guard card == drawn else {
                throw GameError("After drawing you can only play the card you drew (\(drawn)), or pass")
            }
        }
        if card.rank == .eight {
            guard declaredSuit != nil else { throw GameError("Pick a suit for your 8") }
        } else if declaredSuit != nil {
            throw GameError("Only an 8 lets you pick a suit")
        }
        guard isPlayable(card, in: state) else {
            let top = state.discardPile.last.map { " or a \($0.rank.short)" } ?? ""
            throw GameError("\(card) doesn't match. Play a \(state.currentSuit.symbol)\(top), or any 8.")
        }
    }

    // MARK: - Mutations

    static func applyPlay(_ state: inout State, card: Card, declaredSuit: Suit?, player: PlayerID) -> [GameEffect] {
        state.missedDraw = nil
        var hand = state.hands[player] ?? []
        hand.remove(card)
        state.hands[player] = hand
        state.discardPile.append(card)
        state.currentSuit = declaredSuit ?? card.suit
        state.moveNumber += 1
        state.lastActor = player

        let name = displayName(player, in: state)
        if card.rank == .eight, let suit = declaredSuit, !hand.isEmpty {
            // (A winning 8's suit no longer matters, so the event doesn't mention it.)
            state.lastEvent = "\(name) played \(card) and chose \(suit.symbol)"
        } else {
            state.lastEvent = "\(name) played \(card)"
        }

        if hand.isEmpty {
            // Winner! Keep the final card on screen for a moment, then show the standings (see `.tick`).
            state.winner = player
            state.endReason = .emptiedHand
            state.hasDrawnThisTurn = false
            state.drawnCard = nil
            state.lastEvent += " and has no cards left!"
            return [.haptic(.success, players: [player]), .scheduleTick(after: celebrationDelay)]
        }

        var effects: [GameEffect] = []
        if hand.count == 1 { effects.append(.announce("\(name) has one card left!")) }
        return effects + advanceTurn(&state)
    }

    static func applyDraw(_ state: inout State, player: PlayerID) -> [GameEffect] {
        state.missedDraw = nil
        let reshuffled = refillDrawPileIfNeeded(&state)
        guard let card = state.drawPile.draw() else { return [] }  // unreachable after validation
        state.hands[player, default: []].append(card)
        state.hasDrawnThisTurn = true
        state.moveNumber += 1
        state.lastActor = player
        let prefix = reshuffled ? "The discard pile was shuffled into a new draw pile. " : ""
        let name = displayName(player, in: state)

        if isPlayable(card, in: state) {
            state.drawnCard = card
            state.lastEvent = prefix + "\(name) drew a card"
            return []
        }
        state.drawnCard = nil
        state.lastEvent = prefix + "\(name) drew a card and passed"
        let effects = advanceTurn(&state)
        // Only the drawer is told which card it was (their private view), so they can find it in their hand.
        if !isOver(state) { state.missedDraw = card }
        return effects
    }

    static func applyPlayerLeft(_ state: inout State, player: PlayerID) -> [GameEffect] {
        guard !state.isFinished, let seat = state.seats.firstIndex(of: player) else { return [] }
        let wasCurrent = currentPlayer(state) == player
        let cards = state.hands.removeValue(forKey: player) ?? []
        state.drawPile.addToBottom(cards)
        state.seats.remove(at: seat)
        state.departed.append(player)
        state.moveNumber += 1
        state.lastActor = player
        state.missedDraw = nil
        // Keep `turn` on the same player; if the leaver was up, the next player in seat order now sits at `seat`
        // (wrapping past the end). Done before any early return so `turn` is always a valid index.
        if seat < state.turn {
            state.turn -= 1
        } else if seat == state.turn {
            state.turn = state.seats.isEmpty ? 0 : seat % state.seats.count
        }

        let name = displayName(player, in: state)
        let cardText = cards.count == 1 ? "1 card goes" : "\(cards.count) cards go"
        state.lastEvent = "\(name) left. Their \(cardText) under the draw pile."

        if state.winner != nil {
            // Someone already won and we're celebrating: wrap up now.
            state.isFinished = true
            return []
        }
        if state.seats.count <= 1 {
            state.winner = state.seats.first
            state.endReason = state.seats.isEmpty ? .everyoneLeft : .lastPlayerStanding
            state.isFinished = true
            state.hasDrawnThisTurn = false
            state.drawnCard = nil
            return state.seats.isEmpty ? [] : [.haptic(.success, players: state.seats)]
        }

        guard wasCurrent else { return [] }
        state.hasDrawnThisTurn = false
        state.drawnCard = nil
        if isBlocked(state) { return endBlocked(&state) }
        return [.haptic(.light, players: [state.seats[state.turn]])]
    }

    /// Moves to the next seat, clears per-turn flags, refills an empty draw pile and detects a blocked table.
    static func advanceTurn(_ state: inout State) -> [GameEffect] {
        state.hasDrawnThisTurn = false
        state.drawnCard = nil
        guard !state.seats.isEmpty else { return [] }
        state.turn = (state.turn + 1) % state.seats.count
        if refillDrawPileIfNeeded(&state) {
            state.lastEvent += ". The discard pile was shuffled into a new draw pile."
        }
        if isBlocked(state) { return endBlocked(&state) }
        return [.haptic(.light, players: [state.seats[state.turn]])]
    }

    /// When the draw pile is empty, shuffles every discard except the top card into a new draw pile.
    /// Returns true if it reshuffled.
    @discardableResult
    static func refillDrawPileIfNeeded(_ state: inout State) -> Bool {
        guard state.drawPile.isEmpty, state.discardPile.count > 1, let top = state.discardPile.last else { return false }
        var recycled = Array(state.discardPile.dropLast())
        state.rng.shuffle(&recycled)
        state.drawPile = Deck(cards: recycled)
        state.discardPile = [top]
        return true
    }

    /// Ends a game nobody can move in: fewest cards wins (ties share first place).
    static func endBlocked(_ state: inout State) -> [GameEffect] {
        state.endReason = .blocked
        state.isFinished = true
        state.missedDraw = nil
        let counts = state.seats.map { state.hands[$0]?.count ?? 0 }
        guard let fewest = counts.min() else { return [] }
        let best = state.seats.indices.filter { counts[$0] == fewest }.map { state.seats[$0] }
        if best.count == 1 { state.winner = best[0] }
        state.lastEvent = "Nobody can play or draw. Fewest cards wins!"
        return [.haptic(.success, players: best)]
    }

    // MARK: - Result

    static func cardsLeftText(_ n: Int) -> String {
        switch n {
        case 0: return "No cards left"
        case 1: return "1 card left"
        default: return "\(n) cards left"
        }
    }

    private struct RankEntry {
        let id: PlayerID
        /// Sort key: -1 for the winner, otherwise cards left (fewer is better).
        let key: Int
        let cards: Int
        let seat: Int
    }

    static func makeResult(_ state: State) -> GameResult {
        // The winner keeps first place even if they left during the celebration.
        var ranked = state.seats
        if let winner = state.winner, !ranked.contains(winner) { ranked.insert(winner, at: 0) }

        // Winner first, then fewest cards; seat order breaks ties for listing only.
        var entries: [RankEntry] = []
        for (seat, id) in ranked.enumerated() {
            let cards: Int = state.hands[id]?.count ?? 0
            let key: Int = id == state.winner ? -1 : cards
            entries.append(RankEntry(id: id, key: key, cards: cards, seat: seat))
        }
        entries.sort { (a: RankEntry, b: RankEntry) -> Bool in
            a.key != b.key ? a.key < b.key : a.seat < b.seat
        }

        var standings: [PlayerStanding] = []
        var rank = 0
        var lastKey: Int?
        for (i, e) in entries.enumerated() {
            if e.key != lastKey { rank = i + 1; lastKey = e.key }
            standings.append(PlayerStanding(playerID: e.id, rank: rank, detail: cardsLeftText(e.cards)))
        }
        let departedRank = entries.count + 1
        for id in state.departed where !ranked.contains(id) {
            standings.append(PlayerStanding(playerID: id, rank: departedRank, detail: "Left the game"))
        }
        return GameResult(standings: standings, headline: headline(state, standings: standings))
    }

    static func headline(_ state: State, standings: [PlayerStanding]) -> String {
        let winnerName = state.winner.map { displayName($0, in: state) }
        switch state.endReason {
        case .emptiedHand?:
            return "\(winnerName ?? "Someone") wins!"
        case .lastPlayerStanding?:
            if state.departed.isEmpty { return "\(winnerName ?? "Someone") wins! Nobody else was playing." }
            return "\(winnerName ?? "Someone") wins! Everyone else left."
        case .blocked?:
            if let winnerName { return "Nobody could move. \(winnerName) wins with the fewest cards!" }
            let top = standings.filter { $0.rank == 1 }.map { displayName($0.playerID, in: state) }
            return "Nobody could move. It's a tie between \(ListFormatterLite.join(top))!"
        case .everyoneLeft?, nil:
            return "Everyone left the game"
        }
    }
}

/// "Ava", "Ava and Ben", "Ava, Ben and Cleo" (Foundation's ListFormatter is not on every platform we test on).
enum ListFormatterLite {
    static func join(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        default: return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }
}
