import XCTest
import Foundation
@testable import Baseball

/// The top row's one slot (`SpoonBallTopSlot`, `SpoonBallLayout.topSlot`): the app's toasts, the turn strip and
/// the home run banner all go in it, one at a time by a fixed priority, so nothing at the top of the screen draws
/// over anything else (John's playtest: "The pitch hasn't reached you yet" over the turn strip).
final class BaseballTopSlotTests: XCTestCase {
    typealias Slot = SpoonBallTopSlot

    static let screens: [(SpoonBallLayout, String)] = [
        (SpoonBallLayout(size: CGSize(width: 667, height: 375)), "667 x 375"),
        (SpoonBallLayout(size: CGSize(width: 852, height: 393), leading: 59, trailing: 59, bottom: 21), "852 x 393"),
        (SpoonBallLayout(size: CGSize(width: 852, height: 393), leading: 59, trailing: 0, bottom: 21), "852, island left"),
        (SpoonBallLayout(size: CGSize(width: 852, height: 393), leading: 0, trailing: 59, bottom: 21), "852, island right"),
        (SpoonBallLayout(size: CGSize(width: 932, height: 430), leading: 59, trailing: 59, bottom: 21), "932 x 430"),
        (SpoonBallLayout(size: CGSize(width: 1194, height: 834), leading: 0, trailing: 0, bottom: 20), "iPad"),
    ]

    /// Only one thing is ever in the slot, by fixed priority: the home run banner over everything (a toast that
    /// comes during it waits), a toast over the strip; with nothing to show it is empty, and each comes back once
    /// what was over it has gone.
    func testOneBannerAtATimeByAFixedPriority() {
        XCTAssertEqual(Slot.occupant(toast: true, homeRun: true, turnStrip: true), .homeRun)
        XCTAssertEqual(Slot.occupant(toast: true, homeRun: false, turnStrip: true), .toast, "the strip steps aside")
        XCTAssertEqual(Slot.occupant(toast: true, homeRun: true, turnStrip: false), .homeRun, "the toast waits")
        XCTAssertEqual(Slot.occupant(toast: false, homeRun: true, turnStrip: true), .homeRun)
        XCTAssertEqual(Slot.occupant(toast: false, homeRun: false, turnStrip: true), .turnStrip, "back once it's gone")
        XCTAssertEqual(Slot.occupant(toast: false, homeRun: true, turnStrip: false), .homeRun)
        XCTAssertEqual(Slot.occupant(toast: false, homeRun: false, turnStrip: false), .empty)
        XCTAssertTrue(Slot.holdsAgainstToasts(homeRun: true), "the game holds the slot while the banner is due")
        XCTAssertFalse(Slot.holdsAgainstToasts(homeRun: false))
        XCTAssertFalse(Slot.holdsAgainstToasts(homeRun: true, paused: true),
                       "paused, the banner stands still under the scrim: a toast (who dropped) shows meanwhile")
    }

    /// A toast in the slot is a full touch target (it dismisses on tap): at least 44 pt tall, centred on the slot,
    /// still clear of the app's circles and the scoreboard and above the now-batting band and the pitcher's card.
    func testAToastInTheSlotIsAFullTouchTarget() {
        XCTAssertEqual(Slot.toastHeight, 44)
        for (layout, name) in Self.screens {
            let toast = Slot.toastRect(in: layout.topSlot)
            XCTAssertGreaterThanOrEqual(toast.height, 44, name)
            XCTAssertEqual(toast.midY, layout.topSlot.midY, accuracy: 0.01, name)
            XCTAssertGreaterThanOrEqual(toast.minY, 0, name)
            XCTAssertFalse(toast.intersects(layout.chrome), name)
            XCTAssertFalse(toast.intersects(layout.scoreboard), name)
            XCTAssertLessThanOrEqual(toast.maxY, SpoonBallMomentLayout.bandTop, name)
            XCTAssertLessThanOrEqual(toast.maxY, SpoonBallMomentLayout.pitcherCornerTop, name)
        }
    }

    /// The slot is the top row between the app's circles and the scoreboard: clear of both, on screen, above the
    /// now-batting band and the pitcher's corner card, and wide enough for a toast's line. The turn strip and the
    /// home run banner lie inside it, so they share the one slot with the toasts rather than sitting beside them.
    func testTheSlotIsTheTopRowAndHoldsTheStripAndTheBanner() {
        for (layout, name) in Self.screens {
            let slot = layout.topSlot
            XCTAssertFalse(slot.intersects(layout.chrome), name)
            XCTAssertFalse(slot.intersects(layout.scoreboard), name)
            XCTAssertGreaterThanOrEqual(slot.minX, layout.leading, name)
            XCTAssertLessThanOrEqual(slot.maxX, layout.size.width - layout.trailing, name)
            XCTAssertGreaterThanOrEqual(slot.minY, 0, name)
            XCTAssertLessThanOrEqual(slot.maxY, SpoonBallMomentLayout.bandTop, "above the now-batting band on \(name)")
            XCTAssertLessThanOrEqual(slot.maxY, SpoonBallMomentLayout.pitcherCornerTop, name)
            XCTAssertGreaterThanOrEqual(slot.width, 300, "room for a toast on \(name)")
            XCTAssertGreaterThanOrEqual(slot.height, 40, name)
            XCTAssertTrue(Self.holds(slot, layout.turnStrip), "the strip is in the slot on \(name)")
            XCTAssertTrue(Self.holds(slot, SpoonBallMomentLayout.homeRun(in: layout)), "the banner is in it on \(name)")
            XCTAssertEqual(slot.maxX, layout.turnStrip.maxX, accuracy: 0.01, "flush with the strip's end on \(name)")
        }
    }

    /// `outer` holds `inner` (to a hundredth of a point).
    static func holds(_ outer: CGRect, _ inner: CGRect) -> Bool {
        inner.minX >= outer.minX - 0.01 && inner.maxX <= outer.maxX + 0.01
            && inner.minY >= outer.minY - 0.01 && inner.maxY <= outer.maxY + 0.01
    }
}
