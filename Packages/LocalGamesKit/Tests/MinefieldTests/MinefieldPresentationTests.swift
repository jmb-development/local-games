import XCTest
import GameCore
@testable import Minefield

final class MinefieldPresentationTests: XCTestCase {
    func name(_ id: PlayerID) -> String { ["p1": "Ava", "p2": "Ben", "p3": "Cleo"][id.rawValue] ?? id.rawValue }

    func testStatusFollowsTheRoles() throws {
        var sim = GameSimulator<Minefield>(playerCount: 3, seed: 1)
        let planter = sim.planter
        let sweeper = sim.ids.first { $0 != planter }!
        XCTAssertEqual(MinefieldPresentation.status(sim.view, me: planter, role: .planter, name: name),
                       "Bury 10 mines and the treasure")
        XCTAssertEqual(MinefieldPresentation.status(sim.view, me: sweeper, role: .sweeper, name: name),
                       "\(name(planter)) is burying mines\u{2026}")
        try sim.plant(Array(0..<10), treasure: 48)
        let current = try XCTUnwrap(sim.current)
        XCTAssertEqual(MinefieldPresentation.status(sim.view, me: current, role: .sweeper, name: name), "Your dig")
        XCTAssertEqual(MinefieldPresentation.status(sim.view, me: planter, role: .planter, name: name),
                       "\(name(current)) is digging your field")
        try sim.send(.dig(48), as: current)
        XCTAssertEqual(MinefieldPresentation.status(sim.view, me: current, role: .sweeper, name: name),
                       "You found the treasure")
        XCTAssertEqual(MinefieldPresentation.roundSummary(sim.view, name: name), "\(name(current)) +12 for the treasure")
    }

    func testEventLinesAndCoordinates() throws {
        XCTAssertEqual(MinefieldPresentation.coordinate(0, columns: 6), "A1")
        XCTAssertEqual(MinefieldPresentation.coordinate(13, columns: 6), "B3")
        XCTAssertEqual(MinefieldPresentation.coordinate(63, columns: 8), "H8")
        var sim = GameSimulator<Minefield>(playerCount: 2, seed: 2)
        try sim.plant()
        let me = try XCTUnwrap(sim.current)
        try sim.send(.dig(28), as: me)
        XCTAssertEqual(MinefieldPresentation.eventLine(sim.view, me: me, name: name),
                       "You dug E5: no mines around, and it sparkles")
        try sim.send(.dig(0), as: me)
        XCTAssertEqual(MinefieldPresentation.eventLine(sim.view, me: sim.planter, name: name),
                       "\(name(me)) hit a mine at A1. +2 for \(name(sim.planter))")
    }

    func testTileLabelsForVoiceOver() throws {
        var sim = GameSimulator<Minefield>(playerCount: 3, seed: 3)
        try sim.plant(Array(0..<10), treasure: 48)
        let order = sim.view.sweepers
        let tile = try XCTUnwrap(sim.safeHiddenTile())
        try sim.send(.point(tile), as: order[1])
        try sim.send(.mark(tile), as: order[0])
        let label = MinefieldPresentation.tileLabel(sim.view, tile: tile, me: order[0], plannedMines: [],
                                                    plannedTreasure: nil, name: name)
        XCTAssertTrue(label.contains("hidden"))
        XCTAssertTrue(label.contains("flagged by you"))
        XCTAssertTrue(label.contains("\(name(order[1])) pointing here"))
        let planterLabel = MinefieldPresentation.tileLabel(sim.view, tile: 0, me: sim.planter, plannedMines: [0],
                                                           plannedTreasure: 48, name: name)
        XCTAssertTrue(planterLabel.contains("your mine"))
        XCTAssertEqual(MinefieldPresentation.tileLabel(sim.view, tile: 999, me: sim.planter, plannedMines: [],
                                                       plannedTreasure: nil, name: name), "")
    }

    func testBadgesAndLines() throws {
        var sim = GameSimulator<Minefield>(playerCount: 2, seed: 4)
        XCTAssertEqual(MinefieldPresentation.badges(sim.view)[sim.planter], "Planter · 0")
        XCTAssertEqual(MinefieldPresentation.plantingProgress(sim.view), "0 of 7 mines buried")
        XCTAssertEqual(MinefieldPresentation.roundLine(sim.view), "Round 1 of 4")
        try sim.plant()
        let sweeper = try XCTUnwrap(sim.current)
        XCTAssertEqual(MinefieldPresentation.badges(sim.view)[sweeper], "0 pts · 3 lives")
    }

