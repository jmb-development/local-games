import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// A host and one phone joined by a link with a fixed one-way delay, run on simulated time (deterministic, no
/// sleeping): the host steps at 30 Hz and sends both views (through the JSON coding the transport uses) after
/// every step; the phone draws at 60 Hz and sends its controls as `DuelClient.action` decides.
private final class Link {
    var state: PerkDuel.State
    let client: DuelClient
    let oneWay: Double
    private(set) var hostStep = 0
    private var frameIndex = 0
    private var toHost: [(at: Double, action: PerkDuel.Action)] = []
    private var toPhone: [(at: Double, view: Data, mine: Data)] = []
    /// The host's body for seat 0 after every step, with the step's time.
    private(set) var hostBodies: [(time: Double, body: Body)] = []
    static let me = PlayerID("p0")

    /// Extra delay (0 up to this) on each snapshot, from a fixed sequence; snapshots may then arrive out of order.
    let jitter: Double
    private var script = Script(state: 7)

    /// The drawing runs up to this late (seconds), by a different amount each frame, and is paced by
    /// `DuelClient.renderTime` as the arena does it. 0: drawn on the dot.
    var drawnLate = 0.0
    private var drawScript = Script(state: 21)

    init(rtt: Double, jitter: Double = 0, state: PerkDuel.State = combatState(players: 2), isHost: Bool = false) {
        self.state = state
        self.jitter = jitter
        oneWay = rtt / 2
        client = DuelClient(me: Self.me, seatPlayers: [PlayerID("p0"), PlayerID("p1")], isHost: isHost)
        hostBodies.append((0, state.fighters[0].body))
        send(at: 0)
    }

    private func send(at time: Double) {
        let view = try! GameCoding.encoder.encode(PerkDuel.publicView(state))
        let mine = try! GameCoding.encoder.encode(PerkDuel.privateView(state, for: Self.me))
        let at = time + oneWay + (jitter > 0 ? script.next() * jitter : 0)
        toPhone.append((at, view, mine))
        toPhone.sort { $0.at < $1.at }
    }

    /// Runs until `end`. `script` sets the controls before each frame; `each` sees every frame drawn.
    func run(until end: Double, script: (Double, DuelClient) -> Void = { _, _ in },
             each: (Double, DuelFrame?) -> Void = { _, _ in }) {
        let frameDt = 1.0 / 60
        while true {
            let tf = Double(frameIndex) * frameDt
            let ts = Double(hostStep + 1) * PerkDuel.Tuning.dt
            let th = toHost.first?.at ?? .infinity
            let tp = toPhone.first?.at ?? .infinity
            let t = min(tf, ts, th, tp)
            guard t <= end + 1e-9 else { break }
            if th == t {
                let a = toHost.removeFirst().action
                _ = try? PerkDuel.reduce(&state, .action(a, from: Self.me))
            } else if tp == t {
                let m = toPhone.removeFirst()
                let view = try! GameCoding.decoder.decode(PerkDuel.PublicView.self, from: m.view)
                let mine = try! GameCoding.decoder.decode(PerkDuel.PrivateView.self, from: m.mine)
                client.receive(view, mine: mine, at: t)
            } else if ts == t {
                tickHost(&state, keepFresh: [1])
                hostStep += 1
                hostBodies.append((t, state.fighters[0].body))
                send(at: t)
            } else {
                script(tf, client)
                if let a = client.action(at: tf) { toHost.append((tf + oneWay, a)) }
                let drawn = drawnLate > 0
                    ? client.renderTime(wall: tf + drawScript.next() * drawnLate, displayTime: 500 + tf) : tf
                each(tf, client.frame(at: drawn))
                frameIndex += 1
            }
        }
    }

    /// The host's seat-0 body position at host time `time` (between steps, a line).
    func hostPosition(at time: Double) -> Vec2 {
        guard let k = hostBodies.lastIndex(where: { $0.time <= time }) else { return hostBodies[0].body.pos }
        guard k + 1 < hostBodies.count else { return hostBodies[k].body.pos }
        let a = hostBodies[k], b = hostBodies[k + 1]
        return a.body.pos.lerp(to: b.body.pos, (time - a.time) / (b.time - a.time))
    }
}

