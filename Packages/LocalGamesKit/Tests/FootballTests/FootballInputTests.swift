import XCTest
import GameCore
import RealtimeKit
@testable import Football

/// Press counts on the input, the forgiving pass and tackle, the tackle wait, and the phone-side sending,
/// prediction and smoothing.
final class FootballInputTests: XCTestCase {
    typealias F = Football

    func players(_ n: Int) -> [PlayerInfo] {
        (0..<n).map { PlayerInfo(id: PlayerID("p\($0)"), name: "Player \($0)") }
    }

    func id(_ i: Int) -> PlayerID { PlayerID("p\(i)") }

    func playing(_ n: Int = 2, seed: UInt64 = 7) -> F.State {
        var s = F.initialState(players: players(n), seed: seed)
        FootballSimulation.setUpKickoff(&s, team: 0)
        s.phase = .play
        s.phaseSteps = 0
        return s
    }

    func tick(_ s: inout F.State, _ steps: Int = 1) throws {
        for _ in 0..<steps { _ = try F.reduce(&s, .tick(elapsed: F.dt)) }
    }

    func send(_ s: inout F.State, _ action: F.Action, as player: PlayerID) throws {
        _ = try F.reduce(&s, .action(action, from: player))
    }

    func clearBoard(_ s: inout F.State, ball: Vec2) {
        let corners = [Vec2(-250, -140), Vec2(-250, 140), Vec2(250, -140), Vec2(250, 140)]
        for f in 0..<4 { s.figures[f] = F.Figure(position: corners[f], facing: 0) }
        s.ball = F.Ball()
        s.ball.position = ball
    }

    /// p0 on figurine 0 with the ball at the centre, teammate (computer) at `mate`.
    func carrying(mate: Vec2, facing: Double = 0) throws -> F.State {
        var s = playing()
        clearBoard(&s, ball: .zero)
        s.figures[0] = F.Figure(position: Vec2(-26, 0), facing: facing)
        s.figures[1] = F.Figure(position: mate, facing: 0)
        s.ball.owner = 0
        s.controllers[0].figure = 0
        try tick(&s)
        return s
    }

    // MARK: Press counts

    func testPassCountFiresOnceAndALostPacketOnlyDelaysIt() throws {
        var s = try carrying(mate: Vec2(120, 60))
        // The press packet (seq 1) was lost; the next input repeats the count.
        try send(&s, .input(x: 0, y: 0, seq: 2, buttons: F.Buttons(pass: 1)), as: id(0))
        XCTAssertNil(s.ball.owner, "the pass went")
        XCTAssertEqual(s.controllers[0].figure, 1, "control follows the pass")
        for _ in 0..<40 where s.ball.owner == nil { try tick(&s) }
        XCTAssertEqual(s.ball.owner, 1)
        // The same count again (a heartbeat) does nothing.
        try send(&s, .input(x: 0, y: 0, seq: 3, buttons: F.Buttons(pass: 1)), as: id(0))
        XCTAssertEqual(s.ball.owner, 1)
        XCTAssertEqual(F.privateView(s, for: id(0)).presses, 1)
    }

    func testLateCopyOfAnInputIsIgnoredWithItsCounts() throws {
        var s = try carrying(mate: Vec2(120, 60))
        try send(&s, .input(x: 0, y: 0, seq: 5, buttons: F.Buttons()), as: id(0))
        let before = s
        try send(&s, .input(x: 1, y: 0, seq: 4, buttons: F.Buttons(pass: 1)), as: id(0))
        XCTAssertEqual(s, before)
    }

    func testRestartedPhoneCountsAreTakenWithoutActing() throws {
        var s = try carrying(mate: Vec2(120, 60))
        s.controllers[0].presses = F.Buttons(pass: 7, tackle: 3)
        s.controllers[0].lastSeq = 500
        try send(&s, .input(x: 0, y: 0, seq: 1, buttons: F.Buttons(pass: 0)), as: id(0))
        XCTAssertEqual(s.ball.owner, 0, "no pass from the restart")
        try send(&s, .input(x: 0, y: 0, seq: 2, buttons: F.Buttons(pass: 1)), as: id(0))
        XCTAssertNil(s.ball.owner, "the restarted phone's first press works")
    }

