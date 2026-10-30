import Foundation
import GameCore
import Cards

/// Crazy Eights for 2–6 players: match the top discard's suit or rank, eights are wild (the player names the
/// next suit), first to empty their hand wins.
///
/// Shape copied from `TicTacToe`: State / Action / PublicView / PrivateView, a validating reducer and a result.
/// Rule helpers (playability, reshuffling, turn advance, standings) live in `CrazyEights+Rules.swift`;
/// the SwiftUI view lives in `CrazyEightsView.swift` and friends.
public enum CrazyEights: GameDefinition {

    // MARK: - Model

    /// Why the game ended.
    public enum EndReason: String, Codable, Sendable, Hashable {
        /// Someone played their last card.
        case emptiedHand
        /// Everyone else left, so the last player standing wins.
        case lastPlayerStanding
        /// Nobody could play or draw any more: fewest cards wins.
        case blocked
        /// Every player left.
        case everyoneLeft
    }

    public struct State: Codable, Sendable, Hashable {
        /// Players still in the game, in seat order.
        public var seats: [PlayerID]
        /// Every remaining player's hand, in the order the cards were received.
        public var hands: [PlayerID: [Card]]
        /// Face-down draw pile; `cards[0]` is the top.
        public var drawPile: Deck
        /// Face-up discard pile, bottom first: `last` is the top card.
        public var discardPile: [Card]
        /// The suit to match. Equals the top card's suit unless an 8 changed it.
        public var currentSuit: Suit
        /// Index into `seats` of whose turn it is.
        public var turn: Int
        /// The current player already drew this turn (they may only play that card, or pass).
        public var hasDrawnThisTurn = false
        /// The card drawn this turn when it is playable (the only card the player may still play).
        public var drawnCard: Card?
        /// The card `lastActor` just drew when it didn't match and ended their turn. Private to them (it shows in
        /// their hint, so they can spot it in their sorted hand); cleared by the next move.
        public var missedDraw: Card?
        /// Short description of the last thing that happened, e.g. "Ava played 8♠ and chose ♥".
        public var lastEvent: String
        /// Who did the last thing (for tinting the event line).
        public var lastActor: PlayerID?
        /// Increases on every accepted action; drives UI animations.
        public var moveNumber = 0
        /// The winner once known (set before the celebration pause ends).
        public var winner: PlayerID?
        /// Why the game ended (or is ending).
        public var endReason: EndReason?
        /// True once the game is over and `result` is non-nil.
        public var isFinished = false
        /// Players who left, in the order they left.
        public var departed: [PlayerID] = []
        /// Display names, so text never shows raw IDs.
        public var names: [PlayerID: String] = [:]
        /// The only source of randomness.
        public var rng: GameRNG
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Play a card from your hand. An 8 needs `declaredSuit`; any other card must not have one.
        case play(Card, declaredSuit: Suit?)
        /// Draw one card from the draw pile (once per turn).
        case draw
        /// End your turn without playing: after drawing, or when there is nothing left to draw and nothing you can play.
        case pass
    }

    /// Everything everyone may see. Hands are only counts.
    public struct PublicView: Codable, Sendable, Equatable {
        /// Players still in the game, in seat order.
        public var seats: [PlayerID]
        /// Cards left per seat, parallel to `seats`.
        public var cardCounts: [Int]
        /// Whose turn it is (nil once someone has won).
        public var currentPlayer: PlayerID?
        /// The face-up card on the discard pile.
        public var topCard: Card?
        /// The suit to match (differs from `topCard.suit` after an 8).
        public var currentSuit: Suit?
        /// Cards left in the face-down draw pile.
        public var drawPileCount: Int
        /// Cards in the discard pile, including the top card.
        public var discardCount: Int
        /// The current player already drew this turn.
        public var currentPlayerHasDrawn: Bool
        /// What just happened, e.g. "Ben drew a card".
        public var lastEvent: String
        /// Who did it.
        public var lastActor: PlayerID?
        /// Increases on every accepted action.
        public var moveNumber: Int
        /// The winner, once there is one.
        public var winner: PlayerID?
        /// True once someone has won or the game has otherwise ended.
        public var isOver: Bool

