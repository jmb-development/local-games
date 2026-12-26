import XCTest
import GameCore
import RealtimeKit
@testable import PartyBoard

/// A phone's picture of a minigame: my character answers my thumb at once and ends up where the host has it.
final class MiniMotionTests: XCTestCase {
    private let me = PlayerID("me")

    /// A host 20 times a second and a phone 60 times a second, `lag` seconds apart each way. `push` can shove the host's
    /// copy of me about. Returns, each frame, where I am drawn and where the host has me.
    private func play(_ kind: MinigameKind = .crumbGrab, seconds: Double, lag: Double, stick: (Double) -> Vec2,
                      push: (Double, inout Mover) -> Void = { _, _ in }) -> [(time: Double, drawn: Vec2, host: Vec2)] {
        var motion = MiniMotion(kind), host = Mover(p: Vec2(0, 20))
        var snapshots: [(arrives: Double, tick: Int, p: Vec2)] = []
        var out: [(time: Double, drawn: Vec2, host: Vec2)] = []
        let legs = motion.legs!
        for f in 0..<Int(seconds * 60) {
            let t = Double(f) / 60
            if f % 3 == 0 {
                host.stick = t >= lag ? stick(t - lag) : .zero
                host.steer(dt: 1 / 20, maxSpeed: legs.maxSpeed, accel: legs.accel)
                push(t, &host)
                snapshots.append((t + lag, f / 3, host.p))
            }
            while let s = snapshots.first, s.arrives <= t {
                motion.insert(MiniFrame(bodies: [.init(id: me, p: s.p)]), tick: s.tick, at: t)
                snapshots.removeFirst()
            }
            if let frame = motion.frame(at: t, dt: 1 / 60, me: me, stick: stick(t)) {
                out.append((t, frame.body(me)!.p, host.p))
            }
        }
        return out
    }

    func testMyCharacterAnswersMyThumbAtOnce() {
        let run = play(seconds: 1, lag: 0.08) { $0 > 0.5 ? Vec2(1, 0) : .zero }
        let soon = run.last { $0.time < 0.6 }!
        XCTAssertGreaterThan(soon.drawn.x, 0.8, "moving within a tenth of a second")
        XCTAssertGreaterThan(soon.drawn.x, soon.host.x, "ahead of the host")
    }

    func testRunningAboutNeverJumps() {
        let run = play(seconds: 4, lag: 0.08) { Vec2(angle: $0 * 2.4) }
        for (a, b) in zip(run, run.dropFirst()) {
            XCTAssertLessThan((b.drawn - a.drawn).length, CrumbGrab.maxSpeed / 60 * 1.6, "a jump at \(b.time)")
        }
    }

    func testStandingStillEndsWhereTheHostHasMe() {
        let run = play(seconds: 3, lag: 0.08) { $0 < 1 ? Vec2(0.6, -0.6) : .zero }
        XCTAssertLessThan((run.last!.drawn - run.last!.host).length, 1)
    }

    func testAKnockMovesMeOver() {
        let run = play(seconds: 2, lag: 0.05, stick: { _ in .zero }) { t, m in if abs(t - 1) < 0.001 { m.p += Vec2(18, 0) } }
        XCTAssertLessThan((run.last!.drawn - run.last!.host).length, 1)
        for (a, b) in zip(run, run.dropFirst()) { XCTAssertLessThan((b.drawn - a.drawn).length, 5, "eased, not snapped") }
    }

    func testDashIsFeltAtOnceAndRecovers() {
        var motion = MiniMotion(.plateShove)
        for k in 0..<4 { motion.insert(MiniFrame(bodies: [.init(id: me, p: .zero)]), tick: k, at: Double(k) / 20) }
        _ = motion.frame(at: 0.2, dt: 1 / 60, me: me, stick: Vec2(1, 0))
        XCTAssertTrue(motion.dash(stick: Vec2(1, 0), at: 0.2))
        XCTAssertFalse(motion.dash(stick: Vec2(1, 0), at: 0.5))
        let next = motion.frame(at: 0.22, dt: 1 / 60, me: me, stick: Vec2(1, 0))!
        XCTAssertGreaterThan(next.body(me)!.p.x, 1.5)
        XCTAssertTrue(next.body(me)!.dashing)
        XCTAssertTrue(motion.dash(stick: Vec2(1, 0), at: 0.2 + PlateShove.dashCooldown))
    }

    func testOthersGlideBetweenSnapshots() {
        var motion = MiniMotion(.peaDodge)
        for k in 0..<8 {
            motion.insert(MiniFrame(bodies: [.init(id: me, p: Vec2(Double(k) * 2, 0))], things: [.init(id: 1, p: Vec2(0, Double(k) * 4))]), tick: k, at: Double(k) / 20)
        }
        let a = motion.frame(at: 0.325, dt: 1 / 60, me: nil, stick: .zero)!
        XCTAssertEqual(a.bodies[0].p.x, 9, accuracy: 0.6)
        XCTAssertEqual(a.things[0].p.y, 18, accuracy: 1.2)
    }
}

extension MiniMotionTests {
    /// Someone who slid off drops back in where the host puts them, without streaking across the pan.
    func testComingBackIsNoGlide() {
        let rival = PlayerID("rival"), me = PlayerID("mine")
        var motion = MiniMotion(.plateShove)
        for k in 0..<12 {
            let back = k >= 6, p = back ? Vec2(14, 0) : Vec2(0, 100)
            motion.insert(MiniFrame(bodies: [.init(id: rival, p: p, out: !back), .init(id: me, p: p, out: !back)]), tick: k, at: Double(k) / 20)
        }
        for f in 0..<24 {
            let frame = motion.frame(at: 0.3 + Double(f) / 60, dt: 1 / 60, me: me, stick: Vec2(0, 0))!
            let r = frame.body(rival)!, m = frame.body(me)!
            XCTAssertEqual(r.p, r.out ? Vec2(0, 100) : Vec2(14, 0))
            XCTAssertFalse(m.out)
            XCTAssertLessThan((m.p - Vec2(14, 0)).length, 1)
        }
    }
}
