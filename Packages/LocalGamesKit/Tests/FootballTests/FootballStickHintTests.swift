import XCTest
@testable import Football

/// The stick's resting hint stays small, low in the corner of the stick's half, and on screen on both phone sizes.
final class FootballStickHintTests: XCTestCase {
    /// (screen width, height, left inset, bottom inset) in landscape: a 667 x 375 phone has no safe-area insets, an
    /// 852 x 393 one 59 pt each side and 21 pt at the bottom.
    private let screens: [(w: Double, h: Double, left: Double, bottom: Double)] = [(667, 375, 0, 0), (852, 393, 59, 21)]
    /// The stick zone starts this far down (`AppChromeClearance.top`).
    private let zoneTop = 64.0

    func testHintSitsLowInTheCornerAndOnScreen() {
        for s in screens {
            let zoneHeight = s.h - s.bottom - zoneTop
            let c = FootballStickHint.center(zoneHeight: zoneHeight)
            let r = FootballStickHint.size / 2
            let minX = s.left + c.x - r, maxX = s.left + c.x + r
            let minY = zoneTop + c.y - r, maxY = zoneTop + c.y + r
            XCTAssertGreaterThanOrEqual(minX, s.left + 8, "inside the safe area on \(s.w)")
            XCTAssertLessThanOrEqual(maxY, s.h - s.bottom - 8, "above the bottom edge on \(s.w)")
            // Low: its top is in the bottom fifth of the screen, well under the left goal mouth (about 230 pt down).
            XCTAssertGreaterThan(minY, s.h * 0.8, "low in the corner on \(s.w)")
            // Small: under a quarter of the old 172 pt resting ring's width, and near the leading edge.
            XCTAssertLessThanOrEqual(FootballStickHint.size, 44)
            XCTAssertLessThan(maxX - s.left, 60)
        }
        XCTAssertLessThan(FootballStickHint.opacity, 0.6, "faint")
    }

    func testTinyZoneKeepsTheHintInside() {
        let c = FootballStickHint.center(zoneHeight: 20)
        XCTAssertGreaterThanOrEqual(c.y, FootballStickHint.size / 2)
    }
}
