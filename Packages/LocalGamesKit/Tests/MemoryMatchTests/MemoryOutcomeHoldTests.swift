import XCTest
import GameCore
@testable import MemoryMatch

/// A turn's outcome shows when the second card has turned over, not when the host's view arrives.
final class MemoryOutcomeHoldTests: XCTestCase {
    private typealias Sim = GameSimulator<MemoryMatch>
    private typealias Look = MemoryMatchPresentation

    /// Two cards already sent to the screen: the first settled, the second just arrived.
    private func turn(_ sim: inout Sim, _ hold: inout MemoryOutcomeHold, _ pair: (Int, Int)) throws {
        let p = try XCTUnwrap(sim.current)
        try sim.send(.flip(pair.0), as: p)
        hold.receive(sim.view)
        XCTAssertEqual(hold.shown, sim.view, "a first card has no outcome to hold")
        try sim.send(.flip(pair.1), as: p)
        hold.receive(sim.view)
    }

    private func looks(_ hold: MemoryOutcomeHold, _ pair: (Int, Int)) -> [Look.CardLook] {
        [pair.0, pair.1].map { Look.cardLook(hold.shown.cells[$0], in: hold.shown) }
    }

    func testAPairShowsOnlyOnceItsSecondCardHasLanded() throws {
        var sim = Sim(playerCount: 2, seed: 5)
        let me = try XCTUnwrap(sim.current)
        var hold = MemoryOutcomeHold(sim.view)
        let start = hold.shown
        let pair = try XCTUnwrap(sim.faceDownPair())
        try turn(&sim, &hold, pair)

        XCTAssertTrue(hold.isHolding)
        XCTAssertEqual(looks(hold, pair), [.faceUp, .faceUp], "both pictures up, no finder's band yet")
        XCTAssertNotNil(hold.shown.cells[pair.1].symbol, "the picture is there to turn over")
        XCTAssertEqual(Look.badges(hold.shown), Look.badges(start))
        XCTAssertNil(Look.eventText(hold.shown, me: me, name: \.rawValue))
        XCTAssertEqual(Look.banner(hold.shown, me: me, isSolo: false), .myTurn(firstCardUp: true, solo: false))
        XCTAssertEqual(hold.shown.pairsLeft, start.pairsLeft)
        XCTAssertNil(hold.landed, "no haptic yet")

        hold.land()
        XCTAssertEqual(hold.shown, sim.view)
        XCTAssertEqual(looks(hold, pair), [.matched, .matched])
        let landed = try XCTUnwrap(hold.landed)
        XCTAssertEqual(Look.outcomeHaptic(landed, me: me), .success)
        XCTAssertNil(Look.outcomeHaptic(landed, me: try XCTUnwrap(sim.ids.first { $0 != me })))
    }

    func testAMissShowsOnlyOnceItsSecondCardHasLanded() throws {
        var sim = Sim(playerCount: 2, seed: 6)
        let me = try XCTUnwrap(sim.current)
        var hold = MemoryOutcomeHold(sim.view)
        let pair = try XCTUnwrap(sim.faceDownMismatch())
        try turn(&sim, &hold, pair)
        XCTAssertEqual(looks(hold, pair), [.faceUp, .faceUp])
        XCTAssertNil(Look.eventText(hold.shown, me: me, name: \.rawValue))

        hold.land()
        XCTAssertEqual(looks(hold, pair), [.miss, .miss])
        XCTAssertEqual(Look.outcomeHaptic(try XCTUnwrap(hold.landed), me: me), .light)
        // There is time to look at it before the host turns the cards back over.
        XCTAssertGreaterThan(MemoryMatch.flipBackDelay, Look.cardFlipDuration * 2)
        try sim.fireScheduledTick()
        hold.receive(sim.view)
        XCTAssertEqual(hold.shown, sim.view)
    }

