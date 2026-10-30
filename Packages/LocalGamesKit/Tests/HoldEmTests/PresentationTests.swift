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
}
