import XCTest
import GameCore
import RealtimeKit
@testable import PartyBoard

/// The end of a match: the Cake Climb, the bonus spoons and who has won.
final class PartyBoardClimbTests: XCTestCase {
    private func climb(_ players: Int = 3) -> Table {
        var t = Table(players: players)
        t.forceMinigame(.cakeClimb)
        return t
    }

    private func change(_ t: inout Table, _ body: (inout CakeClimb) -> Void) {
        guard case var .cakeClimb(g)? = t.state.mini else { return XCTFail("not on the cake") }
        body(&g)
        t.state.mini = .cakeClimb(g)
    }

    private func game(_ t: Table) -> CakeClimb {
        guard case let .cakeClimb(g)? = t.state.mini else { fatalError("not on the cake") }
        return g
    }

    func testRunningUpGetsThereInTenOddSeconds() throws {
        var t = climb(2)
        change(&t) { $0.cherries = []; $0.spawnClock = -1000 }
        // Up the side, clear of the candles.
        change(&t) { $0.bodies[$0.order[0]]?.p.x = -40 }
        try t.send(.stick(x: 0, y: -1, seq: 1), as: t[0])
        t.advance(9)
        XCTAssertNil(game(t).upAt[t[0]])
        XCTAssertGreaterThan(CakeClimb.height(game(t).bodies[t[0]]!.p.y), 0.6)
        t.advance(4.5)
        XCTAssertNotNil(game(t).upAt[t[0]])
        XCTAssertEqual(t.view.mini?.view.flatMap(MiniFrame.init)?.body(t[0])?.place, 1)
        // The other never set off: a few seconds' grace and it is over.
        XCTAssertTrue(t.advance(until: { $0.phase == .miniResults }, limit: CakeClimb.lastCall + 1))
        XCTAssertEqual(t.state.miniResults.map(\.player), [t[0], t[1]])
        XCTAssertEqual(t.state.miniResults.map(\.spoon), [true, nil])
        XCTAssertEqual(t.state.racer(t[0]).spoons, 1)
        XCTAssertEqual(t.state.racer(t[1]).spoons, 0)
    }

    func testACherryKnocksYouBackAndAHopGoesOverIt() throws {
        for hops in [false, true] {
            var t = climb(2)
            change(&t) { g in
                g.spawnClock = -1000
                g.bodies[g.order[0]]?.p = Vec2(-40, 100)
                g.cherries = [.init(id: 90, p: Vec2(-40, 70), v: Vec2(0, 58))]
            }
            if hops { try t.send(.dash, as: t[0]) }
            t.advance(0.5)
            let g = game(t), y = g.bodies[t[0]]!.p.y
            if hops {
                XCTAssertEqual(y, 100, accuracy: 1)
                XCTAssertEqual(g.cherries.count, 1, "it rolls on underneath")
            } else {
                XCTAssertGreaterThan(y, 105)
                XCTAssertLessThan(y, 100 + CakeClimb.step * 1.5, "a step or so")
                XCTAssertNotNil(g.downUntil[t[0]])
                XCTAssertTrue(g.cherries.isEmpty)
            }
        }
    }

    func testNobodyIsEverOutAndTheCandlesHold() throws {
        var t = climb(4)
        var weave = GameRNG(seed: 3)
        for _ in 0..<300 {
            for id in t.ids { try t.send(.stick(x: Double.random(in: -1...1, using: &weave), y: -0.6, seq: 0), as: id) }
            t.advance(0.1)
            guard t.state.phase == .miniPlay else { break }
            for (id, body) in game(t).bodies where game(t).upAt[id] == nil {
                XCTAssertLessThanOrEqual(abs(body.p.x), CakeClimb.halfWidth)
                XCTAssertLessThanOrEqual(body.p.y, CakeClimb.bottom)
                for candle in CakeClimb.candles { XCTAssertGreaterThan(body.p.distance(to: candle), CakeClimb.bodyRadius + CakeClimb.candleRadius - 1.5, "pushed a touch by a neighbour at most") }
            }
            XCTAssertLessThanOrEqual(game(t).cherries.count, CakeClimb.maxCherries)
        }
        XCTAssertEqual(game(t).outcomes().count, 4)
    }

