import XCTest
import GameCore
import Cards
@testable import CrazyEights

final class CrazyEightsPresentationTests: XCTestCase {
    private typealias P = CrazyEightsPresentation
    private let players = [PlayerInfo].sample(3)
    private func name(_ id: PlayerID) -> String { players.first { $0.id == id }?.name ?? "?" }

    func testBadges() throws {
        var s = craftedState(hands: ["2H", "4D 5D", "6S 7S 8S"], top: "9H", drawPile: "KH")
        _ = try C8.reduce(&s, .playerLeft(s.seats[2]))
        let badges = P.badges(for: C8.publicView(s), players: players)
        XCTAssertEqual(badges[PlayerID("p1")], "1 card")
        XCTAssertEqual(badges[PlayerID("p2")], "2 cards")
        XCTAssertEqual(badges[PlayerID("p3")], "Left")

        try act(&s, .play(card("2H"), declaredSuit: nil), as: s.seats[0])
        XCTAssertEqual(P.badges(for: C8.publicView(s), players: players)[PlayerID("p1")], "Winner!")
    }

    func testBannerAndHints() throws {
        var s = craftedState(hands: ["2C 3C", "4H 8D", "6S"], top: "9H", drawPile: "KH 7S")
        let ava = s.seats[0], ben = s.seats[1]
        var view = C8.publicView(s)
        XCTAssertEqual(P.banner(view: view, me: ava, name: name), "Your turn!")
        XCTAssertEqual(P.banner(view: view, me: ben, name: name), "Ava's turn")
        XCTAssertEqual(P.hint(view: view, mine: C8.privateView(s, for: ava), me: ava, name: name),
                       "No match. Tap the draw pile.")
        XCTAssertNil(P.hint(view: view, mine: C8.privateView(s, for: ben), me: ben, name: name))
        XCTAssertEqual(P.matchText(view: view), "Match ♥ or 9, or play an 8")

        try act(&s, .draw, as: ava)
        view = C8.publicView(s)
        XCTAssertEqual(P.hint(view: view, mine: C8.privateView(s, for: ava), me: ava, name: name),
                       "You drew K♥. Play it, or pass.")
        XCTAssertEqual(P.hint(view: view, mine: C8.privateView(s, for: ben), me: ben, name: name),
                       "Ava drew a card and is deciding…")

        try act(&s, .pass, as: ava)
        view = C8.publicView(s)
        XCTAssertEqual(P.hint(view: view, mine: C8.privateView(s, for: ben), me: ben, name: name),
                       "Tap one of your 2 glowing cards to play it")

        try act(&s, .play(card("8D"), declaredSuit: .spades), as: ben)
        view = C8.publicView(s)
        XCTAssertEqual(P.matchText(view: view), "Match ♠ Spades, or play an 8")
        let cleo = s.seats[2]
        XCTAssertEqual(P.hint(view: view, mine: C8.privateView(s, for: cleo), me: cleo, name: name),
                       "Tap your glowing card to play it")

        try act(&s, .play(card("6S"), declaredSuit: nil), as: cleo)
        view = C8.publicView(s)
        XCTAssertEqual(P.banner(view: view, me: cleo, name: name), "You win! 🎉")
        XCTAssertEqual(P.banner(view: view, me: ava, name: name), "Cleo wins! 🎉")
        XCTAssertNil(P.hint(view: view, mine: C8.privateView(s, for: ava), me: ava, name: name))
        XCTAssertNil(P.matchText(view: view))
    }

    func testPassHintWhenNothingToDraw() {
        let s = craftedState(hands: ["2C 3C", "4D"], top: "9H", drawPile: "")
        let ava = s.seats[0]
        XCTAssertEqual(P.hint(view: C8.publicView(s), mine: C8.privateView(s, for: ava), me: ava, name: name),
                       "No match and nothing left to draw. Tap Pass.")
    }

