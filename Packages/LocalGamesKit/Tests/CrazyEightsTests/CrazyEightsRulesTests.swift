import XCTest
import GameCore
import Cards
@testable import CrazyEights

final class CrazyEightsRulesTests: XCTestCase {

    // MARK: Info and setup

    func testInfo() {
        let info = C8.info
        XCTAssertEqual(info.id, "crazy-eights")
        XCTAssertEqual(info.minPlayers, 2)
        XCTAssertEqual(info.maxPlayers, 6)
        XCTAssertEqual(info.minimumAge, 6)
        XCTAssertEqual(info.estimatedMinutes, 10)
        XCTAssertEqual(info.categories, [.cards, .kids])
        XCTAssertNil(info.tickRate)
        XCTAssertFalse(info.sendsViewsUnreliably)
        XCTAssertGreaterThanOrEqual(info.rules.components(separatedBy: "\n\n").count, 4)
    }

    func testDealSizesByPlayerCount() {
        for n in 2...6 {
            let sim = GameSimulator<C8>(playerCount: n, seed: UInt64(n))
            let view = sim.publicView()
            let each = n == 2 ? 7 : 5
            XCTAssertEqual(view.cardCounts, Array(repeating: each, count: n), "\(n) players")
            XCTAssertEqual(view.discardCount, 1)
            XCTAssertEqual(view.drawPileCount, 52 - n * each - 1)
            XCTAssertEqual(view.seats, sim.ids, "seats follow lobby order")
            XCTAssertNotNil(view.currentPlayer)
            XCTAssertEqual(sim.privateView(for: sim[0]).hand.count, each)
            assertConserved(sim.state)
            XCTAssertNil(sim.result)
        }
        XCTAssertEqual(C8.handSize(playerCount: 2), 7)
        XCTAssertEqual(C8.handSize(playerCount: 3), 5)
        XCTAssertEqual(C8.handSize(playerCount: 6), 5)
        XCTAssertLessThanOrEqual(C8.handSize(playerCount: 10) * 10, 40, "huge tables still leave a draw pile")
    }

    func testStartingDiscardIsNeverAnEight() {
        var starters = Set<Card>()
        for n in [2, 3, 6] {
            for seed in UInt64(0)..<300 {
                let view = GameSimulator<C8>(playerCount: n, seed: seed).publicView()
                guard let top = view.topCard else { return XCTFail("no starting card") }
                XCTAssertNotEqual(top.rank, .eight, "seed \(seed)")
                XCTAssertEqual(view.currentSuit, top.suit)
                XCTAssertFalse(view.suitWasChanged)
                starters.insert(top)
            }
        }
        XCTAssertGreaterThan(starters.count, 30, "starting cards vary with the seed")
    }

    func testFlipStarterPutsEightsBackInThePile() {
        var rng = GameRNG(seed: 9)
        var pile = cards("8S 8H 8D 3C 4C 5C 6C 7C 9C 10C")
        let starter = C8.flipStarter(&pile, rng: &rng)
        XCTAssertNotEqual(starter.rank, .eight)
        XCTAssertEqual(pile.count, 9)
        XCTAssertTrue(pile.contains(allOf: cards("8S 8H 8D")), "eights went back into the pile")
        XCTAssertFalse(pile.contains(starter))

        // Only eights left: still returns a card instead of looping forever.
        var eights = cards("8S 8H")
        _ = C8.flipStarter(&eights, rng: &rng)
        XCTAssertEqual(eights.count, 1)
    }

    func testFirstPlayerIsChosenBySeedAndVaries() {
        var firsts = Set<PlayerID>()
        for seed in UInt64(0)..<40 {
            let sim = GameSimulator<C8>(playerCount: 4, seed: seed)
            firsts.insert(sim.publicView().currentPlayer!)
            XCTAssertEqual(sim.publicView().lastEvent.hasSuffix("goes first"), true)
        }
        XCTAssertGreaterThan(firsts.count, 1)
    }

    // MARK: Matching

