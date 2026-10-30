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
                                    lastPlay: nil, lastOutcome: nil, winner: nil)
        XCTAssertEqual(CheatText.banner(view: view, me: ben, names: names), "Your turn! Play Sevens")
        XCTAssertEqual(CheatText.banner(view: view, me: ava, names: names), "Ben is picking cards…")
        view.phase = .challengeWindow(seconds: 6)
        view.lastPlay = Cheat.LastPlay(player: ben, count: 2, rank: .seven, wasCalled: false, number: 1)
        XCTAssertEqual(CheatText.banner(view: view, me: ava, names: names), "Do you believe Ben? 🤔")
        XCTAssertEqual(CheatText.banner(view: view, me: ben, names: names), "Fingers crossed… 🤞")
        view.phase = .showdown(revealed: Card.list("7S 2C")!, liar: ben, caller: ava, takesPile: ben, pileSize: 5)
        XCTAssertEqual(CheatText.banner(view: view, me: cleo, names: names), "Ben was bluffing! 😱")
        XCTAssertEqual(CheatText.banner(view: view, me: ben, names: names), "You got caught! 😱")
        view.phase = .showdown(revealed: Card.list("7S 7C")!, liar: nil, caller: ava, takesPile: ava, pileSize: 5)
        XCTAssertEqual(CheatText.banner(view: view, me: cleo, names: names), "Ben told the truth! 😇")
        view.phase = .finished
        view.winner = cleo
        XCTAssertEqual(CheatText.banner(view: view, me: cleo, names: names), "You win! 🎉")
        XCTAssertEqual(CheatText.banner(view: view, me: ava, names: names), "Cleo wins!")
    }

    func testVerdict() {
        let caught = Cheat.Showdown(revealed: Card.list("2C")!, liar: ben, caller: ava, takesPile: ben, pileSize: 7)
        XCTAssertEqual(CheatText.verdictTitle(caught), "BLUFF!")
        XCTAssertEqual(CheatText.verdictDetail(caught, player: ben, me: cleo, names: names),
                       "Ava caught Ben! Ben takes the pile (7 cards).")
        XCTAssertEqual(CheatText.verdictDetail(caught, player: ben, me: ava, names: names),
                       "You caught Ben! Ben takes the pile (7 cards).")
        XCTAssertEqual(CheatText.verdictDetail(caught, player: ben, me: ben, names: names),
                       "Ava caught you! You take the pile (7 cards).")
        let honest = Cheat.Showdown(revealed: Card.list("7C")!, liar: nil, caller: ava, takesPile: ava, pileSize: 1)
        XCTAssertEqual(CheatText.verdictTitle(honest), "TRUTH!")
        XCTAssertEqual(CheatText.verdictDetail(honest, player: ben, me: cleo, names: names),
                       "Ben was honest, so Ava takes the pile (1 card).")
        XCTAssertEqual(CheatText.verdictDetail(honest, player: ben, me: ava, names: names),
                       "Ben was honest, so you take the pile (1 card).")
        XCTAssertEqual(CheatText.verdictDetail(honest, player: ben, me: ben, names: names),
                       "You were honest, so Ava takes the pile (1 card).")
    }

    func testHandTitle() {
        let hand = Card.list("7S 7H 2C")!
        XCTAssertEqual(CheatText.handTitle(hand: hand, rank: .seven, isMyPlay: true), "You have 2 Sevens")
        XCTAssertEqual(CheatText.handTitle(hand: hand, rank: .two, isMyPlay: true), "You have 1 Two")
        XCTAssertEqual(CheatText.handTitle(hand: hand, rank: .king, isMyPlay: true), "No Kings… time to bluff! 🤫")
        XCTAssertEqual(CheatText.handTitle(hand: hand, rank: .king, isMyPlay: false), "Your hand · 3 cards")
    }
}