/// One host step the way the session runs it: the step counter (and so the snapshot's tick) advances too.
/// Seats in `keepFresh` keep their controls from going stale.
private func tickHost(_ state: inout PerkDuel.State, steps: Int = 1, keepFresh: [Int] = [0, 1]) {
    for _ in 0..<steps {
        for i in keepFresh where state.fighters.indices.contains(i) { state.fighters[i].inputAge = 0 }
        let n = state.clock.advance(by: PerkDuel.Tuning.dt).steps
        var effects: [GameEffect] = []
        for _ in 0..<n { PerkDuel.step(&state, effects: &effects) }
    }
}

final class PerkDuelClientTests: XCTestCase {
    typealias Client = DuelClient

    // MARK: Input sender

    func testSenderSendsChangesAtOnceAndHeartbeats() {
        var sender = DuelInputSender()
        let idle = DuelInput()
        guard case let .input(_, first)? = sender.action(for: idle, at: 0) else { return XCTFail("first input not sent") }
        XCTAssertEqual(first, 1)
        XCTAssertNil(sender.action(for: idle, at: 0.05), "nothing new before the heartbeat")
        var run = idle
        run.mx = 0.01
        guard case let .input(_, second)? = sender.action(for: run, at: 0.06) else { return XCTFail("starting to run must go at once") }
        XCTAssertEqual(second, 2)
        var jump = run
        jump.jumps = 1
        guard case let .input(_, third)? = sender.action(for: jump, at: 0.07) else { return XCTFail("a press must go at once") }
        XCTAssertEqual(third, 3)
        var nudge = jump
        nudge.mx = 0.02
        XCTAssertNil(sender.action(for: nudge, at: 0.08), "a tiny stick change waits for the heartbeat")
        guard case let .input(_, fourth)? = sender.action(for: nudge, at: 0.07 + DuelInputSender.heartbeat) else {
            return XCTFail("heartbeat not sent")
        }
        XCTAssertEqual(fourth, 4)
    }

    // MARK: Prediction against the host

    /// Run right, stop, jump left, stop, roll right, stop: the drawn figure, once settled, stands exactly where
    /// the host has it, at 0, 80 and 150 ms of round trip.
    func testPredictionMatchesHostAfterCorrectionsSettle() {
        for rtt in [0.0, 0.08, 0.15] {
            let link = Link(rtt: rtt)
            var jumpPressed = false, rollPressed = false
            var checks: [(time: Double, drawn: Vec2)] = []
            var running: [(time: Double, drawn: Vec2)] = []
            var airJumpsSeen: Set<Int> = []
            link.run(until: 4.0, script: { t, c in
                c.stick = .zero
                c.jumpHeld = false
                if t < 0.6 { c.stick = Vec2(1, 0) }
                if t >= 1.4 && t < 2.0 {
                    if !jumpPressed { c.pressJump(); jumpPressed = true }
                    c.jumpHeld = t < 1.7
                    c.stick = Vec2(-1, 0)
                }
                if t >= 2.8 && t < 2.9 {
                    c.stick = Vec2(1, 0)
                    if !rollPressed { c.pressRoll(); rollPressed = true }
                }
            }, each: { t, frame in
                guard let frame, let body = frame.myBody else { return }
                if abs(t - 1.35) < 0.005 || abs(t - 2.75) < 0.005 || abs(t - 3.95) < 0.005 { checks.append((t, body.pos)) }
                if t > 0.35 && t < 0.55 {
                    // Steady running: my figure is drawn where the host will have it when this input arrives.
                    running.append((t, body.pos))
                }
                if t > 1.45 && t < 2.0 { airJumpsSeen.insert(body.airJumpsLeft) }
            })
            XCTAssertEqual(checks.count, 3, "rtt \(rtt)")
            // Steady running: my figure is drawn where the host has it once this frame's input has arrived (to
            // within the step the host waits for).
            let runError = running.map { $0.drawn.distance(to: link.hostPosition(at: $0.time + link.oneWay)) }.max() ?? 0
            for check in checks {
                let host = link.hostPosition(at: check.time + link.oneWay)
                XCTAssertLessThan(check.drawn.distance(to: host), 2, "rtt \(rtt) at \(check.time): drawn \(check.drawn) host \(host)")
            }
            XCTAssertLessThan(runError, 6, "rtt \(rtt): running figure strays from the host")
            // Smooth: every frame moves about run speed / 60, with no hitch from one frame to the next.
            let steps = zip(running.dropFirst(), running).map { $0.drawn.x - $1.drawn.x }
            for (a, b) in zip(steps.dropFirst(), steps) { XCTAssertLessThan(abs(a - b), 0.5, "rtt \(rtt): hitch") }
            for step in steps { XCTAssertEqual(step, PerkDuel.Tuning.runSpeed / 60, accuracy: 0.6, "rtt \(rtt)") }
            // One ground jump, applied once: the air jump was never spent by a replay.
            XCTAssertEqual(airJumpsSeen, [PerkDuel.Tuning.airJumps], "rtt \(rtt)")
            XCTAssertEqual(link.state.fighters[0].body.airJumpsLeft, PerkDuel.Tuning.airJumps)
            XCTAssertEqual(link.state.fighters[0].body.jumpsSeen, 1)
            XCTAssertEqual(link.state.fighters[0].body.dodgesSeen, 1)
            XCTAssertGreaterThan(link.client.rtt, rtt - 0.001, "rtt \(rtt)")
            XCTAssertLessThan(link.client.rtt, rtt + PerkDuel.Tuning.dt + 0.02, "rtt \(rtt)")
        }
    }

