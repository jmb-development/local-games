import XCTest
import RealtimeKit
@testable import Football

/// The follow camera keeps the ball, the pieces round it and the near corner flag out from under the buttons, and
/// my figurine on screen near the play, on the smallest and a current phone held sideways.
final class FootballFramingTests: XCTestCase {
    /// (width, height, trailing inset, bottom inset): a 667 x 375 phone has no insets, an 852 x 393 one 59 pt each
    /// side and 21 at the bottom.
    private let screens: [(w: Double, h: Double, trailing: Double, bottom: Double)] = [(667, 375, 0, 0),
                                                                                      (852, 393, 59, 21)]

    /// Where my figurine might stand: nowhere (a spectator) or anywhere on the board, on a coarse grid.
    private var mes: [Vec2?] {
        let reach = (x: Football.halfLength - Football.figureRadius, y: Football.halfWidth - Football.figureRadius)
        var out: [Vec2?] = [nil]
        for x in stride(from: -reach.x, through: reach.x, by: 135) {
            for y in stride(from: -reach.y, through: reach.y, by: 110) { out.append(Vec2(x, y)) }
        }
        return out
    }

    func testTheButtonRectanglesMatchTheLayout() {
        let small = FootballButtonsLayout.rects(width: 667, height: 375, trailingInset: 0, bottomInset: 0)
        XCTAssertEqual(small[0], .init(minX: 535, minY: 245, maxX: 647, maxY: 357))
        XCTAssertEqual(small[1], .init(minX: 443, minY: 225, maxX: 521, maxY: 303))
        XCTAssertEqual(small[2], .init(minX: 525, minY: 143, maxX: 603, maxY: 221))
        let big = FootballButtonsLayout.rects(width: 852, height: 393, trailingInset: 59, bottomInset: 21)
        XCTAssertEqual(big[0], .init(minX: 661, minY: 242, maxX: 773, maxY: 354))
        XCTAssertEqual(big[1], .init(minX: 569, minY: 222, maxX: 647, maxY: 300))
    }

    func testTheBallAndThePiecesOnItNeverSitUnderTheButtons() {
        let reach = (x: Football.halfLength - Football.figureRadius, y: Football.halfWidth - Football.figureRadius)
        for s in screens {
            let rects = FootballButtonsLayout.rects(width: s.w, height: s.h, trailingInset: s.trailing,
                                                    bottomInset: s.bottom)
            for bx in stride(from: -reach.x, through: reach.x, by: 15) {
                for by in stride(from: -reach.y, through: reach.y, by: 15) {
                    for me in mes {
                        let f = FootballFraming.focus(me: me, ball: Vec2(bx, by))
                        // The ball on the board and the top of a mill (47 tall) standing on it.
                        for h in [Football.ballRadius, 47] {
                            guard let p = FootballFraming.project(x: bx, height: h, y: by, cameraX: f.x, focusZ: f.z,
                                                                  width: s.w, screenHeight: s.h) else {
                                return XCTFail("behind the camera")
                            }
                            XCTAssertTrue(p.x > 0 && p.x < s.w - s.trailing && p.y > 0 && p.y < s.h - s.bottom,
                                          "\(s.w): ball at (\(bx), \(by)) off screen at (\(p.x), \(p.y))")
                            for r in rects where r.contains(x: p.x, y: p.y, margin: 8) {
                                return XCTFail("\(s.w): ball at (\(bx), \(by)), me at \(String(describing: me)), lands at (\(p.x), \(p.y))")
                            }
                        }
                    }
                }
            }
        }
    }

    func testMyFigurineStaysOnScreenNearThePlay() {
        let reach = (x: Football.halfLength - Football.figureRadius, y: Football.halfWidth - Football.figureRadius)
        for s in screens {
            for bx in stride(from: -reach.x, through: reach.x, by: 30) {
                for by in stride(from: -reach.y, through: reach.y, by: 30) {
                    for mx in stride(from: -reach.x, through: reach.x, by: 45) {
                        for my in stride(from: -reach.y, through: reach.y, by: 45) {
                            let me = Vec2(mx, my), ball = Vec2(bx, by)
                            guard me.distance(to: ball) < 300 else { continue }
                            let f = FootballFraming.focus(me: me, ball: ball)
                            guard let p = FootballFraming.project(x: mx, height: 0, y: my, cameraX: f.x, focusZ: f.z,
                                                                  width: s.w, screenHeight: s.h),
                                  p.x > 10, p.x < s.w - s.trailing - 10, p.y > 40, p.y < s.h - s.bottom - 5 else {
                                return XCTFail("\(s.w): me at \(me), ball at \(ball) off screen")
                            }
                        }
                    }
                }
            }
        }
    }

