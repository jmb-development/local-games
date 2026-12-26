import XCTest
import GameCore
@testable import PartyBoard

/// Minigame payouts, standings, idle timeouts, illegal actions,
/// players leaving, coding and view cost.
final class PartyBoardFlowTests: XCTestCase {

    // MARK: Payouts and standings

    func testMinigamePayoutAndTies() {
        let ids = [PlayerID("a"), PlayerID("b"), PlayerID("c"), PlayerID("d")]
        let outcomes: [PlayerID: MiniOutcome] = [
            ids[0]: MiniOutcome(score: 5, detail: ""), ids[1]: MiniOutcome(score: 9, detail: ""),
            ids[2]: MiniOutcome(score: 5, detail: ""), ids[3]: MiniOutcome(score: 1, detail: ""),
        ]
        let lines = PB.rank(outcomes, order: ids)
        XCTAssertEqual(lines.map(\.player), [ids[1], ids[0], ids[2], ids[3]])
        XCTAssertEqual(lines.map(\.place), [1, 2, 2, 4])
        XCTAssertEqual(lines.map(\.crumbs), [10, 6, 6, 2])
    }

    func testMinigameResultsPayCrumbsAndCountWins() throws {
        var t = Table(players: 3)
        t.forceMinigame(.crumbGrab)
        guard case var .crumbGrab(game)? = t.state.mini else { return XCTFail("no game") }
        game.points = [t[0]: 4, t[1]: 9, t[2]: 1]
        t.state.mini = .crumbGrab(game)
        t.effects += PB.endMinigame(&t.state)
        XCTAssertEqual(t.state.racer(t[1]).crumbs, PB.startingCrumbs + 10)
        XCTAssertEqual(t.state.racer(t[0]).crumbs, PB.startingCrumbs + 6)
        XCTAssertEqual(t.state.racer(t[2]).crumbs, PB.startingCrumbs + 4)
        XCTAssertEqual(t.state.racer(t[1]).minigameWins, 1)
    }

    func testStandingsBySpoonsThenCrumbs() {
        var t = Table(players: 4)
        t.state.racers[t[0]]?.spoons = 3
        t.state.racers[t[1]]?.spoons = 4
        t.state.racers[t[2]]?.spoons = 3
        t.state.racers[t[2]]?.crumbs = 30
        t.state.racers[t[3]]?.spoons = 3
        t.state.racers[t[3]]?.crumbs = 30
        PB.finish(&t.state, reason: .completed)
        let result = try! XCTUnwrap(t.result)
        XCTAssertEqual(result.winners, [t[1]])
        let ranks = Dictionary(uniqueKeysWithValues: result.standings.map { ($0.playerID, $0.rank) })
        XCTAssertEqual(ranks[t[2]], 2)
        XCTAssertEqual(ranks[t[3]], 2)
        XCTAssertEqual(ranks[t[0]], 4)
        XCTAssertEqual(result.standings.first?.score, 4)
        XCTAssertTrue(result.headline.contains("Ben"))
    }

    // MARK: Idle players never stall

    func testAnAllIdleTableStillFinishes() {
        var t = Table(players: 3, seed: 21)
        t.advance(until: { _ in false }, limit: 60 * 60)
        XCTAssertTrue(t.isOver)
        XCTAssertEqual(t.state.endReason, .completed)
        XCTAssertEqual(t.state.round, PB.fullRounds)
        // Everyone rolled every round automatically.
        for id in t.ids { XCTAssertGreaterThanOrEqual(t.state.racer(id).moved, PB.fullRounds) }
    }

    func testIdleRollTimesOut() {
        var t = Table(players: 2)
        XCTAssertEqual(t.view.secs, Int(PB.rollTimeout))
        t.advance(PB.rollTimeout - 0.2)
        XCTAssertEqual(t.state.phase, .roll)
        t.advance(0.3)
        XCTAssertEqual(t.state.phase, .rolling)
        XCTAssertFalse(t.state.dice.isEmpty)
    }

    func testSomeoneWhoIsAwayGetsShortTimers() throws {
        var t = Table(players: 2)
        t.state.racers[t[0]]?.missed = 2
        t.state.movedThisRound = []
        _ = PB.nextTurn(&t.state)
        t.advance(PB.awayTimeout + 0.1)
        XCTAssertEqual(t.state.phase, .rolling)
        let second = t[1]
        t.advance(until: { $0.phase == .roll && $0.turn == second }, limit: 60)
        XCTAssertEqual(t.view.secs, Int(PB.rollTimeout), "only for them")
        t.state.racers[t[1]]?.missed = 5
        try t.send(.roll, as: t[1])
        XCTAssertEqual(t.state.racer(t[1]).missed, 0, "back at the table")
    }