    /// A press is acted on once however many times its window is replayed.
    /// Snapshots arriving unevenly (up to 40 ms of jitter, some out of order) do not shake my running figure or a
    /// pea in flight.
    func testJitterDoesNotShakeTheFigureOrPeas() {
        let link = Link(rtt: 0.1, jitter: 0.04)
        var xs: [Double] = []
        var peaSteps: [Double] = []
        var lastPea: Vec2?
        link.run(until: 1.6, script: { t, c in
            c.stick = t < 1.0 ? Vec2(1, 0) : .zero
            c.fire = t >= 0.9 && t < 1.05
            c.aim = c.fire ? Vec2(1, -1).normalized : nil
        }, each: { t, frame in
            guard let frame else { return }
            if t > 0.4 && t < 0.9, let body = frame.myBody { xs.append(body.pos.x) }
            if t > 1.1 && t < 1.5, let pea = frame.shots.first(where: { $0.owner == 0 }) {
                if let lastPea { peaSteps.append(pea.pos.distance(to: lastPea)) }
                lastPea = pea.pos
            }
        })
        let steps = zip(xs.dropFirst(), xs).map { $0 - $1 }
        XCTAssertFalse(steps.isEmpty)
        for (a, b) in zip(steps.dropFirst(), steps) { XCTAssertLessThan(abs(a - b), 0.6, "figure hitch") }
        XCTAssertFalse(peaSteps.isEmpty)
        for (a, b) in zip(peaSteps.dropFirst(), peaSteps) { XCTAssertLessThan(abs(a - b), 1.0, "pea hitch") }
    }

    func testPressAppliedExactlyOnceAcrossCorrections() {
        let s = combatState(players: 2)
        let world = s.world
        let params = s.fighters[0].stats.moveParams(seat: 0, status: PerkDuel.StatusBlock())
        var host = s.fighters[0].body
        var p = FighterPredictor()
        var jump = DuelInput()
        jump.jumps = 1
        jump.jumpHeld = true
        // Sent at t = 0, reaching the host 75 ms later (round trip 150 ms); the host's bodies come back late.
        p.record(DuelInput(), seq: 1, at: -0.5)
        p.record(jump, seq: 2, at: 0)
        var sentBodies: [(time: Double, body: Body, ack: Int)] = []
        var t = -0.5
        var hostInput = DuelInput()
        while t < 1.0 {
            if t >= 0.075 { hostInput = jump }
            _ = Movement.step(&host, input: hostInput, params: params, world: world, dt: dt)
            t += dt
            sentBodies.append((t + 0.075, host, t >= 0.075 ? 2 : 1))
        }
        var rises = 0, wasRising = false
        var time = -0.4
        while time < 1.0 {
            while let first = sentBodies.first, first.time <= time {
                p.reconcile(body: first.body, ack: first.ack, params: params, world: world, at: first.time)
                sentBodies.removeFirst()
            }
            let b = p.advance(to: time, input: jump, params: params, world: world)
            XCTAssertGreaterThanOrEqual(b.airJumpsLeft, params.airJumps, "the jump was applied twice at \(time)")
            let rising = b.vel.y < -1
            if rising && !wasRising { rises += 1 }
            wasRising = rising
            time += 1.0 / 120
        }
        XCTAssertEqual(rises, 1)
        XCTAssertEqual(host.jumpsSeen, 1)
    }

