import XCTest
import GameCore
import AppUI
@testable import PartyBoard

/// Which screens turn sideways, and the landscape arena's layout.
final class PartyBoardOrientationTests: XCTestCase {
    func testOnlyStickMinigamesTurnAndOnlyFromIntroToEndOfPlay() {
        let sideways: Set<MinigameKind> = [.crumbGrab, .plateShove, .peaDodge]
        for kind in MinigameKind.allCases {
            XCTAssertEqual(kind.prefersLandscape, sideways.contains(kind), "\(kind)")
            let expected: GameOrientation = sideways.contains(kind) ? .landscape : .portrait
            XCTAssertEqual(PartyBoard.screenOrientation(phase: .miniIntro, mini: kind), expected, "\(kind) intro")
            XCTAssertEqual(PartyBoard.screenOrientation(phase: .miniPlay, mini: kind), expected, "\(kind) play")
            XCTAssertEqual(PartyBoard.screenOrientation(phase: .miniResults, mini: kind), .portrait, "results upright")
        }
        for phase in [PartyBoard.Phase.roll, .moving, .fork, .duel, .event, .bakeOff, .bakeResults, .awards, .finished] {
            XCTAssertEqual(PartyBoard.screenOrientation(phase: phase, mini: .plateShove), .portrait, "\(phase)")
        }
        XCTAssertEqual(PartyBoard.screenOrientation(phase: .miniPlay, mini: nil), .portrait)
    }

    func testTheMinigameTurnsAtItsIntroAndBackForItsResults() throws {
        var t = Table(players: 3)
        XCTAssertEqual(PB.screenOrientation(phase: t.view.phase, mini: t.view.mini?.kind), .portrait, "the board")
        try t.playToMinigame()
        let kind = try XCTUnwrap(t.view.mini?.kind)
        XCTAssertEqual(t.view.phase, .miniIntro)
        let during: GameOrientation = kind.prefersLandscape ? .landscape : .portrait
        XCTAssertEqual(PB.screenOrientation(phase: t.view.phase, mini: kind), during, "turns at the intro card")
        t.advance(until: { $0.phase != .miniIntro })
        XCTAssertEqual(t.view.phase, .miniPlay)
        XCTAssertEqual(PB.screenOrientation(phase: t.view.phase, mini: t.view.mini?.kind), during, "stays for play")

        // A stick game forced onto the table: sideways while it plays, upright again for the results.
        var s = Table(players: 3)
        s.forceMinigame(.plateShove)
        XCTAssertEqual(PB.screenOrientation(phase: s.view.phase, mini: s.view.mini?.kind), .landscape)
        XCTAssertTrue(s.advance(until: { $0.phase == .miniResults }, limit: 300))
        XCTAssertEqual(PB.screenOrientation(phase: s.view.phase, mini: s.view.mini?.kind), .portrait)
    }

    func testLandscapeArenaIsSquareTallAndLeavesThumbRails() {
        for (w, h) in [(734.0, 372.0), (667.0, 375.0), (812.0, 409.0)] {
            let layout = ArenaLandscapeLayout(width: w, height: h)
            XCTAssertTrue(ArenaLandscapeLayout.isWide(width: w, height: h))
            XCTAssertGreaterThanOrEqual(layout.rail, ArenaLandscapeLayout.minRail - 1e-9)
            XCTAssertLessThanOrEqual(layout.side, h)
            XCTAssertGreaterThan(layout.side, h * 0.85, "as tall as the screen allows")
            XCTAssertEqual(layout.side + 2 * layout.rail, w, accuracy: 1e-9)
        }
        XCTAssertFalse(ArenaLandscapeLayout.isWide(width: 393, height: 760))
        XCTAssertFalse(ArenaLandscapeLayout.isWide(width: 400, height: 380), "nearly square: keep the stacked layout")
        let tiny = ArenaLandscapeLayout(width: 100, height: 50)
        XCTAssertEqual(tiny.side, 0)
        XCTAssertGreaterThanOrEqual(tiny.rail, 0)
    }

    /// iPad frames for a landscape game (held sideways, and letterboxed 4:3 in an upright window): still the
    /// wide layout, the arena square and nearly as tall as the frame, and rails wide enough that the stick and
    /// the Dash button sit in from the edges (`ThumbReach`). A phone's rails are unchanged.
    func testLandscapeArenaOnAnIPadMovesTheControlsInFromTheEdges() {
        for (w, h) in [(1376.0, 1032.0), (1180.0, 820.0), (1210.0, 834.0), (1133.0, 744.0), (1032.0, 774.0), (744.0, 558.0)] {
            let layout = ArenaLandscapeLayout(width: w, height: h)
            XCTAssertTrue(ArenaLandscapeLayout.isWide(width: w, height: h), "\(w)x\(h)")
            let inset = ThumbReach.sideInset(width: w, height: h)
            XCTAssertGreaterThanOrEqual(layout.rail, ArenaLandscapeLayout.minRail + inset - 1e-9, "\(w)x\(h)")
            XCTAssertLessThanOrEqual(layout.side, h)
            XCTAssertGreaterThan(layout.side, h * 0.7, "\(w)x\(h): the arena stays big")
            XCTAssertEqual(layout.side + 2 * layout.rail, w, accuracy: 1e-9)
        }
        for (w, h) in [(734.0, 372.0), (667.0, 375.0), (956.0, 440.0)] {
            XCTAssertEqual(ArenaLandscapeLayout.railMinimum(width: w, height: h), ArenaLandscapeLayout.minRail, "\(w)x\(h)")
        }
    }
}
