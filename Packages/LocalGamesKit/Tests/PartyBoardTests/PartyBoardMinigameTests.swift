import XCTest
import GameCore
import RealtimeKit
@testable import PartyBoard

/// Every minigame's rules and scoring, deterministic (seeded rng, the host tick clock as a fake clock).
final class PartyBoardMinigameTests: XCTestCase {

    func results(_ t: Table) -> [PlayerID: PB.MiniResultLine] {
        Dictionary(uniqueKeysWithValues: t.state.miniResults.map { ($0.player, $0) })
    }

    // MARK: Taps

    func testTapsDuringTheIntroAreRejected() throws {
        var t = Table(players: 2)
        try t.playToMinigame()
        XCTAssertEqual(t.state.phase, .miniIntro)
        XCTAssertThrowsError(try t.send(.taps(3), as: t[0]))
        XCTAssertNoThrow(try t.send(.stick(x: 1, y: 0, seq: 1), as: t[0]), "sticks stream; they're just dropped")
    }

    func testLateTapsAfterTheBuzzerAreIgnored() throws {
        var t = Table(players: 2)
        t.forceMinigame(.noodleTug)
        t.advance(until: { $0.phase == .miniResults }, limit: 12)
        XCTAssertNoThrow(try t.send(.taps(30), as: t[0]))
        XCTAssertEqual(t.state.miniResults.first { $0.player == t[0] }?.detail, "Tied the tug, 0 taps")
    }

    // MARK: Crumb Grab

    func testCrumbGrabCollectsAndGoldIsWorthThree() throws {
        var t = Table(players: 2)
        t.forceMinigame(.crumbGrab)
        guard case var .crumbGrab(g)? = t.state.mini else { return XCTFail() }
        let p = try XCTUnwrap(g.bodies[t[0]]?.p)
        g.crumbs = [CrumbGrab.Crumb(id: 900, p: p, value: 3), CrumbGrab.Crumb(id: 901, p: p + Vec2(2, 0), value: 1)]
        t.state.mini = .crumbGrab(g)
        t.tick()
        XCTAssertEqual(t.game(CrumbGrab.self)?.points[t[0]], 4)
        XCTAssertEqual(t.game(CrumbGrab.self)?.points[t[1]], 0)
        t.advance(until: { $0.phase == .miniResults }, limit: 25)
        XCTAssertEqual(results(t)[t[0]]?.place, 1)
    }

    func testCrumbGrabStickMovesAndOldInputsAreIgnored() throws {
        var t = Table(players: 2)
        t.forceMinigame(.crumbGrab)
        let start = try XCTUnwrap(t.game(CrumbGrab.self)?.bodies[t[0]]?.p)
        try t.send(.stick(x: 1, y: 0, seq: 5), as: t[0])
        try t.send(.stick(x: -1, y: 0, seq: 4), as: t[0])   // late and out of order
        t.advance(1)
        let p = try XCTUnwrap(t.game(CrumbGrab.self)?.bodies[t[0]]?.p)
        XCTAssertGreaterThan(p.x - start.x, 30)
        XCTAssertLessThanOrEqual(p.length, CrumbGrab.plateRadius)
    }

    func testCrumbGrabBumpKnocksACrumbLoose() throws {
        var t = Table(players: 2)
        t.forceMinigame(.crumbGrab)
        guard case var .crumbGrab(g)? = t.state.mini else { return XCTFail() }
        g.crumbs = []
        g.points[t[1]] = 5
        g.bodies[t[0]]?.p = Vec2(-10, 0)
        g.bodies[t[0]]?.v = Vec2(60, 0)
        g.bodies[t[0]]?.stick = Vec2(1, 0)
        g.bodies[t[1]]?.p = Vec2(4, 0)
        g.bodies[t[1]]?.v = .zero
        t.state.mini = .crumbGrab(g)
        t.tick()
        XCTAssertEqual(t.game(CrumbGrab.self)?.points[t[1]], 4, "the rammed player drops one")
        XCTAssertFalse(t.game(CrumbGrab.self)?.crumbs.isEmpty ?? true)
    }

    // MARK: Plate Shove

    /// Puts a player over the edge.
    private func slip(_ player: Int, _ t: inout Table) {
        guard case var .plateShove(g)? = t.state.mini else { return XCTFail("not in the pan") }
        g.bodies[t[player]]?.p = Vec2(PlateShove.startRadius + 1, 0)
        t.state.mini = .plateShove(g)
        t.tick()
    }

