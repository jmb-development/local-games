import XCTest
import GameCore
import RealtimeKit
@testable import Football

/// How the computer plays against (and with) a lone phone: fair tackles, closing down from the goal side without
/// shoving, running into a rolling ball's path, and a whole solo match that keeps moving.
final class FootballFeelTests: XCTestCase {
    typealias F = Football

    let me = PlayerID("solo")

    /// One phone (Mint, figurine 0) against the computer: figurine 1 is my computer-run teammate, 2 and 3 the
    /// computer's team. In play, the board cleared to corners.
    func solo(seed: UInt64 = 5) -> F.State {
        var s = F.initialState(players: [PlayerInfo(id: me, name: "Solo")], seed: seed)
        FootballSimulation.setUpKickoff(&s, team: 0)
        s.phase = .play
        s.phaseSteps = 0
        let corners = [Vec2(-250, -140), Vec2(-250, 140), Vec2(250, -140), Vec2(250, 140)]
        for f in 0..<4 { s.figures[f] = F.Figure(position: corners[f], facing: 0) }
        return s
    }

    func step(_ s: inout F.State, _ steps: Int = 1) throws {
        for _ in 0..<steps { _ = try F.reduce(&s, .tick(elapsed: F.dt)) }
    }

    func give(_ s: inout F.State, to f: Int) {
        s.ball = F.Ball()
        s.ball.owner = f
        s.ball.position = FootballPhysics.dribbleSpot(position: s.figures[f].position, facing: s.figures[f].facing)
        s.carried = 0
    }

    // MARK: Tackles

    func testComputerGivesAFreshCarrierAMomentBeforeTackling() throws {
        var s = solo()
        s.figures[0] = F.Figure(position: .zero, facing: 0)
        // A computer defender right in front of me, facing me: before, it lunged on the very next think.
        s.figures[2] = F.Figure(position: Vec2(40, 0), facing: .pi)
        give(&s, to: 0)
        let graceSteps = Int((FootballBrain.tackleGrace * 0.9) / F.dt)
        for _ in 0..<graceSteps {
            try step(&s)
            XCTAssertEqual(s.ball.owner, 0, "tackled \(s.carried) s after getting the ball")
            XCTAssertEqual(s.figures[2].lunge, 0, "no lunge during the grace")
        }
        // After the grace it does press home.
        var won = false
        for _ in 0..<90 {
            try step(&s)
            if s.ball.owner != 0 { won = true; break }
        }
        XCTAssertTrue(won, "the computer still tackles a carrier who stands still")
    }

    func testPresserClosesDownFromTheGoalSideWithoutShoving() throws {
        var s = solo()
        // I hold the ball in the middle facing the computer's goal (+x); its nearer defender starts behind me.
        s.figures[0] = F.Figure(position: .zero, facing: 0)
        s.figures[2] = F.Figure(position: Vec2(-120, 40), facing: 0)
        s.figures[3] = F.Figure(position: Vec2(260, -100), facing: .pi)
        give(&s, to: 0)
        var closest = Double.infinity
        for k in 0..<60 {
            s.carried = 0   // keep me "fresh" so this watches the approach, not the tackle
            try step(&s)
            if k > 20 { closest = min(closest, s.figures[2].position.distance(to: s.figures[0].position)) }
        }
        let presser = s.figures[2].position, carrier = s.figures[0].position
        XCTAssertGreaterThan(presser.x, carrier.x + 10, "went round to the goal side")
        XCTAssertLessThan(presser.distance(to: carrier), 70, "stays close")
        XCTAssertGreaterThan(closest, 2 * F.figureRadius - 1, "never runs into the carrier")
        XCTAssertLessThan(carrier.length, 12, "I am not shoved about")
    }

    // MARK: Loose balls