    func testTheCameraFollowsMeAndLeansTowardTheBall() {
        // Me and the ball together in open play: the camera looks between us, nearer me.
        let f = FootballFraming.focus(me: Vec2(-100, 0), ball: Vec2(0, 0))
        XCTAssertEqual(f.x, -100 + 100 * FootballFraming.ballPull, accuracy: 1e-9)
        XCTAssertEqual(f.z, 0, accuracy: 1e-9)
        // A spectator follows the ball.
        XCTAssertEqual(FootballFraming.focus(me: nil, ball: Vec2(50, 20)).x, 50, accuracy: 1e-9)
        // Never past the travel limits.
        let end = FootballFraming.focus(me: Vec2(5000, 5000), ball: Vec2(5000, 5000))
        XCTAssertLessThanOrEqual(end.x, FootballFraming.cameraTravel)
        XCTAssertLessThanOrEqual(end.z, FootballFraming.maxFocusZ)
        // A broken position falls back to the ball.
        XCTAssertEqual(FootballFraming.focus(me: Vec2(.nan, 0), ball: Vec2(10, 0)).x, 10, accuracy: 1e-9)
    }

    func testTheNearCornerFlagShowsWhenTheBallIsNearIt() {
        for s in screens {
            let rects = FootballButtonsLayout.rects(width: s.w, height: s.h, trailingInset: s.trailing,
                                                    bottomInset: s.bottom)
            for bx in stride(from: 350.0, through: Football.halfLength - Football.figureRadius, by: 5) {
                for me in [nil, Vec2(0, 0), Vec2(-300, -200), Vec2(400, 200)] as [Vec2?] {
                    let f = FootballFraming.focus(me: me, ball: Vec2(bx, 180))
                    let flag = FootballFraming.project(x: Football.halfLength, height: 0, y: Football.halfWidth,
                                                       cameraX: f.x, focusZ: f.z, width: s.w, screenHeight: s.h)
                    guard let flag else { return XCTFail("behind the camera") }
                    XCTAssertLessThan(flag.x, s.w - s.trailing, "on screen on \(s.w)")
                    XCTAssertLessThan(flag.y, s.h - s.bottom, "on screen on \(s.w)")
                    for r in rects { XCTAssertFalse(r.contains(x: flag.x, y: flag.y), "\(s.w): ball at \(bx)") }
                }
            }
        }
    }

    func testTheCameraStaysAtTheTabletopAngle() {
        let pitch = atan2(FootballFraming.cameraHeight, FootballFraming.eyeOut) * 180 / .pi
        XCTAssertGreaterThanOrEqual(pitch, 35)
        XCTAssertLessThanOrEqual(pitch, 55)
    }

    func testTheEdgeArrowShowsOnlyWhenIAmOffScreenAndSitsOnScreenPointingAtMe() {
        let aspect = 667.0 / 375
        // On screen: no arrow.
        XCTAssertNil(FootballFraming.edgeMarker(me: Vec2(40, 20), cameraX: 0, focusZ: 0, aspect: aspect))
        for me in [Vec2(-400, 200), Vec2(400, -220), Vec2(-410, 0), Vec2(0, 230)] {
            let cx = me.x > 0 ? -300.0 : 300, fz = me.y > 100 ? -120.0 : 0
            guard let at = FootballFraming.edgeMarker(me: me, cameraX: cx, focusZ: fz, aspect: aspect) else {
                return XCTFail("\(me) is off screen, so it gets an arrow")
            }
            // On screen, on the way from the middle of the view toward me.
            let q = FootballFraming.project(x: at.x, height: 0, y: at.y, cameraX: cx, focusZ: fz, width: 667,
                                            screenHeight: 375)
            XCTAssertNotNil(q)
            if let q { XCTAssertTrue(q.x > 0 && q.x < 667 && q.y > 0 && q.y < 375, "\(me): arrow at \(q)") }
            let toMe = me - Vec2(cx, fz), toArrow = at - Vec2(cx, fz)
            XCTAssertGreaterThan(toMe.dot(toArrow), 0)
            XCTAssertLessThan(toArrow.length, toMe.length)
        }
        XCTAssertNil(FootballFraming.edgeMarker(me: Vec2(.nan, 0), cameraX: 0, focusZ: 0, aspect: aspect))
    }
}
