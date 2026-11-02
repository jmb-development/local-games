import XCTest
import GameCore
@testable import PartyBoard

/// Turn flow, the scoring loop (minigame payouts, bake-offs, awards, standings), idle timeouts, illegal actions,
/// players leaving, coding and view cost.
final class PartyBoardFlowTests: XCTestCase {

    // MARK: Turn flow

    func testSeatOrderThenMinigameForEveryone() throws {
        var t = Table(players: 3, seed: 4)
        var movers: [PlayerID] = []
        try t.playToMinigame()
        movers = t.state.movedThisRound
        XCTAssertEqual(movers, t.ids)
        XCTAssertEqual(t.state.phase, .miniIntro)
        XCTAssertNil(t.state.turn)
        let panel = try XCTUnwrap(t.view.mini)
        XCTAssertNil(panel.view, "the intro shows only the card")
        XCTAssertEqual(panel.seq, 1)
        t.advance(PB.miniIntroSeconds + 0.05)
        XCTAssertEqual(t.state.phase, .miniPlay)
        XCTAssertNotNil(t.view.mini?.view)
        t.advance(until: { $0.phase == .miniResults }, limit: 40)
        XCTAssertEqual(t.view.mini?.results.count, 3)
        t.advance(until: { $0.phase == .roll }, limit: 10)
        XCTAssertEqual(t.state.round, 2)
        XCTAssertEqual(t.state.turn, t[0])
        XCTAssertEqual(t.state.movedThisRound, [])
    }

    func testMinigamesDontRepeatUntilThePoolIsUsed() {
        var t = Table(players: 2, seed: 8)
        var seen: [MinigameKind] = []
        for _ in 0..<MinigameKind.allCases.count {
            seen.append(PB.drawMinigame(&t.state))
        }
        XCTAssertEqual(Set(seen), Set(MinigameKind.allCases))
        t.state.mini = MiniState(kind: seen.last!, players: t.ids, rng: &t.state.rng)
        let next = PB.drawMinigame(&t.state)
        XCTAssertNotEqual(next, seen.last, "a new bag never opens with the game just played")
    }

    func testMinigamePayoutAndTies() {
        let ids = [PlayerID("a"), PlayerID("b"), PlayerID("c"), PlayerID("d")]
        let outcomes: [PlayerID: MiniOutcome] = [
            ids[0]: MiniOutcome(score: 5, detail: ""), ids[1]: MiniOutcome(score: 9, detail: ""),
            ids[2]: MiniOutcome(score: 5, detail: ""), ids[3]: MiniOutcome(score: 1, detail: ""),
        ]
        let lines = PB.rank(outcomes, order: ids)
        XCTAssertEqual(lines.map(\.player), [ids[1], ids[0], ids[2], ids[3]])
        XCTAssertEqual(lines.map(\.place), [1, 2, 2, 4])
        XCTAssertEqual(lines.map(\.crumbs), [10, 6, 6, 3])
    }

    func testMinigameResultsPayCrumbsAndCountWins() throws {
        var t = Table(players: 3)
        t.forceMinigame(.whiskRace)
        t.advance(4)
        try t.send(.taps(40), as: t[1])
        try t.send(.taps(20), as: t[0])
        t.advance(until: { $0.phase == .miniResults }, limit: 12)
        XCTAssertEqual(t.state.racer(t[1]).crumbs, PB.startingCrumbs + 10)
        XCTAssertEqual(t.state.racer(t[0]).crumbs, PB.startingCrumbs + 6)
        XCTAssertEqual(t.state.racer(t[2]).crumbs, PB.startingCrumbs + 4)
        XCTAssertEqual(t.state.racer(t[1]).minigameWins, 1)
    }

    // MARK: Bake-off

    func enterBakeOff(_ t: inout Table, round: Int = 4) {
        t.state.round = round
        t.state.phase = .miniResults
        t.state.deadline = t.state.clock
        t.tick()
        XCTAssertEqual(t.state.phase, .bakeOff)
    }

    func testBakeOffHighestBidWinsAndOnlyTheWinnerPays() throws {
        var t = Table(players: 3)
        enterBakeOff(&t)
        let jar = t.state.jar
        try t.send(.bid(7), as: t[0])
        XCTAssertEqual(t.view.bake?.bidders, [t[0]])
        XCTAssertEqual(t.privateView(t[0]).myBid, 7)
        XCTAssertNil(t.privateView(t[1]).myBid)
        XCTAssertThrowsError(try t.send(.bid(3), as: t[0]), "one bid each")
        XCTAssertThrowsError(try t.send(.bid(-1), as: t[1]))
        XCTAssertThrowsError(try t.send(.bid(PB.startingCrumbs + 1), as: t[1]))
        try t.send(.bid(4), as: t[1])
        try t.send(.bid(0), as: t[2])
        XCTAssertEqual(t.state.phase, .bakeResults)
        XCTAssertEqual(t.state.bakeResult?.winner, t[0])
        XCTAssertEqual(t.state.racer(t[0]).spoons, 1)
        XCTAssertEqual(t.state.racer(t[0]).crumbs, PB.startingCrumbs - 7)
        XCTAssertEqual(t.state.racer(t[1]).crumbs, PB.startingCrumbs)
        XCTAssertEqual(t.state.jar, jar + 7)
        XCTAssertEqual(t.view.bake?.result?.bids.map(\.bid), [7, 4, 0])
        t.advance(PB.bakeResultsSeconds + 0.1)
        XCTAssertEqual(t.state.round, 5)
        XCTAssertEqual(t.state.phase, .roll)
    }

