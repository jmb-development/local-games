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
        // Partners share a colour, and it is worth as much with one of them gone.
        t.leave(t[1])
        guard case var .icingSplat(last)? = t.state.mini else { return XCTFail() }
        last.patches = Array(repeating: 1, count: 140) + Array(repeating: 2, count: last.patches.count - 140)
        t.state.mini = .icingSplat(last)
        XCTAssertTrue(t.advance(until: { $0.phase == .miniResults }, limit: 30))
        XCTAssertEqual(t.state.miniResults.filter { $0.place == 1 }.map(\.player), [t[0]])
        XCTAssertEqual(t.state.miniResults.count, 3)
    }

    func testASideWithNobodyLeftEndsIt() {
        for kind in [MinigameKind.icingSplat, .kickOff] {
            var t = table(kind, players: 4, teams: true)
            t.advance(1.2)
            t.leave(t[0])
            t.advance(0.2)
            XCTAssertEqual(t.state.phase, .miniPlay, "\(kind): one of them can play on alone")
            t.leave(t[1])
            XCTAssertTrue(t.advance(until: { $0.phase == .miniResults }, limit: 0.5), "\(kind)")
            XCTAssertEqual(t.state.miniResults.map(\.place), [1, 1], "\(kind)")
        }
    }

    /// Ramming the tin in front gets nobody further than they are.
    func testABumpCountsForHowFarEachHasCome() throws {
        var t = table(.lapDash, players: 2)
        guard case var .lapDash(g)? = t.state.mini else { return XCTFail() }
        g.butter = []
        g.peppers = []
        g.bodies[t[0]]?.p = LapDash.spot(at: 40, off: 0)
        g.bodies[t[1]]?.p = LapDash.spot(at: 40 - LapDash.bodyRadius * 2, off: 0)
        g.driven = [t[0]: 40, t[1]: 40 - LapDash.bodyRadius * 2]
        t.state.mini = .lapDash(g)
        for _ in 0..<240 {
            guard let now = t.game(LapDash.self), now.homeAt.isEmpty else { break }
            for (k, id) in [t[0], t[1]].enumerated() {
                guard let p = now.bodies[id]?.p else { continue }
                // The one behind goes flat out and the one in front doesn't.
                let way = (LapDash.spot(at: LapDash.place(of: p).s + 40, off: 0) - p).normalized * (k == 0 ? 0.7 : 1)
                try t.send(.stick(x: way.x, y: way.y, seq: 0), as: id)
            }
            t.tick()
            guard let next = t.game(LapDash.self) else { return XCTFail() }
            for id in [t[0], t[1]] {
                let s = LapDash.place(of: next.bodies[id]?.p ?? .zero).s
                XCTAssertEqual(LapDash.along(from: next.driven[id] ?? 0, to: s), 0, accuracy: 0.01)
            }
        }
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

    // MARK: Rolling Pin

    private func pin(_ body: (inout RollingPin) -> Void = { _ in }) -> Table {
        var t = Table(players: 4)
        t.state.teams = [[t[2]], [t[0], t[1], t[3]]]
        t.state.turn = nil
        PB.begin(.rollingPin, &t.state, intro: 0.1)
        PB.startMinigamePlay(&t.state)
        if case var .rollingPin(g)? = t.state.mini {
            // Out of the way until a test says otherwise.
            for (k, id) in g.runners.enumerated() { g.bodies[id]?.p = Vec2(-60, Double(k) * 30 - 30) }
            g.pin.p.x = 20
            body(&g)
            t.state.mini = .rollingPin(g)
        }
        return t
    }

    func testTheOneAloneIsOnThePinAndItRollsToTheOtherEnd() throws {
        var t = pin()
        XCTAssertEqual(t.game(RollingPin.self)?.solo, t[2])
        try t.send(.stick(x: 1, y: 1, seq: 1), as: t[2])
        t.advance(0.6)
        let slid = try XCTUnwrap(t.game(RollingPin.self)?.pin.p)
        XCTAssertEqual(slid, Vec2(RollingPin.halfWidth - RollingPin.halfSpan, RollingPin.line))
        try t.send(.dash, as: t[2])
        XCTAssertEqual(t.game(RollingPin.self)?.move, .shivering, "a warning first")
        guard case let .rollingPin(v)? = t.view.mini?.view else { return XCTFail() }
        XCTAssertFalse(v.ready)
        XCTAssertEqual(v.most, RollingPin.startHearts(runners: 3))
        t.advance(RollingPin.windup + 0.1)
        XCTAssertEqual(t.game(RollingPin.self)?.move, .rolling)
        t.advance(1.3)
        XCTAssertEqual(t.game(RollingPin.self)?.move, .lying)
        XCTAssertEqual(t.game(RollingPin.self)?.pin.p.y, -RollingPin.line)
        XCTAssertEqual(t.game(RollingPin.self)?.flattened, 0, "all of them stood clear")
        // Left alone it goes by itself.
        t.advance(RollingPin.patience + RollingPin.windup + 0.1)
        XCTAssertEqual(t.game(RollingPin.self)?.move, .rolling)
    }

    func testUnderThePinYouLoseAHeartUnlessYouHop() throws {
        for hops in [false, true] {
            var t = pin { g in
                g.bodies[g.runners[0]]?.p = Vec2(20, 0)
                g.move = .rolling
                g.pin.p.y = 40
            }
            t.advance(0.05)
            if hops { try t.send(.dash, as: t[0]) }
            t.advance(0.45)
            XCTAssertEqual(t.game(RollingPin.self)?.hearts[t[0]], RollingPin.startHearts(runners: 3) - (hops ? 0 : 1))
            XCTAssertEqual(t.view.mini?.view.flatMap(MiniFrame.init)?.body(t[0])?.down, !hops)
        }
    }

    func testEitherSideCanWinAndRunnersShareIt() {
        var t = pin { g in for id in g.runners.dropLast() { g.hearts[id] = 0; g.outAt[id] = 1 } }
        XCTAssertTrue(t.advance(until: { $0.phase == .miniResults }, limit: 30))
        XCTAssertEqual(t.state.miniResults.filter { $0.place == 1 }.count, 3, "one heart left is enough for all of them")
        t = pin { g in for id in g.runners { g.hearts[id] = 0; g.outAt[id] = 1 } }
        XCTAssertTrue(t.advance(until: { $0.phase == .miniResults }, limit: 1))
        XCTAssertEqual(t.state.miniResults.filter { $0.place == 1 }.map(\.player), [t[2]])
        // Whoever is on the pin leaving ends it, for the runners.
        t = pin()
        t.leave(t[2])
        XCTAssertTrue(t.advance(until: { $0.phase == .miniResults }, limit: 1))
        XCTAssertEqual(t.state.miniResults.map(\.place), [1, 1, 1])
    }

    func testOneAgainstEveryoneComesFromTheSpacesAndNotTwiceRunning() {
        var solos = 0
        for seed in 1...40 as ClosedRange<UInt64> {
            var t = Table(players: 4, seed: seed)
            for (k, id) in t.ids.enumerated() { t.state.racers[id]?.side = k == 1 ? .red : .blue }
            _ = PB.startMinigame(&t.state)
            guard t.state.mini?.kind == .rollingPin else { continue }
            solos += 1
            XCTAssertEqual(t.state.teams?.first, [t[1]])
            XCTAssertEqual(t.game(RollingPin.self)?.solo, t[1])
            _ = PB.startMinigame(&t.state)
            XCTAssertNotEqual(t.state.mini?.kind, .rollingPin)
        }
        XCTAssertTrue((8...32).contains(solos), "\(solos)")
        var two = Table(players: 2)
        two.state.racers[two[0]]?.side = .red
        XCTAssertNil(PB.drawSolo(&two.state))
    }

    /// On the pin, my thumb slides it at once and only sideways, and it rolls when the host says.
    func testMyPinSlidesAtOnceAndRollsWithTheHost() {
        let me = PlayerID("me")
        var motion = MiniMotion(.rollingPin)
        motion.isSolo = true
        func frame(_ y: Double, rolling: Bool) -> MiniFrame {
            MiniFrame(bodies: [.init(id: me, p: Vec2(0, y), dashing: rolling)], things: [.init(id: 0, p: Vec2(0, y))])
        }
        for k in 0..<8 { motion.insert(frame(RollingPin.line, rolling: false), tick: k, at: Double(k) * 0.05) }
        var p = Vec2.zero
        for k in 0..<12 { p = motion.frame(at: 0.36 + Double(k) * 0.016, dt: 0.016, me: me, stick: Vec2(1, -1))?.things[0].p ?? p }
        XCTAssertGreaterThan(p.x, 4)
        XCTAssertEqual(p.y, RollingPin.line, accuracy: 0.01)
        for k in 8..<16 { motion.insert(frame(RollingPin.line - Double(k - 7) * 8, rolling: true), tick: k, at: Double(k) * 0.05) }
        for k in 0..<10 { p = motion.frame(at: 0.76 + Double(k) * 0.004, dt: 0.004, me: me, stick: Vec2(1, 0))?.things[0].p ?? p }
        XCTAssertEqual(p.x, 0, accuracy: 0.5)
        XCTAssertLessThan(p.y, RollingPin.line - 30)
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

    /// Everyone running from the pin sees it where it is, with whoever is on it.
    func testThePinIsDrawnWhereItIsNow() {
        let me = PlayerID("me"), solo = PlayerID("solo")
        var motion = MiniMotion(.rollingPin), drawn = Vec2.zero, rider = Vec2.zero
        for k in 0..<16 {
            let at = Double(k) * 0.05, pin = Vec2(0, 90 - 176 * max(0, at - 0.2))
            var frame = MiniFrame(bodies: [.init(id: me, p: Vec2(60, 0)), .init(id: solo, p: pin)], things: [.init(id: 0, p: pin)])
            frame.rider = solo
            motion.insert(frame, tick: k, at: at)
            for j in 0..<3 {
                guard let now = motion.frame(at: at + Double(j) * 0.016, dt: 0.016, me: me, stick: .zero) else { continue }
                (drawn, rider) = (now.things[0].p, now.body(solo)?.p ?? .zero)
            }
        }
        XCTAssertEqual(drawn.y, 90 - 176 * (15 * 0.05 + 0.032 - 0.2), accuracy: 9)
        XCTAssertEqual(rider, drawn)
        // The warning is there as soon as the host gives it.
        var next = MiniFrame(bodies: [.init(id: me, p: Vec2(60, 0)), .init(id: solo, p: drawn)], things: [.init(id: 0, p: drawn, gold: true)])
        next.rider = solo
        motion.insert(next, tick: 16, at: 0.8)
        XCTAssertEqual(motion.frame(at: 0.801, dt: 0.016, me: me, stick: .zero)?.things[0].gold, true)
    }

    /// While they cheer a goal my thumb counts for nothing here either, and I line up with everyone else.
    func testMyThumbRestsWhileTheyCheer() {
        let me = PlayerID("me")
        var motion = MiniMotion(.kickOff), p = Vec2.zero
        func play(_ ticks: Range<Int>, at spot: Vec2, isStopped: Bool) {
            for k in ticks {
                var frame = MiniFrame(bodies: [.init(id: me, p: spot)], things: [.init(id: 0, p: .zero)])
                frame.isStopped = isStopped
                motion.insert(frame, tick: k, at: Double(k) * 0.05)
                for j in 0..<3 { p = motion.frame(at: Double(k) * 0.05 + Double(j) * 0.016, dt: 0.016, me: me, stick: Vec2(1, 0))?.body(me)?.p ?? p }
            }
        }
        play(0..<20, at: Vec2(20, 0), isStopped: true)
        XCTAssertEqual(p.distance(to: Vec2(20, 0)), 0, accuracy: 1)
        XCTAssertFalse(motion.dash(stick: .zero, at: 1))
        play(20..<21, at: Vec2(0, 30), isStopped: false)
        XCTAssertLessThan(p.distance(to: Vec2(0, 30)), 6)
    }
}