    func testCountsCarriedOverFromAnEarlierMatchDoNotAct() throws {
        var s = try carrying(mate: Vec2(120, 60))
        XCTAssertNil(s.controllers[0].presses)
        // A rematch: the phone's counts run on from the last match; the host has never seen any.
        try send(&s, .input(x: 0, y: 0, seq: 1, buttons: F.Buttons(pass: 4, tackle: 2, swap: 1, shots: 3)), as: id(0))
        XCTAssertEqual(s.ball.owner, 0, "no pass, shot or switch from old counts")
        XCTAssertEqual(s.controllers[0].figure, 0)
        XCTAssertNil(s.aim)
        try send(&s, .input(x: 0, y: 0, seq: 2, buttons: F.Buttons(pass: 5, tackle: 2, swap: 1, shots: 3)), as: id(0))
        XCTAssertNil(s.ball.owner, "the next press works")
    }

    func testTackleWaitRunsOnWithoutAJumpAfterAWhiff() throws {
        var s = playing()
        clearBoard(&s, ball: Vec2(-200, 0))
        s.figures[2] = F.Figure(position: Vec2(100, 0), facing: 0)
        s.controllers[1].figure = 2
        try send(&s, .tackle, as: id(1))
        var last = try XCTUnwrap(F.privateView(s, for: id(1)).tackleIn)
        for _ in 0..<40 {
            try tick(&s)
            guard let now = F.privateView(s, for: id(1)).tackleIn else { break }
            XCTAssertLessThanOrEqual(now, last + 0.011, "the wait only runs down")
            last = now
        }
    }

    func testBadCountsAreRejectedBeforeAnythingChanges() throws {
        var s = try carrying(mate: Vec2(120, 60))
        let before = s
        XCTAssertThrowsError(try send(&s, .input(x: 1, y: 0, seq: 1, buttons: F.Buttons(pass: -1)), as: id(0)))
        XCTAssertThrowsError(try send(&s, .input(x: 1, y: 0, seq: 1, buttons: F.Buttons(shots: 1, held: true, u: .nan)),
                                      as: id(0)))
        XCTAssertEqual(s, before)
    }

    func testShootHoldAimsThenFiresOnLetGo() throws {
        var s = try carrying(mate: Vec2(-200, 100))
        try send(&s, .input(x: 0, y: 0, seq: 1, buttons: F.Buttons(shots: 1, held: true, u: 0, v: -0.25)), as: id(0))
        XCTAssertEqual(s.aim?.figure, 0)
        try tick(&s, 6)
        try send(&s, .input(x: 0, y: 0, seq: 2, buttons: F.Buttons(shots: 1, held: true, u: 0.4, v: -0.1)), as: id(0))
        XCTAssertEqual(s.aim?.u ?? 0, 0.4, accuracy: 1e-9)
        try send(&s, .input(x: 0, y: 0, seq: 3, buttons: F.Buttons(shots: 1, u: 0.4, v: -0.1)), as: id(0))
        XCTAssertNil(s.aim)
        XCTAssertNil(s.ball.owner)
        XCTAssertTrue(s.ball.isShot)
        XCTAssertGreaterThan(s.ball.velocity.x, 0, "shot toward the far mug")
    }

    func testQuickShootTapBetweenTwoInputsStillShoots() throws {
        var s = try carrying(mate: Vec2(-200, 100))
        try send(&s, .input(x: 0, y: 0, seq: 1, buttons: F.Buttons(shots: 1, u: 0, v: -0.25)), as: id(0))
        XCTAssertNil(s.aim)
        XCTAssertNil(s.ball.owner)
        XCTAssertTrue(s.ball.isShot)
    }

    // MARK: Forgiving pass and tackle

    func testPassWithTheStickAtRestFindsTheTeammateBehind() throws {
        var s = try carrying(mate: Vec2(-150, -40), facing: 0)
        try send(&s, .pass, as: id(0))
        XCTAssertNil(s.ball.owner)
        let toMate = (s.figures[1].position - s.ball.position).normalized
        XCTAssertGreaterThan(s.ball.velocity.normalized.dot(toMate), 0.9)
    }

    func testPassSteeredAwayFromTheTeammateGoesIntoSpace() throws {
        var s = try carrying(mate: Vec2(-150, -40), facing: 0)
        try send(&s, .input(x: 1, y: 0, seq: 1), as: id(0))
        try send(&s, .pass, as: id(0))
        XCTAssertGreaterThan(s.ball.velocity.normalized.x, 0.9, "steered forward, away from the teammate behind")
    }

