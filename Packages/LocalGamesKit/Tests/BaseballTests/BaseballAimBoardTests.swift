import XCTest
import Foundation
import RealtimeKit
@testable import Baseball

/// The pitcher's aim board (`SpoonBallAimBoard`): unmirrored it aims exactly as the pad always has, and mirrored
/// (a camera behind the mound) a touch aims at the mirrored zone point, with the target drawn back under the thumb.
final class BaseballAimBoardTests: XCTestCase {
    typealias Board = SpoonBallAimBoard

    static let sides: [CGFloat] = [130, 100, 156.5]
    static let touches: [CGPoint] = [
        CGPoint(x: 0, y: 0), CGPoint(x: 65, y: 65), CGPoint(x: 20, y: 110), CGPoint(x: 117, y: 31),
        CGPoint(x: 130, y: 130), CGPoint(x: 3.25, y: 64), CGPoint(x: 99, y: 12),
    ]

    /// Unmirrored, the board maps a touch as the pad did before the mirror existed: the same arithmetic.
    func testTheUnmirroredBoardAimsAsBefore() {
        let limit = Baseball.aimLimit
        for side in Self.sides {
            for touch in Self.touches {
                let old = Vec2((Double(touch.x / side) * 2 - 1) * limit, -(Double(touch.y / side) * 2 - 1) * limit)
                XCTAssertEqual(Board.zonePoint(touch, side: side), old)
                XCTAssertEqual(Board.zonePoint(touch, side: side, mirrored: false), old)
            }
        }
        XCTAssertEqual(Board.zonePoint(CGPoint(x: 65, y: 65), side: 130), Vec2(0, 0), "the centre is down the middle")
        XCTAssertEqual(Board.zonePoint(CGPoint(x: 0, y: 0), side: 130), Vec2(-limit, limit), "top-left is high and left")
    }

    /// Mirrored, a touch aims at the mirror image of the point it would aim at unmirrored (left and right swapped,
    /// height the same), and a touch at the mirrored spot on the board aims where the unmirrored touch did.
    func testAMirroredTouchAimsAtTheMirroredZonePoint() {
        for side in Self.sides {
            for touch in Self.touches {
                let plain = Board.zonePoint(touch, side: side)
                let mirrored = Board.zonePoint(touch, side: side, mirrored: true)
                XCTAssertEqual(mirrored.x, -plain.x, accuracy: 1e-12, "\(touch) on \(side)")
                XCTAssertEqual(mirrored.y, plain.y, accuracy: 1e-12, "\(touch) on \(side)")
                let flipped = CGPoint(x: side - touch.x, y: touch.y)
                let back = Board.zonePoint(flipped, side: side, mirrored: true)
                XCTAssertEqual(back.x, plain.x, accuracy: 1e-9)
                XCTAssertEqual(back.y, plain.y, accuracy: 1e-9)
            }
        }
        let limit = Baseball.aimLimit
        XCTAssertEqual(Board.zonePoint(CGPoint(x: 0, y: 0), side: 130, mirrored: true), Vec2(limit, limit),
                       "top-left of a mirrored board is high and to the right")
    }

    /// Either way round, the target is drawn back under the touch that aimed it.
    func testTheTargetIsDrawnUnderTheThumb() {
        for mirrored in [false, true] {
            for side in Self.sides {
                for touch in Self.touches {
                    let aim = Board.zonePoint(touch, side: side, mirrored: mirrored)
                    let drawn = Board.point(aim, side: side, mirrored: mirrored)
                    XCTAssertEqual(drawn.x, touch.x, accuracy: 1e-9, "mirrored \(mirrored): \(touch) on \(side)")
                    XCTAssertEqual(drawn.y, touch.y, accuracy: 1e-9, "mirrored \(mirrored): \(touch) on \(side)")
                }
            }
        }
    }
}