    func testInterceptMeetsTheBallsPath() {
        let ball = Vec2(-60, 0), velocity = Vec2(320, 0), from = Vec2(150, 90)
        let (point, time) = FootballBrain.intercept(ball: ball, velocity: velocity, from: from)
        XCTAssertGreaterThan(time, 0)
        XCTAssertLessThan(time, 1.5)
        XCTAssertEqual(point.y, 0, accuracy: 1)
        // Ahead of where the old "ball + 0.3 s of velocity" aim pointed, and reachable in time.
        XCTAssertGreaterThan(point.x, ball.x + velocity.x * 0.3)
        XCTAssertLessThanOrEqual(from.distance(to: point) - F.grabDistance * 0.6, FootballBrain.chaseSpeed * time + 1e-6)
        // A ball at rest is met where it lies.
        XCTAssertEqual(FootballBrain.intercept(ball: ball, velocity: .zero, from: from).point, ball)
    }

    func testComputerCollectsARollingBall() throws {
        var s = solo()
        s.ball = F.Ball()
        s.ball.position = Vec2(-120, 20)
        s.ball.velocity = Vec2(330, 40)
        var collected: Int?
        for _ in 0..<60 {
            try step(&s)
            if let o = s.ball.owner { collected = o; break }
        }
        XCTAssertNotNil(collected, "somebody runs onto it within 2 s")
        XCTAssertNotEqual(collected, 0, "(my figurine stands still in its corner)")
    }

    // MARK: A whole solo match

    /// A scripted phone: run at the ball, and once it has held the ball a moment, pass or shoot.
    struct Phone {
        var seq = 0
        var heldSince: Int?

        mutating func act(_ s: F.State, me: PlayerID, step: Int) -> [F.Action] {
            guard s.phase == .play, let c = s.controllers.first(where: { $0.id == me }), let f = c.figure else { return [] }
            seq += 1
            let fig = s.figures[f]
            if s.ball.owner == f {
                if heldSince == nil { heldSince = step }
                let goal = Vec2(F.halfLength, 0)
                let stick = (goal - fig.position).normalized
                if step - heldSince! > 25 {
                    heldSince = nil
                    let shoot = fig.position.distance(to: goal) < 200
                    return [.input(x: stick.x, y: stick.y, seq: seq), shoot ? .shootStart : .pass]
                        + (shoot ? [.shoot(u: 0.2, v: -0.3)] : [])
                }
                return [.input(x: stick.x, y: stick.y, seq: seq)]
            }
            heldSince = nil
            let d = s.ball.position - fig.position
            let stick = d.length > 4 ? d.normalized : .zero
            return [.input(x: stick.x, y: stick.y, seq: seq)]
        }
    }

    struct SoloMetrics {
        var playSteps = 0
        /// Longest run of steps each computer figurine (1, 2, 3) stood still in play.
        var longestStill = [0, 0, 0, 0]
        /// Steps the computer's two figurines spent within 45 units of each other, and the longest such run.
        var clumped = 0
        var longestClump = 0
        /// Longest run of steps a slow loose ball lay with nobody taking it.
        var longestIdle = 0
        /// Times the phone's figurine was tackled within 0.4 s of getting the ball.
        var quickLosses = 0
        var scores = [0, 0]

        var clumpShare: Double { Double(clumped) / Double(max(playSteps, 1)) }
    }

    /// Plays `seconds` of a solo match (the scripted phone against the computer) and measures it.
    func playSolo(seed: UInt64, seconds: Double = 90) throws -> SoloMetrics {
        var sim = GameSimulator<Football>(players: [PlayerInfo(id: me, name: "Solo")], seed: seed)
        var phone = Phone()
        var m = SoloMetrics()
        var stillFor = [0, 0, 0, 0]
        var clumpFor = 0
        var looseAndIdle = 0
        var lastOwner: Int?, gainedAt = 0
        for i in 0..<Int(seconds / F.dt) {
            for action in phone.act(sim.state, me: me, step: i) { try sim.send(action, as: me) }
            try sim.tick(F.dt)
            let s = sim.state
            if s.phase == .finished { break }
            guard s.phase == .play else { stillFor = [0, 0, 0, 0]; lastOwner = nil; continue }
            m.playSteps += 1
            for f in 1..<4 {
                let fig = s.figures[f]
                stillFor[f] = (fig.velocity.length < 8 && !fig.isBusy) ? stillFor[f] + 1 : 0
                m.longestStill[f] = max(m.longestStill[f], stillFor[f])
            }
            if s.figures[2].position.distance(to: s.figures[3].position) < 45 {
                m.clumped += 1
                clumpFor += 1
                m.longestClump = max(m.longestClump, clumpFor)
            } else {
                clumpFor = 0
            }
            if s.ball.owner == nil, s.ball.velocity.length < 30 {
                looseAndIdle += 1
                m.longestIdle = max(m.longestIdle, looseAndIdle)
            } else {
                looseAndIdle = 0
            }
            // The phone's figurine losing a ball it only just got (it never kicks that soon itself).
            let mine = s.controllers[0].figure
            if s.ball.owner != lastOwner {
                // A tackle leaves the carrier stumbling (its own kicks don't).
                if let last = lastOwner, last == mine, s.ball.owner != last, i - gainedAt < Int(0.4 / F.dt),
                   s.figures[last].stun > 0 {
                    m.quickLosses += 1
                }
                if s.ball.owner != nil, s.ball.owner == mine { gainedAt = i }
                lastOwner = s.ball.owner
            }
        }
        m.scores = sim.state.scores
        return m
    }

