import XCTest
import GameCore
import Cards
@testable import HoldEm

/// The hand-so-far row shown under the status line once I have folded (or have nothing to press).
final class HandSoFarTests: XCTestCase {
    private func seat(_ id: String, _ status: SeatStatus, won: Int? = nil) -> HoldEm.SeatView {
        HoldEm.SeatView(playerID: PlayerID(id), chips: 100, betThisRound: 0, status: status, isDealer: false,
                        isSmallBlind: false, isBigBlind: false, isActor: false, hasCards: status != .out, isGone: false,
                        lastAction: nil, revealedHand: nil, handName: nil, won: won, eliminatedInHand: nil,
                        isSittingOut: false)
    }

    private func view(_ phase: HoldEm.Phase, hand: Int = 3, pot: Int, seats: [HoldEm.SeatView],
                      isOver: Bool = false) -> HoldEm.PublicView {
        HoldEm.PublicView(phase: phase, handNumber: hand, handID: "h\(hand)", hostID: PlayerID("a"), seats: seats,
                          community: [], pot: pot, pots: [], actor: nil, legal: nil,
                          blinds: BlindLevel(small: 10, big: 20), handsUntilBlindsRise: 3, progressText: nil,
                          progress: nil, headline: "", history: [], timer: nil, verificationDeck: nil, isOver: isOver)
    }

    func testCountsWhoIsStillInAndThePot() {
        let seats = [seat("me", .folded), seat("b", .active), seat("c", .allIn), seat("d", .out)]
        let soFar = HoldEmPresentation.handSoFar(view(.flop, pot: 180, seats: seats))
        XCTAssertEqual(soFar, .init(street: "Flop", pot: 180, stillIn: 2))
    }

    func testAfterThePotIsPushedItShowsWhatWasWon() {
        let seats = [seat("me", .folded), seat("b", .active, won: 1410), seat("c", .active, won: 0)]
        let soFar = HoldEmPresentation.handSoFar(view(.handComplete, pot: 0, seats: seats))
        XCTAssertEqual(soFar?.pot, 1410)
        XCTAssertEqual(soFar?.street, "Hand over")
    }

    func testNothingBetweenHandsOrWhenTheGameIsOver() {
        let seats = [seat("me", .active), seat("b", .active)]
        XCTAssertNil(HoldEmPresentation.handSoFar(view(.waiting, pot: 0, seats: seats)))
        XCTAssertNil(HoldEmPresentation.handSoFar(view(.shuffling, hand: 0, pot: 0, seats: seats)))
        XCTAssertNil(HoldEmPresentation.handSoFar(view(.gameOver, pot: 0, seats: seats)))
        XCTAssertNil(HoldEmPresentation.handSoFar(view(.river, pot: 40, seats: seats, isOver: true)))
    }
}