    /// A clear lane always goes past the candles on every step.
    func testThereIsAWayRoundTheCandles() {
        let side = CakeClimb.halfWidth - CakeClimb.bodyRadius, clear = CakeClimb.bodyRadius + CakeClimb.candleRadius
        for candle in CakeClimb.candles {
            let row = CakeClimb.candles.filter { abs($0.y - candle.y) < clear * 2 }
            XCTAssertTrue(stride(from: -side, through: side, by: 1).contains { x in row.allSatisfy { abs($0.x - x) > clear } }, "\(candle)")
        }
    }

    func testBonusSpoonsGoToWhoeverEarnedThemAndATieToWhoeverIsBehind() {
        var t = Table(players: 3)
        t.state.round = t.state.totalRounds
        t.state.racers[t[0]]?.itemsUsed = 4
        t.state.racers[t[1]]?.itemsUsed = 4
        t.state.racers[t[0]]?.spoons = 2
        t.state.racers[t[1]]?.crumbs = 40
        XCTAssertEqual(PB.winner(of: .items, t.state), t[1])
        for _ in 0..<20 { XCTAssertEqual(PB.drawBonuses(&t.state), [.items], "nothing nobody did") }
        t.state.racers[t[2]]?.duelsWon = 1
        t.state.racers[t[2]]?.moved = 60
        for _ in 0..<20 { XCTAssertEqual(Set(PB.drawBonuses(&t.state)).count, PB.bonusSpoons) }

        t.state.turn = nil
        t.state.bonuses = [.items, .duels]
        _ = PB.nextBonus(&t.state)
        XCTAssertEqual(t.state.phase, .event)
        XCTAssertEqual(t.state.note?.moment, .bonus)
        XCTAssertEqual(t.state.note?.player, t[1])
        XCTAssertEqual(StageShotKind.now(StageInput(t.view)), .close(t[1]))
        t.advance(PB.bonusShow + 0.1)
        XCTAssertEqual(t.state.note?.player, t[2])
        t.advance(PB.bonusShow + 0.1)
        XCTAssertEqual(t.state.phase, .finale)
        XCTAssertEqual(t.ids.map { t.state.racer($0).spoons }, [2, 1, 1])
    }

    func testWhoeverIsBehindStartsHigherUp() {
        var t = Table(players: 3)
        t.state.round = t.state.totalRounds
        t.state.racers[t[1]]?.spoons = 2
        t.state.racers[t[0]]?.spoons = 1
        _ = PB.nextRound(&t.state)
        let up = t.ids.map { game(t).bodies[$0]!.p.y }
        XCTAssertGreaterThan(up[1], up[0])
        XCTAssertGreaterThan(up[0], up[2])
        XCTAssertEqual(up[1] - up[2], CakeClimb.headStart, accuracy: 0.01)
    }

    func testSomeoneLeavingDuringTheEndDoesNotStopIt() {
        for moment in [PB.Phase.miniIntro, .miniPlay, .miniResults, .event, .finale] {
            var t = Table(players: 3)
            for id in t.ids { t.state.racers[id]?.itemsUsed = 1 }
            t.state.racers[t[1]]?.duelsWon = 1
            t.state.round = t.state.totalRounds
            _ = PB.nextRound(&t.state)
            XCTAssertTrue(t.advance(until: { $0.phase == moment }, limit: 90), "\(moment)")
            t.effects += PB.playerLeft(t[1], state: &t.state)
            XCTAssertTrue(t.advance(until: { $0.phase == .finished }, limit: 90), "\(moment)")
        }
    }

    func testABonusOnlySomeoneWhoLeftHadEarnedGoesToNobody() {
        var t = Table(players: 3)
        t.state.turn = nil
        t.state.racers[t[1]]?.duelsWon = 2
        t.state.bonuses = [.duels]
        _ = PB.playerLeft(t[1], state: &t.state)
        XCTAssertNil(PB.winner(of: .duels, t.state))
        _ = PB.nextBonus(&t.state)
        XCTAssertEqual(t.state.phase, .finale)
        XCTAssertEqual(t.state.active.map { t.state.racer($0).spoons }, [0, 0])
    }