    // MARK: Illegal actions

    func testIllegalActions() throws {
        var t = Table(players: 3)
        let (a, b) = (t[0], t[1])
        XCTAssertThrowsError(try t.send(.roll, as: b)) { XCTAssertEqual($0 as? GameError, .notYourTurn) }
        XCTAssertThrowsError(try t.send(.roll, as: PlayerID("ghost"))) { XCTAssertEqual($0 as? GameError, .unknownPlayer) }
        XCTAssertThrowsError(try t.send(.use(.cup, on: nil, number: 3), as: a), "not theirs to use")
        XCTAssertThrowsError(try t.send(.pick(0, ask: 0), as: b))
        XCTAssertThrowsError(try t.send(.stick(x: .nan, y: 0, seq: 1), as: a))
        XCTAssertThrowsError(try t.send(.stick(x: 4, y: 0, seq: 1), as: a))
        // Stray minigame inputs on the board are dropped quietly (they can trail a finished game).
        XCTAssertNoThrow(try t.send(.stick(x: 0.5, y: 0, seq: 1), as: a))
        XCTAssertNoThrow(try t.send(.taps(3), as: a))
        try t.send(.roll, as: a)
        XCTAssertThrowsError(try t.send(.roll, as: a), "already rolled")
        t.leave(b)
        XCTAssertThrowsError(try t.send(.roll, as: b)) { XCTAssertEqual(($0 as? GameError)?.message, "You've left this game") }
        PB.finish(&t.state, reason: .completed)
        XCTAssertThrowsError(try t.send(.roll, as: a)) { XCTAssertEqual($0 as? GameError, .gameOver) }
    }

    func testRejectedActionsDontChangeState() throws {
        var t = Table(players: 2)
        let before = try GameCoding.encode(t.state)
        XCTAssertThrowsError(try t.send(.roll, as: t[1]))
        XCTAssertThrowsError(try t.send(.use(.swap, on: t[1], number: nil), as: t[0]))
        XCTAssertEqual(try GameCoding.encode(t.state), before)
    }

    // MARK: Leaving

    func testCurrentPlayerLeavesMidTurn() throws {
        var t = Table(players: 3)
        try t.send(.roll, as: t[0])
        t.leave(t[0])
        XCTAssertEqual(t.state.turn, t[1])
        XCTAssertEqual(t.state.phase, .roll)
        XCTAssertNil(t.view.seat(t[0]))
        try t.playToMinigame()
        XCTAssertEqual(t.state.mini.map { _ in t.state.active }, [t[1], t[2]])
    }

    func testOtherPlayerLeavesMidBoard() throws {
        var t = Table(players: 3)
        t.leave(t[2])
        XCTAssertEqual(t.state.turn, t[0])
        try t.playToMinigame()
        XCTAssertEqual(t.state.movedThisRound, [t[0], t[1]])
    }

    func testAChoiceIsPutAgainWithoutSomeoneWhoLeft() throws {
        var t = Table(players: 3)
        t.land(t[0], on: t.space(.duel))
        let old = try XCTUnwrap(t.state.ask)
        t.leave(t[2])
        XCTAssertEqual(t.state.ask?.options.map(\.player), [t[1]])
        try t.send(.pick(1, ask: old.seq), as: t[0])
        XCTAssertEqual(t.state.phase, .ask, "the old question is gone")
        try t.pick(0, as: t[0])
        XCTAssertEqual(t.state.phase, .event)
    }

    func testLeavingDuringTheFloodGoesOnToTheNextTurn() {
        var t = Table(players: 3)
        t.state.trickIn = 0
        t.effects += PB.endTurn(&t.state)
        XCTAssertEqual(t.state.phase, .event)
        t.leave(t[0])
        XCTAssertEqual(t.state.phase, .roll)
        XCTAssertEqual(t.state.turn, t[1])
        XCTAssertNil(t.state.trickIn)
    }

    func testLeavingMidRealtimeMinigame() {
        var t = Table(players: 3)
        t.forceMinigame(.crumbGrab)
        t.advance(2)
        t.leave(t[1])
        t.advance(until: { $0.phase == .miniResults }, limit: 30)
        XCTAssertEqual(Set(t.state.miniResults.map(\.player)), [t[0], t[2]])
        guard case let .crumbGrab(v)? = t.view.mini?.view else { return XCTFail("no view") }
        XCTAssertEqual(v.bodies.map(\.id), [t[0], t[2]])
    }