    func testTackleBendsTowardANearbyCarrier() throws {
        var s = playing()
        clearBoard(&s, ball: .zero)
        s.figures[0] = F.Figure(position: Vec2(0, 0), facing: 0)
        s.ball.owner = 0
        s.controllers[0].figure = 0
        // The tackler aims 30 degrees off the carrier.
        s.figures[2] = F.Figure(position: Vec2(70, 0), facing: .pi + 0.52)
        s.controllers[1].figure = 2
        try tick(&s)
        try send(&s, .tackle, as: id(1))
        let toCarrier = (s.figures[0].position - s.figures[2].position).normalized
        XCTAssertGreaterThan(Vec2(angle: s.figures[2].facing).dot(toCarrier), 0.97)
        var won = false
        for _ in 0..<12 where !won {
            try tick(&s)
            won = s.ball.owner != 0
        }
        XCTAssertTrue(won)
    }

    func testTackleFarFromTheCarrierIsNotBent() throws {
        var s = playing()
        clearBoard(&s, ball: .zero)
        s.figures[0] = F.Figure(position: Vec2(0, 0), facing: 0)
        s.ball.owner = 0
        s.controllers[0].figure = 0
        s.figures[2] = F.Figure(position: Vec2(200, 0), facing: .pi + 0.52)
        s.controllers[1].figure = 2
        try send(&s, .tackle, as: id(1))
        XCTAssertEqual(s.figures[2].facing, .pi + 0.52, accuracy: 1e-9)
    }

    func testPrivateViewShowsTheTackleWait() throws {
        var s = playing()
        clearBoard(&s, ball: Vec2(-200, 0))
        s.figures[2] = F.Figure(position: Vec2(100, 0), facing: 0)
        s.controllers[1].figure = 2
        XCTAssertNil(F.privateView(s, for: id(1)).tackleIn)
        try send(&s, .tackle, as: id(1))
        XCTAssertGreaterThan(F.privateView(s, for: id(1)).tackleIn ?? 0, F.lungeSeconds)
        try tick(&s, 40)
        XCTAssertNil(F.privateView(s, for: id(1)).tackleIn)
    }

    /// A match paused for a dropped phone: the host's ticks stop, and so does this phone's game time
    /// (`SystemClock(timeline:)`), so the Tackle wait shown here carries on from where it stopped instead of
    /// reading as ready.
    func testTackleWaitHoldsThroughAPause() throws {
        final class Raw: @unchecked Sendable { var value: Double = 10 }
        let raw = Raw(), line = MatchTimeline(rawNow: { raw.value })
        var s = playing()
        clearBoard(&s, ball: Vec2(-200, 0))
        s.figures[2] = F.Figure(position: Vec2(100, 0), facing: 0)
        s.controllers[1].figure = 2
        try send(&s, .tackle, as: id(1))
        let client = FootballClient(me: id(1))
        client.receive(F.publicView(s), F.privateView(s, for: id(1)), at: line.now())
        raw.value = 10.2
        let wait = client.tackleWait(at: line.now())
        XCTAssertGreaterThan(wait, 0)
        XCTAssertEqual(client.tackleWait(at: raw.value + 30), 0, "on the raw clock, a pause reads as the wait run out")
        line.pause()
        raw.value += 30
        XCTAssertEqual(client.tackleWait(at: line.now()), wait, accuracy: 1e-9, "held while paused")
        line.resume()
        XCTAssertEqual(client.tackleWait(at: line.now()), wait, accuracy: 1e-9, "and runs on from there")
    }

    // MARK: Wire

