import XCTest
import AppUI
import RealtimeKit
@testable import Football

/// The broadcast camera and the thumb controls on an iPad held sideways (the game frame is 4:3 to about 1.52:1):
/// the field of view opens so the board shows as wide as on a 16:9 phone, phones keep their tuned angles, and the
/// ball still never sits under the buttons, which move in and up by `ThumbReach`.
final class FootballPadFramingTests: XCTestCase {
    /// (width, height) of the whole game frame, and the bottom safe-area inset (the home indicator). The controls
    /// lay out inside the safe area; the 3D board fills the whole frame.
    private let pads: [(w: Double, h: Double, bottom: Double)] = [
        (1376, 1032, 20),   // 13-inch, sideways
        (1210, 834, 20),    // 11-inch
        (1180, 820, 20),    // 10.9-inch
        (1133, 744, 20),    // mini
        (1032, 774, 0),     // letterboxed 4:3 in an upright 13-inch window
    ]

    private func horizontalHalfTan(fov: Double, aspect: Double) -> Double {
        tan(fov / 2 * .pi / 180) * aspect
    }

    func testPhonesKeepTheTunedFieldOfView() {
        for (w, h) in [(568.0, 320.0), (667.0, 375.0), (852.0, 393.0), (874.0, 402.0), (956.0, 440.0), (932.0, 430.0)] {
            for fov in [FootballFraming.baseFOV, 29, 30.5] {
                XCTAssertEqual(FootballFraming.fittedFOV(fov, aspect: w / h), fov, "\(w) x \(h)")
            }
        }
        // Not measured yet, or nonsense: unchanged.
        XCTAssertEqual(FootballFraming.fittedFOV(34, aspect: 0), 34)
        XCTAssertEqual(FootballFraming.fittedFOV(34, aspect: .nan), 34)
    }

    func testAnIPadSeesTheBoardAsWideAsA16By9Phone() {
        let phone = horizontalHalfTan(fov: FootballFraming.baseFOV, aspect: FootballFraming.narrowestAspect)
        for p in pads {
            let aspect = p.w / p.h
            let fitted = FootballFraming.fittedFOV(FootballFraming.baseFOV, aspect: aspect)
            XCTAssertGreaterThan(fitted, FootballFraming.baseFOV, "pulls back on \(p.w) x \(p.h)")
            XCTAssertLessThan(fitted, 50, "\(p.w) x \(p.h)")
            XCTAssertEqual(horizontalHalfTan(fov: fitted, aspect: aspect), phone, accuracy: 1e-9)
            // A point on the near touchline lands as far across the screen (as a share of its half-width) as on
            // a 1.75:1 screen (about a 16:9 phone): the iPad sees the same stretch of the board, not less.
            for x in [-200.0, 120, 240] {
                let q = FootballFraming.project(x: x, height: 0, y: Football.halfWidth, cameraX: 0, focusZ: 100,
                                                fov: fitted, width: p.w, screenHeight: p.h)
                let r = FootballFraming.project(x: x, height: 0, y: Football.halfWidth, cameraX: 0, focusZ: 100,
                                                width: 375 * FootballFraming.narrowestAspect, screenHeight: 375)
                guard let q, let r else { return XCTFail("behind the camera") }
                XCTAssertEqual((q.x - p.w / 2) / (p.w / 2), (r.x - 375 * FootballFraming.narrowestAspect / 2) / (375 * FootballFraming.narrowestAspect / 2), accuracy: 0.002, "\(p.w) x \(p.h)")
                XCTAssertLessThan(q.y, p.h)
            }
        }
    }

    func testOnAnIPadTheBallAndThePiecesOnItNeverSitUnderTheButtons() {
        let reach = (x: Football.halfLength - Football.figureRadius, y: Football.halfWidth - Football.figureRadius)
        for p in pads {
            let fov = FootballFraming.fittedFOV(FootballFraming.baseFOV, aspect: p.w / p.h)
            // The controls' own frame is the safe area: the frame less the home indicator.
            let side = ThumbReach.sideInset(width: p.w, height: p.h - p.bottom)
            let up = ThumbReach.bottomInset(width: p.w, height: p.h - p.bottom)
            XCTAssertGreaterThan(side, 0)
            XCTAssertGreaterThan(up, 0)
            let rects = FootballButtonsLayout.rects(width: p.w, height: p.h, trailingInset: side,
                                                    bottomInset: p.bottom + up)
            for bx in stride(from: -reach.x, through: reach.x, by: 10) {
                for by in stride(from: -reach.y, through: reach.y, by: 10) {
                  for me in [nil, Vec2(-300, -150), Vec2(0, 0), Vec2(300, 200)] as [Vec2?] {
                    let f = FootballFraming.focus(me: me, ball: Vec2(bx, by))
                    for h in [Football.ballRadius, 47] {
                        guard let q = FootballFraming.project(x: bx, height: h, y: by, cameraX: f.x, focusZ: f.z, fov: fov,
                                                              width: p.w, screenHeight: p.h) else {
                            return XCTFail("behind the camera")
                        }
                        for r in rects {
                            XCTAssertFalse(r.contains(x: q.x, y: q.y, margin: 8),
                                           "\(p.w): ball at (\(bx), \(by)) lands at (\(q.x), \(q.y))")
                        }
                    }
                  }
                }
            }
        }
    }

    func testOnAnIPadTheButtonsSitInFromTheCornerAndKeepTheirSize() {
        // 1180 x 820 with a 20 pt home indicator: the controls' frame is 1180 x 800, so 35.4 pt in and 48 pt up.
        let side = ThumbReach.sideInset(width: 1180, height: 800)
        let up = ThumbReach.bottomInset(width: 1180, height: 800)
        XCTAssertEqual(side, 35.4, accuracy: 1e-9)
        XCTAssertEqual(up, 48, accuracy: 1e-9)
        let rects = FootballButtonsLayout.rects(width: 1180, height: 820, trailingInset: side, bottomInset: 20 + up)
        XCTAssertEqual(rects[0].maxX, 1180 - 35.4 - 20, accuracy: 1e-9)
        XCTAssertEqual(rects[0].maxY, 820 - 20 - 48 - 18, accuracy: 1e-9)
        XCTAssertEqual(rects[0].maxX - rects[0].minX, Double(FootballButtonsLayout.shootSize), accuracy: 1e-9)
        XCTAssertEqual(rects[1].maxX - rects[1].minX, Double(FootballButtonsLayout.smallSize), accuracy: 1e-9)
        // Still in the right-hand quarter, nowhere near the middle of the screen.
        XCTAssertGreaterThan(rects[1].minX, 1180 * 0.75)
    }

    func testOnAnIPadTheStickHintMovesInAndUp() {
        let zoneHeight = 800.0 - 64
        let phone = FootballStickHint.center(zoneHeight: zoneHeight)
        let pad = FootballStickHint.center(zoneHeight: zoneHeight, reachSide: 35.4, reachBottom: 48)
        XCTAssertEqual(pad.x - phone.x, 35.4, accuracy: 1e-9)
        XCTAssertEqual(phone.y - pad.y, 48, accuracy: 1e-9)
        // No reach (a phone): exactly the old place.
        let none = FootballStickHint.center(zoneHeight: 311, reachSide: 0, reachBottom: 0)
        XCTAssertEqual(none.x, FootballStickHint.center(zoneHeight: 311).x)
        XCTAssertEqual(none.y, FootballStickHint.center(zoneHeight: 311).y)
    }
}
