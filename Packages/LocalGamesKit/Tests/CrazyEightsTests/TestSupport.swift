import XCTest
import GameCore
import Cards
@testable import CrazyEights

typealias C8 = CrazyEights

/// Parses a card list, failing loudly on typos.
func cards(_ s: String, file: StaticString = #filePath, line: UInt = #line) -> [Card] {
    guard let list = Card.list(s) else {
        XCTFail("Bad card list \(s)", file: file, line: line)
        return []
    }
    return list
}

func card(_ s: String) -> Card { Card(s)! }

/// A hand-built state: `hands[i]` belongs to seat i (p1, p2, …), `under` sits beneath `top` on the discard pile.
func craftedState(hands: [String], top: String, suit: Suit? = nil, drawPile: String = "", under: String = "",
                  turn: Int = 0, seed: UInt64 = 1) -> C8.State {
    var s = C8.initialState(players: .sample(hands.count), seed: seed)
    for (i, id) in s.seats.enumerated() { s.hands[id] = cards(hands[i]) }
    let topCard = card(top)
    s.discardPile = cards(under) + [topCard]
    s.currentSuit = suit ?? topCard.suit
    s.drawPile = Deck(cards: cards(drawPile))
    s.turn = turn
    s.lastEvent = ""
    return s
}

@discardableResult
func act(_ state: inout C8.State, _ action: C8.Action, as player: PlayerID) throws -> [GameEffect] {
    try C8.reduce(&state, .action(action, from: player))
}

/// Every card is somewhere exactly once: hands + draw pile + discard pile == the 52-card deck.
func assertConserved(_ state: C8.State, file: StaticString = #filePath, line: UInt = #line) {
    var all: [Card] = state.drawPile.cards + state.discardPile
    for id in state.seats { all += state.hands[id] ?? [] }
    XCTAssertEqual(all.count, 52, "card count", file: file, line: line)
    XCTAssertEqual(Set(all), Set(Card.all), "every card exactly once", file: file, line: line)
}

/// Simple bot: play a non-8 if possible, else an 8 (naming its best suit), else draw, else pass.
/// Returns false once the game has a result.
@discardableResult
func botStep(_ sim: inout GameSimulator<C8>) throws -> Bool {
    if sim.isOver { return false }
    let view = sim.publicView()
    if view.winner != nil || view.isOver {
        try sim.fireScheduledTick()
        return !sim.isOver
    }
    guard let current = view.currentPlayer else {
        XCTFail("No current player in a running game")
        return false
    }
    let mine = sim.privateView(for: current)
    if let pick = mine.playable.first(where: { $0.rank != .eight }) ?? mine.playable.first {
        let suit: Suit? = pick.rank == .eight
            ? (CrazyEightsPresentation.suggestedSuit(in: mine.hand, excluding: pick) ?? .hearts) : nil
        try sim.send(.play(pick, declaredSuit: suit), as: current)
    } else if mine.canDraw {
        try sim.send(.draw, as: current)
    } else {
        XCTAssertTrue(mine.canPass, "A player with no move must be able to pass")
        try sim.send(.pass, as: current)
    }
    return true
}

/// Every card in a (possibly hand-built, partial) state, sorted: compare before/after a move to prove nothing
/// was created or lost.
func allCards(_ state: C8.State) -> [Card] {
    var all: [Card] = state.drawPile.cards + state.discardPile
    for id in state.seats { all += state.hands[id] ?? [] }
    return all.sorted()
}
