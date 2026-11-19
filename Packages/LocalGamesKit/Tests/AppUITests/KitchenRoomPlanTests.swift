import XCTest
#if canImport(simd)
import simd
#else
import RealtimeKit
#endif
@testable import AppUI

/// The kitchen room's layout maths: walls stay outside the play area, cabinets avoid the window and corners,
/// doors divide runs evenly and props stand along the walls.
final class KitchenRoomPlanTests: XCTestCase {
    private let half = SIMD2<Float>(380, 240)
    private let unit: Float = 4

    func testWallGapNeverCrowdsTheProps() {
        let minimum = KitchenRoomPlan.Size.minimumWallGap * unit
        XCTAssertEqual(KitchenRoomPlan.wallGap(requested: 10, halfExtent: half, unit: unit), minimum)
        XCTAssertEqual(KitchenRoomPlan.wallGap(requested: 500, halfExtent: half, unit: unit), 500)
        XCTAssertGreaterThanOrEqual(KitchenRoomPlan.wallGap(requested: nil, halfExtent: half, unit: unit), minimum)
    }

    func testWallsStandOutsideThePlayAreaAndFaceIn() {
        let gap = KitchenRoomPlan.wallGap(requested: nil, halfExtent: half, unit: unit)
        for enclosure in KitchenRoomEnclosure.allCases {
            let walls = KitchenRoomPlan.walls(halfExtent: half, gap: gap, enclosure: enclosure, unit: unit)
            XCTAssertEqual(walls.first?.side, .back)
            XCTAssertEqual(walls.filter(\.hasWindow).count, 1)
            for wall in walls {
                // The wall's own +Z (into the room), turned by its yaw, points back toward the play area's centre.
                let foot = KitchenRoomPlan.localToRoom(wall, x: 0, z: 0)
                let inward = KitchenRoomPlan.localToRoom(wall, x: 0, z: 1) - foot
                XCTAssertGreaterThan(simd_dot(inward, -foot), 0, "\(enclosure) \(wall.side) faces in")
                // Nothing on the wall's prop strip reaches the play area.
                let strip = KitchenRoomPlan.Size.propStrip * unit
                let front = KitchenRoomPlan.localToRoom(wall, x: 0, z: strip)
                let inside = abs(front.x) < half.x && abs(front.y) < half.y
                XCTAssertFalse(inside, "\(enclosure) \(wall.side) prop strip stays clear")
            }
        }
        let back = KitchenRoomPlan.walls(halfExtent: half, gap: gap, enclosure: .back, unit: unit)
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back[0].centre.y, -(half.y + gap), accuracy: 1e-4)
        XCTAssertGreaterThan(back[0].length, 2 * (half.x + gap))
        XCTAssertEqual(KitchenRoomPlan.walls(halfExtent: half, gap: gap, enclosure: .all, unit: unit).count, 4)
    }

    func testSideWallCornersAreInsetOnTheBackWallsEnd() {
        let gap = KitchenRoomPlan.wallGap(requested: nil, halfExtent: half, unit: unit)
        let walls = KitchenRoomPlan.walls(halfExtent: half, gap: gap, enclosure: .backAndSides, unit: unit)
        let back = walls[0]
        for wall in walls where wall.side != .back {
            // The inset end of a side wall is the one nearer the back wall.
            let insetAtEnd = wall.insetEnd > 0
            let endX = insetAtEnd ? wall.length / 2 : -wall.length / 2
            let otherX = -endX
            let insetCorner = KitchenRoomPlan.localToRoom(wall, x: endX, z: 0)
            let openCorner = KitchenRoomPlan.localToRoom(wall, x: otherX, z: 0)
            XCTAssertEqual(insetCorner.y, back.centre.y, accuracy: 1e-3, "\(wall.side)")
            XCTAssertGreaterThan(openCorner.y, insetCorner.y)
        }
    }

    func testCabinetsKeepClearOfTheWindow() {
        let gap = KitchenRoomPlan.wallGap(requested: nil, halfExtent: half, unit: unit)
        let back = KitchenRoomPlan.walls(halfExtent: half, gap: gap, enclosure: .back, unit: unit)[0]
        let runs = KitchenRoomPlan.cabinetRuns(for: back, unit: unit)
        XCTAssertEqual(runs.count, 2)
        let clear = (KitchenRoomPlan.Size.windowWidth / 2 + KitchenRoomPlan.Size.windowClearance) * unit
        for run in runs {
            XCTAssertTrue(run.upperBound <= -clear + 1e-3 || run.lowerBound >= clear - 1e-3)
            XCTAssertGreaterThanOrEqual(run.lowerBound, -back.length / 2)
            XCTAssertLessThanOrEqual(run.upperBound, back.length / 2)
        }
        // A wall too short for any cabinet beside the window gets none.
        let tiny = KitchenRoomPlan.Wall(side: .back, centre: .zero, yaw: 0, length: 120 * unit, insetStart: 0, insetEnd: 0)
        XCTAssertTrue(KitchenRoomPlan.cabinetRuns(for: tiny, unit: unit).isEmpty)
    }

    func testDoorsSplitRunsEvenly() {
        let doors = KitchenRoomPlan.doorWidths(length: 260, target: 50)
        XCTAssertEqual(doors.count, 5)
        XCTAssertEqual(doors.reduce(0, +), 260, accuracy: 1e-3)
        XCTAssertEqual(KitchenRoomPlan.doorWidths(length: 20, target: 50).count, 1)
        XCTAssertTrue(KitchenRoomPlan.doorWidths(length: 0, target: 50).isEmpty)
    }

    func testPropSlotsStayOnTheWallAndSkipTheSink() {
        let gap = KitchenRoomPlan.wallGap(requested: nil, halfExtent: half, unit: unit)
        let back = KitchenRoomPlan.walls(halfExtent: half, gap: gap, enclosure: .back, unit: unit)[0]
        let slots = KitchenRoomPlan.propSlots(for: back, unit: unit)
        XCTAssertFalse(slots.isEmpty)
        XCTAssertLessThanOrEqual(slots.count, 24)
        let sink = KitchenRoomPlan.Size.windowWidth / 2 * unit * 0.6
        for x in slots {
            XCTAssertLessThanOrEqual(abs(x), back.length / 2)
            XCTAssertGreaterThanOrEqual(abs(x), sink)
        }
        XCTAssertEqual(slots, slots.sorted())
        XCTAssertEqual(KitchenRoomPlan.propSlots(for: back, unit: unit, limit: 3).count, 3)
    }
}
