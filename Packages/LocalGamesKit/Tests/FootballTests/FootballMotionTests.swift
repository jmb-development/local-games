import XCTest
import GameCore
import RealtimeKit
@testable import Football

/// The figurines' drawn body language and the ball's hand-overs: nothing pops between frames.
final class FootballMotionTests: XCTestCase {
    typealias F = Football
    typealias Input = FigureAnimator.Input

    let frame = 1.0 / 120

    // MARK: Facing

    func testFacingSnapEasesInsteadOfJumping() {
        var a = FigureAnimator()
        a.update(Input(position: .zero, velocity: .zero, facing: 0), dt: frame)
        // The host turns the figurine half a turn at once (a lunge, a pass).
        let pose = a.update(Input(position: .zero, velocity: .zero, facing: .pi / 2), dt: frame)
        XCTAssertLessThan(abs(pose.yaw), 0.45, "the drawn facing turns only part of the way on the snap frame")
        var yaw = pose.yaw
        var steps = 0
        while abs(AngleMath.shortestDifference(from: yaw, to: .pi / 2)) > 0.01, steps < 120 {
            yaw = a.update(Input(position: .zero, velocity: .zero, facing: .pi / 2), dt: frame).yaw
            steps += 1
        }
        XCTAssertLessThan(Double(steps) * frame, 0.35, "and arrives within about a third of a second")
    }

    func testNormalTurningIsFollowedWithoutLag() {
        var a = FigureAnimator()
        var facing = 0.0
        a.update(Input(position: .zero, velocity: .zero, facing: facing), dt: frame)
        for _ in 0..<30 {
            facing += F.turnRate * frame   // turning at the rules' speed
            let pose = a.update(Input(position: .zero, velocity: .zero, facing: facing), dt: frame)
            XCTAssertEqual(pose.yaw, AngleMath.wrap(facing), accuracy: 1e-6)
        }
    }

    func testTeleportResetsTheAnimator() {
        var a = FigureAnimator()
        a.update(Input(position: .zero, velocity: Vec2(200, 0), facing: 0), dt: frame)
        let pose = a.update(Input(position: Vec2(-200, 0), velocity: .zero, facing: .pi), dt: frame)
        XCTAssertEqual(pose.yaw, AngleMath.wrap(.pi), accuracy: 1e-9, "a kickoff line-up snaps")
        XCTAssertEqual(pose.pitch, 0)
    }

    // MARK: Lean

    func testLeansIntoARunAndSettlesWhenStopping() {
        var a = FigureAnimator()
        var p = Vec2.zero, v = Vec2.zero
        var peak = 0.0
        var steps = 0
        // Speed up along +x as the rules do with the stick held.
        for _ in 0..<60 {
            FootballPhysics.move(position: &p, velocity: &v, stick: Vec2(1, 0), carrying: false, h: frame)
            let pose = a.update(Input(position: p, velocity: v, facing: 0), dt: frame)
            peak = max(peak, pose.pitch)
            steps += 1
        }
        XCTAssertGreaterThan(peak, 0.08, "tips forward while speeding up")
        // Let go: it pulls up, rocks back a little, then settles upright.
        var least = Double.infinity
        for _ in 0..<120 {
            FootballPhysics.move(position: &p, velocity: &v, stick: .zero, carrying: false, h: frame)
            least = min(least, a.update(Input(position: p, velocity: v, facing: 0), dt: frame).pitch)
        }
        XCTAssertLessThan(least, 0, "rocks back as it stops")
        XCTAssertGreaterThan(least, -0.2, "but only a little")
        for _ in 0..<120 { a.update(Input(position: p, velocity: .zero, facing: 0), dt: frame) }
        XCTAssertEqual(a.pose.pitch, 0, accuracy: 0.01, "and settles")
    }

    func testLungeLeanArrivesFastButNotInOneFrame() {
        var a = FigureAnimator()
        a.update(Input(position: .zero, velocity: .zero, facing: 0), dt: frame)
        let first = a.update(Input(position: .zero, velocity: Vec2(F.lungeSpeed, 0), facing: 0, lunging: true), dt: frame)
        XCTAssertLessThan(first.pitch, FigureAnimator.lungeLean * 0.5)
        for _ in 0..<12 { a.update(Input(position: .zero, velocity: Vec2(F.lungeSpeed, 0), facing: 0, lunging: true), dt: frame) }
        XCTAssertGreaterThan(a.pose.pitch, FigureAnimator.lungeLean * 0.8, "fully into the tackle within 0.1 s")
    }

    func testASlideTipsThePieceBackAndKeepsItDownUntilItGetsUp() {
        var a = FigureAnimator()
        a.update(Input(position: .zero, velocity: .zero, facing: 0), dt: frame)
        for _ in 0..<12 {
            a.update(Input(position: .zero, velocity: Vec2(F.slideSpeed, 0), facing: 0, lunging: true, sliding: true),
                     dt: frame)
        }
        XCTAssertLessThan(a.pose.pitch, FigureAnimator.slideLean * 0.8, "back on its heel, feet first")
        // Still on the floor while dizzy after the slide.
        for _ in 0..<6 {
            a.update(Input(position: .zero, velocity: .zero, facing: 0, stunned: true, sliding: true), dt: frame)
        }
        XCTAssertLessThan(a.pose.pitch, FigureAnimator.slideLean * 0.8)
        // Up again once the slide is over.
        for _ in 0..<40 { a.update(Input(position: .zero, velocity: .zero, facing: 0), dt: frame) }
        XCTAssertEqual(a.pose.pitch, 0, accuracy: 0.05)
    }

