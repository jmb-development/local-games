import XCTest
import GameCore
import Cards
@testable import CrazyEights

final class CrazyEightsFlowTests: XCTestCase {

    // MARK: Full games

    func testFullGamesReachAResult() throws {
        for players in [2, 3, 4, 6] {
            for seed in [UInt64(1), 2, 77] {
                var sim = GameSimulator<C8>(playerCount: players, seed: seed)
                var steps = 0
                while try botStep(&sim) {
                    steps += 1
                    assertConserved(sim.state)
                    if steps > 5_000 { break }
                }
                let result = try XCTUnwrap(sim.result, "\(players) players, seed \(seed) never finished")
                XCTAssertEqual(result.standings.count, players)
                XCTAssertEqual(result.standings.first?.rank, 1)
                XCTAssertEqual(Set(result.standings.map(\.playerID)), Set(sim.ids))
                XCTAssertFalse(result.headline.contains("p1"), "headlines use names, not IDs")
                if sim.state.endReason == .emptiedHand {
                    let winner = try XCTUnwrap(result.winners.first)
                    XCTAssertEqual(result.winners.count, 1)
                    XCTAssertEqual(sim.privateView(for: winner).hand, [])
                    XCTAssertEqual(result.headline, "\(sim.state.names[winner]!) wins!")
                    XCTAssertTrue(sim.effects.contains(.haptic(.success, players: [winner])))
                }
                // Turn-change haptics went to whoever was next.
                XCTAssertTrue(sim.effects.contains { if case .haptic(.light, let p) = $0 { return p.count == 1 } else { return false } })
            }
        }
    }

    func testMostGamesEndWithSomeoneGoingOut() throws {
        var wentOut = 0, total = 0, longest = 0
        for players in 2...6 {
            for seed in UInt64(100)..<UInt64(112) {
                var sim = GameSimulator<C8>(playerCount: players, seed: seed)
                var steps = 0
                while try botStep(&sim), steps < 5_000 { steps += 1 }
                XCTAssertNotNil(sim.result)
                total += 1
                longest = max(longest, steps)
                if sim.state.endReason == .emptiedHand { wentOut += 1 }
            }
        }
        XCTAssertGreaterThanOrEqual(Double(wentOut) / Double(total), 0.9, "\(wentOut) of \(total)")
        XCTAssertLessThan(longest, 2_000, "games stay a sensible length")
    }

    func testStandingsRankOthersByFewerCards() throws {
        var s = craftedState(hands: ["2H", "4D 5D 6D", "7C", "9S 10S JS"], top: "9H", drawPile: "KC QC")
        let ids = s.seats
        _ = try C8.reduce(&s, .playerLeft(ids[3]))                     // Dev leaves: ranked last
        try act(&s, .play(card("2H"), declaredSuit: nil), as: ids[0])
        XCTAssertNil(C8.result(s), "celebrating first")
        _ = try C8.reduce(&s, .tick(elapsed: C8.celebrationDelay))
        let result = try XCTUnwrap(C8.result(s))
        XCTAssertEqual(result.headline, "Ava wins!")
        let byID = Dictionary(uniqueKeysWithValues: result.standings.map { ($0.playerID, $0) })
        XCTAssertEqual(byID[ids[0]]?.rank, 1)
        XCTAssertEqual(byID[ids[0]]?.detail, "No cards left")
        XCTAssertEqual(byID[ids[2]]?.rank, 2)
        XCTAssertEqual(byID[ids[2]]?.detail, "1 card left")
        XCTAssertEqual(byID[ids[1]]?.rank, 3)
        XCTAssertEqual(byID[ids[1]]?.detail, "3 cards left")
        XCTAssertEqual(byID[ids[3]]?.rank, 4)
        XCTAssertEqual(byID[ids[3]]?.detail, "Left the game")
        XCTAssertEqual(result.standings.map(\.playerID), [ids[0], ids[2], ids[1], ids[3]])
    }

    func testTiedLosersShareARank() throws {
        var s = craftedState(hands: ["2H", "4D 5D", "6C 7C"], top: "9H", drawPile: "KC")
        try act(&s, .play(card("2H"), declaredSuit: nil), as: s.seats[0])
        _ = try C8.reduce(&s, .tick(elapsed: 3))
        let ranks = try XCTUnwrap(C8.result(s)).standings.map(\.rank)
        XCTAssertEqual(ranks, [1, 2, 2])
    }

    // MARK: Celebration timer