        /// Cards left for `player`, or nil if they are no longer playing.
        public func cardCount(of player: PlayerID) -> Int? {
            guard let i = seats.firstIndex(of: player), i < cardCounts.count else { return nil }
            return cardCounts[i]
        }

        /// True when someone could still draw (directly, or after reshuffling the discard pile).
        public var canDraw: Bool { drawPileCount > 0 || discardCount > 1 }

        /// True when an 8 changed the suit away from the top card's own suit.
        public var suitWasChanged: Bool {
            guard let topCard, let currentSuit else { return false }
            return topCard.rank == .eight && currentSuit != topCard.suit
        }
    }

    /// What one player may see: their own hand and what they can do right now.
    public struct PrivateView: Codable, Sendable, Equatable {
        /// My hand, sorted by suit (♠ ♥ ♣ ♦) then rank.
        public var hand: [Card]
        /// The cards I may play right now (empty when it is not my turn), in hand order.
        public var playable: [Card]
        /// I already drew this turn.
        public var hasDrawnThisTurn: Bool
        /// The playable card I just drew, if any.
        public var drawnCard: Card?
        /// The card I just drew that didn't match, which ended my turn (until the next move).
        public var missedDraw: Card?
        /// I may draw right now.
        public var canDraw: Bool
        /// I may pass right now.
        public var canPass: Bool

        /// `playable` as a set, for `CardFanView`.
        public var playableSet: Set<Card> { Set(playable) }

        static let empty = PrivateView(hand: [], playable: [], hasDrawnThisTurn: false, drawnCard: nil,
                                       missedDraw: nil, canDraw: false, canPass: false)
    }

    // MARK: - Info

    public static let info = GameInfo(
        id: "crazy-eights",
        title: "Crazy Eights",
        tagline: "Match the suit or the number. Eights are wild!",
        rules: """
        Everyone gets a hand of cards: 7 each with two players, 5 each with three or more. One card is turned \
        face up to start the discard pile. The goal is to be the first to get rid of all your cards.

        On your turn, play one card that matches the top card's suit or its number (or picture). A 7♣ can go on \
        any club or on any other 7. Cards you can play glow and lift up in your hand; just tap one to play it.

        Eights are wild! You can play an 8 on anything, and then you choose the suit the next player has to \
        match. When an 8 changes the suit, a badge on the discard pile shows the new one.

        Can't play, or don't want to? Tap the draw pile to take one card. If it matches, you may play it right \
        away or pass. If it doesn't, your turn ends. You can only draw once per turn.

        When the draw pile runs out, the discard pile (except the top card) is shuffled to make a new one. If \
        there is nothing left to draw and you can't play, you pass.

        The first player with no cards left wins! Everyone else is ranked by how few cards they have left. If \
        nobody can move at all, the player with the fewest cards wins.
        """,
        symbol: "suit.club.fill",
        categories: [.cards, .kids],
        minPlayers: 2, maxPlayers: 6, minimumAge: 6, estimatedMinutes: 10)

    /// How long everyone sees the winning card and the celebration before the standings screen.
    public static let celebrationDelay: TimeInterval = 2.5

    // MARK: - Setup

    /// 7 cards each for two players, 5 for three or more (fewer only if a huge table would empty the deck).
    public static func handSize(playerCount: Int) -> Int {
        let base = playerCount <= 2 ? 7 : 5
        // Always leave at least a dozen cards for the draw pile and the starting discard.
        return max(1, min(base, 40 / max(playerCount, 1)))
    }

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        var seats: [PlayerID] = []
        var names: [PlayerID: String] = [:]
        for p in players where names[p.id] == nil {
            seats.append(p.id)
            names[p.id] = p.name
        }

        var deck = Deck.shuffled52(using: &rng)
        let dealt = deck.deal(hands: seats.count, cardsEach: handSize(playerCount: seats.count))
        var hands: [PlayerID: [Card]] = [:]
        for (i, id) in seats.enumerated() { hands[id] = dealt[i] }

        var pile = deck.cards
        let starter = flipStarter(&pile, rng: &rng)
        let turn = seats.isEmpty ? 0 : rng.int(in: 0...(seats.count - 1))

