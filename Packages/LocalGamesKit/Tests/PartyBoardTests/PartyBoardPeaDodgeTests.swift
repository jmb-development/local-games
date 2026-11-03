import XCTest
import GameCore
import RealtimeKit
@testable import PartyBoard

/// Pea Roll's forgiving tuning and the minigames' floating stick maths.
final class PartyBoardPeaDodgeTests: XCTestCase {

    func testAPeaGrazingTheDrawnEdgeMisses() {
        XCTAssertLessThan(PeaDodge.bodyRadius, PeaDodge.drawnRadius)
        var t = Table(players: 2)
        t.forceMinigame(.peaDodge)
        guard case var .peaDodge(g)? = t.state.mini, let p = g.bodies[t[0]]?.p else { return XCTFail() }
        // Touching the picture but not the hitbox.
        let graze = PeaDodge.bodyRadius + PeaDodge.peaRadius + 0.5
        XCTAssertLessThan(graze, PeaDodge.drawnRadius + PeaDodge.peaRadius)
        g.peas.append(PeaDodge.Pea(id: 10_000, p: p + Vec2(graze, 0), v: .zero))
        t.state.mini = .peaDodge(g)
        t.tick()
        XCTAssertEqual(t.game(PeaDodge.self)?.lives[t[0]], PeaDodge.lives)
    }

    func testPeasStayDodgeableLate() {
        // Even at the 20-second mark a pea is clearly slower than a character at full speed.
        XCTAssertLessThan(PeaDodge.peaSpeed(at: 20), PeaDodge.maxSpeed * 1.6)
        XCTAssertGreaterThanOrEqual(PeaDodge.spawnInterval(at: 60), 0.32)
        XCTAssertGreaterThan(PeaDodge.peaSpeed(at: 20), PeaDodge.peaSpeed(at: 0))
    }

    func testStickHasADeadZoneAndAFineControlCurve() {
        let o = Vec2(80, 80)
        XCTAssertEqual(PartyStick.vector(origin: o, touch: o + Vec2(5, 0)), .zero)
        XCTAssertEqual(PartyStick.vector(origin: o, touch: o + Vec2(PartyStick.travel, 0)).x, 1, accuracy: 1e-9)
        XCTAssertEqual(PartyStick.vector(origin: o, touch: o + Vec2(0, 4 * PartyStick.travel)), Vec2(0, 1))
        XCTAssertEqual(PartyStick.vector(origin: o, touch: Vec2(.nan, 0)), .zero)
        // A quarter push walks slowly (fine steps), half a push about a quarter of full speed.
        XCTAssertLessThan(PartyStick.vector(origin: o, touch: o + Vec2(PartyStick.travel / 4, 0)).x, 0.1)
        let half = PartyStick.vector(origin: o, touch: o + Vec2(-PartyStick.travel / 2, 0)).x
        XCTAssertLessThan(half, -0.2)
        XCTAssertGreaterThan(half, -0.35)
        var last = 0.0
        for k in 0...100 {
            let r = PartyStick.response(Double(k) / 100)
            XCTAssertGreaterThanOrEqual(r, last)
            last = r
        }
        // Past full travel the centre trails the thumb.
        XCTAssertEqual(PartyStick.followedOrigin(origin: o, touch: o + Vec2(100, 0)), o + Vec2(100 - PartyStick.travel, 0))
        XCTAssertEqual(PartyStick.followedOrigin(origin: o, touch: o + Vec2(10, 0)), o)
    }

    func testASmallPushMovesSlowlyAndStopsQuickly() {
        var m = Mover(p: .zero)
        m.setStick(PartyStick.vector(origin: .zero, touch: Vec2(PartyStick.travel / 4, 0)), seq: 1)
        for _ in 0..<20 { m.steer(dt: 0.05, maxSpeed: PeaDodge.maxSpeed, accel: PeaDodge.accel) }
        XCTAssertLessThan(m.v.length, PeaDodge.maxSpeed * 0.1)
        XCTAssertGreaterThan(m.v.length, 0)
        m.setStick(.zero, seq: 2)
        m.steer(dt: 0.05, maxSpeed: PeaDodge.maxSpeed, accel: PeaDodge.accel)
        XCTAssertEqual(m.v.length, 0, accuracy: 1e-9)
    }

    // Plate Shove shares the minigame stick (here rather than in PartyBoardMinigameTests, which another
    // change is editing).
    func testPlateShoveDashFollowsASmallDeliberatePush() throws {
        for share in [0.15, 0.2, 0.3] {
            var t = Table(players: 2)
            t.forceMinigame(.plateShove)
            let stick = PartyStick.vector(origin: .zero, touch: Vec2(-PartyStick.travel * share, 0))
            XCTAssertGreaterThan(stick.length, PlateShove.dashAimThreshold)
            try t.send(.stick(x: stick.x, y: stick.y, seq: 1), as: t[0])
            try t.send(.dash, as: t[0])
            let v = try XCTUnwrap(t.game(PlateShove.self)?.bodies[t[0]]?.v)
            XCTAssertGreaterThan(v.length, 100)
            XCTAssertLessThan(v.x, -0.99 * v.length, "dashes the way the stick points (\(share) of travel)")
        }
    }

    func testSlowPushesAreSentAndFineStepsCount() {
        // A 15% push is small after the curve, but starting to move always goes out.
        let small = PartyStick.vector(origin: .zero, touch: Vec2(PartyStick.travel * 0.15, 0))
        XCTAssertGreaterThan(small.x, 0)
        XCTAssertTrue(PartyStick.needsSend(x: small.x, y: small.y, lastX: 0, lastY: 0))
        XCTAssertTrue(PartyStick.startsOrStops(x: small.x, y: small.y, lastX: 0, lastY: 0))
        // Back to rest always goes out too.
        XCTAssertTrue(PartyStick.needsSend(x: 0, y: 0, lastX: 0.01, lastY: 0))
        // Steps of a couple of hundredths count; sub-step wobble doesn't.
        XCTAssertTrue(PartyStick.needsSend(x: 0.06, y: 0, lastX: 0.04, lastY: 0))
        XCTAssertFalse(PartyStick.needsSend(x: 0.05, y: 0, lastX: 0.04, lastY: 0))
        XCTAssertFalse(PartyStick.startsOrStops(x: 0.06, y: 0, lastX: 0.04, lastY: 0))
    }
}