    func testWinningCardIsCelebratedBeforeTheResult() throws {
        var s = craftedState(hands: ["2H", "4D 5D"], top: "9H", drawPile: "KH")
        let ava = s.seats[0], ben = s.seats[1]
        let effects = try act(&s, .play(card("2H"), declaredSuit: nil), as: ava)
        XCTAssertTrue(effects.contains(.scheduleTick(after: C8.celebrationDelay)))
        XCTAssertTrue(effects.contains(.haptic(.success, players: [ava])))
        XCTAssertFalse(effects.contains(.announce("Ava has one card left!")))
        let view = C8.publicView(s)
        XCTAssertEqual(view.winner, ava)
        XCTAssertTrue(view.isOver)
        XCTAssertNil(view.currentPlayer)
        XCTAssertEqual(view.lastEvent, "Ava played 2♥ and has no cards left!")
        XCTAssertNil(C8.result(s))
        XCTAssertFalse(C8.privateView(s, for: ben).canDraw)
        XCTAssertTrue(C8.privateView(s, for: ben).playable.isEmpty)

        _ = try C8.reduce(&s, .tick(elapsed: C8.celebrationDelay))
        XCTAssertEqual(C8.result(s)?.winners, [ava])
        // Late ticks are harmless.
        _ = try C8.reduce(&s, .tick(elapsed: 1))
        XCTAssertEqual(C8.result(s)?.winners, [ava])
    }

    func testSimulatorFiresTheCelebrationTick() throws {
        var sim = GameSimulator<C8>(playerCount: 2, seed: 5)
        while sim.publicView().winner == nil, !sim.isOver {
            try botStep(&sim)
        }
        if sim.state.endReason == .emptiedHand {
            XCTAssertEqual(sim.scheduledTick, C8.celebrationDelay)
            XCTAssertNil(sim.result)
            try sim.fireScheduledTick()
        }
        XCTAssertNotNil(sim.result)
    }

    func testTickWithoutWinnerDoesNothing() throws {
        var sim = GameSimulator<C8>(playerCount: 3, seed: 4)
        let before = sim.state
        try sim.tick(1)
        XCTAssertEqual(sim.state, before)
    }

    // MARK: Players leaving

    func testPlayerLeftReturnsCardsToTheBottomOfThePile() throws {
        var sim = GameSimulator<C8>(playerCount: 4, seed: 12)
        let current = try XCTUnwrap(sim.publicView().currentPlayer)
        let leaver = try XCTUnwrap(sim.ids.first { $0 != current })
        let leaverHand = sim.state.hands[leaver]!
        let pileBefore = sim.publicView().drawPileCount

        try sim.playerLeft(leaver)
        let view = sim.publicView()
        XCTAssertEqual(view.drawPileCount, pileBefore + leaverHand.count)
        XCTAssertEqual(Array(sim.state.drawPile.cards.suffix(leaverHand.count)), leaverHand, "at the bottom")
        XCTAssertFalse(view.seats.contains(leaver))
        XCTAssertNil(view.cardCount(of: leaver))
        XCTAssertEqual(view.currentPlayer, current, "someone else's turn is not disturbed")
        XCTAssertEqual(sim.privateView(for: leaver), C8.privateView(sim.state, for: PlayerID("nobody")))
        XCTAssertTrue(view.lastEvent.contains("left"))
        XCTAssertTrue(view.lastEvent.contains("5 cards go under the draw pile"))
        XCTAssertNil(sim.result)
        assertConserved(sim.state)
        XCTAssertThrowsError(try sim.send(.draw, as: leaver))
    }

    func testCurrentPlayerLeavingPassesTheTurnOn() throws {
        var s = craftedState(hands: ["2C 3C", "4D 5D", "6S 7S"], top: "9H", drawPile: "KH QC JD", turn: 1)
        let ava = s.seats[0], ben = s.seats[1], cleo = s.seats[2]
        try act(&s, .draw, as: ben)                                     // mid-turn, K♥ is playable
        XCTAssertEqual(s.drawnCard, card("KH"))
        let effects = try C8.reduce(&s, .playerLeft(ben))
        XCTAssertEqual(effects, [.haptic(.light, players: [cleo])])
        XCTAssertEqual(C8.publicView(s).currentPlayer, cleo)
        XCTAssertFalse(s.hasDrawnThisTurn)
        XCTAssertNil(s.drawnCard)
        XCTAssertEqual(Array(s.drawPile.cards.suffix(3)), cards("4D 5D KH"))

        // The last seat leaving on their turn wraps round to the first seat.
        let more = try C8.reduce(&s, .playerLeft(cleo))
        XCTAssertEqual(more, [.haptic(.success, players: [ava])], "the last player standing feels the win")
        XCTAssertEqual(s.turn, 0, "turn stays a valid seat index")
        XCTAssertEqual(C8.publicView(s).lastActor, cleo, "the event line shows who left")
        XCTAssertEqual(C8.result(s)?.winners, [ava], "one player left: they win")
        XCTAssertEqual(C8.result(s)?.headline, "Ava wins! Everyone else left.")
    }