    func testSuitMatchingAndRankMatching() throws {
        // Top 9♥: 2♥ matches by suit, 9♣ by rank, K♣ matches nothing.
        var s = craftedState(hands: ["2H 9C KC QS", "3D 4D 5D 6D"], top: "9H", drawPile: "2C 3C")
        let ava = s.seats[0], ben = s.seats[1]
        XCTAssertEqual(C8.privateView(s, for: ava).playable.sorted(), cards("2H 9C").sorted())

        XCTAssertThrowsError(try act(&s, .play(card("KC"), declaredSuit: nil), as: ava)) { error in
            XCTAssertTrue((error as? GameError)?.message.contains("doesn't match") == true)
        }
        try act(&s, .play(card("2H"), declaredSuit: nil), as: ava)          // suit match
        XCTAssertEqual(C8.publicView(s).topCard, card("2H"))
        XCTAssertEqual(C8.publicView(s).lastEvent, "Ava played 2♥")
        XCTAssertEqual(C8.publicView(s).currentPlayer, ben)

        var r = craftedState(hands: ["2H 9C KC QS", "3D 4D 5D 6D"], top: "9H", drawPile: "2C 3C")
        try act(&r, .play(card("9C"), declaredSuit: nil), as: ava)          // rank match
        XCTAssertEqual(r.currentSuit, .clubs, "the suit follows the card played")
        XCTAssertEqual(C8.publicView(r).topCard, card("9C"))
    }

    func testIsPlayableHelper() {
        let top = card("7S")
        XCTAssertTrue(C8.isPlayable(card("2S"), on: top, currentSuit: .spades))
        XCTAssertTrue(C8.isPlayable(card("7D"), on: top, currentSuit: .spades))
        XCTAssertTrue(C8.isPlayable(card("8D"), on: top, currentSuit: .spades))
        XCTAssertFalse(C8.isPlayable(card("2D"), on: top, currentSuit: .spades))
        // After 8♠ with ♥ declared: hearts and eights only, not spades.
        XCTAssertTrue(C8.isPlayable(card("3H"), on: card("8S"), currentSuit: .hearts))
        XCTAssertFalse(C8.isPlayable(card("3S"), on: card("8S"), currentSuit: .hearts))
        XCTAssertTrue(C8.isPlayable(card("8C"), on: card("8S"), currentSuit: .hearts))
    }

    func testEightNeedsDeclaredSuitAndChangesTheSuit() throws {
        var s = craftedState(hands: ["8S 4C", "3H 3S KD"], top: "5C", drawPile: "2C 3C")
        let ava = s.seats[0], ben = s.seats[1]
        let before = s
        XCTAssertThrowsError(try act(&s, .play(card("8S"), declaredSuit: nil), as: ava)) { error in
            XCTAssertEqual((error as? GameError)?.message, "Pick a suit for your 8")
        }
        XCTAssertThrowsError(try act(&s, .play(card("4C"), declaredSuit: .hearts), as: ava)) { error in
            XCTAssertEqual((error as? GameError)?.message, "Only an 8 lets you pick a suit")
        }
        XCTAssertEqual(s, before, "rejected actions leave the state untouched")

        let effects = try act(&s, .play(card("8S"), declaredSuit: .hearts), as: ava)
        let view = C8.publicView(s)
        XCTAssertEqual(view.topCard, card("8S"))
        XCTAssertEqual(view.currentSuit, .hearts)
        XCTAssertTrue(view.suitWasChanged)
        XCTAssertEqual(view.lastEvent, "Ava played 8♠ and chose ♥")
        XCTAssertTrue(effects.contains(.announce("Ava has one card left!")))
        XCTAssertTrue(effects.contains(.haptic(.light, players: [ben])))

        // Ben must now follow hearts: 3♥ yes, 3♠ (the 8's own suit) no.
        XCTAssertEqual(C8.privateView(s, for: ben).playable, cards("3H"))
        XCTAssertThrowsError(try act(&s, .play(card("3S"), declaredSuit: nil), as: ben))
        try act(&s, .play(card("3H"), declaredSuit: nil), as: ben)
        XCTAssertEqual(s.currentSuit, .hearts)
    }

    func testEightCanBePlayedOnAnything() throws {
        var s = craftedState(hands: ["8D 2C", "3H"], top: "KS", drawPile: "4C")
        try act(&s, .play(card("8D"), declaredSuit: .diamonds), as: s.seats[0])
        XCTAssertEqual(s.currentSuit, .diamonds)
        XCTAssertFalse(C8.publicView(s).suitWasChanged, "declaring the 8's own suit does not change it")
    }

    // MARK: Drawing and passing