    func testASlipCostsAHeartAndDropsYouBackIn() throws {
        var t = Table(players: 3)
        t.forceMinigame(.plateShove)
        slip(0, &t)
        var g = try XCTUnwrap(t.game(PlateShove.self))
        XCTAssertEqual(g.lives[t[0]], PlateShove.lives - 1)
        XCTAssertNil(g.fellAt[t[0]])
        t.advance(PlateShove.awaySeconds + 0.1)
        g = try XCTUnwrap(t.game(PlateShove.self))
        XCTAssertNil(g.backAt[t[0]])
        XCTAssertLessThan(try XCTUnwrap(g.bodies[t[0]]).p.length, 30)
        XCTAssertGreaterThan(g.safeUntil[t[0]] ?? 0, 0, "safe for a moment")
    }

    func testBumperPanLastOneInWins() throws {
        var t = Table(players: 3)
        t.forceMinigame(.plateShove)
        for player in 0..<2 {
            for left in (0..<PlateShove.lives).reversed() {
                slip(player, &t)
                if left > 0 { t.advance(PlateShove.awaySeconds + 0.1) }
            }
            if player == 0 {
                XCTAssertNotNil(t.game(PlateShove.self)?.fellAt[t[0]])
                XCTAssertEqual(t.state.phase, .miniPlay)
            }
        }
        XCTAssertEqual(t.state.phase, .miniResults, "one left ends it")
        let r = results(t)
        XCTAssertEqual(r[t[2]]?.place, 1)
        XCTAssertEqual(r[t[1]]?.place, 2, "out later")
        XCTAssertEqual(r[t[0]]?.place, 3)
    }

    func testPlateShrinksAndDashHasACooldown() throws {
        XCTAssertEqual(PlateShove.radius(at: 0), PlateShove.startRadius)
        XCTAssertEqual(PlateShove.radius(at: 100), PlateShove.endRadius)
        var t = Table(players: 2)
        t.forceMinigame(.plateShove)
        try t.send(.stick(x: 0, y: 1, seq: 1), as: t[0])
        try t.send(.dash, as: t[0])
        let v1 = try XCTUnwrap(t.game(PlateShove.self)?.bodies[t[0]]?.v)
        XCTAssertGreaterThan(v1.length, PlateShove.dashSpeed * 0.9)
        try t.send(.dash, as: t[0])   // still cooling down: no extra burst
        XCTAssertEqual(t.game(PlateShove.self)?.bodies[t[0]]?.v, v1)
    }

    func testPlateShoveSurvivorsShareFirst() {
        var t = Table(players: 2)
        t.forceMinigame(.plateShove)
        t.advance(until: { $0.phase == .miniResults }, limit: 30)
        XCTAssertEqual(t.state.miniResults.map(\.place), [1, 1])
    }

    // MARK: Pea Roll

    func testPeaHitsCostLivesThenOut() throws {
        var t = Table(players: 2)
        t.forceMinigame(.peaDodge)
        func drop() {
            guard case var .peaDodge(g)? = t.state.mini, let p = g.bodies[t[0]]?.p else { return }
            g.peas.append(PeaDodge.Pea(id: 10_000 + g.nextID, p: p, v: .zero))
            g.nextID += 1
            t.state.mini = .peaDodge(g)
        }
        drop()
        t.tick()
        XCTAssertEqual(t.game(PeaDodge.self)?.lives[t[0]], 2)
        drop()
        t.tick()
        XCTAssertEqual(t.game(PeaDodge.self)?.lives[t[0]], 2, "safe for a moment after a hit")
        t.advance(PeaDodge.safeSeconds)
        for _ in 0..<2 {
            drop()
            t.tick()
            t.advance(PeaDodge.safeSeconds + 0.05)
        }
        XCTAssertNotNil(t.game(PeaDodge.self)?.outAt[t[0]])
    }

    func testPeaRollRanksSurvivorsByLives() {
        var t = Table(players: 2)
        t.forceMinigame(.peaDodge)
        guard case var .peaDodge(g)? = t.state.mini else { return XCTFail() }
        g.lives[t[0]] = 1
        g.outAt[t[1]] = 3.5
        g.lives[t[1]] = 0
        t.state.mini = .peaDodge(g)
        let o = g.outcomes()
        XCTAssertGreaterThan(o[t[0]]!.score, o[t[1]]!.score)
    }

    // MARK: Noodle Tug

    func testNoodleTugTeamsSplitEvenly() {
        for n in 2...6 {
            var t = Table(players: n, seed: UInt64(n))
            t.forceMinigame(.noodleTug)
            let g = t.game(NoodleTug.self)!
            XCTAssertEqual(Set(g.teams.flatMap { $0 }), Set(t.ids))
            XCTAssertLessThanOrEqual(abs(g.teams[0].count - g.teams[1].count), 1)
        }
    }