    func testSoloMatchAgainstTheComputerKeepsMovingAndPlaysFair() throws {
        var clumped = 0, play = 0
        for seed in 1...6 as ClosedRange<UInt64> {
            let m = try playSolo(seed: seed)
            clumped += m.clumped
            play += m.playSteps
            XCTAssertGreaterThan(m.playSteps, 300)
            for f in 1..<4 {
                XCTAssertLessThan(Double(m.longestStill[f]) * F.dt, 3, "seed \(seed): computer figurine \(f) stood still too long")
            }
            XCTAssertLessThan(Double(m.longestClump) * F.dt, 1.5, "seed \(seed): the computer's two figurines stuck together")
            XCTAssertLessThan(Double(m.longestIdle) * F.dt, 2, "seed \(seed): a loose ball lay unattended")
            XCTAssertEqual(m.quickLosses, 0, "seed \(seed): tackled the moment I got the ball")
            XCTAssertGreaterThan(m.scores.reduce(0, +), 0, "seed \(seed): somebody scores")
        }
        // About 14% before the off-ball spacing and tie-breaks.
        XCTAssertLessThan(Double(clumped) / Double(play), 0.12, "the computer's two figurines bunch up")
    }

    // MARK: The host's own phone

    /// On the phone that runs the match there is no network: the others are drawn about one step behind, not
    /// the 100 ms a phone on FaceTime needs, and a stick change goes out at most once a step.
    func testHostPhoneDrawsTheOthersWithLessDelay() throws {
        var base = F.publicView(solo())
        base.phase = .play
        let speed = 200.0
        func feed(_ client: FootballClient) {
            for k in 0...30 {
                var v = base
                v.tick = 100 + k
                v.figures[2].x = speed * Double(k) * F.dt
                v.figures[2].y = 0
                client.receive(v, F.PrivateView(ack: 0, team: 0, presses: 0), at: Double(k) * F.dt)
            }
        }
        let host = FootballClient(me: me, isHost: true), phone = FootballClient(me: me)
        feed(host)
        feed(phone)
        let now = 30 * F.dt + 0.005
        let hostX = try XCTUnwrap(host.frame(at: now)).view.figures[2].x
        let phoneX = try XCTUnwrap(phone.frame(at: now)).view.figures[2].x
        XCTAssertEqual(hostX, speed * (now - FootballClient.hostDelay), accuracy: 1)
        XCTAssertEqual(phoneX, speed * (now - FootballClient.networkDelay), accuracy: 1)
        XCTAssertLessThan(FootballClient.hostDelay, 0.06)

        var sender = host.sender
        XCTAssertEqual(sender.throttle, F.dt)
        XCTAssertNotNil(sender.action(stick: Vec2(0.5, 0), buttons: F.Buttons(), at: 0))
        XCTAssertNil(sender.action(stick: Vec2(0.6, 0), buttons: F.Buttons(), at: 0.02), "within a step: waits")
        XCTAssertNotNil(sender.action(stick: Vec2(0.6, 0), buttons: F.Buttons(), at: 0.034))
    }
}
