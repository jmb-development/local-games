import XCTest
@testable import AppUI

/// The rejoin screen's search: it retries a failed invitation a few times, then keeps "Can't find …" up with
/// Try again instead of retrying forever (which made the card flicker).
final class RejoinSearchTests: XCTestCase {
    func testAFoundGameIsJoinedOnce() {
        var search = RejoinSearch()
        XCTAssertEqual(search.status, .looking)
        XCTAssertTrue(search.hostFound())
        XCTAssertEqual(search.status, .joining)
        XCTAssertFalse(search.hostFound(), "one invitation at a time")
    }

    func testRetriesAFewTimesThenStopsWithTheCardUp() {
        var search = RejoinSearch()
        XCTAssertTrue(search.hostFound())
        for attempt in 1..<RejoinSearch.maxFailures {
            XCTAssertTrue(search.inviteFailed(), "retry \(attempt)")
            XCTAssertEqual(search.status, .joining)
            XCTAssertFalse(search.showsNotFound, "no card between retries, so nothing flickers")
        }
        XCTAssertFalse(search.inviteFailed(), "gave up")
        XCTAssertTrue(search.gaveUp)
        XCTAssertTrue(search.showsNotFound)

        // The game still shows up nearby: no more invitations, and the card stays.
        XCTAssertFalse(search.hostFound())
        search.searchedLong()
        search.hostMissing()
        XCTAssertTrue(search.showsNotFound)
    }

    func testTryAgainStartsAFreshSearch() {
        var search = RejoinSearch()
        _ = search.hostFound()
        for _ in 0..<RejoinSearch.maxFailures { _ = search.inviteFailed() }
        XCTAssertTrue(search.gaveUp)
        search.tryAgain()
        XCTAssertEqual(search.status, .looking)
        XCTAssertEqual(search.failures, 0)
        XCTAssertFalse(search.showsNotFound)
        XCTAssertTrue(search.hostFound())
    }

    func testALongSearchShowsTheCardButAGameThatTurnsUpIsStillJoined() {
        var search = RejoinSearch()
        search.searchedLong()
        XCTAssertTrue(search.showsNotFound)
        XCTAssertTrue(search.hostFound(), "it hasn't given up: the game may have just come back")
        XCTAssertEqual(search.status, .joining)
        XCTAssertFalse(search.showsNotFound)
    }

    func testALongSearchDoesNotInterruptJoining() {
        var search = RejoinSearch()
        _ = search.hostFound()
        XCTAssertTrue(search.inviteFailed())
        search.searchedLong()
        XCTAssertEqual(search.status, .joining, "waiting to retry is still joining")
        search.hostMissing()
        // The view's 20 s timer already fired (it runs once per search round), so nothing would ever show the
        // card if this went back to looking.
        XCTAssertEqual(search.status, .notFound, "the game went quiet after the time ran out: say so now")
        XCTAssertTrue(search.showsNotFound)
        XCTAssertTrue(search.hostFound(), "a game that turns up is still joined")
    }

    func testAGameThatGoesQuietBeforeTheTimeRunsOutIsLookedForAgain() {
        var search = RejoinSearch()
        _ = search.hostFound()
        XCTAssertTrue(search.inviteFailed())
        search.hostMissing()
        XCTAssertEqual(search.status, .looking, "the timer hasn't fired: keep looking")
        XCTAssertFalse(search.showsNotFound)
        search.searchedLong()
        XCTAssertTrue(search.showsNotFound)
    }

    func testTryAgainForgetsThatTimeRanOut() {
        var search = RejoinSearch()
        search.searchedLong()
        search.tryAgain()
        XCTAssertFalse(search.timeRanOut)
        _ = search.hostFound()
        XCTAssertTrue(search.inviteFailed())
        search.hostMissing()
        XCTAssertEqual(search.status, .looking, "a fresh search has its own 20 s")
    }
}