    func testNoodleTugWinningTeamSharesFirst() throws {
        var t = Table(players: 4)
        t.forceMinigame(.noodleTug)
        let g = try XCTUnwrap(t.game(NoodleTug.self))
        let (a, b) = (g.teams[0], g.teams[1])
        t.advance(4)
        // Batches arrive interleaved, as they do from four phones.
        for (who, n) in [(a[0], 15), (b[0], 15), (a[1], 15), (b[1], 10), (a[0], 40), (b[0], 30), (a[1], 30), (b[1], 20)] {
            try t.send(.taps(n), as: who)
        }
        XCTAssertEqual(t.state.phase, .miniPlay, "a 10-tap lead isn't over the line")
        guard case let .noodleTug(v)? = t.view.mini?.view else { return XCTFail() }
        XCTAssertEqual(v.knot(), 10 / NoodleTug.winMargin, accuracy: 1e-9)
        XCTAssertLessThan(v.knot(me: b[0], mine: 60), v.knot(), "my own taps move the knot my way")
        XCTAssertThrowsError(try t.send(.taps(-1), as: a[0]))
        XCTAssertThrowsError(try t.send(.taps(10_000), as: a[0]))
        t.advance(until: { $0.phase == .miniResults }, limit: 12)
        let r = results(t)
        XCTAssertEqual(r[a[0]]?.place, 1)
        XCTAssertEqual(r[a[1]]?.place, 1, "the whole team wins")
        XCTAssertEqual(r[b[0]]?.place, 3)
        XCTAssertEqual(r[b[1]]?.place, 3)
        XCTAssertEqual(r[a[1]]?.crumbs, PB.minigamePayout[0])
        XCTAssertTrue(r[a[0]]?.detail.hasPrefix("Won the tug") ?? false)
    }

    func testNoodleTugEndsWhenTheKnotCrossesALine() throws {
        var t = Table(players: 3)
        t.forceMinigame(.noodleTug)
        let g = try XCTUnwrap(t.game(NoodleTug.self))
        t.advance(5)
        // The lone player on the smaller team pulls hard enough alone (averages count, not sums).
        let solo = g.teams.first { $0.count == 1 }![0]
        try t.send(.taps(Int(NoodleTug.winMargin) + 5), as: solo)
        XCTAssertEqual(t.state.phase, .miniResults)
        XCTAssertEqual(results(t)[solo]?.place, 1)
    }

    func testNoodleTugSurvivesATeamLeaving() throws {
        var t = Table(players: 3)
        t.forceMinigame(.noodleTug)
        let g = try XCTUnwrap(t.game(NoodleTug.self))
        t.advance(2)
        let solo = g.teams.first { $0.count == 1 }![0]
        let pair = g.teams.first { $0.count == 2 }!
        try t.send(.taps(10), as: pair[0])
        t.leave(solo)
        XCTAssertEqual(t.state.phase, .miniResults, "a team with nobody left forfeits")
        XCTAssertEqual(results(t)[pair[0]]?.place, 1)
        XCTAssertNil(results(t)[solo])
    }

    // MARK: All games

    func testEveryMinigameFinishesOnItsClockWithIdlePlayers() {
        for kind in MinigameKind.allCases {
            var t = Table(players: 4, seed: 6)
            t.forceMinigame(kind)
            let ok = t.advance(until: { $0.phase == .miniResults }, limit: 40)
            XCTAssertTrue(ok, "\(kind) never ended")
            XCTAssertEqual(t.state.miniResults.count, 4, "\(kind)")
        }
    }

    func testIntroCardsHaveText() {
        for kind in MinigameKind.allCases {
            XCTAssertFalse(kind.title.isEmpty)
            XCTAssertGreaterThan(kind.howTo.count, 20)
            XCTAssertFalse(kind.symbol.isEmpty)
        }
    }

    /// Late copies of a stick are ignored, but a phone that came back mid-game counts from one again and is heard.
    func testAStickIsHeardAgainAfterAPhoneComesBack() {
        var m = Mover(p: Vec2(0, 0))
        m.setStick(Vec2(1, 0), seq: 200)
        m.setStick(Vec2(0, 1), seq: 198)
        XCTAssertEqual(m.stick, Vec2(1, 0))
        m.setStick(Vec2(0, 1), seq: 1)
        XCTAssertEqual(m.stick, Vec2(0, 1))
    }
}