    /// A teleport (`warp`) snaps; an ordinary disagreement blends out over `correctionTime`.
    func testWarpSnapsAndSmallCorrectionsBlend() {
        let s = combatState(players: 2)
        let world = s.world
        let params = s.fighters[0].stats.moveParams(seat: 0, status: PerkDuel.StatusBlock())
        let body = s.fighters[0].body
        var p = FighterPredictor()
        p.reconcile(body: body, ack: 0, params: params, world: world, at: 1.0)
        _ = p.advance(to: 1.01, input: .idle, params: params, world: world)
        var nudged = body
        nudged.pos.x += 30
        p.reconcile(body: nudged, ack: 0, params: params, world: world, at: 1.02)
        let start = p.drawn(at: 1.02)!.pos
        XCTAssertEqual(start.x, body.pos.x, accuracy: 0.5, "a correction must not jump")
        var settled = body
        for k in 1...72 { settled = p.advance(to: 1.02 + Double(k) / 120, input: .idle, params: params, world: world) }
        XCTAssertEqual(settled.pos.x, nudged.pos.x, accuracy: 0.5)

        var warped = body
        warped.pos.x += 60
        warped.warp += 1
        p.reconcile(body: warped, ack: 0, params: params, world: world, at: 2.0)
        XCTAssertEqual(p.offset, .zero)
        settled = p.advance(to: 2.001, input: .idle, params: params, world: world)
        XCTAssertEqual(settled.pos.x, warped.pos.x, accuracy: 0.5, "a warp snaps")

        var far = warped
        far.pos.x += FighterPredictor.snapDistance + 10
        p.reconcile(body: far, ack: 0, params: params, world: world, at: 2.1)
        XCTAssertEqual(p.drawn(at: 2.1)!.pos.x, far.pos.x, accuracy: 0.5, "a jump over snapDistance snaps")
    }

    // MARK: Peas

    /// A pea is drawn `shotLead` on from its snapshot, and lands within 3 u of where the host has it that much
    /// later: in free flight and across a bounce.
    func testPeasFlownForwardMatchTheHost() {
        for aim in [Vec2(1, -1).normalized, Vec2(1, 0.6).normalized, Vec2(-0.3, -1).normalized] {
            var s = combatState(players: 2)
            let client = Client(me: PlayerID("p0"), seatPlayers: [PlayerID("p0"), PlayerID("p1")])
            client.receive(PerkDuel.publicView(s), mine: PerkDuel.privateView(s, for: PlayerID("p0")), at: 10)
            tickHost(&s)
            let shot = flick(&s, 1, aim: aim)[0]
            let t1 = 10 + PerkDuel.Tuning.dt
            client.receive(PerkDuel.publicView(s), mine: PerkDuel.privateView(s, for: PlayerID("p0")), at: t1)
            // A rival's new pea starts by the spoon that flicked it (its newest position), then catches up.
            let first = client.frame(at: t1)!.shots.first { $0.id == shot.id }
            XCTAssertLessThan(first!.pos.distance(to: shot.pos), 1, "aim \(aim)")
            // No round-trip samples yet, so the lead is the default 80 ms plus the time since it arrived.
            let steps = 6
            let frameTime = t1 + Double(steps) * dt - client.rtt
            XCTAssertGreaterThan(frameTime - t1, Client.rivalEmergeTime)
            let drawn = client.frame(at: frameTime)!.shots.first { $0.id == shot.id }
            tickHost(&s, steps: steps)
            guard let host = s.shots.first(where: { $0.id == shot.id && !$0.dead }) else {
                XCTAssertTrue(drawn == nil || drawn!.pos.isFinite)
                continue
            }
            XCTAssertNotNil(drawn, "aim \(aim)")
            XCTAssertLessThan(drawn!.pos.distance(to: host.pos), 3, "aim \(aim): drawn \(drawn!.pos) host \(host.pos)")
        }
    }

