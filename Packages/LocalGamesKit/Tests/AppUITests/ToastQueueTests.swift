import XCTest
import Networking
@testable import AppUI

final class ToastQueueTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000)

    func testDurationsDependOnStyleAndLength() {
        let q = ToastQueue()
        XCTAssertEqual(q.duration(for: Toast(id: 1, message: "Hi")), 2.5)
        XCTAssertEqual(q.duration(for: Toast(id: 2, message: "Nope", style: .error)), 4)
        let long = Toast(id: 3, message: String(repeating: "a", count: 80))
        XCTAssertEqual(q.duration(for: long), 2.5 + 50 * 0.04, accuracy: 1e-9)
        XCTAssertEqual(q.duration(for: Toast(id: 4, message: String(repeating: "a", count: 5000))), q.maxDuration)
    }

    func testToastExpiresAfterItsDurationFromFirstSeen() {
        var q = ToastQueue()
        let a = Toast(id: 1, message: "A")
        q.sync([a], now: t0)
        XCTAssertEqual(q.visible, [a])
        XCTAssertEqual(q.nextDeadline, t0.addingTimeInterval(2.5))
        XCTAssertEqual(q.expired(now: t0.addingTimeInterval(2.4)), [])
        XCTAssertEqual(q.expired(now: t0.addingTimeInterval(2.5)), [1])
        // Re-syncing later does not restart its clock.
        q.sync([a], now: t0.addingTimeInterval(2))
        XCTAssertEqual(q.deadline(for: a), t0.addingTimeInterval(2.5))
    }

    func testStaggeredToastsExpireIndependently() {
        var q = ToastQueue()
        let a = Toast(id: 1, message: "A"), b = Toast(id: 2, message: "B", style: .error)
        q.sync([a], now: t0)
        q.sync([a, b], now: t0.addingTimeInterval(1))
        XCTAssertEqual(q.expired(now: t0.addingTimeInterval(3)), [1])
        q.sync([b], now: t0.addingTimeInterval(3))   // session dismissed A
        XCTAssertNil(q.firstSeen[1], "forgotten once the session drops it")
        XCTAssertEqual(q.nextDeadline, t0.addingTimeInterval(5))
        XCTAssertEqual(q.expired(now: t0.addingTimeInterval(5)), [2])
        q.sync([], now: t0.addingTimeInterval(5))
        XCTAssertNil(q.nextDeadline)
        XCTAssertEqual(q.visible, [])
    }

    func testOnlyNewestAreVisibleAndOverflowExpiresImmediately() {
        var q = ToastQueue(maxVisible: 2)
        let toasts = (1...4).map { Toast(id: $0, message: "\($0)") }
        q.sync(toasts, now: t0)
        XCTAssertEqual(q.visible.map(\.id), [3, 4])
        XCTAssertEqual(q.expired(now: t0), [1, 2])
        XCTAssertNotNil(q.nextDeadline)
        XCTAssertLessThanOrEqual(q.nextDeadline!, t0)
    }

    /// A game's one top slot (`ToastOverlay` with a slot): one toast at a time, and a new one replaces the one
    /// showing at once, never stacking under or over it.
    func testOneSlotTheNewestReplacesTheOneShowing() {
        var q = ToastQueue()
        q.maxVisible = 1
        let a = Toast(id: 1, message: "Ava left"), b = Toast(id: 2, message: "The pitch hasn't reached you yet", style: .error)
        q.sync([a], now: t0)
        XCTAssertEqual(q.visible, [a])
        XCTAssertEqual(q.expired(now: t0.addingTimeInterval(1)), [])
        q.sync([a, b], now: t0.addingTimeInterval(1))
        XCTAssertEqual(q.visible, [b])
        XCTAssertEqual(q.expired(now: t0.addingTimeInterval(1)), [1], "the older one goes at once")
        q.sync([b], now: t0.addingTimeInterval(1))
        XCTAssertEqual(q.deadline(for: b), t0.addingTimeInterval(1 + q.duration(for: b)), "its own full time")
    }

    /// While the game holds its slot (a home run banner in Spoon Ball), a toast that comes waits: not shown, not
    /// expiring, however long the banner stays; the banner keeps the slot. Once the hold ends it shows, with its
    /// full time from then. A newer toast during the hold still replaces an older one at once.
    func testAToastDuringAHeldSlotWaitsAndKeepsItsFullTime() {
        var q = ToastQueue()
        q.maxVisible = 1
        let a = Toast(id: 1, message: "Ava left"), b = Toast(id: 2, message: "The pitch hasn't reached you yet", style: .error)
        q.sync([a], now: t0, held: true)
        XCTAssertTrue(q.held)
        XCTAssertEqual(q.visible, [], "the banner keeps the slot")
        XCTAssertEqual(q.expired(now: t0.addingTimeInterval(30)), [], "it waits, not expiring")
        XCTAssertNil(q.nextDeadline)
        q.sync([a, b], now: t0.addingTimeInterval(2), held: true)
        XCTAssertEqual(q.visible, [])
        XCTAssertEqual(q.expired(now: t0.addingTimeInterval(2)), [1], "a newer one still replaces it")
        q.sync([b], now: t0.addingTimeInterval(5), held: true)
        XCTAssertEqual(q.expired(now: t0.addingTimeInterval(20)), [])
        // The banner ends.
        let end = t0.addingTimeInterval(6)
        q.sync([b], now: end)
        XCTAssertFalse(q.held)
        XCTAssertEqual(q.visible, [b])
        XCTAssertEqual(q.deadline(for: b), end.addingTimeInterval(q.duration(for: b)), "its full time from the end")
        XCTAssertEqual(q.expired(now: end.addingTimeInterval(q.duration(for: b) - 0.1)), [])
        XCTAssertEqual(q.expired(now: end.addingTimeInterval(q.duration(for: b))), [2])
        XCTAssertEqual(ToastQueue.slotToastHeight, 44, "a full touch target in the slot")
    }

    func testDismissedThenReaddedIDGetsAFreshClock() {
        var q = ToastQueue()
        let a = Toast(id: 7, message: "A")
        q.sync([a], now: t0)
        q.sync([], now: t0.addingTimeInterval(1))
        q.sync([a], now: t0.addingTimeInterval(10))
        XCTAssertEqual(q.deadline(for: a), t0.addingTimeInterval(12.5))
    }
}
