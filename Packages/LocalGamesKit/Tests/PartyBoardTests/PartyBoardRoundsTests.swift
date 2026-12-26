import XCTest
import GameCore
import RealtimeKit
@testable import PartyBoard

/// The rounds that come from the app's other games: Lap Dash, Icing Splat and Kick-Off.
final class PartyBoardRoundsTests: XCTestCase {
    private func table(_ kind: MinigameKind, players: Int, teams: Bool = false) -> Table {
        var t = Table(players: players)
        if teams { t.state.teams = [Array(t.ids.prefix(players / 2)), Array(t.ids.suffix(players - players / 2))] }
        t.state.turn = nil
        PB.begin(kind, &t.state, intro: 0.1)
        PB.startMinigamePlay(&t.state)
        return t
    }

    // MARK: Lap Dash

    func testTheTrackJoinsUpAndPlacesAreFoundAgain() {
        var last = LapDash.line(at: 0).p
        XCTAssertEqual(last, Vec2(LapDash.bend, 0))
        for k in 1...Int(LapDash.length) {
            let s = Double(k), l = LapDash.line(at: s)
            XCTAssertEqual(l.p.distance(to: last), 1, accuracy: 0.02, "\(k)")
            XCTAssertEqual(l.way.length, 1, accuracy: 1e-9)
            last = l.p
            for off in [-18.0, 0, 18] {
                let at = LapDash.place(of: LapDash.spot(at: s, off: off))
                XCTAssertEqual(at.off, off, accuracy: 1e-6, "\(k)")
                XCTAssertEqual(LapDash.along(from: s, to: at.s), 0, accuracy: 1e-6, "\(k)")
            }
        }
        XCTAssertGreaterThan(LapDash.spot(at: 0, off: 5).x, LapDash.bend, "off is to the outside")
    }

    /// Drives `player` by the middle of the track.
    private func drive(_ t: inout Table, _ player: PlayerID, off: Double = 0) throws {
        guard let g = t.game(LapDash.self), let p = g.bodies[player]?.p else { return }
        let way = (LapDash.spot(at: LapDash.place(of: p).s + 40, off: off) - p).normalized
        try t.send(.stick(x: way.x, y: way.y, seq: 0), as: player)
    }

    func testThreeLapsWinAndTheOthersGetAFewSecondsMore() throws {
        var t = table(.lapDash, players: 3)
        if case var .lapDash(g)? = t.state.mini { g.butter = []; g.peppers = []; t.state.mini = .lapDash(g) }
        var time = 0.0
        while t.state.phase == .miniPlay, t.game(LapDash.self)?.homeAt.isEmpty == true, time < 38 {
            try drive(&t, t[0])
            t.tick()
            time += 0.05
        }
        XCTAssertGreaterThan(time, 15)
        XCTAssertLessThan(time, 24)
        XCTAssertEqual(t.view.mini?.view.flatMap(MiniFrame.init)?.body(t[0])?.place, 1)
        XCTAssertEqual(t.privateView(t[0]).mini?.done, true)
        XCTAssertTrue(t.advance(until: { $0.phase == .miniResults }, limit: LapDash.lastCall + 0.5))
        XCTAssertEqual(t.state.miniResults.map(\.place), [1, 3, 3], "nobody else set off")
    }

    func testGoingRoundTheWrongWayIsNoLap() throws {
        var t = table(.lapDash, players: 2)
        if case var .lapDash(g)? = t.state.mini { g.butter = []; g.peppers = []; t.state.mini = .lapDash(g) }
        for _ in 0..<400 {
            guard let p = t.game(LapDash.self)?.bodies[t[0]]?.p else { break }
            let way = (LapDash.line(at: LapDash.place(of: p).s - 40).p - p).normalized
            try t.send(.stick(x: way.x, y: way.y, seq: 0), as: t[0])
            t.tick()
        }
        XCTAssertLessThan(try XCTUnwrap(t.game(LapDash.self)?.driven[t[0]]), -LapDash.length)
        XCTAssertNil(t.game(LapDash.self)?.homeAt[t[0]])
    }

    func testPeppersBoostAndButterSpins() throws {
        for isPepper in [true, false] {
            var t = table(.lapDash, players: 2)
            guard case var .lapDash(g)? = t.state.mini, let p = g.bodies[t[0]]?.p else { return XCTFail() }
            g.butter = isPepper ? [] : [p - Vec2(0, 20)]
            g.peppers = isPepper ? [p - Vec2(0, 20)] : []
            t.state.mini = .lapDash(g)
            try t.send(.stick(x: 0, y: -1, seq: 1), as: t[0])
            var fastest = 0.0
            for _ in 0..<14 {
                t.tick()
                fastest = max(fastest, t.game(LapDash.self)?.bodies[t[0]]?.v.length ?? 0)
            }
            let body = t.view.mini?.view.flatMap(MiniFrame.init)?.body(t[0])
            XCTAssertEqual(body?.dashing, isPepper)
            XCTAssertEqual(body?.down, !isPepper)
            if isPepper { XCTAssertGreaterThan(fastest, LapDash.maxSpeed + 10) } else { XCTAssertLessThan(fastest, LapDash.maxSpeed) }
        }
    }