    /// My flick shows at once as a ghost, which hands over to the host's pea without a visible jump.
    func testGhostPeaHandsOverToTheHostsPea() {
        for rtt in [0.0, 0.08, 0.15] {
            let link = Link(rtt: rtt)
            var sawGhost = false, sawReal = false
            var previous: [DrawnShot] = []
            var worstJump = 0.0
            var firstGhostAt: Double?
            link.run(until: 2.0, script: { t, c in
                c.fire = t >= 0.5 && t < 1.2
                c.aim = c.fire ? Vec2(1, -1).normalized : nil
            }, each: { t, frame in
                guard let frame else { return }
                let mine = frame.shots.filter { $0.owner == 0 }
                if mine.contains(where: \.ghost) {
                    sawGhost = true
                    if firstGhostAt == nil { firstGhostAt = t }
                }
                if mine.contains(where: { !$0.ghost }) { sawReal = true }
                let me = frame.view.fighter(seat: 0)!.position
                for s in mine {
                    let near = previous.map { $0.pos.distance(to: s.pos) }.min() ?? .infinity
                    // A pea is either close to where one was last frame, or new at my spoon.
                    if near > 14 && s.pos.distance(to: me) > 30 { worstJump = max(worstJump, near) }
                }
                previous = mine
            })
            XCTAssertTrue(sawGhost, "rtt \(rtt)")
            XCTAssertTrue(sawReal, "rtt \(rtt)")
            XCTAssertEqual(worstJump, 0, "rtt \(rtt): a pea jumped \(worstJump) u between frames")
            // The ghost leaves 0.10 s after the thumb goes down, before the host could have answered.
            XCTAssertEqual(firstGhostAt ?? 0, 0.5 + PerkDuel.Tuning.firstFlickDelay, accuracy: 1.0 / 60 + 1e-6, "rtt \(rtt)")
            XCTAssertEqual(link.client.myFlicks, link.state.fighters[0].flickCount, "rtt \(rtt): local and host flicks")
        }
    }

    /// Aim and release: aiming shows the arc and flicks nothing; letting go makes one ghost along the release aim,
    /// and the host flicks once too.
    func testAReleaseMakesOneGhostAndOneHostFlick() {
        for rtt in [0.0, 0.12] {
            let link = Link(rtt: rtt)
            var aimedFrames = 0, ghostsWhileAiming = 0
            link.run(until: 2.0, script: { t, c in
                c.aiming = t >= 0.5 && t < 0.9
                c.aim = c.aiming ? Vec2(1, -1).normalized * 0.9 : nil
                if t >= 0.9 && c.shots == 0 { c.release(aim: Vec2(1, -1).normalized * 0.9) }
            }, each: { t, frame in
                guard let frame, t > 0.5, t < 0.88 else { return }
                if frame.aimArc != nil { aimedFrames += 1 }
                ghostsWhileAiming += frame.shots.filter { $0.owner == 0 }.count
            })
            XCTAssertGreaterThan(aimedFrames, 0, "rtt \(rtt): the arc shows while aiming")
            XCTAssertEqual(ghostsWhileAiming, 0, "rtt \(rtt): aiming alone flicks nothing")
            XCTAssertEqual(link.client.myFlicks, 1, "rtt \(rtt)")
            XCTAssertEqual(link.state.fighters[0].flickCount, 1, "rtt \(rtt): one host flick per release")
        }
    }

    /// A ghost the host never matches (a dud) is gone after `rtt + ghostGrace`.
    func testUnmatchedGhostFades() {
        let s = combatState(players: 2)
        let client = Client(me: PlayerID("p0"), seatPlayers: [PlayerID("p0"), PlayerID("p1")])
        client.receive(PerkDuel.publicView(s), mine: PerkDuel.privateView(s, for: PlayerID("p0")), at: 1)
        client.aim = Vec2(1, -1).normalized
        client.fire = true
        _ = client.frame(at: 1)
        XCTAssertEqual(client.frame(at: 1.12)!.shots.filter(\.ghost).count, 1)
        XCTAssertEqual(client.myFlicks, 1)
        client.fire = false
        let gone = 1.1 + client.rtt + Client.ghostGrace + 0.01
        XCTAssertEqual(client.frame(at: gone)!.shots.filter(\.ghost).count, 0)
    }