    func testBakeOffTieGoesToFewerSpoons() throws {
        var t = Table(players: 3)
        t.state.racers[t[0]]?.spoons = 2
        enterBakeOff(&t)
        try t.send(.bid(5), as: t[0])
        try t.send(.bid(5), as: t[1])
        try t.send(.bid(1), as: t[2])
        XCTAssertEqual(t.state.bakeResult?.winner, t[1])
    }

    func testBakeOffNobodyBids() {
        var t = Table(players: 2)
        enterBakeOff(&t)
        t.advance(PB.bidTimeout + 0.1)
        XCTAssertEqual(t.state.phase, .bakeResults)
        XCTAssertNil(t.state.bakeResult?.winner)
        XCTAssertEqual(t.state.racer(t[0]).spoons, 0)
    }

    func testGrandBakeOffIsWorthTwoAndLeadsToAwards() throws {
        var t = Table(players: 2)
        enterBakeOff(&t, round: PB.totalRounds)
        XCTAssertEqual(t.view.bake?.stake, 2)
        XCTAssertEqual(t.view.bake?.isGrand, true)
        try t.send(.bid(3), as: t[0])
        try t.send(.bid(2), as: t[1])
        XCTAssertGreaterThanOrEqual(t.state.racer(t[0]).spoons, 2)
        t.advance(PB.bakeResultsSeconds + 0.1)
        XCTAssertEqual(t.state.phase, .awards)
        XCTAssertEqual(t.view.awards?.count, PB.awardCount)
        XCTAssertNil(t.result)
        t.advance(PB.awardsSeconds + 0.1)
        XCTAssertEqual(t.state.phase, .finished)
        XCTAssertNotNil(t.result)
    }

    // MARK: Awards and standings

    func testAwardsGoToLeadersAndTiesShare() {
        var t = Table(players: 3)
        t.state.awardPicks = [.minigameMaestro, .duelist, .crumbBaron]
        t.state.racers[t[0]]?.minigameWins = 3
        t.state.racers[t[1]]?.minigameWins = 3
        t.state.racers[t[2]]?.minigameWins = 1
        // Nobody won a standoff: no Duelist.
        t.state.racers[t[2]]?.crumbs = 50
        PB.awardPrizes(&t.state)
        let byKind = Dictionary(uniqueKeysWithValues: t.state.awards.map { ($0.kind, $0) })
        XCTAssertEqual(byKind[.minigameMaestro]?.winners, [t[0], t[1]])
        XCTAssertEqual(byKind[.duelist]?.winners, [])
        XCTAssertEqual(byKind[.crumbBaron]?.winners, [t[2]])
        XCTAssertEqual(t.state.racer(t[0]).spoons, 1)
        XCTAssertEqual(t.state.racer(t[2]).spoons, 1)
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
        XCTAssertEqual(t.state.round, PB.totalRounds)
        // Everyone rolled every round automatically.
        for id in t.ids { XCTAssertGreaterThanOrEqual(t.state.racer(id).moved, PB.totalRounds) }
    }

    func testIdleRollTimesOut() {
        var t = Table(players: 2)
        XCTAssertEqual(t.view.secs, Int(PB.rollTimeout))
        t.advance(PB.rollTimeout - 0.2)
        XCTAssertEqual(t.state.phase, .roll)
        t.advance(0.3)
        XCTAssertEqual(t.state.phase, .moving)
        XCTAssertNotNil(t.state.die)
    }

    // MARK: Illegal actions

    func testIllegalActions() throws {
        var t = Table(players: 3)
        let (a, b) = (t[0], t[1])
        XCTAssertThrowsError(try t.send(.roll, as: b)) { XCTAssertEqual($0 as? GameError, .notYourTurn) }
        XCTAssertThrowsError(try t.send(.roll, as: PlayerID("ghost"))) { XCTAssertEqual($0 as? GameError, .unknownPlayer) }
        XCTAssertThrowsError(try t.send(.path(0), as: a))
        XCTAssertThrowsError(try t.send(.duel(b), as: a))
        XCTAssertThrowsError(try t.send(.bid(1), as: a))
        XCTAssertThrowsError(try t.send(.stick(x: .nan, y: 0, seq: 1), as: a))
        XCTAssertThrowsError(try t.send(.stick(x: 4, y: 0, seq: 1), as: a))
        XCTAssertThrowsError(try t.send(.mark(0, t: .infinity), as: a))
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
        XCTAssertThrowsError(try t.send(.bid(3), as: t[0]))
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

    func testLeavingMidMinigame() throws {
        var t = Table(players: 3)
        t.forceMinigame(.eggTimer)
        try t.send(.mark(0, t: 0.3), as: t[0])
        try t.send(.mark(0, t: 0.3), as: t[1])
        XCTAssertEqual(t.state.phase, .miniPlay)
        t.leave(t[2])   // the one we were waiting for
        XCTAssertEqual(t.state.phase, .miniResults)
        XCTAssertEqual(t.state.miniResults.map(\.player).sorted(), [t[0], t[1]])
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

    func testLeavingMidBakeOffResolvesWhenTheRestHaveBid() throws {
        var t = Table(players: 3)
        t.state.round = 4
        t.state.phase = .miniResults
        t.state.deadline = t.state.clock
        t.tick()
        try t.send(.bid(2), as: t[0])
        try t.send(.bid(1), as: t[1])
        t.leave(t[2])
        XCTAssertEqual(t.state.phase, .bakeResults)
        XCTAssertEqual(t.state.bakeResult?.winner, t[0])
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
        XCTAssertTrue(checked.isSuperset(of: [.roll, .moving, .event, .miniIntro, .miniPlay, .miniResults, .bakeOff,
                                               .bakeResults, .awards, .finished]))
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
}
