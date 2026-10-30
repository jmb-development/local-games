import XCTest
import GameCore
@testable import MemoryMatch

final class MemoryMatchLeaveTests: XCTestCase {

    /// The seat after `player`'s, wrapping.
    private func seat(after player: PlayerID, in sim: GameSimulator<MemoryMatch>, by offset: Int = 1) -> PlayerID {
        let seats = sim.state.seats
        let i = seats.firstIndex(of: player)!
        return seats[(i + offset) % seats.count]
    }

    func testLeavingBeforeAnyFlipSkipsThatPlayer() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 21)
        let p = try XCTUnwrap(sim.current)
        let next = seat(after: p, in: sim)
        let afterNext = seat(after: p, in: sim, by: 2)
        try sim.playerLeft(next)
        XCTAssertEqual(sim.current, p, "leaving off-turn does not move the turn")
        XCTAssertEqual(sim.view.lastEvent?.kind, .left)
        XCTAssertEqual(sim.view.scores.first { $0.player == next }?.hasLeft, true)
        try sim.missOne()
        XCTAssertEqual(sim.current, afterNext, "their turn is skipped")
        try sim.missOne()
        XCTAssertEqual(sim.current, p)
        XCTAssertNil(sim.result)
    }

    func testCurrentPlayerLeavingWithOneCardUp() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 22)
        let p = try XCTUnwrap(sim.current)
        let next = seat(after: p, in: sim)
        try sim.send(.flip(3), as: p)
        try sim.playerLeft(p)
        XCTAssertEqual(sim.current, next)
        XCTAssertEqual(sim.view.faceUpCount, 0, "their card turns back over")
        XCTAssertTrue(sim.view.cells.allSatisfy { $0.symbol == nil })
        assertNoLeak(sim)
        try sim.send(.flip(3), as: next)
        XCTAssertTrue(sim.view.cells[3].faceUp)
    }

    func testCurrentPlayerLeavingDuringPendingFlipBack() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 23)
        let p = try XCTUnwrap(sim.current)
        let next = seat(after: p, in: sim)
        try sim.missOne(fireTick: false)
        XCTAssertTrue(sim.view.pendingFlipBack)
        try sim.playerLeft(p)
        XCTAssertFalse(sim.view.pendingFlipBack, "nobody waits for a player who left")
        XCTAssertEqual(sim.view.faceUpCount, 0)
        XCTAssertEqual(sim.current, next)
        assertNoLeak(sim)

        // The next player can play at once; the old flip-back tick arrives later and changes nothing.
        try sim.send(.flip(0), as: next)
        let before = sim.state
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state, before, "stale flip-back tick is ignored")
        XCTAssertEqual(sim.current, next)
        XCTAssertTrue(sim.view.cells[0].faceUp)
    }

    func testOtherPlayerLeavingDuringPendingFlipBack() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 24)
        let p = try XCTUnwrap(sim.current)
        let next = seat(after: p, in: sim)
        let afterNext = seat(after: p, in: sim, by: 2)
        try sim.missOne(fireTick: false)
        try sim.playerLeft(next)
        XCTAssertTrue(sim.view.pendingFlipBack, "the mismatch still shows for everyone else")
        XCTAssertEqual(sim.view.faceUpCount, 2)
        XCTAssertThrowsError(try sim.send(.flip(0), as: afterNext))
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.current, afterNext, "the turn skips the player who left")
        XCTAssertFalse(sim.view.pendingFlipBack)
    }

    func testPairsOfPlayersWhoLeftStillCount() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 25)
        let leaver = try XCTUnwrap(sim.current)
        let stayer = seat(after: leaver, in: sim)
        try sim.match(5)
        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.current, stayer)
        XCTAssertEqual(sim.view.pairs(of: leaver), 5)
        XCTAssertEqual(MemoryMatchPresentation.badges(sim.view)[leaver], "Left · 5")
        // The last player keeps every turn (even after a miss) and finishes the board.
        try sim.missOne()
        XCTAssertEqual(sim.current, stayer)
        try sim.match(3)
        try sim.fireScheduledTick()
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [leaver], "their 5 pairs still beat 3")
        XCTAssertEqual(result.standings.first { $0.playerID == leaver }?.detail, "5 pairs · left early")
        XCTAssertEqual(result.standings.first { $0.playerID == stayer }?.score, 3)
    }

    func testEveryoneLeavingEndsTheGame() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 26)
        try sim.matchOne()
        try sim.missOne(fireTick: false)
        for (i, id) in sim.ids.enumerated() {
            XCTAssertNil(sim.result)
            try sim.playerLeft(id)
            if i < 2 { XCTAssertNotNil(sim.current) }
        }
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.headline, "Everyone left the game")
        XCTAssertEqual(result.standings.count, 3)
        XCTAssertEqual(result.standings.first?.score, 1)
        XCTAssertNil(sim.current)
        // A late tick after the end changes nothing.
        let before = sim.state
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state, before)
    }

    func testSoloPlayerLeaving() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 1, seed: 27)
        try sim.match(2)
        try sim.missOne()
        try sim.playerLeft(sim[0])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.headline, "Stopped after 3 moves")
        XCTAssertEqual(result.standings.first?.detail, "2 of 8 pairs found")
    }

    func testLeavingDuringTheCelebration() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 2, seed: 28)
        try sim.match(3)
        try sim.missOne()
        let finisher = try XCTUnwrap(sim.current)
        try sim.match(5)
        XCTAssertTrue(sim.view.isComplete)
        let other = seat(after: finisher, in: sim)
        try sim.playerLeft(other)
        XCTAssertNil(sim.result, "the celebration still plays out")
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.result?.winners, [finisher])

        // If everybody leaves during the celebration, the finished board still counts.
        var sim2 = GameSimulator<MemoryMatch>(playerCount: 2, seed: 28)
        try sim2.match(8)
        try sim2.playerLeft(sim2[0])
        try sim2.playerLeft(sim2[1])
        let result = try XCTUnwrap(sim2.result)
        XCTAssertTrue(result.headline.hasSuffix("wins with 8 pairs!"))
    }

    func testLeavingIsIdempotentAndIgnoresStrangersAndFinishedGames() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 29)
        let p = try XCTUnwrap(sim.current)
        let other = seat(after: p, in: sim)
        try sim.playerLeft(other)
        let afterFirst = sim.state
        try sim.playerLeft(other)
        try sim.playerLeft(PlayerID("stranger"))
        XCTAssertEqual(sim.state, afterFirst)

        var done = GameSimulator<MemoryMatch>(playerCount: 2, seed: 29)
        try done.playToEnd()
        let finished = done.state
        let result = done.result
        try done.playerLeft(done[0])
        XCTAssertEqual(done.state, finished)
        XCTAssertEqual(done.result, result)
    }
}