        var state = State(seats: seats, hands: hands, drawPile: Deck(cards: pile), discardPile: [starter],
                          currentSuit: starter.suit, turn: turn, lastEvent: "", rng: rng)
        state.names = names
        if seats.count >= 2 {
            state.lastEvent = "\(displayName(seats[turn], in: state)) goes first"
            state.lastActor = seats[turn]
        } else {
            // Not enough players to play (the lobby normally prevents this): end at once.
            state.winner = seats.first
            state.endReason = seats.isEmpty ? .everyoneLeft : .lastPlayerStanding
            state.isFinished = true
            state.lastEvent = "Not enough players"
        }
        return state
    }

    /// Takes the starting discard off the top of `pile`. An 8 goes back into the pile at a random position
    /// (never the top) and the next card is flipped instead.
    static func flipStarter(_ pile: inout [Card], rng: inout GameRNG) -> Card {
        for _ in 0..<200 {
            guard !pile.isEmpty else { break }
            let card = pile.removeFirst()
            if card.rank != .eight { return card }
            let position = pile.isEmpty ? 0 : rng.int(in: 1...pile.count)
            pile.insert(card, at: position)
        }
        // Practically unreachable: take the first non-8 (or any card) directly.
        if let i = pile.firstIndex(where: { $0.rank != .eight }) { return pile.remove(at: i) }
        return pile.isEmpty ? Card(.two, .clubs) : pile.removeFirst()
    }

    // MARK: - Reducer

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.play(card, declaredSuit), from: player):
            try validatePlay(state, card: card, declaredSuit: declaredSuit, player: player)
            return applyPlay(&state, card: card, declaredSuit: declaredSuit, player: player)

        case let .action(.draw, from: player):
            try validateTurn(state, player)
            guard !state.hasDrawnThisTurn else { throw GameError("You already drew a card this turn") }
            guard canDraw(state) else { throw GameError("There are no cards left to draw. Tap Pass instead.") }
            return applyDraw(&state, player: player)

        case let .action(.pass, from: player):
            try validateTurn(state, player)
            guard canPass(state, player) else {
                if canDraw(state) { throw GameError("Draw a card first. You can pass after drawing.") }
                throw GameError("There's nothing left to draw, so play one of your glowing cards.")
            }
            state.missedDraw = nil
            state.moveNumber += 1
            state.lastActor = player
            state.lastEvent = "\(displayName(player, in: state)) passed"
            return advanceTurn(&state)

        case .tick:
            // The celebration pause after the winning card is over: show the standings.
            if state.winner != nil, !state.isFinished { state.isFinished = true }
            return []

        case let .playerLeft(player):
            return applyPlayerLeft(&state, player: player)
        }
    }

    // MARK: - Views

    public static func publicView(_ state: State) -> PublicView {
        PublicView(seats: state.seats,
                   cardCounts: state.seats.map { state.hands[$0]?.count ?? 0 },
                   currentPlayer: currentPlayer(state),
                   topCard: state.discardPile.last,
                   currentSuit: state.discardPile.isEmpty ? nil : state.currentSuit,
                   drawPileCount: state.drawPile.count,
                   discardCount: state.discardPile.count,
                   currentPlayerHasDrawn: currentPlayer(state) != nil && state.hasDrawnThisTurn,
                   lastEvent: state.lastEvent,
                   lastActor: state.lastActor,
                   moveNumber: state.moveNumber,
                   winner: state.winner,
                   isOver: isOver(state))
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let hand = state.hands[player] else { return .empty }
        let sorted = hand.sortedBySuit
        let myTurn = currentPlayer(state) == player
        let playableNow = Set(playableCards(for: player, in: state))
        let missed = state.lastActor == player && !isOver(state) ? state.missedDraw : nil
        return PrivateView(hand: sorted,
                           playable: sorted.filter { playableNow.contains($0) },
                           hasDrawnThisTurn: myTurn && state.hasDrawnThisTurn,
                           drawnCard: myTurn ? state.drawnCard : nil,
                           missedDraw: missed,
                           canDraw: myTurn && !state.hasDrawnThisTurn && canDraw(state),
                           canPass: canPass(state, player))
    }

    public static func result(_ state: State) -> GameResult? {
        guard state.isFinished else { return nil }
        return makeResult(state)
    }
}