    func testDrawThenPlayTheDrawnCard() throws {
        var s = craftedState(hands: ["2C 3C", "4D 5D"], top: "9H", drawPile: "KH 7S")
        let ava = s.seats[0], ben = s.seats[1]
        let before = allCards(s)
        XCTAssertTrue(C8.privateView(s, for: ava).playable.isEmpty)
        XCTAssertTrue(C8.privateView(s, for: ava).canDraw)
        XCTAssertFalse(C8.privateView(s, for: ava).canPass)

        let effects = try act(&s, .draw, as: ava)
        XCTAssertTrue(effects.isEmpty, "still Ava's turn")
        let mine = C8.privateView(s, for: ava)
        XCTAssertEqual(mine.drawnCard, card("KH"))
        XCTAssertEqual(mine.playable, cards("KH"))
        XCTAssertTrue(mine.hasDrawnThisTurn)
        XCTAssertTrue(mine.canPass)
        XCTAssertFalse(mine.canDraw)
        XCTAssertEqual(C8.publicView(s).currentPlayer, ava)
        XCTAssertTrue(C8.publicView(s).currentPlayerHasDrawn)
        XCTAssertEqual(C8.publicView(s).lastEvent, "Ava drew a card")

        XCTAssertThrowsError(try act(&s, .draw, as: ava)) { error in
            XCTAssertEqual((error as? GameError)?.message, "You already drew a card this turn")
        }
        try act(&s, .play(card("KH"), declaredSuit: nil), as: ava)
        XCTAssertEqual(C8.publicView(s).currentPlayer, ben)
        XCTAssertFalse(C8.publicView(s).currentPlayerHasDrawn)
        XCTAssertFalse(C8.privateView(s, for: ben).hasDrawnThisTurn)
        XCTAssertEqual(allCards(s), before)
    }

    func testAfterDrawingOnlyTheDrawnCardMayBePlayed() throws {
        var s = craftedState(hands: ["2H 3C", "4D 5D"], top: "9H", drawPile: "KH 7S")
        let ava = s.seats[0]
        try act(&s, .draw, as: ava)                                       // draws K♥ (playable)
        XCTAssertEqual(C8.privateView(s, for: ava).playable, cards("KH"), "2♥ no longer counts")
        XCTAssertThrowsError(try act(&s, .play(card("2H"), declaredSuit: nil), as: ava)) { error in
            XCTAssertTrue((error as? GameError)?.message.contains("only play the card you drew") == true)
        }
    }

    func testDrawThenPassByChoice() throws {
        var s = craftedState(hands: ["2C 3C", "4D 5D"], top: "9H", drawPile: "KH 7S")
        let ava = s.seats[0], ben = s.seats[1]
        XCTAssertThrowsError(try act(&s, .pass, as: ava)) { error in
            XCTAssertEqual((error as? GameError)?.message, "Draw a card first. You can pass after drawing.")
        }
        try act(&s, .draw, as: ava)
        let effects = try act(&s, .pass, as: ava)
        XCTAssertEqual(effects, [.haptic(.light, players: [ben])])
        XCTAssertEqual(C8.publicView(s).currentPlayer, ben)
        XCTAssertEqual(C8.publicView(s).lastEvent, "Ava passed")
        XCTAssertEqual(s.hands[ava]?.count, 3, "the drawn card stays in the hand")
    }

    func testDrawUnplayableEndsTheTurnAutomatically() throws {
        var s = craftedState(hands: ["2C 3C", "4D 5D"], top: "9H", drawPile: "7S KH")
        let ava = s.seats[0], ben = s.seats[1]
        let before = allCards(s)
        let effects = try act(&s, .draw, as: ava)                          // 7♠ does not match 9♥
        XCTAssertEqual(effects, [.haptic(.light, players: [ben])])
        XCTAssertEqual(C8.publicView(s).currentPlayer, ben)
        XCTAssertEqual(C8.publicView(s).lastEvent, "Ava drew a card and passed")
        XCTAssertEqual(C8.privateView(s, for: ava).hand.count, 3)
        XCTAssertTrue(C8.privateView(s, for: ava).playable.isEmpty)
        XCTAssertFalse(C8.privateView(s, for: ben).hasDrawnThisTurn, "Ben starts fresh")
        XCTAssertTrue(C8.privateView(s, for: ben).canDraw)
        XCTAssertEqual(allCards(s), before)
    }

