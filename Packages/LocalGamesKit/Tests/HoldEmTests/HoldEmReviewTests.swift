import XCTest
import GameCore
import Cards
import MentalPoker
@testable import HoldEm

/// Regression tests for problems found in review.
final class HoldEmReviewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        HoldEm.configuration = .fast
    }

    override func tearDown() {
        HoldEm.configuration = .standard
        super.tearDown()
    }

    /// One phone withholding its key shares while hole cards are dealt must not get the innocent players (who are
    /// simply waiting for their cards) sat out too — that used to end the whole tournament.
    func testStallWhileDealingOnlySitsOutTheStalledPhone() throws {
        var d = Driver(3, seed: 40)
        let cleo = d[2]
        d.tamper = { player, action in
            if player == cleo, case .deck(.keyShare) = action { return .holeCardsReady(handID: "withheld") }
            return action
        }
        try d.send(.deal, as: d[0])
        XCTAssertEqual(d.state.phase, .dealing)
        XCTAssertEqual(d.state.deck?.waitingOn, [2])
        _ = try HoldEm.reduce(&d.state, .tick(elapsed: HoldEm.protocolStallTimeout))   // progress seen: wait again
        let effects = try HoldEm.reduce(&d.state, .tick(elapsed: HoldEm.protocolStallTimeout))
        XCTAssertTrue(effects.contains(.announce("Hand cancelled — Cleo stopped responding")), "\(effects)")
        XCTAssertFalse(d.state.isOver)
        XCTAssertEqual(d.state.table.seats.map(\.isGone), [false, false, true])
        XCTAssertEqual(d.state.phase, .waiting)
    }
}
