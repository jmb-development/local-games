import XCTest
import GameCore
import Cards
@testable import Cheat

final class CheatTextTests: XCTestCase {
    let ava = PlayerID("p1"), ben = PlayerID("p2"), cleo = PlayerID("p3")
    var names: [PlayerID: String] { [ava: "Ava", ben: "Ben", cleo: "Cleo"] }

    func testClaimsAndCounts() {
        XCTAssertEqual(CheatText.cards(1), "1 card")
        XCTAssertEqual(CheatText.cards(12), "12 cards")
        XCTAssertEqual(CheatText.claim(count: 3, rank: .seven), "3 cards as Sevens")
        XCTAssertEqual(CheatText.claim(count: 2, rank: .six), "2 cards as Sixes")
        XCTAssertEqual(CheatText.claim(count: 1, rank: .ace), "1 card as an Ace")
        XCTAssertEqual(CheatText.claim(count: 1, rank: .eight), "1 card as an Eight")
        XCTAssertEqual(CheatText.claim(count: 1, rank: .queen), "1 card as a Queen")
    }

    func testLastPlayBubble() {
        let play = Cheat.LastPlay(player: ben, count: 3, rank: .seven, wasCalled: false, number: 4)
        XCTAssertEqual(CheatText.lastPlay(play, me: ava, names: names), "Ben played 3 cards as Sevens")
        XCTAssertEqual(CheatText.lastPlay(play, me: ben, names: names), "You played 3 cards as Sevens")
        XCTAssertEqual(CheatText.lastPlay(play, me: ava, names: [:]), "Someone played 3 cards as Sevens",
                       "never a raw ID")
    }

    func testPlayButton() {
        XCTAssertEqual(CheatText.playButton(selected: 0, rank: .seven), "Pick cards to play as Sevens")
        XCTAssertEqual(CheatText.playButton(selected: 1, rank: .seven), "Play 1 as a Seven")
        XCTAssertEqual(CheatText.playButton(selected: 1, rank: .ace), "Play 1 as an Ace")
        XCTAssertEqual(CheatText.playButton(selected: 4, rank: .king), "Play 4 as Kings")
        XCTAssertEqual(CheatText.playButton(selected: 5, rank: .king), "Too many — pick up to 4")
        XCTAssertEqual(CheatText.playButton(selected: 0, rank: .king, isMyPlay: false), "Wait for your turn")
        XCTAssertEqual(CheatText.playButton(selected: 2, rank: .king, isMyPlay: false), "Play 2 on your turn")
        XCTAssertFalse(CheatText.canPlay(selected: 0, isMyPlay: true))
        XCTAssertTrue(CheatText.canPlay(selected: 1, isMyPlay: true))
        XCTAssertTrue(CheatText.canPlay(selected: 4, isMyPlay: true))
        XCTAssertFalse(CheatText.canPlay(selected: 5, isMyPlay: true))
        XCTAssertFalse(CheatText.canPlay(selected: 2, isMyPlay: false))
    }

    func testBanner() {
        var view = Cheat.PublicView(seats: [], currentRank: .seven, currentPlayer: ben, phase: .playing, pileCount: 0,
                                    lastPlay: nil, lastOutcome: nil, winner: nil, passed: [])
        XCTAssertEqual(CheatText.banner(view: view, me: ben, names: names), "Your turn: play Sevens")
        XCTAssertEqual(CheatText.banner(view: view, me: ava, names: names), "Ben is picking cards…")
        view.phase = .challengeWindow(seconds: 6)
        view.lastPlay = Cheat.LastPlay(player: ben, count: 2, rank: .seven, wasCalled: false, number: 1)
        XCTAssertEqual(CheatText.banner(view: view, me: ava, names: names), "Do you believe Ben?")
        XCTAssertEqual(CheatText.banner(view: view, me: ben, names: names), "Fingers crossed…")
        view.phase = .showdown(revealed: Card.list("7S 2C")!, liar: ben, caller: ava, takesPile: ben, pileSize: 5)
        XCTAssertEqual(CheatText.banner(view: view, me: cleo, names: names), "Ben was bluffing")
        XCTAssertEqual(CheatText.banner(view: view, me: ben, names: names), "You got caught")
        view.phase = .showdown(revealed: Card.list("7S 7C")!, liar: nil, caller: ava, takesPile: ava, pileSize: 5)
        XCTAssertEqual(CheatText.banner(view: view, me: cleo, names: names), "Ben told the truth")
        view.phase = .finished
        view.winner = cleo
        XCTAssertEqual(CheatText.banner(view: view, me: cleo, names: names), "You win")
        XCTAssertEqual(CheatText.banner(view: view, me: ava, names: names), "Cleo wins")
    }

