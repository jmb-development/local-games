import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// Quick checks on the decision camera's pieces (the sweeps are `BaseballFollowCameraTests`): the edge arrow for a
/// runner behind the camera, the rig holding once a play is over, and the lead runner.
final class BaseballDecisionCameraTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming

    /// The camera out with a ball in left-centre, looking away from home: a runner near home is behind it. The edge
    /// arrow still shows him (John's playtest: no arrows on outfield hits, because `project` drops points behind the
    /// camera), on the bottom edge, out of the thumbs' corners.
    func testAnEdgeArrowPointsAtARunnerBehindTheCamera() throws {
        let shot = F.followFraming([F.world(Vec2(-30, 110), height: 0), F.world(Vec2(-30, 110), height: 3)],
                                   focus: Vec2(-30, 110), elevation: F.followElevation, nearest: F.followNearest)
        let runner = F.world(B.basePath(0.3), height: 1.2)
        let size = SIMD2<Float>(667, 375)
        XCTAssertNil(shot.project(runner, width: size.x, height: size.y), "behind the camera")
        let p = shot.projectForEdge(runner, width: size.x, height: size.y)
        XCTAssertGreaterThan(p.y, size.y, "below the screen")
        let edge = try XCTUnwrap(SpoonBallRunnerEdge.place(p, width: size.x, height: size.y))
        XCTAssertGreaterThan(edge.point.y, size.y / 2)
        XCTAssertGreaterThan(sin(edge.angle), 0.5, "pointing down")
        XCTAssertGreaterThanOrEqual(edge.point.x, SpoonBallRunnerEdge.bottomCorner.x - 1e-3)
        XCTAssertLessThanOrEqual(edge.point.x, size.x - SpoonBallRunnerEdge.bottomCorner.x + 1e-3)
        // On screen: the same point as `project`.
        let ball = F.world(Vec2(-30, 110), height: 0)
        XCTAssertEqual(shot.projectForEdge(ball, width: size.x, height: size.y), shot.project(ball, width: size.x, height: size.y))
    }

    /// Once the play is over (`CameraAim.holds`) the rig keeps going to the shot it wanted as it ended, not to the
    /// new one, until an aim that doesn't hold comes.
    func testTheRigHoldsTheFramingOnceThePlayIsOver() {
        let a = F.infield
        let b = F.Shot(eye: a.eye + [20, 5, -30], look: a.look + [20, 0, -30], fieldOfView: a.fieldOfView)
        var rig = SpoonBallCamera(F.CameraAim(kind: .field, shot: a))
        for _ in 0..<60 { rig.follow(F.CameraAim(kind: .field, shot: b, holds: true), dt: 1.0 / 60) }
        XCTAssertLessThan(simd_distance(rig.shot.eye, a.eye), 1e-3, "held on the play's last framing")
        for _ in 0..<240 { rig.follow(F.CameraAim(kind: .field, shot: b), dt: 1.0 / 60) }
        XCTAssertLessThan(simd_distance(rig.shot.eye, b.eye), 0.05, "on with the next aim")
    }

    /// The lead runner is the one furthest round still running; nobody once everyone is out or home.
    func testTheLeadRunnerIsTheOneFurthestRound() {
        var run = B.RunPlay(by: nil, bases: 0b11, outs: 0, hold: nil)
        run.runners = [B.LiveRunner(start: 0, s: 0.4, at: 0, target: 1),
                       B.LiveRunner(start: 2, s: 2.5, at: 0, target: 3),
                       B.LiveRunner(start: 1, s: 1.5, at: 0, target: 2)]
        XCTAssertEqual(F.leadRunner(run, at: 0), 1)
        run.runners[1].out = 0
        XCTAssertEqual(F.leadRunner(run, at: 0), 2)
        run.runners = []
        XCTAssertNil(F.leadRunner(run, at: 0))
    }
}