    func testLeansIntoTurns() {
        var a = FigureAnimator()
        // Running along +x, then turning toward +y (the figurine's left).
        var v = Vec2(200, 0)
        a.update(Input(position: .zero, velocity: v, facing: 0), dt: frame)
        for _ in 0..<20 {
            v = v.rotated(by: 0.05)
            a.update(Input(position: .zero, velocity: v, facing: v.angle), dt: frame)
        }
        XCTAssertGreaterThan(a.pose.roll, 0.02, "leans toward the inside of the turn")
    }

    // MARK: Stride and kick

    func testStrideNeverJumpsWhenThePaceChanges() {
        var a = FigureAnimator()
        var last: Double?
        for k in 0..<240 {
            let sprint = k >= 120
            let v = Vec2(sprint ? 290 : 220, 0)
            let bob = a.update(Input(position: .zero, velocity: v, facing: 0, sprinting: sprint), dt: frame).bob
            if let last { XCTAssertLessThan(abs(bob - last), 0.6, "frame \(k)") }
            last = bob
        }
    }

    func testKickSquashesAndRecoversButNotUnderReduceMotion() {
        var a = FigureAnimator()
        a.update(Input(position: .zero, velocity: .zero, facing: 0), dt: frame)
        a.kick()
        var lowest = 1.0
        for _ in 0..<12 { lowest = min(lowest, a.update(Input(position: .zero, velocity: .zero, facing: 0), dt: frame).squash) }
        XCTAssertLessThan(lowest, 0.93)
        for _ in 0..<120 { a.update(Input(position: .zero, velocity: .zero, facing: 0), dt: frame) }
        XCTAssertEqual(a.pose.squash, 1)

        var calm = FigureAnimator()
        calm.update(Input(position: .zero, velocity: .zero, facing: 0), dt: frame)
        calm.kick(reduceMotion: true)
        for _ in 0..<12 {
            XCTAssertEqual(calm.update(Input(position: .zero, velocity: .zero, facing: 0), dt: frame, reduceMotion: true).squash, 1)
        }
    }

    func testBadInputAndLongFramesStayFinite() {
        var a = FigureAnimator()
        a.update(Input(position: .zero, velocity: .zero, facing: 0), dt: frame)
        let pose = a.update(Input(position: Vec2(5, 0), velocity: Vec2(600, 0), facing: 3, lunging: true), dt: 2)
        XCTAssertTrue(pose.pitch.isFinite && pose.roll.isFinite && pose.yaw.isFinite && pose.bob.isFinite)
        let same = a.update(Input(position: Vec2(.nan, 0), velocity: .zero, facing: 0), dt: frame)
        XCTAssertEqual(same, pose)
    }

    // MARK: Ball

    func testBallHeightEasesDownWhenPickedOutOfTheAir() {
        var h = HeightSmoother()
        XCTAssertEqual(h.draw(30, source: 0, dt: frame), 30)
        let caught = h.draw(0, source: 1, dt: frame)
        XCTAssertGreaterThan(caught, 20, "no drop to the board in one frame")
        var z = caught
        for _ in 0..<60 { z = h.draw(0, source: 1, dt: frame) }
        XCTAssertEqual(z, 0, accuracy: 0.01)
    }

    func testNearBallBlendIsHeldThroughTheGoalCard() {
        let client = FootballClient(me: PlayerID("p"))
        var play = F.PublicView(tick: 10, phase: .play, countdown: 0, timeLeft: 100, overtime: nil, scores: [0, 0],
                                figures: (0..<4).map { F.FigureView(x: Double($0) * 40, y: 0) },
                                ball: F.BallView(x: 20, y: 0, vx: 600), timeScale: nil, aim: nil, kickoffTeam: 0,
                                lastGoal: nil, decided: nil)
        let present = (position: Vec2(30, 0), z: 0.0)
        // Near my figurine in play: fully in my time (the ball didn't change hands, so it ramps).
        var w = client.ballLeadWeight(play, view: play, predicted: 0, present: present, source: 0, dt: frame)
        for _ in 0..<30 { w = client.ballLeadWeight(play, view: play, predicted: 0, present: present, source: 0, dt: frame) }
        XCTAssertEqual(w, 1, accuracy: 1e-9)
        // The goal card goes up: prediction stops, but the ball is not pulled back along its path.
        play.phase = .goal
        w = client.ballLeadWeight(play, view: play, predicted: nil, present: present, source: 0, dt: frame)
        XCTAssertEqual(w, 1, accuracy: 1e-9)
        // Back in play with nobody near: it eases out rather than snapping.
        play.phase = .play
        let far = (position: Vec2(400, 0), z: 0.0)
        w = client.ballLeadWeight(play, view: play, predicted: 0, present: far, source: 0, dt: frame)
        XCTAssertGreaterThan(w, 0.9)
    }

    // MARK: Computer steering

    func testComputerSteeringWandersSmoothly() {
        var last: Double?
        for k in 0..<300 {
            let t = Double(k) * F.dt
            let w = FootballBrain.wander(t, figure: 2)
            XCTAssertLessThanOrEqual(abs(w), 1)
            if let last { XCTAssertLessThan(abs(w - last), 0.08, "no jumps between thinks") }
            last = w
        }
    }
}
