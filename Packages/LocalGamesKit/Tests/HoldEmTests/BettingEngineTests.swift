import XCTest
import GameCore
@testable import HoldEm

final class BettingEngineTests: XCTestCase {
    let ids = (1...6).map { PlayerID("p\($0)") }

    func table(_ n: Int, stacks: [Int]? = nil) -> BettingTable {
        var t = BettingTable(players: Array(ids.prefix(n)))
        if let stacks { for (i, s) in stacks.enumerated() { t.seats[i].chips = s } }
        return t
    }

    func act(_ t: inout BettingTable, _ a: BettingAction, file: StaticString = #filePath, line: UInt = #line) {
        guard let actor = t.actor else { return XCTFail("nobody to act", file: file, line: line) }
        XCTAssertNoThrow(try t.apply(a, by: actor), file: file, line: line)
    }

    func testBlindsAndActionOrderThreeHanded() {
        var t = table(3)
        XCTAssertTrue(t.startHand(blinds: BlindLevel(small: 10, big: 20)))
        XCTAssertEqual(t.dealer, 0)
        XCTAssertEqual(t.smallBlindSeat, 1)
        XCTAssertEqual(t.bigBlindSeat, 2)
        XCTAssertEqual(t.seats.map(\.chips), [1000, 990, 980])
        XCTAssertEqual(t.seats[1].lastAction, "Small blind 10")
        XCTAssertEqual(t.actor, 0, "under the gun = left of the big blind")
        XCTAssertEqual(t.potTotal, 30)
        act(&t, .call)       // p1 calls 20
        XCTAssertEqual(t.actor, 1)
        act(&t, .call)       // sb completes
        XCTAssertEqual(t.actor, 2, "big blind gets the option")
        let legal = t.legalActions(for: 2)!
        XCTAssertTrue(legal.canCheck)
        XCTAssertTrue(legal.canRaise)
        act(&t, .check)
        XCTAssertTrue(t.isRoundComplete)
        XCTAssertNil(t.actor)
        t.startNextStreet()
        XCTAssertEqual(t.actor, 1, "post-flop the first active seat left of the button acts")
        XCTAssertEqual(t.seats.map(\.bet), [0, 0, 0])
        XCTAssertEqual(t.potTotal, 60)
    }

    func testButtonMovesAndSkipsBrokePlayers() {
        var t = table(4)
        t.startHand(blinds: .init(small: 10, big: 20))
        XCTAssertEqual(t.dealer, 0)
        t.refundAll(); t.finishHand()
        t.seats[1].chips = 0
        t.startHand(blinds: .init(small: 10, big: 20))
        XCTAssertEqual(t.dealer, 2, "seat 1 has no chips, so the button skips it")
        XCTAssertEqual(t.seats[1].status, .out)
        XCTAssertEqual(t.smallBlindSeat, 3)
        XCTAssertEqual(t.bigBlindSeat, 0)
    }

    func testHeadsUpDealerPostsSmallBlindActsFirstPreflopLastPostflop() {
        var t = table(2)
        t.startHand(blinds: .init(small: 10, big: 20))
        XCTAssertEqual(t.dealer, 0)
        XCTAssertEqual(t.smallBlindSeat, 0)
        XCTAssertEqual(t.bigBlindSeat, 1)
        XCTAssertEqual(t.actor, 0, "heads-up the dealer acts first pre-flop")
        act(&t, .call)
        XCTAssertEqual(t.actor, 1)
        act(&t, .check)
        XCTAssertTrue(t.isRoundComplete)
        t.startNextStreet()
        XCTAssertEqual(t.actor, 1, "heads-up the big blind acts first after the flop")
        act(&t, .check)
        XCTAssertEqual(t.actor, 0)
        act(&t, .check)
        XCTAssertTrue(t.isRoundComplete)
        // Next hand: the button moves to seat 1.
        t.refundAll(); t.finishHand()
        t.startHand(blinds: .init(small: 10, big: 20))
        XCTAssertEqual(t.dealer, 1)
        XCTAssertEqual(t.smallBlindSeat, 1)
        XCTAssertEqual(t.actor, 1)
    }