    /// While the aim thumb is down the arc runs from my drawn spoon along the host's own flight, 0.05 s apart.
    func testAimArcFollowsTheRealFlight() {
        let s = combatState(players: 2)
        let client = Client(me: PlayerID("p0"), seatPlayers: [PlayerID("p0"), PlayerID("p1")])
        client.receive(PerkDuel.publicView(s), mine: PerkDuel.privateView(s, for: PlayerID("p0")), at: 1)
        XCTAssertNil(client.frame(at: 1)!.aimArc)
        let aim = Vec2(1, -1).normalized * 0.8
        client.aim = aim
        client.fire = true
        let frame = client.frame(at: 1.02)!
        let arc = try! XCTUnwrap(frame.aimArc)
        XCTAssertLessThanOrEqual(arc.count, Client.arcDots + 1)
        XCTAssertGreaterThan(arc.count, 10)
        let me = frame.view.fighter(seat: 0)!.position
        XCTAssertLessThan(arc[0].distance(to: Ballistics.muzzle(pos: me, aim: aim)), 1e-6)
        let speed = T.shotSpeed * 0.8
        let trace = Ballistics.trace(from: arc[0], velocity: aim.normalized * speed, gravity: T.shotGravity,
                                     radius: T.shotRadius, world: frame.world, bounces: 1, restitution: T.restitution,
                                     maxTime: 0.7, sample: 0.05)
        for (a, b) in zip(arc, trace.points) { XCTAssertLessThan(a.distance(to: b), 1e-6) }
        client.fire = false
        XCTAssertNil(client.frame(at: 1.04)!.aimArc)
    }

    // MARK: Hit flash

    func testHitFlashOnBlowsNotOnBurns() {
        var s = combatState(players: 2)
        let client = Client(me: PlayerID("p0"), seatPlayers: [PlayerID("p0"), PlayerID("p1")])
        func send(_ time: Double) {
            client.receive(PerkDuel.publicView(s), mine: PerkDuel.privateView(s, for: PlayerID("p0")), at: time)
        }
        send(1)
        tickHost(&s)
        s.fighters[0].hp -= 18
        PerkDuel.addPop(&s, at: s.fighters[0].body.pos, .hit, data: 1)
        send(1.1)
        XCTAssertEqual(client.flash(seat: 0, at: 1.1), 1, accuracy: 1e-9)
        XCTAssertEqual(client.flash(seat: 1, at: 1.1), 0)
        XCTAssertEqual(client.myHits, 1)
        XCTAssertEqual(client.flash(seat: 0, at: 1.1 + Client.flashTime + 0.01), 0)
        // A burn ticking health down: no flash, no haptic.
        tickHost(&s)
        s.fighters[0].hp -= 1
        send(1.5)
        XCTAssertEqual(client.flash(seat: 0, at: 1.5), 0)
        XCTAssertEqual(client.myHits, 1)
    }

    // MARK: Drawing

    /// Rivals are drawn about 100 ms behind; my figure is drawn from the prediction, ahead of the newest snapshot.
    func testRivalsInterpolatedAndMineFromThePrediction() {
        let link = Link(rtt: 0.08)
        var rivalLag = 0.0
        link.run(until: 1.2, script: { t, c in c.stick = t > 0.2 ? Vec2(1, 0) : .zero }, each: { t, frame in
            guard t > 1.0, let frame else { return }
            XCTAssertEqual(frame.view.fighter(seat: 0)!.x, frame.myBody!.pos.x, accuracy: 1e-9)
            rivalLag = max(rivalLag, abs(frame.view.fighter(seat: 1)!.x - link.state.fighters[1].body.pos.x))
        })
        XCTAssertLessThan(rivalLag, 1, "a standing rival stays put")
    }