    func testOlderPhoneInputStillDecodes() throws {
        let old = Data(#"{"input":{"x":0.5,"y":-0.25,"seq":3}}"#.utf8)
        XCTAssertEqual(try GameCoding.decode(F.Action.self, from: old), .input(x: 0.5, y: -0.25, seq: 3))
    }

    func testInputWithCountsIsSmall() throws {
        let a = F.Action.input(x: -0.35, y: 0.95, seq: 123456,
                               buttons: F.Buttons(pass: 40, tackle: 55, swap: 9, shots: 30, held: true, u: -0.44, v: 0.62))
        let size = try GameCoding.encode(a).count
        XCTAssertLessThan(size, 140, "input is \(size) bytes")
    }

    // MARK: Phone side

    func testSenderSendsPressesAtOnceAndCapsStickChanges() {
        var sender = FootballInputSender()
        XCTAssertNotNil(sender.action(stick: Vec2(0.5, 0), buttons: F.Buttons(), at: 0))
        XCTAssertNil(sender.action(stick: Vec2(0.6, 0), buttons: F.Buttons(), at: 0.01), "stick changes wait a moment")
        XCTAssertNotNil(sender.action(stick: Vec2(0.6, 0), buttons: F.Buttons(), at: 0.03))
        XCTAssertNotNil(sender.action(stick: Vec2(0.6, 0), buttons: F.Buttons(tackle: 1), at: 0.031), "a press goes at once")
        XCTAssertNotNil(sender.action(stick: .zero, buttons: F.Buttons(tackle: 1), at: 0.032), "letting go goes at once")
        XCTAssertNil(sender.action(stick: .zero, buttons: F.Buttons(tackle: 1), at: 0.05))
        XCTAssertNotNil(sender.action(stick: .zero, buttons: F.Buttons(tackle: 1), at: 0.14), "heartbeat")
    }

    func testClientCountsPressesAndOnlyAddsOneShotsForAnOlderHost() throws {
        var sim = GameSimulator<Football>(playerCount: 2, seed: 4)
        try sim.tick(F.dt)
        let client = FootballClient(me: sim[0])
        client.receive(sim.publicView(), sim.privateView(for: sim[0]), at: 0)
        XCTAssertTrue(client.hostReadsButtons)
        XCTAssertNil(client.press(.pass, at: 0))
        guard case let .input(_, _, _, buttons)? = client.input(stick: .zero, at: 0) else {
            return XCTFail("expected an input")
        }
        XCTAssertEqual(buttons?.pass, 1)
        var older = sim.privateView(for: sim[0])
        older.presses = nil
        client.receive(sim.publicView(), older, at: 0.1)
        XCTAssertFalse(client.hostReadsButtons)
        XCTAssertEqual(client.press(.pass, at: 0.1), .pass)
    }

    func testTacklePressLungesOnThisPhoneAtOnce() throws {
        var s = playing()
        clearBoard(&s, ball: Vec2(200, 100))
        s.figures[0] = F.Figure(position: Vec2(-60, 0), facing: 0)
        s.controllers[0].figure = 0
        let client = FootballClient(me: id(0))
        var t = 0.0
        for _ in 0..<6 {
            t += F.dt
            try tick(&s)
            if let a = client.input(stick: .zero, at: t) { try send(&s, a, as: id(0)) }
            client.receive(F.publicView(s), F.privateView(s, for: id(0)), at: t)
        }
        let before = try XCTUnwrap(client.frame(at: t)).view.figures[0].position
        XCTAssertNil(client.press(.tackle, at: t))
        let frame = try XCTUnwrap(client.frame(at: t + 0.1))
        XCTAssertTrue(frame.view.figures[0].isLunging, "drawn lunging before the host has heard")
        XCTAssertGreaterThan(frame.view.figures[0].position.distance(to: before), 15)
    }

    func testASecondTackleTapDoesNotRestartTheLocalLunge() {
        var p = FigurePredictor()
        p.record(stick: .zero, seq: 1, at: 0)
        p.reconcile(figure: 0, position: .zero, velocity: .zero, facing: 0, carrying: false, scale: 1, at: 0)
        p.startLunge(heading: 0, at: 0.05)
        let first = p.lunge?.start
        p.startLunge(heading: 1, at: 0.15)
        XCTAssertEqual(p.lunge?.start, first)
        XCTAssertEqual(p.lunge?.heading, 0)
    }

    func testDrawSmootherBlendsHandOversButNotTeleports() {
        var smoother = DrawSmoother()
        _ = smoother.draw(Vec2(0, 0), source: 0, dt: 0)
        let handed = smoother.draw(Vec2(30, 0), source: 1, dt: 1.0 / 60)
        XCTAssertLessThan(handed.x, 10, "a hand-over starts near where it was drawn")
        var p = handed
        for _ in 0..<30 { p = smoother.draw(Vec2(30, 0), source: 1, dt: 1.0 / 60) }
        XCTAssertEqual(p.x, 30, accuracy: 0.5, "and settles within half a second")
        let teleported = smoother.draw(Vec2(400, 0), source: 0, dt: 1.0 / 60)
        XCTAssertEqual(teleported.x, 400, "a kickoff line-up is not smoothed")
    }

    func testLooseBallIsBroughtForwardToMyTime() throws {
        var s = playing()
        clearBoard(&s, ball: Vec2(-40, 0))
        s.ball.velocity = Vec2(300, 0)
        let client = FootballClient(me: id(0))
        client.receive(F.publicView(s), F.privateView(s, for: id(0)), at: 1)
        let latest = try XCTUnwrap(client.buffer.latestSnapshot)
        let present = try XCTUnwrap(client.presentBall(latest, at: 1.05))
        XCTAssertGreaterThan(present.position.x, -40 + 300 * 0.1, "moved on by the wait plus a round trip")
        XCTAssertLessThan(present.position.x, -40 + 300 * FootballClient.maxBallLead + 1)
    }

    // MARK: My kick, at once

    /// A match against the computer with the ball at my feet, played on a phone `oneWay` seconds from the host.
    /// `stepping` presses buttons before each frame is drawn; returns when (and how often) my figurine started a kick pose, and when the ball went.
    private func kickRun(oneWay: Double, isHost: Bool = false, until end: Double = 1.8,
                         host: (inout F.State, Double) -> Void = { _, _ in }, drawn see: (FootballFrame, Double) -> Void = { _, _ in },
                         stepping: (FootballClient, Int, Double) -> Void) throws -> (poses: [Double], ballGone: Double?) {
        var s = try carrying(mate: Vec2(150, 0))
        let client = FootballClient(me: id(0), isHost: isHost)
        var toHost: [(at: Double, action: F.Action)] = [], toPhone: [(at: Double, F.PublicView, F.PrivateView)] = []
        var tickIndex = 0, poses: [Double] = [], gone: Double?
        func broadcast(_ t: Double) { toPhone.append((t + oneWay, F.publicView(s), F.privateView(s, for: id(0)))) }
        for frame in 0..<Int(end * 60) {
            let t = Double(frame) / 60
            while let first = toHost.first, first.at <= t {
                toHost.removeFirst()
                try send(&s, first.action, as: id(0))
                broadcast(first.at)
            }
            while Double(tickIndex) * F.dt <= t {
                try tick(&s)
                // Nobody else comes for the ball, and the teammate stands still.
                for f in 2..<4 { s.figures[f].position = Vec2(250, f == 2 ? -140 : 140) }
                host(&s, Double(tickIndex) * F.dt)
                broadcast(Double(tickIndex) * F.dt)
                tickIndex += 1
            }
            while let first = toPhone.first, first.at <= t {
                toPhone.removeFirst()
                client.receive(first.1, first.2, at: first.at)
            }
            stepping(client, frame, t)
            if let a = client.input(stick: .zero, at: t) { toHost.append((t + oneWay, a)) }
            guard let drawn = client.frame(at: t) else { continue }
            see(drawn, t)
            if drawn.kicks.contains(where: { $0.figure == 0 }) { poses.append(t) }
            if gone == nil, drawn.latest.ball.owner != 0 { gone = t }
        }
        return (poses, gone)
    }

    /// Pass, Lob and letting go of Shoot start my figurine's kick on the same frame, before the ball goes, and it
    /// does not kick again when the host's answer arrives: over a call, a slow call, and on the host's own phone.
    func testMyKickStartsOnThePressAndOnlyOnce() throws {
        for (oneWay, isHost) in [(0.05, false), (0.2, false), (0, true)] {
            for kind in [FootballClient.Press.pass, .lob] {
                let run = try kickRun(oneWay: oneWay, isHost: isHost) { client, frame, t in
                    if frame == 60 { _ = client.press(kind, at: t) }
                    if frame == 65 { _ = client.press(kind, at: t) }   // an impatient second tap
                }
                XCTAssertEqual(run.poses, [1], "\(kind), \(oneWay) s away")
                XCTAssertGreaterThan(try XCTUnwrap(run.ballGone), 1 + oneWay)
            }
            let shot = try kickRun(oneWay: oneWay, isHost: isHost, until: 2.2) { client, frame, t in
                if frame == 60 { _ = client.shootBegan(u: 0, v: 0) }
                if frame == 80 { _ = client.shootEnded(u: 0, v: 0, at: t) }
            }
            XCTAssertEqual(shot.poses.map { ($0 * 60).rounded() }, [80])
        }
    }

    /// On a slow call the snapshots go on showing my charge for a while after I let go: my foot swings through once and
    /// comes back to rest, never drawn back again behind me. Given the ball again, a new charge winds up as the first.
    func testMyFootStaysForwardAfterAShotOverASlowCall() throws {
        var animator = FigureAnimator(), motion = KickaboutFigure.Motion()
        var foot: [(t: Double, x: Float)] = []
        let letGo = 100.0 / 60, again = 170.0 / 60
        _ = try kickRun(oneWay: 0.15, until: 3.6, host: { s, t in
            // Back at my feet well after the shot, standing where I was.
            if t > 2.4, t < 2.4 + F.dt * 1.5 {
                s.phase = .play
                s.figures[0].position = Vec2(-26, 0)
                s.ball.position = .zero
                s.ball.velocity = .zero
                FootballSimulation.gainPossession(&s, figure: 0)
            }
        }, drawn: { frame, t in
            for kick in frame.kicks where kick.figure == 0 { motion.kick(ballIn: kick.ballIn) }
            var input = FigureAnimator.Input(frame.view.figures[0])
            input.velocity = .zero   // the foot's own swing, no run
            let pose = animator.update(input, dt: 1 / 60, scale: 1)
            let shown = motion.update(input, animated: pose, ball: nil, dt: 1 / 60)
            foot.append((t, shown.pose.soleRight.x))
        }) { client, frame, t in
            if frame == 60 || frame == 170 { _ = client.shootBegan(u: 0, v: 0) }
            if frame == 100 { _ = client.shootEnded(u: 0, v: 0, at: t) }
        }
        let rest = try XCTUnwrap(foot.first).x
        func within(_ from: Double, _ to: Double) -> [Float] { foot.filter { $0.t >= from && $0.t < to }.map(\.x) }
        XCTAssertLessThan(try XCTUnwrap(within(1, letGo).min()), rest - 0.5, "the charge winds up")
        XCTAssertGreaterThan(try XCTUnwrap(within(letGo, letGo + 0.25).max()), rest + 0.5, "the kick goes through")
        let through = letGo + Double(KickaboutFigure.kickSeconds) * 0.5
        XCTAssertGreaterThan(try XCTUnwrap(within(through, again).min()), rest - 0.1, "and the foot stays forward")
        XCTAssertLessThan(try XCTUnwrap(within(again, 3.6).min()), rest - 0.5, "a new charge winds up again")
    }

    /// No kick without the ball, none for Pass while a shot is charging (the host ignores it), and none for a charge
    /// that was dropped.
    func testNoKickPoseWhenThePressCannotBeAKick() throws {
        let charging = try kickRun(oneWay: 0.05, until: 1.5) { client, frame, t in
            if frame == 60 { _ = client.shootBegan(u: 0, v: 0) }
            if frame == 62 { _ = client.press(.pass, at: t) }
            if frame == 75 { _ = client.press(.lob, at: t) }
        }
        XCTAssertEqual(charging.poses, [])
        var s = playing()
        clearBoard(&s, ball: Vec2(200, 100))
        s.controllers[0].figure = 0
        let client = FootballClient(me: id(0))
        client.receive(F.publicView(s), F.privateView(s, for: id(0)), at: 0)
        _ = client.press(.pass, at: 0.01)
        _ = client.press(.lob, at: 0.02)
        XCTAssertEqual(try XCTUnwrap(client.frame(at: 0.03)).kicks, [])
        s.ball.owner = 0
        try tick(&s)
        client.receive(F.publicView(s), F.privateView(s, for: id(0)), at: 0.04)
        _ = client.shootBegan(u: 0, v: 0)
        _ = client.shootEnded(u: 0, v: 0, isShot: false, at: 0.5)
        XCTAssertEqual(try XCTUnwrap(client.frame(at: 0.5)).kicks, [])
    }

    /// Everyone else, and my shot when the host lets it go by itself, kicks as the ball leaves; a figurine tackled
    /// off the ball doesn't kick.
    func testOthersKickWhenTheBallLeavesTheirFeetButNotWhenTackled() {
        var poses = KickPoses()
        XCTAssertEqual(poses.update(owner: 2, at: 0) { _ in false }, [])
        XCTAssertEqual(poses.update(owner: nil, at: 0.1) { _ in false }, [KickPoses.Start(figure: 2, ballIn: 0)])
        XCTAssertEqual(poses.update(owner: 3, at: 0.2) { _ in false }, [])
        XCTAssertEqual(poses.update(owner: 0, at: 0.3) { $0 == 3 }, [])
        // My press, then robbed of the ball: a kick later on is a new one.
        poses.press(figure: 0, ballIn: 0.1, at: 0.4)
        XCTAssertEqual(poses.update(owner: 0, at: 0.4) { _ in false }.count, 1)
        XCTAssertEqual(poses.update(owner: 2, at: 0.45) { $0 == 0 }, [])
        XCTAssertEqual(poses.update(owner: 0, at: 0.6) { $0 == 2 }, [])
        XCTAssertEqual(poses.update(owner: nil, at: 0.8) { _ in false }.count, 1)
    }
}