    func testLastSeatLeavingWrapsTurnToFirstSeat() throws {
        var s = craftedState(hands: ["2C 3C", "4D 5D", "6S 7S"], top: "9H", drawPile: "KH", turn: 2)
        let effects = try C8.reduce(&s, .playerLeft(s.seats[2]))
        XCTAssertEqual(C8.publicView(s).currentPlayer, s.seats[0])
        XCTAssertEqual(effects, [.haptic(.light, players: [s.seats[0]])])
    }

    func testEarlierSeatLeavingKeepsTheSameCurrentPlayer() throws {
        var s = craftedState(hands: ["2C 3C", "4D 5D", "6S 7S"], top: "9H", drawPile: "KH", turn: 2)
        let cleo = s.seats[2]
        let effects = try C8.reduce(&s, .playerLeft(s.seats[0]))
        XCTAssertTrue(effects.isEmpty)
        XCTAssertEqual(C8.publicView(s).currentPlayer, cleo)
    }

    func testTwoPlayerGameEndsWhenOneLeaves() throws {
        var sim = GameSimulator<C8>(playerCount: 2, seed: 3)
        try botStep(&sim)
        try sim.playerLeft(sim[0])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[1]])
        XCTAssertEqual(result.standings.map(\.rank), [1, 2])
        XCTAssertEqual(result.standings.last?.detail, "Left the game")
        XCTAssertEqual(sim.publicView().winner, sim[1])
        // Leaving again, or after the end, is a no-op.
        let finished = sim.state
        try sim.playerLeft(sim[1])
        try sim.playerLeft(PlayerID("ghost"))
        XCTAssertEqual(sim.state, finished)
    }

    func testPlayersLeavingOneByOne() throws {
        var sim = GameSimulator<C8>(playerCount: 4, seed: 21)
        for _ in 0..<6 { try botStep(&sim) }
        try sim.playerLeft(sim[2])
        try botStep(&sim)
        try sim.playerLeft(sim[0])
        XCTAssertNil(sim.result)
        assertConserved(sim.state)
        try sim.playerLeft(sim[3])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[1]])
        XCTAssertEqual(result.standings.count, 4)
        XCTAssertEqual(result.standings.filter { $0.detail == "Left the game" }.count, 3)
    }

    func testPlayerLeavingDuringCelebrationFinishesAtOnce() throws {
        var s = craftedState(hands: ["2H", "4D 5D", "6S"], top: "9H", drawPile: "KH")
        let ava = s.seats[0], ben = s.seats[1]
        try act(&s, .play(card("2H"), declaredSuit: nil), as: ava)
        XCTAssertNil(C8.result(s))
        _ = try C8.reduce(&s, .playerLeft(ben))
        let result = try XCTUnwrap(C8.result(s))
        XCTAssertEqual(result.winners, [ava])
        XCTAssertEqual(result.headline, "Ava wins!")
    }

    func testWinnerLeavingDuringCelebrationKeepsTheWin() throws {
        var s = craftedState(hands: ["2H", "4D 5D", "6S"], top: "9H", drawPile: "KH")
        let ava = s.seats[0]
        try act(&s, .play(card("2H"), declaredSuit: nil), as: ava)
        _ = try C8.reduce(&s, .playerLeft(ava))
        XCTAssertEqual(C8.result(s)?.headline, "Ava wins!")
        XCTAssertTrue(C8.result(s)?.winners.contains(ava) == true)
    }

    func testTooFewPlayersAtStartEndsImmediately() {
        let solo = C8.initialState(players: .sample(1), seed: 1)
        XCTAssertEqual(C8.result(solo)?.winners, [PlayerID("p1")])
        let nobody = C8.initialState(players: [], seed: 1)
        XCTAssertEqual(C8.result(nobody)?.headline, "Everyone left the game")
        XCTAssertNil(C8.publicView(nobody).currentPlayer)
    }

    // MARK: Coding and secrecy

    func testCodableRoundTrip() throws {
        var sim = GameSimulator<C8>(playerCount: 3, seed: 8)
        for _ in 0..<10 { try botStep(&sim) }
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)

        let actions: [C8.Action] = [.play(card("8S"), declaredSuit: .hearts), .play(card("10D"), declaredSuit: nil), .draw, .pass]
        for a in actions {
            XCTAssertEqual(try GameCoding.decode(C8.Action.self, from: GameCoding.encode(a)), a)
        }
        let pub = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(C8.PublicView.self, from: GameCoding.encode(pub)), pub)
        let priv = sim.privateView(for: sim[0])
        XCTAssertEqual(try GameCoding.decode(C8.PrivateView.self, from: GameCoding.encode(priv)), priv)
    }

    func testViewEncodingIsDeterministic() throws {
        let sim = GameSimulator<C8>(playerCount: 5, seed: 31)
        let a = try GameCoding.encode(C8.publicView(sim.state))
        let b = try GameCoding.encode(C8.publicView(try sim.codableRoundTrip()))
        XCTAssertEqual(a, b, "the host only resends views whose bytes changed")
        let p1 = try GameCoding.encode(sim.privateView(for: sim[0]))
        let p2 = try GameCoding.encode(C8.privateView(try sim.codableRoundTrip(), for: sim[0]))
        XCTAssertEqual(p1, p2)
    }

    func testPublicViewNeverLeaksHands() throws {
        var sim = GameSimulator<C8>(playerCount: 4, seed: 99)
        for step in 0..<40 {
            let data = try GameCoding.encode(sim.publicView())
            let json = String(decoding: data, as: UTF8.self)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let allowed: Set<String> = ["seats", "cardCounts", "currentPlayer", "topCard", "currentSuit",
                                        "drawPileCount", "discardCount", "currentPlayerHasDrawn",
                                        "lastEvent", "lastActor", "moveNumber", "winner", "isOver"]
            XCTAssertTrue(Set(object.keys).isSubset(of: allowed), "unexpected public fields: \(object.keys)")
            XCTAssertNil(object["hands"])
            XCTAssertEqual((object["cardCounts"] as? [Int])?.count, sim.publicView().seats.count, "only counts")
            let hidden = sim.ids.flatMap { sim.state.hands[$0] ?? [] } + sim.state.drawPile.cards
                + sim.state.discardPile.dropLast()
            for c in hidden {
                XCTAssertFalse(json.contains("\"\(c.code)\""), "step \(step): \(c) leaked as a code")
            }
            for c in sim.ids.flatMap({ sim.state.hands[$0] ?? [] }) {
                XCTAssertFalse(sim.publicView().lastEvent.contains(c.description), "step \(step): \(c) named")
            }
            // Private views only ever show the owner's own cards.
            for id in sim.ids {
                let mine = sim.privateView(for: id)
                XCTAssertEqual(Set(mine.hand), Set(sim.state.hands[id] ?? []))
                XCTAssertTrue(Set(mine.playable).isSubset(of: Set(mine.hand)))
                if id != sim.publicView().currentPlayer { XCTAssertTrue(mine.playable.isEmpty) }
            }
            guard try botStep(&sim) else { break }
        }
    }

    func testDrawnCardStaysSecret() throws {
        var s = craftedState(hands: ["2C 3C", "4D 5D"], top: "9H", drawPile: "KH 7S")
        let ava = s.seats[0], ben = s.seats[1]
        try act(&s, .draw, as: ava)
        let json = String(decoding: try GameCoding.encode(C8.publicView(s)), as: UTF8.self)
        XCTAssertFalse(json.contains("KH"))
        XCTAssertFalse(json.contains("K♥"))
        XCTAssertNil(C8.privateView(s, for: ben).drawnCard)
        XCTAssertFalse(C8.privateView(s, for: ben).hand.contains(card("KH")))
        XCTAssertEqual(C8.privateView(s, for: ava).drawnCard, card("KH"))
    }

    func testPrivateHandIsSortedBySuitThenRank() {
        let s = craftedState(hands: ["2D KS 3H AS 9C 3S", "4D"], top: "9H", drawPile: "KH")
        XCTAssertEqual(C8.privateView(s, for: s.seats[0]).hand, cards("3S KS AS 3H 9C 2D"))
        XCTAssertEqual(C8.privateView(s, for: s.seats[0]).playable, cards("3H 9C"))
    }
}