    func testTwoUpInTheSameTickAreFirstAndSecond() {
        var t = climb(3)
        change(&t) { g in
            g.cherries = []
            for (k, id) in g.order.prefix(2).enumerated() {
                g.bodies[id]?.p = Vec2(k == 0 ? -20 : 20, CakeClimb.top + 0.5)
                g.bodies[id]?.v = Vec2(0, -CakeClimb.maxSpeed)
                g.bodies[id]?.setStick(Vec2(0, -1), seq: 1)
            }
        }
        t.advance(0.05)
        XCTAssertEqual(game(t).upAt.count, 2)
        XCTAssertEqual(Set(game(t).upAt.values).count, 2)
        var tied = t
        change(&tied) { g in for id in g.order.prefix(2) { g.upAt[id] = nil; g.bodies[id]?.p = Vec2(0, CakeClimb.top - 40); g.bodies[id]?.v = Vec2(0, -54) } }
        var rng = GameRNG(seed: 1)
        change(&tied) { g in g.tick(dt: 0.05, elapsed: 5, rng: &rng) }
        _ = PB.endMinigame(&tied.state)
        XCTAssertEqual(tied.state.miniResults.map(\.place), [1, 2, 3], "over the line at once is still first and second")
        // Whoever was first leaves: the next one up doesn't stand where the second already does.
        let second = game(t).bodies[t[1]]!.p
        change(&t) { g in
            g.remove(g.order[0])
            g.bodies[g.order[1]]?.p = Vec2(0, CakeClimb.top - 1)
        }
        t.advance(0.05)
        XCTAssertNotEqual(game(t).bodies[t[2]]!.p, second)
        _ = PB.endMinigame(&t.state)
        XCTAssertEqual(t.state.miniResults.map(\.place).prefix(2), [1, 2])
        XCTAssertEqual(t.state.miniResults.filter { $0.spoon == true }.count, 1)
    }

    /// My character is held out of the candles on my own phone too, and gets all the way to the top.
    func testMyClimbGoesRoundCandlesAndOverTheTop() {
        let me = PlayerID("me"), candle = CakeClimb.candles[3]
        for (from, straightUp) in [(candle + Vec2(2, 30), false), (Vec2(-40, CakeClimb.top + 12), true)] {
            var motion = MiniMotion(.cakeClimb), y = from.y
            for k in 0..<8 { motion.insert(MiniFrame(bodies: [.init(id: me, p: from)]), tick: k, at: Double(k) * 0.05) }
            for k in 0..<40 {
                guard let p = motion.frame(at: 0.36 + Double(k) * 0.01, dt: 0.01, me: me, stick: Vec2(0, -1))?.body(me)?.p else { return XCTFail("nobody there") }
                XCTAssertGreaterThan(p.distance(to: candle), CakeClimb.bodyRadius + CakeClimb.candleRadius - 1.5)
                y = min(y, p.y)
            }
            XCTAssertLessThan(y, straightUp ? CakeClimb.top + 5 : from.y - 5)
        }
    }

    /// My character hops at once and tumbles where the host has it going.
    func testMyHopIsFeltAtOnce() {
        var motion = MiniMotion(.cakeClimb)
        let me = PlayerID("me")
        func frame(_ y: Double, down: Bool = false) -> MiniFrame { MiniFrame(bodies: [.init(id: me, p: Vec2(0, y), down: down)]) }
        for k in 0..<10 { motion.insert(frame(200), tick: k, at: Double(k) * 0.05) }
        _ = motion.frame(at: 0.46, dt: 0.016, me: me, stick: Vec2(0, -1))
        XCTAssertTrue(motion.dash(stick: Vec2(0, -1), at: 0.47))
        XCTAssertFalse(motion.dash(stick: Vec2(0, -1), at: 0.6))
        XCTAssertEqual(motion.frame(at: 0.48, dt: 0.016, me: me, stick: Vec2(0, -1))?.body(me)?.dashing, true)
        // Knocked down, my thumb does nothing for a moment.
        for k in 10..<20 { motion.insert(frame(200 + Double(k - 9) * 5, down: true), tick: k, at: Double(k) * 0.05) }
        var y = 0.0
        for k in 0..<30 { y = motion.frame(at: 0.96 + Double(k) * 0.004, dt: 0.004, me: me, stick: Vec2(0, -1))?.body(me)?.p.y ?? 0 }
        XCTAssertGreaterThan(y, 215)
        XCTAssertFalse(motion.dash(stick: Vec2(0, -1), at: 3))
    }
}