    /// The drawing runs up to 4 ms late, by a different amount each frame: my figure and a rival, both running at a
    /// steady speed, still move the same distance every frame.
    func testRunnersMoveEvenlyThoughFramesAreDrawnLate() {
        var state = combatState(players: 2)
        stand(&state, 0, x: 200, y: floorY)
        stand(&state, 1, x: 260, y: floorY)
        control(&state, 1, DuelInput(mx: 1))
        let link = Link(rtt: 0.08, state: state)
        link.drawnLate = 0.004
        var mine: [Double] = [], rival: [Double] = []
        link.run(until: 1.6, script: { _, c in c.stick = Vec2(1, 0) }, each: { t, frame in
            guard t > 0.8, let view = frame?.view else { return }
            mine.append(view.fighter(seat: 0)!.x)
            rival.append(view.fighter(seat: 1)!.x)
        })
        for (name, xs) in [("mine", mine), ("rival", rival)] {
            let steps = zip(xs.dropFirst(), xs).map { $0 - $1 }
            let mean = steps.reduce(0, +) / Double(max(steps.count, 1))
            XCTAssertGreaterThan(mean, 1, "\(name) is running")
            for step in steps { XCTAssertEqual(step, mean, accuracy: mean * 0.08, name) }
        }
    }

    // MARK: The host's own phone

    /// How far behind the host's own figure a rival running at a steady speed is drawn, in seconds.
    private func rivalLag(rtt: Double, isHost: Bool) -> Double {
        var state = combatState(players: 2)
        stand(&state, 1, x: 160, y: floorY)
        control(&state, 1, DuelInput(mx: 1))
        let link = Link(rtt: rtt, state: state, isHost: isHost)
        var lags: [Double] = []
        link.run(until: 1.6, each: { t, frame in
            guard t > 1, let drawn = frame?.view.fighter(seat: 1) else { return }
            // The host's figure as of its last step, moved on to now.
            let body = link.state.fighters[1].body
            let now = body.pos.x + body.vel.x * (t - Double(link.hostStep) * PerkDuel.Tuning.dt)
            lags.append((now - drawn.x) / body.vel.x)
        })
        return lags.reduce(0, +) / Double(max(lags.count, 1))
    }

    /// With no network in between, rivals on the host's phone are drawn half as far behind; a phone across a link
    /// keeps its full delay.
    func testTheHostsPhoneDrawsRivalsWithLessDelay() {
        let host = rivalLag(rtt: 0, isHost: true)
        XCTAssertEqual(host, DuelClient.hostDelay, accuracy: 0.005)
        XCTAssertLessThan(host, 0.06)
        let phone = rivalLag(rtt: 0.08, isHost: false)
        XCTAssertGreaterThanOrEqual(phone, DuelClient.networkDelay + 0.035, "its own delay on top of the link's")
    }

    /// On the host's phone a thumb sliding round the stick sends once a step at most, but a press, a flick, starting
    /// to run and letting go never wait. Other phones send every movement as before.
    func testTheHostsPhoneSendsPlainStickMovementOnceAStep() {
        func sends(isHost: Bool) -> Int {
            var sender = DuelClient(me: PlayerID("p0"), seatPlayers: [], isHost: isHost).sender
            var n = 0
            for k in 0..<120 {   // a second at 120 Hz
                let angle = Double(k) * 0.05
                let input = DuelInput(mx: cos(angle), my: sin(angle))
                if sender.action(for: input, at: Double(k) / 120) != nil { n += 1 }
            }
            return n
        }
        XCTAssertLessThanOrEqual(sends(isHost: true), Int(1 / PerkDuel.Tuning.dt) + 1)
        XCTAssertGreaterThan(sends(isHost: true), 20)
        XCTAssertEqual(sends(isHost: false), 120)

        var sender = DuelClient(me: PlayerID("p0"), seatPlayers: [], isHost: true).sender
        var input = DuelInput(mx: 0.5)
        var t = 0.0
        func sent() -> Bool {
            t += 0.002
            return sender.action(for: input, at: t) != nil
        }
        XCTAssertTrue(sent())
        input.mx = 0.8
        XCTAssertFalse(sent(), "within a step: waits")
        input.jumps += 1
        XCTAssertTrue(sent(), "Jump")
        input.dodges += 1
        XCTAssertTrue(sent(), "Roll")
        input.shots += 1
        XCTAssertTrue(sent(), "a flick")
        input.mx = 0
        XCTAssertTrue(sent(), "letting go")
        input.mx = -0.4
        XCTAssertTrue(sent(), "starting to run")
        input.mx = -0.9
        XCTAssertFalse(sent())
        t += PerkDuel.Tuning.dt
        XCTAssertTrue(sent(), "the newest stick goes out with the next step")
    }
}