    func testVerdict() {
        let caught = Cheat.Showdown(revealed: Card.list("2C")!, liar: ben, caller: ava, takesPile: ben, pileSize: 7)
        XCTAssertEqual(CheatText.verdictTitle(caught), "Bluff")
        XCTAssertEqual(CheatText.verdictDetail(caught, player: ben, me: cleo, names: names),
                       "Ava caught Ben. Ben takes the pile (7 cards).")
        XCTAssertEqual(CheatText.verdictDetail(caught, player: ben, me: ava, names: names),
                       "You caught Ben. Ben takes the pile (7 cards).")
        XCTAssertEqual(CheatText.verdictDetail(caught, player: ben, me: ben, names: names),
                       "Ava caught you. You take the pile (7 cards).")
        let honest = Cheat.Showdown(revealed: Card.list("7C")!, liar: nil, caller: ava, takesPile: ava, pileSize: 1)
        XCTAssertEqual(CheatText.verdictTitle(honest), "Truth")
        XCTAssertEqual(CheatText.verdictDetail(honest, player: ben, me: cleo, names: names),
                       "Ben was honest, so Ava takes the pile (1 card).")
        XCTAssertEqual(CheatText.verdictDetail(honest, player: ben, me: ava, names: names),
                       "Ben was honest, so you take the pile (1 card).")
        XCTAssertEqual(CheatText.verdictDetail(honest, player: ben, me: ben, names: names),
                       "You were honest, so Ava takes the pile (1 card).")
    }

    func testHandTitleInEverySituation() {
        let seats = [Cheat.Seat(id: ava, cards: 5), Cheat.Seat(id: ben, cards: 6), Cheat.Seat(id: cleo, cards: 7)]
        var view = Cheat.PublicView(seats: seats, currentRank: .seven, currentPlayer: ava, phase: .playing,
                                    pileCount: 0, lastPlay: nil, lastOutcome: nil, winner: nil, passed: [])
        let hand = Card.list("7S 7H 7C 2C")!
        // My turn.
        XCTAssertEqual(CheatText.handTitle(hand: hand, view: view, me: ava, isMyPlay: true, canCall: false),
                       "You have 3 Sevens")
        // Up next (Ben plays after Ava) and not up next.
        XCTAssertEqual(CheatText.handTitle(hand: hand, view: view, me: ben, isMyPlay: false, canCall: false),
                       "You're next: get your Eights ready")
        XCTAssertEqual(CheatText.handTitle(hand: hand, view: view, me: cleo, isMyPlay: false, canCall: false),
                       "Your hand · 4 cards")
        // Judging Ava's claim of two Sevens while holding three: impossible.
        view.phase = .challengeWindow(seconds: 6)
        view.lastPlay = Cheat.LastPlay(player: ava, count: 2, rank: .seven, wasCalled: false, number: 1)
        XCTAssertEqual(CheatText.handTitle(hand: hand, view: view, me: cleo, isMyPlay: false, canCall: true),
                       "You hold 3 Sevens, so that claim can't be true")
        XCTAssertEqual(CheatText.handTitle(hand: Card.list("7S 2C")!, view: view, me: cleo, isMyPlay: false,
                                           canCall: true), "You hold 1 Seven")
        XCTAssertEqual(CheatText.handTitle(hand: Card.list("2C")!, view: view, me: cleo, isMyPlay: false,
                                           canCall: true), "You hold no Sevens")
        // The player being judged.
        XCTAssertEqual(CheatText.handTitle(hand: hand, view: view, me: ava, isMyPlay: false, canCall: false),
                       "Your hand · 4 cards")
        // Over.
        view.phase = .finished
        XCTAssertEqual(CheatText.handTitle(hand: hand, view: view, me: ben, isMyPlay: false, canCall: false),
                       "Your hand · 4 cards")
    }