    func testTheNextTurnCanStartBeforeTheOutcomeShows() throws {
        var sim = Sim(playerCount: 2, seed: 5)
        let me = try XCTUnwrap(sim.current)
        var hold = MemoryOutcomeHold(sim.view)
        let first = try XCTUnwrap(sim.faceDownPair())
        try turn(&sim, &hold, first)
        let second = try XCTUnwrap(sim.faceDownPair())
        XCTAssertTrue(hold.isHolding)
        XCTAssertTrue(Look.canFlip(hold.live, index: second.0, me: me, inFlight: []), "a pair goes straight on")

        // The third card turns up while the pair is still landing.
        try sim.send(.flip(second.0), as: me)
        hold.receive(sim.view)
        XCTAssertTrue(hold.isHolding)
        XCTAssertEqual(looks(hold, first), [.faceUp, .faceUp])
        XCTAssertEqual(Look.cardLook(hold.shown.cells[second.0], in: hold.shown), .faceUp)

        // A fourth, quicker than the landing: the first pair shows now, the second one waits its own turn.
        try sim.send(.flip(second.1), as: me)
        hold.receive(sim.view)
        XCTAssertEqual(looks(hold, first), [.matched, .matched])
        XCTAssertEqual(looks(hold, second), [.faceUp, .faceUp])
        XCTAssertEqual(hold.shown.pairs(of: me), 1)
        XCTAssertEqual(hold.landed?.event.serial, 1)
        hold.land()
        XCTAssertEqual(hold.shown.pairs(of: me), 2)
        XCTAssertEqual(hold.landed?.event.serial, 2)
    }

    func testTheClearedBoardWaitsForTheLastCard() throws {
        var sim = Sim(playerCount: 2, seed: 12)
        let me = try XCTUnwrap(sim.current)
        try sim.match(7)
        var hold = MemoryOutcomeHold(sim.view)
        try turn(&sim, &hold, try XCTUnwrap(sim.faceDownPair()))
        XCTAssertTrue(sim.view.isComplete)
        XCTAssertFalse(hold.shown.isComplete, "no confetti over a card still turning")
        XCTAssertEqual(Look.banner(hold.shown, me: me, isSolo: false), .myTurn(firstCardUp: true, solo: false))
        XCTAssertGreaterThan(MemoryMatch.celebrationDelay, Look.cardFlipDuration + 1, "and time to see it after")
        hold.land()
        XCTAssertTrue(hold.shown.isComplete)
        let landed = try XCTUnwrap(hold.landed)
        for p in sim.ids { XCTAssertEqual(Look.outcomeHaptic(landed, me: p), .success, "everyone feels the end") }
    }

    func testSomeoneLeavingWhileACardTurnsOver() throws {
        var sim = Sim(playerCount: 3, seed: 6)
        let me = try XCTUnwrap(sim.current)
        var hold = MemoryOutcomeHold(sim.view)
        let pair = try XCTUnwrap(sim.faceDownMismatch())
        try turn(&sim, &hold, pair)
        try sim.playerLeft(me)
        hold.receive(sim.view)
        XCTAssertEqual(looks(hold, pair), [.faceDown, .faceDown])
        XCTAssertEqual(hold.shown.currentPlayer, sim.current, "the turn has moved on")
        hold.land()
        XCTAssertEqual(hold.shown, sim.view)
        let landed = try XCTUnwrap(hold.landed)
        for p in sim.ids where p != me { XCTAssertNil(Look.outcomeHaptic(landed, me: p), "their miss is only theirs to feel") }
    }

    func testSomeoneElseLeavingWhileMyPairTurnsOver() throws {
        for last in [false, true] {
            var sim = Sim(playerCount: 2, seed: 5)
            let me = try XCTUnwrap(sim.current)
            let other = try XCTUnwrap(sim.ids.first { $0 != me })
            if last { try sim.match(7) }
            var hold = MemoryOutcomeHold(sim.view)
            let pair = try XCTUnwrap(sim.faceDownPair())
            try turn(&sim, &hold, pair)
            try sim.playerLeft(other)
            hold.receive(sim.view)
            XCTAssertTrue(hold.isHolding)
            XCTAssertNil(hold.landed, "still turning over")
            XCTAssertEqual(looks(hold, pair), [.faceUp, .faceUp])
            hold.land()
            XCTAssertEqual(hold.shown, sim.view)
            let landed = try XCTUnwrap(hold.landed, "I still feel my pair")
            XCTAssertEqual(landed.event.kind, .match)
            XCTAssertEqual(landed.clearedBoard, last)
            XCTAssertEqual(Look.outcomeHaptic(landed, me: me), .success)
        }
    }

    func testJoiningMidGameHoldsNothing() throws {
        var sim = Sim(playerCount: 2, seed: 5)
        try sim.matchOne()
        let hold = MemoryOutcomeHold(sim.view)
        XCTAssertFalse(hold.isHolding)
        XCTAssertEqual(hold.shown, sim.view)
        // And a new match on the same screen starts clean.
        var next = hold
        next.receive(Sim(playerCount: 2, seed: 9).view)
        XCTAssertFalse(next.isHolding)
        XCTAssertEqual(next.shown.pairsLeft, 8)
    }
}
