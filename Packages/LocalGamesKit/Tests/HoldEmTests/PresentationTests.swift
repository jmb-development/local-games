import XCTest
import GameCore
import Cards
@testable import HoldEm

final class PresentationTests: XCTestCase {
    func testSeatSpotsPutMeAtTheBottomAndOthersOnTheUpperArc() {
        for count in 1...6 {
            for me in 0..<count {
                let spots = HoldEmPresentation.seatSpots(count: count, anchor: me)
                XCTAssertEqual(spots.count, count)
                XCTAssertEqual(spots[me], .init(x: 0.5, y: 1), "my seat is bottom centre")
                for (i, s) in spots.enumerated() where i != me {
                    XCTAssertLessThan(s.y, 0.4, "opponents leave the middle row free for the board")
                    XCTAssertTrue((0...1).contains(s.x))
                }
                XCTAssertEqual(Set(spots).count, count, "no two seats overlap")
            }
        }
        // Clockwise: the player after me sits on my left side of the screen.
        let spots = HoldEmPresentation.seatSpots(count: 4, anchor: 2)
        XCTAssertLessThan(spots[3].x, 0.5)
        XCTAssertGreaterThan(spots[1].x, 0.5)
        let top = HoldEmPresentation.seatSpots(count: 2, anchor: nil)[1]
        XCTAssertEqual(top.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(top.y, 0, accuracy: 1e-9)
    }

    func legal(call: Int = 20, current: Int = 20, myBet: Int = 0, stack: Int = 1000, minTo: Int = 40) -> LegalActions {
        LegalActions(canCheck: call == 0, callAmount: call, canRaise: true, minRaiseTo: minTo,
                     maxRaiseTo: myBet + stack, currentBet: current, myBet: myBet, stack: stack)
    }

    func testQuickRaises() {
        // Pot 30 (blinds), facing 20: ½ pot = 20 + 25 = 45, pot = 20 + 50 = 70.
        let options = HoldEmPresentation.quickRaises(legal(), pot: 30)
        XCTAssertEqual(options.map(\.label), ["Min", "½ Pot", "Pot", "All-in"])
        XCTAssertEqual(options.map(\.amount), [40, 45, 70, 1000])
        // A short stack: everything collapses into all-in.
        let short = HoldEmPresentation.quickRaises(legal(stack: 30, minTo: 30), pot: 300)
        XCTAssertEqual(short, [.init(label: "All-in", amount: 30)])
        var closed = legal()
        closed.canRaise = false
        XCTAssertEqual(HoldEmPresentation.quickRaises(closed, pot: 30), [])
    }

    func testSnapRaiseAndTitles() {
        let l = legal()
        XCTAssertEqual(HoldEmPresentation.snapRaise(40, legal: l, bigBlind: 20), 40)
        XCTAssertEqual(HoldEmPresentation.snapRaise(127, legal: l, bigBlind: 20), 120)
        XCTAssertEqual(HoldEmPresentation.snapRaise(995, legal: l, bigBlind: 20), 1000)
        XCTAssertEqual(HoldEmPresentation.snapRaise(-5, legal: l, bigBlind: 20), 40)
        XCTAssertEqual(HoldEmPresentation.raiseTitle(l, amount: 120), "Raise to 120")
        XCTAssertEqual(HoldEmPresentation.raiseTitle(l, amount: 1000), "All-in 1000")
        XCTAssertEqual(HoldEmPresentation.raiseTitle(legal(call: 0, current: 0, minTo: 20), amount: 60), "Bet 60")
    }

    func testBadgesAndHandNames() {
        let names = ["p2": "Ben", "p3": "Cleo"]
        let name: (PlayerID) -> String = { names[$0.rawValue] ?? "?" }
        XCTAssertEqual(HoldEmPresentation.badge(.verified, cancelled: false, name: name).text, "Verified fair")
        XCTAssertEqual(HoldEmPresentation.badge(.failed(culprits: [PlayerID("p2")]), cancelled: false, name: name).text,
                       "Verification failed: Ben")
        XCTAssertEqual(HoldEmPresentation.badge(.failed(culprits: [PlayerID("p2"), PlayerID("p3")]), cancelled: false,
                                                name: name).text, "Verification failed: Ben and Cleo")
        XCTAssertEqual(HoldEmPresentation.badge(.incomplete(missing: [PlayerID("p3")]), cancelled: false, name: name).text,
                       "Not fully checked — Cleo left")
        XCTAssertEqual(HoldEmPresentation.badge(.verified, cancelled: false, name: name).isGood, true)
        XCTAssertEqual(HoldEmPresentation.myHandDescription(hole: Card.list("KS KD")!, board: []),
                       PokerHandEvaluator.evaluate(Card.list("KS KD")!).name)
        XCTAssertNil(HoldEmPresentation.myHandDescription(hole: [], board: []))
        XCTAssertEqual(HoldEm.joinNames(["Ava", "Ben", "Cleo"]), "Ava, Ben and Cleo")
        XCTAssertEqual(HoldEm.describe("Raise to 80"), "raises to 80")
        XCTAssertEqual(HoldEm.describe("All-in 350"), "is all-in for 350")
    }

    // MARK: Hand row and results

    func testHandHints() {
        func hint(_ hole: String, _ board: String = "") -> String? {
            HoldEmPresentation.handHint(hole: Card.list(hole)!, board: board.isEmpty ? [] : Card.list(board)!)
        }
        XCTAssertEqual(hint("7S 7D"), "Pocket Sevens")
        XCTAssertEqual(hint("KH AH"), "Ace-King suited")
        XCTAssertEqual(hint("10C 9D"), "Ten-Nine")
        XCTAssertEqual(hint("7S 7D", "QS 10D 7H"), "Three of a Kind, Sevens")
        XCTAssertEqual(hint("AH 5H", "KH 9H 2C"), "High Card, Ace + flush draw")
        XCTAssertEqual(hint("9S 8D", "7C 6H 2S"), "High Card, Nine + straight draw")
        XCTAssertEqual(hint("9H 8H", "7H 6C 2H"), "High Card, Nine + flush draw + straight draw")
        // A-2-3-4 needs a five: only one end, so not open-ended. Four to a flush all on the board is not my draw.
        XCTAssertEqual(hint("AS 2D", "3C 4H KD"), "High Card, Ace")
        XCTAssertEqual(hint("AS KD", "2H 5H 9H JH"), "High Card, Ace")
        // On the river there is nothing to draw to.
        XCTAssertEqual(hint("AH 5H", "KH 9H 2C 3S 8D"), "High Card, Ace")
        XCTAssertNil(hint("AH"))
    }

    func testShortHandNames() {
        XCTAssertEqual(HoldEmPresentation.shortHandName("Two Pair, Kings and Tens"), "Two Pair")
        XCTAssertEqual(HoldEmPresentation.shortHandName("Three of a Kind, Sevens"), "Three Sevens")
        XCTAssertEqual(HoldEmPresentation.shortHandName("High Card, Ace"), "Ace high")
        XCTAssertEqual(HoldEmPresentation.shortHandName("Full House, Queens over Sevens"), "Full House")
        XCTAssertEqual(HoldEmPresentation.shortHandName("Pair of Sixes"), "Pair of Sixes")
        XCTAssertEqual(HoldEmPresentation.shortHandName("Royal Flush"), "Royal Flush")
    }

    func seatView(_ id: String, shown: String? = nil, won: Int? = nil) -> HoldEm.SeatView {
        HoldEm.SeatView(playerID: PlayerID(id), chips: 100, betThisRound: 0, status: .active, isDealer: false,
                        isSmallBlind: false, isBigBlind: false, isActor: false, hasCards: true, isGone: false,
                        lastAction: nil, revealedHand: shown.flatMap { Card.list($0) }, handName: nil, won: won,
                        eliminatedInHand: nil, isSittingOut: false)
    }

    func testWinningCardsHighlightTheWinnersFiveCards() {
        let board = Card.list("QS 10D 7H 7C 2S")!
        let seats = [seatView("a", shown: "7S 7D", won: 500), seatView("b", shown: "QH QD"), seatView("c")]
        XCTAssertEqual(HoldEmPresentation.winningCards(seats: seats, board: board), Set(Card.list("7S 7D 7H 7C QS")!))
        // Everyone else folded: nothing was shown, nothing to highlight.
        XCTAssertEqual(HoldEmPresentation.winningCards(seats: [seatView("a", won: 500), seatView("b")], board: board), [])
    }

    func testResultBanner() {
        func record(_ lines: [(String, Int)]) -> HoldEm.HandRecord {
            HoldEm.HandRecord(handNumber: 1, handID: "h1", summary: "", board: [],
                              lines: lines.map { HoldEm.ResultLine(playerID: PlayerID($0.0), won: $0.1) },
                              cancelled: false, verification: .pending)
        }
        let name: (PlayerID) -> String = { $0.rawValue.capitalized }
        let me = PlayerID("me")
        XCTAssertEqual(HoldEmPresentation.resultBanner(record([("me", 340), ("ben", 0)]), me: me, name: name), "You win 340")
        XCTAssertEqual(HoldEmPresentation.resultBanner(record([("me", 0), ("ben", 340)]), me: me, name: name), "Ben wins 340")
        XCTAssertEqual(HoldEmPresentation.resultBanner(record([("me", 170), ("ben", 170)]), me: me, name: name), "You split 340")
        XCTAssertEqual(HoldEmPresentation.resultBanner(record([("ava", 170), ("ben", 170)]), me: me, name: name),
                       "Split pot · 340")
        XCTAssertEqual(HoldEmPresentation.resultBanner(record([("ava", 0)]), me: me, name: name), "Everyone gets their chips back")
    }

    // MARK: Fewer taps

    func testOnlyAllInNeedsConfirmation() {
        let l = legal()
        for option in HoldEmPresentation.quickRaises(l, pot: 30) {
            XCTAssertEqual(HoldEmPresentation.needsConfirmation(option.amount, legal: l), option.label == "All-in",
                           "\(option.label) is one tap")
        }
        XCTAssertEqual(HoldEmPresentation.quickRaiseCaption(.init(label: "Pot", amount: 70), legal: l), "to 70")
        XCTAssertEqual(HoldEmPresentation.quickRaiseCaption(.init(label: "All-in", amount: 1000), legal: l), "1000")
        XCTAssertEqual(HoldEmPresentation.quickRaiseCaption(.init(label: "Pot", amount: 60),
                                                            legal: legal(call: 0, current: 0, minTo: 20)), "60")
    }

    func testPreActions() {
        let free = legal(call: 0, current: 0, minTo: 20)
        let facingBet = legal()
        XCTAssertEqual(HoldEmPresentation.resolve(.checkFold, legal: free), .check)
        XCTAssertEqual(HoldEmPresentation.resolve(.checkFold, legal: facingBet), .fold)
        XCTAssertEqual(HoldEmPresentation.resolve(.check, legal: free), .check)
        XCTAssertNil(HoldEmPresentation.resolve(.check, legal: facingBet), "a bet cancels a plain check")
    }

    func testPreActionChosenPreflopDoesNotFireOnTheFlop() {
        let choice = HoldEmPresentation.PreActionChoice(action: .checkFold, hand: 3, phase: .preflop)
        XCTAssertTrue(choice.applies(handNumber: 3, phase: .preflop))
        XCTAssertFalse(choice.applies(handNumber: 3, phase: .flop), "a new street drops the choice")
        XCTAssertFalse(choice.applies(handNumber: 4, phase: .preflop), "a new hand drops the choice")
        XCTAssertFalse(choice.applies(handNumber: 3, phase: .showdown), "no betting, nothing to play")
    }

    // MARK: Table layout

    /// Table sizes from an iPhone SE (the table gets about 360 × 265 points) to a Pro Max.
    static let tableSizes: [(Double, Double)] = [(363, 250), (363, 268), (381, 330), (390, 360), (428, 470)]

    func testTableLayoutNeverCoversTheBoard() {
        for (w, h) in Self.tableSizes {
            for count in 2...6 {
                for me in [0, count - 1] {
                    let layout = HoldEmPresentation.tableLayout(width: w, height: h, count: count, anchor: me)
                    let label = "\(w)x\(h), \(count) seats"
                    XCTAssertNil(layout.seatCenters[me], "my seat is the hand row, not on the felt (\(label))")
                    let boxes = (0..<count).compactMap { layout.seatBox($0) }
                    XCTAssertEqual(boxes.count, count - 1)
                    let board = layout.boardBox
                    XCTAssertGreaterThanOrEqual(layout.boardCardWidth, 34, "community cards stay readable (\(label))")
                    XCTAssertGreaterThanOrEqual(board.minX, 0, label)
                    XCTAssertLessThanOrEqual(board.maxX, w, label)
                    XCTAssertLessThanOrEqual(board.maxY, h, "the board fits above the hand row (\(label))")
                    for (i, a) in boxes.enumerated() {
                        XCTAssertFalse(a.intersects(board), "a seat covers the board (\(label))")
                        XCTAssertGreaterThanOrEqual(a.minX, 0, label)
                        XCTAssertLessThanOrEqual(a.maxX, w, label)
                        XCTAssertGreaterThanOrEqual(a.minY, 0, label)
                        for b in boxes[(i + 1)...] { XCTAssertFalse(a.intersects(b), "seats overlap (\(label))") }
                    }
                    // Bets sit between the seats and the board, never on the cards.
                    for (i, p) in layout.betPoints.enumerated() {
                        let chip = HoldEmPresentation.Box(center: p, width: 60, height: 20)
                        XCTAssertFalse(chip.intersects(board), "bet \(i) covers the board (\(label))")
                        if let seat = layout.seatBox(i) { XCTAssertFalse(chip.intersects(seat), "bet \(i) covers its seat (\(label))") }
                    }
                }
            }
        }
    }

    func testTableLayoutSeatsRunClockwiseFromMyLeft() {
        let layout = HoldEmPresentation.tableLayout(width: 390, height: 360, count: 4, anchor: 2)
        let x = layout.seatCenters.map { $0?.x }
        XCTAssertNil(x[2])
        XCTAssertLessThan(x[3]!, x[0]!, "the player after me is on my left")
        XCTAssertLessThan(x[0]!, x[1]!)
        // A spectator (not seated) sees every seat on the felt; degenerate sizes stay finite.
        XCTAssertEqual(HoldEmPresentation.tableLayout(width: 390, height: 360, count: 3, anchor: nil)
                        .seatCenters.compactMap { $0 }.count, 3)
        let tiny = HoldEmPresentation.tableLayout(width: .nan, height: 0, count: 6, anchor: 0)
        XCTAssertTrue(tiny.boardCardWidth.isFinite && tiny.boardCenter.y.isFinite)
        XCTAssertEqual(HoldEmPresentation.tableLayout(width: 390, height: 360, count: 0, anchor: nil).seatCenters, [])
    }
}
