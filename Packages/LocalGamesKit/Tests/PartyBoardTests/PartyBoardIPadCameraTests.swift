import XCTest
@testable import PartyBoard

/// The board camera on iPad screens. The board is portrait, so on an iPad it gets the whole upright window
/// (1032 x 1376 on the 13-inch, 744 x 1133 on the mini) or, held sideways, a square column (1032 x 1032). The
/// camera maths are the phone's (`PartyBoardCameraCompositionTests`); these check the shots still hold what they
/// must at those sizes and squarer shapes, that the camera stays inside the kitchen, and that its limits in points
/// grow with the screen so the follow is not pushed far back.
///
/// HUD insets (points, estimated): 24 pt status bar and 50 pt navigation bar over `BoardHUD.belowNavigationBar`;
/// at the bottom the Roll bar (or recipe card) and the home indicator, about 100 pt, 160 with a fork's choices.
final class PartyBoardIPadCameraTests: XCTestCase {
    typealias L = BoardLayout3D
    typealias D = BoardCameraDirector

    static let top = 24 + 50 + BoardHUD.belowNavigationBar

    static let pads: [(name: String, roll: BoardViewport, fork: BoardViewport)] = [
        ("1032x1376", BoardViewport(width: 1032, height: 1376, top: top, bottom: 100),
         BoardViewport(width: 1032, height: 1376, top: top, bottom: 160)),
        ("1032x1032", BoardViewport(width: 1032, height: 1032, top: top, bottom: 100),
         BoardViewport(width: 1032, height: 1032, top: top, bottom: 160)),
        ("744x1133", BoardViewport(width: 744, height: 1133, top: top, bottom: 100),
         BoardViewport(width: 744, height: 1133, top: top, bottom: 160)),
    ]

    func testPointLimitsAreUnchangedOnPhonesAndGrowWithAnIPadsHeight() {
        for (w, h) in [(375.0, 667.0), (393.0, 852.0), (440.0, 956.0), (667.0, 375.0), (956.0, 440.0), (320.0, 568.0)] {
            XCTAssertEqual(BoardViewport(width: w, height: h).pointScale, 1, "\(w)x\(h)")
        }
        XCTAssertEqual(BoardViewport(width: 1032, height: 1376).pointScale, 1376.0 / 852, accuracy: 1e-9)
        XCTAssertEqual(BoardViewport(width: 1032, height: 1032).pointScale, 1032.0 / 852, accuracy: 1e-9)
    }

    func testWholeBoardFitsBetweenTheHUDs() {
        for pad in Self.pads {
            for v in [pad.roll, pad.fork] {
                let pose = BoardCamera.overview(in: v)
                XCTAssertTrue(BoardCamera.fits(L.overviewPoints, pose, in: v), "\(pad.name) whole board")
            }
        }
    }

    func testRollAndForkShotsHoldTheMoverAndTheRoadAhead() {
        for pad in Self.pads {
            let v = pad.roll
            let overview = BoardCamera.overview(in: v)
            for mover in Board.spaces.map(\.id) {
                let shot = D.rollShot(mover: mover, overview: overview, in: v)
                let road = BoardShot.roadAhead(of: mover, steps: BoardShot.rollAhead).map { L.position(of: $0) }
                XCTAssertTrue(BoardCamera.fits(road + [L.position(of: mover)], shot.pose, in: v), "\(pad.name) roll from \(mover)")
            }
            let f = pad.fork
            let forkOverview = BoardCamera.overview(in: f)
            for space in Board.spaces where space.next.count > 1 {
                let shot = D.forkShot(from: space.id, options: space.next, overview: forkOverview, in: f)
                let ends = ([space.id] + space.next).map { L.position(of: $0) }
                XCTAssertTrue(BoardCamera.fits(ends, shot.pose, in: f), "\(pad.name) fork at \(space.id)")
            }
        }
    }

    /// The follow's cap on the mover's height is in phone points scaled to the screen, so it holds the same medium
    /// shot as on the phone (the mover the same share of the screen's height), not one 1.6 times further back.
    func testMovesHoldTheSameShareOfTheScreenAsOnThePhone() {
        for pad in Self.pads {
            let v = pad.roll
            let overview = BoardCamera.overview(in: v)
            let cap = D.movingHeight * v.pointScale
            var held: [Double] = []
            for start in Board.spaces.map(\.id) {
                let path: [Int] = [start] + BoardShot.roadAhead(of: start, steps: 4)
                let yaw = D.rollShot(mover: start, overview: overview, in: v).pose.yaw
                let windows = D.moveWindows(path: path, yaw: yaw, overview: overview, in: v)
                for (i, w) in windows.enumerated() {
                    let h = BoardCamera.figureHeight(at: L.position(of: path[i]), w, in: v)
                    XCTAssertLessThanOrEqual(h, cap + 1, "\(pad.name) move \(path) at \(i): too close")
                    if i > 0 { held.append(h / v.height) }
                }
            }
            held.sort()
            let median = held[held.count / 2]
            print("CAMERA iPad \(pad.name) mid-move: mover median \(Int(median * v.height)) pt (\(Int(median * 1000)) per mille of the height)")
            // The phone holds about 55 of 852 pt (65 per mille); the iPads hold about 68.
            XCTAssertGreaterThan(median, 0.05, "\(pad.name): the follow is a medium shot, not pushed far back")
        }
    }

    /// Every shot's eye stands inside the kitchen's walls (clear of the cabinets), as on the phones.
    func testTheCameraStaysInsideTheKitchen() {
        let wallX = L.roomHalf.x + L.roomWallGap - 33, wallZ = L.roomHalf.z + L.roomWallGap - 33
        for pad in Self.pads {
            for v in [pad.roll, pad.fork] {
                let overview = BoardCamera.overview(in: v)
                var poses = [overview]
                for mover in Board.spaces.map(\.id) {
                    let roll = D.rollShot(mover: mover, sharing: 4, overview: overview, in: v).pose
                    poses.append(roll)
                    let path: [Int] = [mover] + BoardShot.roadAhead(of: mover, steps: 6)
                    poses += D.moveWindows(path: path, yaw: roll.yaw, overview: overview, in: v)
                }
                let far = poses.map { max(abs($0.eye.x) / wallX, abs($0.eye.z) / wallZ) }.max() ?? 9
                XCTAssertLessThan(far, 0.8, "\(pad.name): the eye comes within 20% of a wall")
            }
        }
    }
}