    func testTapOutcome() {
        let s = craftedState(hands: ["2H 8C 3C", "4D"], top: "9H", drawPile: "KH")
        let ava = s.seats[0], ben = s.seats[1]
        let view = C8.publicView(s)
        let mine = C8.privateView(s, for: ava)
        XCTAssertEqual(P.tapOutcome(for: card("2H"), view: view, mine: mine, me: ava), .play(declaredSuit: nil))
        XCTAssertEqual(P.tapOutcome(for: card("8C"), view: view, mine: mine, me: ava), .chooseSuit)
        XCTAssertEqual(P.tapOutcome(for: card("3C"), view: view, mine: mine, me: ava), .ignore)
        XCTAssertEqual(P.tapOutcome(for: card("4D"), view: view, mine: C8.privateView(s, for: ben), me: ben), .ignore)
    }

    func testLastCardEightSkipsTheSuitPicker() throws {
        // Winning with an 8: the suit no longer matters, so tapping it plays it at once (naming its own suit).
        var s = craftedState(hands: ["8C", "4D 5D"], top: "9H", drawPile: "KH")
        let ava = s.seats[0]
        let outcome = P.tapOutcome(for: card("8C"), view: C8.publicView(s), mine: C8.privateView(s, for: ava), me: ava)
        XCTAssertEqual(outcome, .play(declaredSuit: .clubs))
        guard case let .play(suit) = outcome else { return XCTFail() }
        try act(&s, .play(card("8C"), declaredSuit: suit), as: ava)
        XCTAssertEqual(C8.publicView(s).winner, ava)
        XCTAssertEqual(C8.publicView(s).lastEvent, "Ava played 8♣ and has no cards left!")
        XCTAssertFalse(C8.publicView(s).suitWasChanged, "no suit badge on the winning card")
    }

    func testMissedDrawHintTellsOnlyTheDrawerWhichCardItWas() throws {
        var s = craftedState(hands: ["2C 3C", "4H 5D", "6S"], top: "9H", drawPile: "7S KH")
        let ava = s.seats[0], ben = s.seats[1], cleo = s.seats[2]
        try act(&s, .draw, as: ava)                                        // 7♠: no match, turn over
        let view = C8.publicView(s)
        XCTAssertEqual(C8.privateView(s, for: ava).missedDraw, card("7S"))
        XCTAssertEqual(P.hint(view: view, mine: C8.privateView(s, for: ava), me: ava, name: name),
                       "You drew 7♠. No match, so your turn is over.")
        XCTAssertNil(C8.privateView(s, for: ben).missedDraw)
        XCTAssertNil(C8.privateView(s, for: cleo).missedDraw)
        XCTAssertNil(P.hint(view: view, mine: C8.privateView(s, for: cleo), me: cleo, name: name))
        XCTAssertFalse(String(decoding: try GameCoding.encode(view), as: UTF8.self).contains("7S"))
        // The next move clears it.
        try act(&s, .play(card("4H"), declaredSuit: nil), as: ben)
        XCTAssertNil(C8.privateView(s, for: ava).missedDraw)
        XCTAssertNil(s.missedDraw)
    }

    func testSuitSuggestion() {
        let hand = cards("8C 2H 3H 4S 8D")
        let counts = P.suitCounts(in: hand, excluding: card("8C"))
        XCTAssertEqual(counts[.hearts], 2)
        XCTAssertEqual(counts[.spades], 1)
        XCTAssertEqual(counts[.clubs], 0)
        XCTAssertEqual(counts[.diamonds], 0, "other eights don't count: they're wild anyway")
        XCTAssertEqual(P.suggestedSuit(in: hand, excluding: card("8C")), .hearts)
        XCTAssertNil(P.suggestedSuit(in: cards("8C"), excluding: card("8C")))
        XCTAssertEqual(P.cardCountText(1), "1 card")
        XCTAssertEqual(P.cardCountText(0), "0 cards")
    }

    func testListJoin() {
        XCTAssertEqual(ListFormatterLite.join([]), "")
        XCTAssertEqual(ListFormatterLite.join(["Ava"]), "Ava")
        XCTAssertEqual(ListFormatterLite.join(["Ava", "Ben", "Cleo"]), "Ava, Ben and Cleo")
    }
}