    func testMinRaiseIsLastRaiseSize() throws {
        var t = table(3)
        t.startHand(blinds: .init(small: 10, big: 20))
        var legal = t.legalActions(for: 0)!
        XCTAssertEqual(legal.minRaiseTo, 40)
        XCTAssertEqual(legal.callAmount, 20)
        XCTAssertThrowsError(try t.apply(.raise(to: 30), by: 0)) { e in
            XCTAssertEqual((e as? GameError)?.message, "The minimum raise is to 40")
        }
        act(&t, .raise(to: 70))                 // raise of 50
        legal = t.legalActions(for: 1)!
        XCTAssertEqual(legal.minRaiseTo, 120, "next raise must be at least another 50")
        XCTAssertEqual(legal.callAmount, 60)
        XCTAssertThrowsError(try t.apply(.raise(to: 119), by: 1))
        act(&t, .raise(to: 200))                // raise of 130
        XCTAssertEqual(t.legalActions(for: 2)!.minRaiseTo, 330)
        XCTAssertThrowsError(try t.apply(.raise(to: 5000), by: 2)) { e in
            XCTAssertEqual((e as? GameError)?.message, "You only have 1000 chips")
        }
        // Post-flop the minimum bet is the big blind.
        act(&t, .call); act(&t, .call)
        XCTAssertTrue(t.isRoundComplete)
        t.startNextStreet()
        legal = t.legalActions(for: t.actor!)!
        XCTAssertTrue(legal.isOpening)
        XCTAssertEqual(legal.minRaiseTo, 20)
        act(&t, .raise(to: 20))
        XCTAssertEqual(t.seats[1].lastAction, "Bet 20")
    }

    func testIllegalActions() {
        var t = table(3)
        t.startHand(blinds: .init(small: 10, big: 20))
        XCTAssertThrowsError(try t.apply(.call, by: 1)) { XCTAssertEqual(($0 as? GameError), .notYourTurn) }
        XCTAssertThrowsError(try t.apply(.check, by: 0)) { e in
            XCTAssertEqual((e as? GameError)?.message, "You can't check — it's 20 to call")
        }
        act(&t, .call); act(&t, .call)
        XCTAssertThrowsError(try t.apply(.call, by: 2)) { e in
            XCTAssertEqual((e as? GameError)?.message, "Nothing to call — check instead")
        }
        XCTAssertThrowsError(try t.apply(.fold, by: 7))
    }

    func testShortAllInDoesNotReopenBetting() {
        // p1 has only 130 behind: after p0 raises to 100, p1's all-in to 130 is not a full raise.
        var t = table(3, stacks: [1000, 1000, 130])
        t.startHand(blinds: .init(small: 10, big: 20))   // dealer 0, sb 1, bb 2 (130 → 110 behind)
        act(&t, .raise(to: 100))   // p0, raise size 80
        act(&t, .call)             // p1 calls 100
        XCTAssertEqual(t.actor, 2)
        act(&t, .allIn)            // p2 all-in to 130: +30 < 80
        XCTAssertEqual(t.seats[2].status, .allIn)
        XCTAssertEqual(t.currentBet, 130)
        XCTAssertEqual(t.actor, 0)
        let legal = t.legalActions(for: 0)!
        XCTAssertFalse(legal.canRaise, "an incomplete raise does not reopen the betting")
        XCTAssertEqual(legal.callAmount, 30)
        XCTAssertThrowsError(try t.apply(.raise(to: 300), by: 0)) { e in
            XCTAssertEqual((e as? GameError)?.message, "You can only call or fold now")
        }
        XCTAssertThrowsError(try t.apply(.allIn, by: 0))
        act(&t, .call)
        act(&t, .call)
        XCTAssertTrue(t.isRoundComplete)
    }

    func testSidePotsWithThreeAllInsOfDifferentSizes() {
        var t = table(4, stacks: [100, 300, 600, 1000])
        t.startHand(blinds: .init(small: 10, big: 20))  // dealer 0, sb 1, bb 2, utg 3
        act(&t, .call)     // p3 calls 20
        act(&t, .allIn)    // p0 all-in 100
        act(&t, .allIn)    // p1 all-in 300
        act(&t, .allIn)    // p2 all-in 600
        act(&t, .call)     // p3 calls 600
        XCTAssertTrue(t.isRoundComplete)
        let pots = t.pots()
        XCTAssertEqual(pots.map(\.amount), [400, 600, 600])
        XCTAssertEqual(pots.map(\.eligible), [[0, 1, 2, 3], [1, 2, 3], [2, 3]])
        let total = t.totalChips
        // Hand strength: p0 > p1 > p2 > p3.
        let strength = [0: 4, 1: 3, 2: 2, 3: 1]
        let won = t.award { eligible in
            let best = eligible.map { strength[$0]! }.max()!
            return Set(eligible.filter { strength[$0] == best })
        }
        XCTAssertEqual(won, [0: 400, 1: 600, 2: 600])
        XCTAssertEqual(t.seats.map(\.chips), [400, 600, 600, 400])
        XCTAssertEqual(t.totalChips, total)
        XCTAssertEqual(t.finishHand(), [], "nobody is broke")
    }