    func testDownToOnePlayerEndsTheGame() {
        var t = Table(players: 2)
        t.leave(t[1])
        XCTAssertEqual(t.state.phase, .finished)
        XCTAssertEqual(t.state.endReason, .playersLeft)
        XCTAssertEqual(t.result?.winners, [t[0]])
        t.leave(t[0])   // after the end: ignored
        XCTAssertEqual(t.result?.standings.count, 1)
    }

    // MARK: Coding and views

    func testCodableRoundTripThroughoutAMatch() throws {
        var sim = GameSimulator<PartyBoard>(playerCount: 4, seed: 12)
        var checked = Set<PB.Phase>()
        var n = 0
        while !sim.isOver, n < 20 * 60 * 30 {
            n += 1
            if let who = sim.state.turn, sim.state.phase == .roll { try sim.send(.roll, as: who) }
            if let who = sim.state.turn, let ask = sim.state.ask { try sim.send(.pick(0, ask: ask.seq), as: who) }
            if sim.state.phase == .miniPlay { try? sim.send(.stick(x: 0.3, y: -0.2, seq: n), as: sim[0]) }
            try sim.tick(0.05)
            if checked.insert(sim.state.phase).inserted {
                // The decoded state is the same game: same views now and after the same inputs.
                var copy = try sim.codableRoundTrip()
                var original = sim.state
                for step in 0..<60 {
                    XCTAssertEqual(PB.publicView(copy), PB.publicView(original), "\(sim.state.phase) step \(step)")
                    XCTAssertEqual(PB.privateView(copy, for: sim[1]), PB.privateView(original, for: sim[1]))
                    _ = try PB.reduce(&copy, .tick(elapsed: 0.05))
                    _ = try PB.reduce(&original, .tick(elapsed: 0.05))
                }
                let pub = try GameCoding.encode(sim.publicView())
                XCTAssertEqual(try GameCoding.decode(PB.PublicView.self, from: pub), sim.publicView())
                let priv = try GameCoding.encode(sim.privateView(for: sim[1]))
                XCTAssertEqual(try GameCoding.decode(PB.PrivateView.self, from: priv), sim.privateView(for: sim[1]))
            }
        }
        XCTAssertTrue(sim.isOver)
        XCTAssertTrue(checked.isSuperset(of: [.opening, .roll, .rolling, .moving, .event, .miniIntro, .miniPlay, .miniResults,
                                               .rush, .finale, .finished]))
    }

    func testEveryMinigameStateRoundTrips() throws {
        for kind in MinigameKind.allCases {
            var t = Table(players: 4, seed: 3)
            t.forceMinigame(kind)
            t.advance(1.5)
            let data = try GameCoding.encode(t.state)
            var back = try GameCoding.decode(PB.State.self, from: data)
            XCTAssertEqual(back.mini?.kind, kind)
            for _ in 0..<40 {
                XCTAssertEqual(PB.publicView(back), PB.publicView(t.state), "\(kind)")
                _ = try PB.reduce(&back, .tick(elapsed: 0.05))
                t.tick()
            }
        }
    }

    func testQuietBoardIsNotResentEveryTick() throws {
        var t = Table(players: 4)
        var encodings: [Data] = []
        for _ in 0..<100 {   // 5 s of idle roll timer
            t.tick()
            encodings.append(try GameCoding.encode(t.view))
        }
        var changes = 0
        for i in 1..<encodings.count where encodings[i] != encodings[i - 1] { changes += 1 }
        XCTAssertLessThanOrEqual(changes, 6, "only the whole-second countdown changes")
    }

    func testTimingMinigamesAreQuietBetweenTaps() throws {
        for kind in MinigameKind.allCases where !kind.isRealtime {
            var t = Table(players: 4)
            t.forceMinigame(kind)
            var last = try GameCoding.encode(t.view)
            var changes = 0
            for _ in 0..<60 {   // 3 s with nobody tapping
                t.tick()
                let now = try GameCoding.encode(t.view)
                if now != last { changes += 1 }
                last = now
            }
            XCTAssertLessThanOrEqual(changes, 4, "\(kind): only the whole-second countdown should change")
        }
    }

    func testRealtimeViewsStaySmall() throws {
        var t = Table(players: 6, seed: 2)
        for kind in MinigameKind.allCases where kind.isRealtime {
            t.forceMinigame(kind)
            t.advance(12)
            let bytes = try GameCoding.encode(t.view).count
            XCTAssertLessThan(bytes, 1800, "\(kind) view is \(bytes) bytes")
        }
    }

    func testATrapGoesWithWhoeverLaidIt() {
        var t = Table(players: 3)
        t.state.traps = [.init(space: 4, owner: t[1]), .init(space: 6, owner: t[2])]
        _ = PB.playerLeft(t[1], state: &t.state)
        XCTAssertEqual(t.state.traps.map(\.space), [6])
    }
}