    func testReshuffleWhenDrawPileIsEmpty() throws {
        var s = craftedState(hands: ["2C 3C", "4D 5D"], top: "9H", drawPile: "", under: "JS QS KS AS")
        let ava = s.seats[0]
        XCTAssertEqual(C8.publicView(s).drawPileCount, 0)
        XCTAssertTrue(C8.publicView(s).canDraw)
        XCTAssertTrue(C8.privateView(s, for: ava).canDraw)

        try act(&s, .draw, as: ava)
        let view = C8.publicView(s)
        XCTAssertEqual(view.topCard, card("9H"), "the top card stays")
        XCTAssertEqual(view.discardCount, 1)
        XCTAssertEqual(view.drawPileCount, 3)
        let drawn = Set(s.hands[ava]!).subtracting(cards("2C 3C"))
        XCTAssertEqual(drawn.count, 1)
        XCTAssertTrue(cards("JS QS KS AS").contains(drawn.first!))
        XCTAssertEqual(Set(s.drawPile.cards).union(drawn), Set(cards("JS QS KS AS")))
        XCTAssertTrue(view.lastEvent.hasPrefix("The discard pile was shuffled into a new draw pile."))
    }

    func testDrawPileRefillsWhenATurnEndsWithItEmpty() throws {
        // Ava draws the last card (unplayable): the turn ends and the discard pile is recycled at once.
        var s = craftedState(hands: ["2C 3C", "4D 5D"], top: "9H", drawPile: "7S", under: "JS QS")
        try act(&s, .draw, as: s.seats[0])
        XCTAssertEqual(C8.publicView(s).drawPileCount, 2)
        XCTAssertEqual(C8.publicView(s).discardCount, 1)
        XCTAssertTrue(C8.publicView(s).lastEvent.contains("shuffled into a new draw pile"))
    }

    func testNothingToDrawMeansPass() throws {
        var s = craftedState(hands: ["2C 3C", "4D 9S"], top: "9H", drawPile: "")
        let ava = s.seats[0], ben = s.seats[1]
        XCTAssertFalse(C8.publicView(s).canDraw)
        XCTAssertFalse(C8.privateView(s, for: ava).canDraw)
        XCTAssertTrue(C8.privateView(s, for: ava).canPass)
        XCTAssertThrowsError(try act(&s, .draw, as: ava)) { error in
            XCTAssertTrue((error as? GameError)?.message.contains("no cards left to draw") == true)
        }
        try act(&s, .pass, as: ava)
        XCTAssertNil(C8.result(s), "Ben can still play 9♠")
        XCTAssertEqual(C8.publicView(s).currentPlayer, ben)
    }

    func testBlockedTableEndsWithFewestCardsWinning() throws {
        var s = craftedState(hands: ["2C 3C", "KS"], top: "9H", drawPile: "")
        let ava = s.seats[0], ben = s.seats[1]
        try act(&s, .pass, as: ava)
        let result = try XCTUnwrap(C8.result(s))
        XCTAssertEqual(result.winners, [ben])
        XCTAssertEqual(result.headline, "Nobody could move. Ben wins with the fewest cards!")
        XCTAssertEqual(result.standings.first { $0.playerID == ava }?.detail, "2 cards left")
        XCTAssertTrue(C8.publicView(s).isOver)

        var tie = craftedState(hands: ["2C 3C", "KS QS"], top: "9H", drawPile: "")
        try act(&tie, .pass, as: ava)
        let tied = try XCTUnwrap(C8.result(tie))
        XCTAssertEqual(Set(tied.winners), [ava, ben])
        XCTAssertEqual(tied.headline, "Nobody could move. It's a tie between Ava and Ben!")
        XCTAssertNil(C8.publicView(tie).winner)
        XCTAssertNil(C8.publicView(tie).currentPlayer)
    }

    // MARK: Turns and announcements

    func testOneCardAnnouncement() throws {
        var s = craftedState(hands: ["2H 3C", "4D 5D"], top: "9H", drawPile: "KH")
        let effects = try act(&s, .play(card("2H"), declaredSuit: nil), as: s.seats[0])
        XCTAssertEqual(effects.filter { if case .announce = $0 { return true } else { return false } },
                       [.announce("Ava has one card left!")])

        var t = craftedState(hands: ["2H 3C 4C", "4D 5D"], top: "9H", drawPile: "KH")
        let none = try act(&t, .play(card("2H"), declaredSuit: nil), as: t.seats[0])
        XCTAssertFalse(none.contains { if case .announce = $0 { return true } else { return false } })
    }

