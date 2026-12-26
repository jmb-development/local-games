import XCTest
import GameCore
@testable import PartyBoard

/// The garden map: a golden spoon nobody can see until somebody lifts the right pot.
final class PartyBoardGardenTests: XCTestCase {
    private let map = BoardMap.garden

    private func table(_ players: Int = 3, spoon: Int = 1) -> Table {
        var t = Table(players: players)
        t.state.mapID = map.id
        t.state.spoons = [spoon]
        return t
    }

    func testNobodyIsToldWhereTheSpoonIs() throws {
        var t = table()
        XCTAssertEqual(t.view.spoons, [])
        XCTAssertEqual(t.view.pots, Array(map.spoonStops.indices))
        XCTAssertTrue(t.view.isSearching)
        // Not even in the bytes: the view is the same wherever it is.
        let bytes = try GameCoding.encode(t.view)
        t.state.spoons = [4]
        XCTAssertEqual(try GameCoding.encode(t.view), bytes)
        // Any pot will do to make for.
        XCTAssertEqual(t.view.hopsToSpoon(from: 0), 3)
        // Other maps say nothing about pots.
        XCTAssertNil(Table(players: 2).view.pots)
        XCTAssertFalse(Table(players: 2).view.isSearching)
    }

    func testAnEmptyPotIsLiftedForEveryoneAndTheWalkGoesOn() {
        var t = table()
        t.move(t[0], from: 1, steps: 3)
        XCTAssertTrue(t.advance(until: { $0.phase == .event }, limit: 5))
        XCTAssertEqual(t.state.note?.moment, .pot)
        XCTAssertEqual(t.state.racer(t[0]).space, 3)
        XCTAssertEqual(t.view.pots?.contains(0), false)
        XCTAssertTrue(t.view.isSearching)
        let (first, second) = (t[0], t[1])
        XCTAssertTrue(t.advance(until: { $0.racer(first).space == 4 && $0.phase == .event && $0.note?.moment == .spill }, limit: 8))
        // Nothing there the next time past.
        t.move(t[1], from: 2, steps: 1)
        XCTAssertTrue(t.advance(until: { $0.note?.player == second }, limit: 5))
        XCTAssertEqual(t.state.note?.moment, .crumbs)
    }

    func testFindingItWithTheCrumbsBuysItAndItHidesAgain() throws {
        var t = table()
        t.state.lifted = [0, 3]
        t.state.racers[t[0]]?.crumbs = 25
        t.move(t[0], from: 6, steps: 3)
        XCTAssertTrue(t.advance(until: { $0.phase == .event }, limit: 5))
        XCTAssertEqual(t.state.note?.moment, .pot)
        XCTAssertEqual(t.state.note?.tone, .spoon)
        XCTAssertEqual(t.view.spoons, [1], "everyone sees it now")
        XCTAssertEqual(StageShotKind.now(StageInput(t.view)), .meeting(t[0], map.spoonStops[1].position))
        XCTAssertTrue(t.advance(until: { $0.phase == .ask }, limit: 5))
        XCTAssertEqual(t.state.ask?.kind, .spoon)
        try t.pick(0, as: t[0])
        XCTAssertEqual(t.state.racer(t[0]).spoons, 1)
        XCTAssertNotEqual(t.state.spoons, [1])
        XCTAssertEqual(t.view.spoons, [])
        XCTAssertEqual(t.view.pots?.count, map.spoonStops.count, "every pot is back down")
    }

    func testFindingItWithoutTheCrumbsLeavesItThereForAnyone() {
        var t = table()
        t.state.racers[t[0]]?.crumbs = 4
        t.move(t[0], from: 6, steps: 3)
        XCTAssertTrue(t.advance(until: { $0.phase == .event }, limit: 5))
        XCTAssertEqual(t.state.note?.phrased(for: t[0]) { _ in "Ada" }.lines, ["You needed 16 more crumbs to buy it"])
        XCTAssertTrue(t.advance(until: { $0.note?.moment != .pot }, limit: 8))
        XCTAssertEqual(t.state.racer(t[0]).space, 9)
        XCTAssertEqual(t.view.goals, [1])
        t.state.racers[t[1]]?.crumbs = 30
        t.move(t[1], from: 6, steps: 3)
        XCTAssertTrue(t.advance(until: { $0.phase == .ask }, limit: 5))
        XCTAssertEqual(t.state.ask?.kind, .spoon, "no pot to lift, straight to the spoon")
    }

    func testTheRushHidesASecondSpoonAndLeavesOneAlreadyFound() {
        var t = table()
        t.state.lifted = [0, 1, 2]
        t.state.round = t.state.totalRounds - 3
        _ = PB.nextRound(&t.state)
        XCTAssertEqual(t.state.phase, .rush)
        XCTAssertEqual(t.state.note?.lines.first?.text, "A second golden spoon is hiding")
        XCTAssertEqual(Set(t.state.spoons).count, 2)
        XCTAssertEqual(t.view.spoons, [1])
        XCTAssertEqual(t.state.lifted, [1])
        XCTAssertEqual(t.view.pots?.count, map.spoonStops.count - 1)
    }

    /// Whole matches of computers finish here, and they find spoons by looking.
    @MainActor func testComputersFinishAMatchInTheGarden() async throws {
        var bought = 0
        for seed in 1...3 as ClosedRange<UInt64> {
            let arena = BotArena<PartyBoard>(skills: [.expert, .medium, .easy], seed: seed, settings: [PB.mapSetting.id: map.id, "length": "short"])
            var last = 0
            while arena.result == nil, arena.now < 1500 {
                arena.advance(by: 0.1)
                if arena.state.noteSeq != last {
                    last = arena.state.noteSeq
                    if arena.state.note?.moment == .spoon { bought += 1 }
                }
            }
            XCTAssertNotNil(arena.result, "seed \(seed)")
        }
        XCTAssertGreaterThan(bought, 3)
    }
}
