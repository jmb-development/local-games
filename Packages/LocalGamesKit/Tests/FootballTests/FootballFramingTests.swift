import XCTest
@testable import Football

/// The broadcast camera keeps the ball, the pieces round it and the near corner flag out from under the Pass/Switch
/// and Shoot/Tackle buttons on the smallest and a current phone held sideways.
final class FootballFramingTests: XCTestCase {
    /// (width, height, trailing inset, bottom inset): a 667 x 375 phone has no insets, an 852 x 393 one 59 pt each
    /// side and 21 at the bottom.
    private let screens: [(w: Double, h: Double, trailing: Double, bottom: Double)] = [(667, 375, 0, 0),
                                                                                      (852, 393, 59, 21)]

    func testTheButtonRectanglesMatchTheLayout() {
        let small = FootballButtonsLayout.rects(width: 667, height: 375, trailingInset: 0, bottomInset: 0)
        XCTAssertEqual(small[0], .init(minX: 535, minY: 245, maxX: 647, maxY: 357))
        XCTAssertEqual(small[1], .init(minX: 443, minY: 225, maxX: 521, maxY: 303))
        let big = FootballButtonsLayout.rects(width: 852, height: 393, trailingInset: 59, bottomInset: 21)
        XCTAssertEqual(big[0], .init(minX: 661, minY: 242, maxX: 773, maxY: 354))
        XCTAssertEqual(big[1], .init(minX: 569, minY: 222, maxX: 647, maxY: 300))
    }

    func testTheBallAndThePiecesOnItNeverSitUnderTheButtons() {
        let reach = (x: Football.halfLength - Football.figureRadius, y: Football.halfWidth - Football.figureRadius)
        for s in screens {
            let rects = FootballButtonsLayout.rects(width: s.w, height: s.h, trailingInset: s.trailing,
                                                    bottomInset: s.bottom)
            for bx in stride(from: -reach.x, through: reach.x, by: 5) {
                for by in stride(from: -reach.y, through: reach.y, by: 5) {
                    let cx = FootballFraming.cameraX(ballX: bx), fz = FootballFraming.focusZ(ballY: by)
                    // The ball on the board and the top of a mill (47 tall) standing on it.
                    for h in [Football.ballRadius, 47] {
                        guard let p = FootballFraming.project(x: bx, height: h, y: by, cameraX: cx, focusZ: fz,
                                                              width: s.w, screenHeight: s.h) else {
                            return XCTFail("behind the camera")
                        }
                        for r in rects {
                            XCTAssertFalse(r.contains(x: p.x, y: p.y, margin: 8),
                                           "\(s.w): ball at (\(bx), \(by)) lands at (\(p.x), \(p.y))")
                        }
                    }
                }
            }
        }
    }

    func testTheNearCornerFlagShowsWhenTheBallIsNearIt() {
        for s in screens {
            let rects = FootballButtonsLayout.rects(width: s.w, height: s.h, trailingInset: s.trailing,
                                                    bottomInset: s.bottom)
            for bx in stride(from: 240.0, through: Football.halfLength - Football.figureRadius, by: 5) {
                let cx = FootballFraming.cameraX(ballX: bx), fz = FootballFraming.focusZ(ballY: 150)
                let flag = FootballFraming.project(x: Football.halfLength, height: 0, y: Football.halfWidth,
                                                   cameraX: cx, focusZ: fz, width: s.w, screenHeight: s.h)
                guard let flag else { return XCTFail("behind the camera") }
                XCTAssertLessThan(flag.x, s.w - s.trailing, "on screen on \(s.w)")
                XCTAssertLessThan(flag.y, s.h - s.bottom, "on screen on \(s.w)")
                for r in rects { XCTAssertFalse(r.contains(x: flag.x, y: flag.y), "\(s.w): ball at \(bx)") }
            }
        }
    }

    func testTheMiddleOfTheBoardFollowsAsBefore() {
        // Up to x = 158 the old rule (62% of the ball's x) holds; the lead only bites near the ends.
        for bx in stride(from: -150.0, through: 150, by: 10) {
            XCTAssertEqual(FootballFraming.cameraX(ballX: bx), bx * FootballFraming.cameraFollow, accuracy: 1e-9)
        }
        XCTAssertEqual(FootballFraming.cameraX(ballX: 285), 225, accuracy: 1e-9)
        XCTAssertEqual(FootballFraming.cameraX(ballX: -285), -225, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(abs(FootballFraming.cameraX(ballX: 1000)), FootballFraming.cameraTravel)
    }

    func testTheCameraStaysAtTheTabletopAngle() {
        let pitch = atan2(FootballFraming.cameraHeight, Football.halfWidth + FootballFraming.cameraBack) * 180 / .pi
        XCTAssertGreaterThanOrEqual(pitch, 35)
        XCTAssertLessThanOrEqual(pitch, 55)
    }
}