    func testBelieversAndBadges() {
        let seats = [Cheat.Seat(id: ava, cards: 5), Cheat.Seat(id: ben, cards: 6), Cheat.Seat(id: cleo, cards: 7)]
        let play = Cheat.LastPlay(player: ava, count: 2, rank: .seven, wasCalled: false, number: 1)
        var view = Cheat.PublicView(seats: seats, currentRank: .seven, currentPlayer: ava,
                                    phase: .challengeWindow(seconds: 6), pileCount: 2, lastPlay: play,
                                    lastOutcome: nil, winner: nil, passed: [])
        XCTAssertNil(CheatText.believers(view: view))
        view.passed = [cleo]
        XCTAssertEqual(CheatText.believers(view: view), "1 of 2 believe you")
        view.phase = .playing
        XCTAssertNil(CheatText.believers(view: view))
        XCTAssertEqual(CheatText.believed(play, me: ben, names: names), "You believe Ava — you can still call Cheat")
        XCTAssertEqual(CheatText.badge(cards: 7), "7 cards")
        XCTAssertEqual(CheatText.badge(cards: 7, believes: true), "7 · believes")
        XCTAssertEqual(CheatText.playInstruction(hand: Card.list("4S 4H 9C")!, rank: .four),
                       "You have 2 Fours — play them, or bluff with others")
        XCTAssertEqual(CheatText.playInstruction(hand: Card.list("4S 9C")!, rank: .four),
                       "You have 1 Four — play it, or bluff with others")
        XCTAssertEqual(CheatText.playInstruction(hand: Card.list("9C")!, rank: .four), "Pick 1–4 cards, then tap Play")
        XCTAssertEqual(CheatText.nextSeat(after: cleo, in: seats), ava)
        XCTAssertNil(CheatText.nextSeat(after: PlayerID("gone"), in: seats))
        XCTAssertNil(CheatText.nextSeat(after: nil, in: seats))
    }

    func testHandTitle() {
        let hand = Card.list("7S 7H 2C")!
        XCTAssertEqual(CheatText.handTitle(hand: hand, rank: .seven, isMyPlay: true), "You have 2 Sevens")
        XCTAssertEqual(CheatText.handTitle(hand: hand, rank: .two, isMyPlay: true), "You have 1 Two")
        XCTAssertEqual(CheatText.handTitle(hand: hand, rank: .king, isMyPlay: true), "No Kings. Time to bluff.")
        XCTAssertEqual(CheatText.handTitle(hand: hand, rank: .king, isMyPlay: false), "Your hand · 3 cards")
    }

    func testHandHintSaysWhatToDoOrNothing() {
        let seats = [Cheat.Seat(id: ava, cards: 5), Cheat.Seat(id: ben, cards: 6), Cheat.Seat(id: cleo, cards: 7)]
        var view = Cheat.PublicView(seats: seats, currentRank: .seven, currentPlayer: ava, phase: .playing,
                                    pileCount: 0, lastPlay: nil, lastOutcome: nil, winner: nil, passed: [])
        let hand = Card.list("7S 7H 2C")!
        // My turn: the play instruction.
        XCTAssertEqual(CheatText.handHint(hand: hand, view: view, me: ava, isMyPlay: true, canCall: false),
                       "You have 2 Sevens — play them, or bluff with others")
        // Up next.
        XCTAssertEqual(CheatText.handHint(hand: hand, view: view, me: ben, isMyPlay: false, canCall: false),
                       "You're next: get your Eights ready")
        // Nothing to add to the card count.
        XCTAssertNil(CheatText.handHint(hand: hand, view: view, me: cleo, isMyPlay: false, canCall: false))
        // Judging a claim.
        view.phase = .challengeWindow(seconds: 6)
        view.lastPlay = Cheat.LastPlay(player: ava, count: 3, rank: .seven, wasCalled: false, number: 1)
        XCTAssertEqual(CheatText.handHint(hand: hand, view: view, me: cleo, isMyPlay: false, canCall: true),
                       "You hold 2 Sevens, so that claim can't be true")
        // Over.
        view.phase = .finished
        XCTAssertNil(CheatText.handHint(hand: hand, view: view, me: ben, isMyPlay: false, canCall: false))
    }
}