    func testTinsStayOnTheTrayAndWhoeverIsBehindStartsInFront() throws {
        var t = Table(players: 6)
        t.state.racers[t[4]]?.spoons = 3
        for id in t.ids where id != t[2] { t.state.racers[id]?.crumbs = 20 }
        t.state.racers[t[2]]?.crumbs = 0
        PB.begin(.lapDash, &t.state, intro: 0.1)
        XCTAssertEqual(t.game(LapDash.self)?.order.first, t[2])
        XCTAssertEqual(t.game(LapDash.self)?.order.last, t[4])
        PB.startMinigamePlay(&t.state)
        var rng = GameRNG(seed: 8)
        while t.state.phase == .miniPlay {
            for id in t.ids { try t.send(.stick(x: Double.random(in: -1...1, using: &rng), y: Double.random(in: -1...1, using: &rng), seq: 0), as: id) }
            t.advance(0.25)
            for (_, m) in t.game(LapDash.self)?.bodies ?? [:] {
                XCTAssertLessThanOrEqual(abs(LapDash.place(of: m.p).off), LapDash.width / 2 - LapDash.bodyRadius + 0.01)
            }
        }
    }

    // MARK: Icing Splat

    func testRunningLeavesIcingAndGoesOverOthers() throws {
        var t = table(.icingSplat, players: 2)
        guard case var .icingSplat(g)? = t.state.mini else { return XCTFail() }
        g.bodies[t[0]]?.p = Vec2(-80, 40)
        g.bodies[t[1]]?.p = Vec2(-80, -80)
        g.ice(Vec2(0, 40), reach: 30, for: 1)
        let theirs = g.covered(1)
        t.state.mini = .icingSplat(g)
        try t.send(.stick(x: 1, y: 0, seq: 1), as: t[0])
        t.advance(2.4)
        let now = try XCTUnwrap(t.game(IcingSplat.self))
        XCTAssertGreaterThan(now.covered(0), 16)
        XCTAssertLessThan(now.covered(1), theirs)
        let frame = try XCTUnwrap(t.view.mini?.view.flatMap(MiniFrame.init))
        XCTAssertEqual(frame.patches.count, IcingSplat.side * IcingSplat.side)
        XCTAssertEqual(frame.body(t[0])?.count, IcingSplat.percent(now.covered(0)))
    }

    func testADollopFliesLandsAndTripsRivalsButNotPartners() throws {
        var t = table(.icingSplat, players: 4, teams: true)
        guard case var .icingSplat(g)? = t.state.mini else { return XCTFail() }
        XCTAssertEqual(g.sides.count, 2)
        g.bodies[t[0]]?.p = Vec2(0, 60)
        g.facing[t[0]] = Vec2(0, -1)
        g.bodies[t[1]]?.p = Vec2(-15, 60 - IcingSplat.throwLength)   // a partner
        g.bodies[t[2]]?.p = Vec2(15, 60 - IcingSplat.throwLength)    // a rival
        g.bodies[t[3]]?.p = Vec2(80, 80)
        t.state.mini = .icingSplat(g)
        try t.send(.dash, as: t[0])
        t.tick()
        XCTAssertEqual(t.game(IcingSplat.self)?.dollops.count, 1)
        try t.send(.dash, as: t[0])
        XCTAssertEqual(t.game(IcingSplat.self)?.dollops.count, 1, "one at a time")
        t.advance(IcingSplat.throwSeconds + 0.1)
        let now = try XCTUnwrap(t.game(IcingSplat.self))
        XCTAssertTrue(now.dollops.isEmpty)
        XCTAssertNil(now.slipUntil[t[1]])
        XCTAssertNotNil(now.slipUntil[t[2]])
        XCTAssertGreaterThan(now.covered(0), 14)
        // Partners share a colour, so they share the result.
        t.advance(until: { $0.phase == .miniResults }, limit: 30)
        XCTAssertEqual(Set(t.state.miniResults.filter { [t[0], t[1]].contains($0.player) }.map(\.place)).count, 1)
    }

    // MARK: Kick-Off

    private func kickOff(_ players: Int = 2, _ body: (inout KickOff) -> Void) -> Table {
        var t = table(.kickOff, players: players, teams: players > 2)
        if case var .kickOff(g)? = t.state.mini {
            if players == 2 { g = KickOff(teams: [[t[0]], [t[1]]]) }
            body(&g)
            t.state.mini = .kickOff(g)
        }
        return t
    }