    func testTileMarksCollectPointersFlagsAndHits() throws {
        var sim = GameSimulator<Minefield>(playerCount: 3, seed: 3)
        try sim.plant(Array(0..<10), treasure: 48)
        let order = sim.view.sweepers
        let digger = try XCTUnwrap(sim.current)
        let tile = try XCTUnwrap(sim.safeHiddenTile())
        XCTAssertEqual(MinefieldPresentation.marks(sim.view, tile: tile), .init(), "nothing on an untouched square")

        let other = try XCTUnwrap(order.first { $0 != digger })
        try sim.send(.point(tile), as: other)
        try sim.send(.mark(tile), as: other)
        var marks = MinefieldPresentation.marks(sim.view, tile: tile)
        XCTAssertEqual(marks.pointers, [other])
        XCTAssertFalse(marks.diggerPointing, "only the other sweeper is pointing")
        XCTAssertEqual(marks.flaggedBy, other)

        try sim.send(.point(tile), as: digger)
        marks = MinefieldPresentation.marks(sim.view, tile: tile)
        XCTAssertEqual(Set(marks.pointers), [other, digger])
        XCTAssertTrue(marks.diggerPointing)

        // A mine dug up remembers who hit it.
        try sim.send(.dig(0), as: digger)
        XCTAssertEqual(MinefieldPresentation.marks(sim.view, tile: 0).hitBy, digger)
        XCTAssertNil(MinefieldPresentation.marks(sim.view, tile: 0).flaggedBy)
    }

    func testRevealDelayOnlyRipplesAtTheRoundsEnd() throws {
        var sim = GameSimulator<Minefield>(playerCount: 2, seed: 2)
        try sim.plant()
        XCTAssertEqual(MinefieldPresentation.revealDelay(sim.view, tile: 35), 0, "a dig in play answers at once")
        try sim.finishRoundByTreasure()
        XCTAssertEqual(sim.view.phase, .roundOver)
        XCTAssertEqual(MinefieldPresentation.revealDelay(sim.view, tile: 0), 0)
        XCTAssertEqual(MinefieldPresentation.revealDelay(sim.view, tile: 7), 0.08, accuracy: 1e-9, "B2 on a 6x6 field")
        XCTAssertEqual(MinefieldPresentation.revealDelay(sim.view, tile: 35), 0.24, accuracy: 1e-9, "capped at six steps")
    }

    func testTileSideFitsBothWays() {
        XCTAssertEqual(MinefieldPresentation.tileSide(width: 288, height: 1000, columns: 8, rows: 8, spacing: 4), 32)
        XCTAssertEqual(MinefieldPresentation.tileSide(width: 1000, height: 248, columns: 6, rows: 6, spacing: 4), 38)
        XCTAssertEqual(MinefieldPresentation.tileSide(width: 0, height: 100, columns: 6, rows: 6, spacing: 4), 0)
    }

    func testPlanterButtonSaysWhatIsLeft() {
        XCTAssertEqual(MinefieldPresentation.plantingTodo(mines: 0, of: 7, treasureHidden: false), "Bury 7 more mines")
        XCTAssertEqual(MinefieldPresentation.plantingTodo(mines: 6, of: 7, treasureHidden: true), "Bury 1 more mine")
        XCTAssertEqual(MinefieldPresentation.plantingTodo(mines: 7, of: 7, treasureHidden: false), "Now hide the treasure")
        XCTAssertEqual(MinefieldPresentation.plantingTodo(mines: 7, of: 7, treasureHidden: true), "Lock in")
    }

    func testWaitingLineNamesWhoIsLeft() throws {
        var sim = GameSimulator<Minefield>(playerCount: 3, seed: 4)
        let names = sim.state.names
        let me = sim.ids[0]
        XCTAssertEqual(MinefieldPresentation.waitingLine(sim.view, me: me, name: { names[$0] ?? "" }),
                       "Waiting for \(names[sim.ids[1]]!) and \(names[sim.ids[2]]!)\u{2026}")
        try sim.playerLeft(sim.ids[2])
        XCTAssertEqual(MinefieldPresentation.waitingLine(sim.view, me: me, name: { names[$0] ?? "" }),
                       "Waiting for \(names[sim.ids[1]]!)\u{2026}")
    }
}