    func testUncalledExcessReturnsAndSplitPotOddChip() {
        var t = table(3, stacks: [1000, 55, 1000])
        t.startHand(blinds: .init(small: 10, big: 20))  // dealer 0, sb 1 (55), bb 2
        act(&t, .raise(to: 300))   // p0
        act(&t, .allIn)            // p1 all-in 55
        act(&t, .fold)             // p2 folds (20 dead)
        XCTAssertTrue(t.isRoundComplete)
        let pots = t.pots()
        XCTAssertEqual(pots.map(\.amount), [130, 245])
        XCTAssertEqual(pots[1].eligible, [0], "the uncalled part comes back to p0")
        // Split the main pot between p0 and p1: 130 / 2 = 65 each.
        let won = t.award { Set($0) }
        XCTAssertEqual(won[1], 65)
        XCTAssertEqual(won[0], 65 + 245)
        XCTAssertEqual(t.totalChips, 2055)

        // Odd chip: 3 players each put 25 in, two split 75 → the odd chip goes to the first seat left of the button.
        var u = table(3)
        u.startHand(blinds: .init(small: 5, big: 25))
        act(&u, .call); act(&u, .call); act(&u, .check)
        let split = u.award { _ in [0, 2] }
        XCTAssertEqual(split, [2: 38, 0: 37])
    }

    func testFoldToWin() {
        var t = table(3)
        t.startHand(blinds: .init(small: 10, big: 20))
        act(&t, .fold)
        act(&t, .fold)
        XCTAssertEqual(t.contenders, [2])
        XCTAssertTrue(t.isRoundComplete)
        XCTAssertNil(t.actor)
        let won = t.award { _ in [2] }
        XCTAssertEqual(won, [2: 30])
        XCTAssertEqual(t.seats.map(\.chips), [1000, 990, 1010])
    }

    func testEliminationAtZeroChips() {
        var t = table(3, stacks: [1000, 50, 1000])
        t.startHand(blinds: .init(small: 10, big: 20))
        act(&t, .call)
        act(&t, .allIn)       // p1 all-in 50
        act(&t, .call)        // p2 calls 50
        act(&t, .call)        // p0 calls 50
        XCTAssertTrue(t.isRoundComplete)
        t.award { _ in [0] }
        XCTAssertEqual(t.finishHand(), [1])
        XCTAssertEqual(t.seats[1].status, .out)
        XCTAssertEqual(t.playable, [0, 2])
        t.startHand(blinds: .init(small: 10, big: 20))
        XCTAssertEqual(t.inHand, [0, 2])
    }

    func testAllInFromBlindNeedsNoMoreAction() {
        var t = table(2, stacks: [15, 1000])
        t.startHand(blinds: .init(small: 10, big: 20))
        act(&t, .allIn)      // dealer/SB shoves 15 total — less than the big blind
        XCTAssertTrue(t.isRoundComplete, "the big blind already covers the all-in")
        XCTAssertEqual(t.canAct, [1])
        XCTAssertEqual(t.pots().map(\.amount), [30, 5])
    }

    func testPlayerRemovedMidRound() {
        var t = table(3)
        t.startHand(blinds: .init(small: 10, big: 20))
        XCTAssertEqual(t.actor, 0)
        t.removePlayer(0)
        XCTAssertEqual(t.seats[0].status, .folded)
        XCTAssertTrue(t.seats[0].isGone)
        XCTAssertEqual(t.actor, 1)
        t.removePlayer(1)
        XCTAssertEqual(t.contenders, [2])
        XCTAssertNil(t.actor)
        t.award { _ in [2] }
        t.finishHand()
        XCTAssertEqual(t.playable, [2])
        XCTAssertFalse(t.startHand(blinds: .init(small: 10, big: 20)))
    }

    func testBlindSchedule() {
        XCTAssertEqual(BlindLevel.forHand(1), .init(small: 10, big: 20))
        XCTAssertEqual(BlindLevel.forHand(10), .init(small: 10, big: 20))
        XCTAssertEqual(BlindLevel.forHand(11), .init(small: 20, big: 40))
        XCTAssertEqual(BlindLevel.forHand(21), .init(small: 30, big: 60))
        XCTAssertEqual(BlindLevel.forHand(31), .init(small: 50, big: 100))
        XCTAssertEqual(BlindLevel.forHand(41), .init(small: 100, big: 200))
        XCTAssertEqual(BlindLevel.forHand(51), .init(small: 200, big: 400))
        XCTAssertEqual(BlindLevel.forHand(61), .init(small: 400, big: 800))
        XCTAssertEqual(BlindLevel.handsLeft(atHand: 1), 10)
        XCTAssertEqual(BlindLevel.handsLeft(atHand: 10), 1)
    }
}