    func testAKickGoesWhereTheStickPointsAndScores() throws {
        var t = kickOff { g in
            g.ball.p = Vec2(0, -40)
            g.bodies[g.teams[0][0]]?.p = Vec2(0, -40 + KickOff.bodyRadius + KickOff.ballRadius + 4)
            g.bodies[g.teams[1][0]]?.p = Vec2(60, 60)
        }
        try t.send(.stick(x: 0, y: -1, seq: 1), as: t[0])
        try t.send(.dash, as: t[0])
        XCTAssertTrue(t.advance(until: { ($0.mini?.game as? KickOff)?.score == [1, 0] }, limit: 1.5))
        XCTAssertEqual(t.game(KickOff.self)?.scored[t[0]], 1)
        guard case let .kickOff(v)? = t.view.mini?.view else { return XCTFail() }
        XCTAssertEqual(v.goal, 0)
        // Everyone lines up again.
        t.advance(KickOff.cheer + 0.1)
        XCTAssertNil(t.game(KickOff.self)?.restartAt)
        XCTAssertLessThan(try XCTUnwrap(t.game(KickOff.self)?.ball.p.length), 1)
    }

    func testFirstToThreeEndsItAndTheSideSharesIt() throws {
        var t = kickOff(4) { g in
            g.score = [1, 2]
            g.ball.p = Vec2(0, KickOff.halfLength - 10)
            g.ball.v = Vec2(0, 120)
            for id in g.everyone { g.bodies[id]?.p = Vec2(60, 0) }
        }
        XCTAssertTrue(t.advance(until: { $0.phase == .miniResults }, limit: KickOff.cheer + 1))
        let places = Dictionary(uniqueKeysWithValues: t.state.miniResults.map { ($0.player, $0.place) })
        XCTAssertEqual([t[0], t[1], t[2], t[3]].map { places[$0] }, [2, 2, 1, 1])
        XCTAssertEqual(t.state.miniResults.first?.detail, "3 to 1")
    }

    func testTheTomatoStaysOnTheBoardAndOutOfTheCorners() {
        var rng = GameRNG(seed: 4)
        for _ in 0..<60 {
            var m = Mover(p: Vec2(Double.random(in: -60...60, using: &rng), Double.random(in: -80...80, using: &rng)))
            m.v = Vec2(angle: Double.random(in: 0...(2 * .pi), using: &rng), length: KickOff.power)
            for _ in 0..<80 {
                m.p += m.v * 0.05
                KickOff.hold(&m, radius: KickOff.ballRadius, bounce: 0.72, opening: 0)
                XCTAssertLessThanOrEqual(abs(m.p.x), KickOff.halfWidth - KickOff.ballRadius + 0.01)
                XCTAssertLessThanOrEqual(abs(m.p.x) + abs(m.p.y), KickOff.halfWidth + KickOff.halfLength - KickOff.corner)
            }
        }
    }

    func testAKickaboutIsForTeamsOrTwo() {
        XCTAssertTrue(PB.openGames(players: 2).contains(.kickOff))
        for n in 3...6 { XCTAssertFalse(PB.openGames(players: n).contains(.kickOff), "\(n)") }
        XCTAssertTrue(PB.teamGames.contains(.kickOff))
        for n in 2...6 { XCTAssertTrue(Set(PB.openGames(players: n)).isSuperset(of: [.lapDash, .icingSplat]), "\(n)") }
    }

    func testAWholeSideLeavingEndsIt() {
        var t = kickOff { _ in }
        t.advance(1.5)
        t.leave(t[1])
        XCTAssertTrue(t.isOver || t.advance(until: { $0.phase != .miniPlay }, limit: 1))
        var u = kickOff(4) { _ in }
        u.advance(1.5)
        u.leave(u[2])
        u.leave(u[3])
        XCTAssertTrue(u.advance(until: { $0.phase == .miniResults }, limit: 1))
    }

    /// My tin is held on the tray here by the host's own rule, and the tomato is drawn where it is now.
    func testMyPhoneGoesByTheSameRules() {
        let me = PlayerID("me")
        var race = MiniMotion(.lapDash)
        let start = LapDash.spot(at: 20, off: 0)
        for k in 0..<8 { race.insert(MiniFrame(bodies: [.init(id: me, p: start)]), tick: k, at: Double(k) * 0.05) }
        for k in 0..<60 {
            let p = race.frame(at: 0.36 + Double(k) * 0.01, dt: 0.01, me: me, stick: Vec2(1, 0))?.body(me)?.p ?? .zero
            XCTAssertLessThanOrEqual(LapDash.place(of: p).off, LapDash.width / 2 - LapDash.bodyRadius + 0.01)
        }
        var match = MiniMotion(.kickOff), drawn = Vec2.zero
        for k in 0..<30 {
            let at = Double(k) * 0.05
            match.insert(MiniFrame(bodies: [.init(id: me, p: .zero)], things: [.init(id: 0, p: Vec2(0, -100 * at + 60))]), tick: k, at: at)
            for j in 0..<3 { drawn = match.frame(at: at + Double(j) * 0.016, dt: 0.016, me: me, stick: .zero)?.things.first?.p ?? drawn }
        }
        XCTAssertEqual(drawn.y, -100 * (29 * 0.05 + 0.032) + 60, accuracy: 5)
    }
}
