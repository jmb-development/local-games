import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// Landscape: the portrait-shaped table is drawn a quarter turn, and the sticks are turned back into the world.
final class PerkDuelLayoutTests: XCTestCase {
    private let small = Vec2(320, 400)
    private let large = Vec2(384, 480)

    func testLandscapeTurnsTheTableAndPortraitDoesNot() {
        XCTAssertTrue(DuelTableLayout.fitting(arena: large, in: Vec2(500, 372)).quarterTurn)
        XCTAssertFalse(DuelTableLayout.fitting(arena: large, in: Vec2(393, 600)).quarterTurn)
        // A square box gains nothing from turning: stay upright.
        XCTAssertFalse(DuelTableLayout.fitting(arena: small, in: Vec2(400, 400)).quarterTurn)
        let turned = DuelTableLayout(arena: small, quarterTurn: true)
        XCTAssertEqual(turned.drawnSize, Vec2(400, 320))
        XCTAssertEqual(turned.aspect, 1.25, accuracy: 1e-9)
        XCTAssertEqual(DuelTableLayout(arena: small, quarterTurn: false).aspect, 0.8, accuracy: 1e-9)
    }

    func testTurnedPointsLandOnTheTurnedTable() {
        let layout = DuelTableLayout(arena: small, quarterTurn: true)
        let scale = layout.scale(drawnWidth: 800)   // drawn 800 x 640
        XCTAssertEqual(scale, 2, accuracy: 1e-9)
        // Clockwise: the world's top-left corner is the screen's top-right, its bottom-left the screen's top-left.
        XCTAssertEqual(layout.toScreen(Vec2(0, 0), scale: scale), Vec2(800, 0))
        XCTAssertEqual(layout.toScreen(Vec2(0, 400), scale: scale), Vec2(0, 0))
        XCTAssertEqual(layout.toScreen(Vec2(320, 400), scale: scale), Vec2(0, 640))
        XCTAssertEqual(layout.toScreen(Vec2(160, 200), scale: scale), Vec2(400, 320), "the centre stays the centre")
        // Upright is just a scale.
        XCTAssertEqual(DuelTableLayout(arena: small, quarterTurn: false).toScreen(Vec2(10, 20), scale: 2), Vec2(20, 40))
    }

    func testStickDirectionsMatchWhatTheScreenShows() {
        let layout = DuelTableLayout(arena: small, quarterTurn: true)
        for angle in stride(from: 0.0, to: 2 * .pi, by: 0.37) {
            let d = Vec2(angle: angle)
            let back = layout.screenDirection(layout.worldDirection(d))
            XCTAssertEqual(back.x, d.x, accuracy: 1e-12)
            XCTAssertEqual(back.y, d.y, accuracy: 1e-12)
            XCTAssertEqual(layout.worldDirection(d).length, d.length, accuracy: 1e-12, "turning keeps the push")
        }
        // Pushing right on screen walks the figure the way that is right on screen: compare with the point map.
        let p = Vec2(100, 100), step = layout.worldDirection(Vec2(1, 0))
        let a = layout.toScreen(p, scale: 1), b = layout.toScreen(p + step, scale: 1)
        XCTAssertEqual(b.x - a.x, 1, accuracy: 1e-12)
        XCTAssertEqual(b.y - a.y, 0, accuracy: 1e-12)
        // Upright passes straight through.
        let upright = DuelTableLayout(arena: small, quarterTurn: false)
        XCTAssertEqual(upright.worldDirection(Vec2(0.3, -0.4)), Vec2(0.3, -0.4))
    }

    func testLandscapeScreenLeavesThumbRailsAndUsesTheHeight() {
        for screen in [Vec2(734, 372), Vec2(667, 375), Vec2(812, 409)] {
            for arena in [small, large, Vec2(352, 440)] {
                let layout = DuelLandscapeLayout(screen: screen, arena: arena)
                // Modern phones turn the table; a small, rail-squeezed screen (SE) may draw it larger upright.
                if screen.x >= 734 { XCTAssertTrue(layout.table.quarterTurn, "\(screen) \(arena)") }
                XCTAssertGreaterThanOrEqual(layout.rail, DuelLandscapeLayout.minRail - 1e-9)
                XCTAssertLessThanOrEqual(layout.tableSize.y, screen.y)
                XCTAssertEqual(layout.tableSize.x + 2 * layout.rail, screen.x, accuracy: 1e-6)
                XCTAssertEqual(layout.tableSize.x / layout.tableSize.y, layout.table.aspect, accuracy: 1e-9,
                               "never stretched")
                // At least as big as either way of drawing it in the middle.
                let box = Vec2(screen.x - 2 * DuelLandscapeLayout.minRail, screen.y - 12)
                for turned in [false, true] {
                    XCTAssertGreaterThanOrEqual(layout.table.fittedScale(in: box) + 1e-9,
                                                DuelTableLayout(arena: arena, quarterTurn: turned).fittedScale(in: box))
                }
            }
        }
        // Degenerate sizes don't crash or go negative.
        let tiny = DuelLandscapeLayout(screen: Vec2(10, 10), arena: small)
        XCTAssertGreaterThanOrEqual(tiny.rail, 0)
        XCTAssertGreaterThanOrEqual(tiny.tableSize.x, 0)
    }
}
