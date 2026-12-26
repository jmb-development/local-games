import XCTest
import GameCore
import RealtimeKit
@testable import Football

/// How evenly Table Kickabout moves on screen, frame by frame.
final class FootballPacingTests: XCTestCase {
    typealias F = Football
    let me = PlayerID("p0")

    private func view(tick: Int, rivalX: Double) -> F.PublicView {
        var s = F.initialState(players: [PlayerInfo(id: me, name: "A", colorIndex: 0),
                                         PlayerInfo(id: PlayerID("p1"), name: "B", colorIndex: 1)], seed: 5)
        s.phase = .play
        var v = F.publicView(s)
        v.tick = tick
        v.figures[2].x = rivalX
        v.figures[2].y = 0
        return v
    }

    private func noise(_ state: inout UInt64) -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }

    /// The frame callback runs up to 3 ms late, by a different amount each frame. A figurine running at a steady
    /// speed still moves the same distance every frame, at 60 and at 120 Hz.
    func testARunnerMovesEvenlyThoughFramesAreDrawnLate() throws {
        for refresh in [60.0, 120.0] {
            let speed = 200.0, client = FootballClient(me: me)
            var rng: UInt64 = 11, tick = 0, xs: [Double] = [], t = 0.0
            for k in 0..<Int(refresh * 2) {
                t = Double(k) / refresh
                while Double(tick) * F.dt <= t {
                    client.receive(view(tick: 100 + tick, rivalX: speed * Double(tick) * F.dt - 200),
                                   F.PrivateView(ack: 0, team: 0, presses: 0), at: Double(tick) * F.dt)
                    tick += 1
                }
                let frame = try XCTUnwrap(client.frame(wall: t + noise(&rng) * 0.003, displayTime: 500 + t))
                if t > 0.5 { xs.append(frame.view.figures[2].x) }
            }
            let even = speed / refresh
            for (a, b) in zip(xs, xs.dropFirst()) {
                XCTAssertEqual(b - a, even, accuracy: even * 0.05, "\(refresh) Hz")
            }
        }
    }

    /// Paused, nothing on the board moves; resumed, it carries on from there.
    func testNothingMovesWhileTheMatchIsPaused() throws {
        final class Raw: @unchecked Sendable { var value: Double = 10 }
        let raw = Raw(), line = MatchTimeline(rawNow: { raw.value })
        let speed = 200.0, client = FootballClient(me: me), frame = 1.0 / 60
        var tick = 0, display = 0.0
        func draw() throws -> Double {
            raw.value += frame
            display += frame
            while !line.isPaused, 10 + Double(tick) * F.dt <= line.now() {
                client.receive(view(tick: 100 + tick, rivalX: speed * Double(tick) * F.dt - 200),
                               F.PrivateView(ack: 0, team: 0, presses: 0), at: 10 + Double(tick) * F.dt)
                tick += 1
            }
            return try XCTUnwrap(client.frame(wall: line.now(), displayTime: display)).view.figures[2].x
        }
        var x = 0.0
        for _ in 0..<60 { x = try draw() }
        line.pause()
        let held = try draw()
        XCTAssertLessThan(held - x, speed * frame * 1.1)
        for _ in 0..<300 { XCTAssertEqual(try draw(), held) }
        line.resume()
        x = held
        for _ in 0..<60 {
            let next = try draw()
            XCTAssertGreaterThan(next, x)
            XCTAssertLessThan(next - x, speed * frame * 1.2, "no hop when play resumes")
            x = next
        }
    }

    /// My own figurine, drawn from the prediction on the host's phone, runs as evenly: the host's steps come up to
    /// 4 ms late and frames are drawn up to 3 ms late.
    func testMyOwnRunnerMovesEvenlyOnTheHostsPhone() throws {
        let players = [PlayerInfo(id: me, name: "A", colorIndex: 0), PlayerInfo(id: PlayerID("p1"), name: "B", colorIndex: 1)]
        var s = F.initialState(players: players, seed: 5)
        s.phase = .play
        s.ball.owner = nil
        s.ball.position = Vec2(0, -150)
        for f in 0..<4 { s.figures[f] = F.Figure(position: Vec2(-300 + 60 * Double(f), 150), facing: 0) }
        s.figures[0].position = Vec2(-300, 60)
        s.controllers[0].figure = 0
        let client = FootballClient(me: me, isHost: true)
        var rng: UInt64 = 3, next = 0.0, xs: [Double] = [], t = 0.0
        for k in 0..<130 {
            t = Double(k) / 60
            while next <= t {
                _ = try F.reduce(&s, .tick(elapsed: F.dt))
                client.receive(F.publicView(s), F.privateView(s, for: me), at: next)
                next = (next / F.dt).rounded() * F.dt + F.dt + noise(&rng) * 0.004
            }
            if let a = client.input(stick: Vec2(0.6, 0), at: t) { _ = try F.reduce(&s, .action(a, from: me)) }
            let frame = try XCTUnwrap(client.frame(wall: t + noise(&rng) * 0.003, displayTime: 500 + t))
            if t > 0.8 { xs.append(frame.view.figures[0].x) }
        }
        let steps = zip(xs.dropFirst(), xs).map { $0 - $1 }
        let mean = steps.reduce(0, +) / Double(steps.count)
        XCTAssertGreaterThan(mean, 1)
        for step in steps { XCTAssertEqual(step, mean, accuracy: mean * 0.1) }
    }

    /// On the host's phone a step that comes late (the main thread was busy) should not stop the other figurines:
    /// after the first one or two they run on through it. A steady host keeps the short delay.
    func testLateStepsOnTheHostsPhoneDoNotFreezeTheOthers() throws {
        let speed = 200.0
        /// Runs ten seconds with every 20th step `late` seconds late. The slowest frame (share of an even one) in the
        /// last eight seconds, and how far behind the host the runner is drawn at the end.
        func run(late: Double) throws -> (slowest: Double, fastest: Double, behind: Double) {
            let client = FootballClient(me: me, isHost: true)
            var tick = 0, last: Double?, slowest = 1.0, fastest = 1.0, behind = 0.0
            let even = speed / 60
            for k in 0..<600 {
                let t = Double(k) / 60
                while Double(tick) * F.dt + (tick % 20 == 10 ? late : 0) <= t {
                    let at = Double(tick) * F.dt + (tick % 20 == 10 ? late : 0)
                    client.receive(view(tick: 100 + tick, rivalX: speed * Double(tick) * F.dt),
                                   F.PrivateView(ack: 0, team: 0, presses: 0), at: at)
                    tick += 1
                }
                let x = try XCTUnwrap(client.frame(wall: t, displayTime: t)).view.figures[2].x
                if let last, t > 2 {
                    slowest = min(slowest, (x - last) / even)
                    fastest = max(fastest, (x - last) / even)
                }
                last = x
                behind = t - x / speed
            }
            return (slowest, fastest, behind)
        }
        let steady = try run(late: 0)
        XCTAssertEqual(steady.behind, FootballClient.hostDelay, accuracy: 0.002)
        let bumpy = try run(late: 0.03)
        XCTAssertGreaterThan(bumpy.slowest, 0.7, "never stops, at most eases a little")
        XCTAssertLessThan(bumpy.fastest, 1.3, "and never hops")
        XCTAssertLessThan(bumpy.behind, 0.081)
        XCTAssertGreaterThan(bumpy.behind, steady.behind)
        // A step far too late can't push it past the ceiling (a phone on a call has 100 ms and more).
        XCTAssertLessThan(try run(late: 0.2).behind, 0.081 + 0.001)
    }
}