    func testTurnOrderWrapsAround() throws {
        var s = craftedState(hands: ["2H 3H", "4H 5H", "6H 7H"], top: "9H", drawPile: "KC", turn: 2)
        let ava = s.seats[0], ben = s.seats[1], cleo = s.seats[2]
        var effects = try act(&s, .play(card("6H"), declaredSuit: nil), as: cleo)
        XCTAssertEqual(C8.publicView(s).currentPlayer, ava, "after the last seat comes the first")
        XCTAssertTrue(effects.contains(.haptic(.light, players: [ava])))
        XCTAssertTrue(effects.contains(.announce("Cleo has one card left!")))
        effects = try act(&s, .play(card("2H"), declaredSuit: nil), as: ava)
        XCTAssertEqual(C8.publicView(s).currentPlayer, ben)
        XCTAssertTrue(effects.contains(.haptic(.light, players: [ben])))
        try act(&s, .play(card("4H"), declaredSuit: nil), as: ben)
        XCTAssertEqual(C8.publicView(s).currentPlayer, cleo)
    }

    // MARK: Illegal actions

    func testEveryIllegalActionIsRejectedWithoutChangingState() throws {
        var s = craftedState(hands: ["2H 3C 8D", "4D 5D"], top: "9H", drawPile: "KH 7S")
        let ava = s.seats[0], ben = s.seats[1]
        let stranger = PlayerID("stranger")
        let original = s

        func expect(_ action: C8.Action, as player: PlayerID, _ message: String,
                    file: StaticString = #filePath, line: UInt = #line) {
            let before = s
            XCTAssertThrowsError(try act(&s, action, as: player), file: file, line: line) { error in
                XCTAssertEqual((error as? GameError)?.message, message, file: file, line: line)
            }
            XCTAssertEqual(s, before, "state unchanged", file: file, line: line)
        }

        expect(.play(card("4D"), declaredSuit: nil), as: ben, GameError.notYourTurn.message)
        expect(.draw, as: ben, GameError.notYourTurn.message)
        expect(.pass, as: ben, GameError.notYourTurn.message)
        expect(.draw, as: stranger, "You're not playing in this game")
        expect(.play(card("4D"), declaredSuit: nil), as: ava, "You don't have the 4♦ in your hand")
        expect(.play(card("3C"), declaredSuit: nil), as: ava, "3♣ doesn't match. Play a ♥ or a 9, or any 8.")
        expect(.play(card("8D"), declaredSuit: nil), as: ava, "Pick a suit for your 8")
        expect(.play(card("2H"), declaredSuit: .spades), as: ava, "Only an 8 lets you pick a suit")
        expect(.pass, as: ava, "Draw a card first. You can pass after drawing.")
        XCTAssertEqual(s, original)

        try act(&s, .draw, as: ava)
        expect(.draw, as: ava, "You already drew a card this turn")
        expect(.play(card("2H"), declaredSuit: nil), as: ava,
               "After drawing you can only play the card you drew (K♥), or pass")
        expect(.play(card("8D"), declaredSuit: .clubs), as: ava,
               "After drawing you can only play the card you drew (K♥), or pass")

        // Game over: nothing is accepted.
        var won = craftedState(hands: ["2H", "4D 5D"], top: "9H", drawPile: "KH")
        try act(&won, .play(card("2H"), declaredSuit: nil), as: ava)
        for action in [C8.Action.draw, .pass, .play(card("4D"), declaredSuit: nil)] {
            XCTAssertThrowsError(try act(&won, action, as: ben)) { error in
                XCTAssertEqual(error as? GameError, .gameOver)
            }
        }
    }

    func testNothingToDrawButAPlayableCardMeansYouMustPlay() throws {
        // Stock and discard are exhausted. Ava holds 2♥, which matches: no pass, she has to play it.
        var s = craftedState(hands: ["2H 3C", "4D 9S"], top: "9H", drawPile: "")
        let ava = s.seats[0], ben = s.seats[1]
        let mine = C8.privateView(s, for: ava)
        XCTAssertFalse(mine.canDraw)
        XCTAssertFalse(mine.canPass)
        XCTAssertEqual(mine.playable, cards("2H"))
        let before = s
        XCTAssertThrowsError(try act(&s, .pass, as: ava)) { error in
            XCTAssertEqual((error as? GameError)?.message,
                           "There's nothing left to draw, so play one of your glowing cards.")
        }
        XCTAssertEqual(s, before)
        try act(&s, .play(card("2H"), declaredSuit: nil), as: ava)
        // Now the 9♥ under it can be recycled, so Ben may draw instead of passing.
        XCTAssertTrue(C8.privateView(s, for: ben).canDraw)
        XCTAssertFalse(C8.privateView(s, for: ben).canPass)
    }

    func testPassWithoutDrawingIsRejectedEvenWithNoPlayableCard() {
        var s = craftedState(hands: ["2C", "4D"], top: "9H", drawPile: "KH")
        XCTAssertThrowsError(try act(&s, .pass, as: s.seats[0]))
    }
}
