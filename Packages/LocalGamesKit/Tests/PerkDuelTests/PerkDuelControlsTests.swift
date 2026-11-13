import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The thumb controls' arithmetic (spec 3.1, 3.2, 3.5): stick curve, jump gesture, down, aim power, tap against
/// drag, aim assist, auto-flick and where everything sits on the smallest screen.
final class PerkDuelControlsTests: XCTestCase {
    private let o = Vec2(200, 200)
    private func at(_ dx: Double, _ dy: Double) -> Vec2 { o + Vec2(dx, dy) }

    // MARK: Stick

    func testResponseCurve() {
        XCTAssertEqual(DuelStick.response(0), 0)
        XCTAssertEqual(DuelStick.response(0.1), 0, "inside the dead zone")
        XCTAssertEqual(DuelStick.response(1), 1, accuracy: 1e-12)
        XCTAssertEqual(DuelStick.response(3), 1, accuracy: 1e-12, "longer pushes are clamped")
        XCTAssertEqual(DuelStick.response(.nan), 0)
        // Half-way along the live range: 30% linear, 70% quadratic.
        XCTAssertEqual(DuelStick.response(0.55), 0.3 * 0.5 + 0.7 * 0.25, accuracy: 1e-12)
        var last = 0.0
        for k in 0...100 {
            let r = DuelStick.response(Double(k) / 100)
            XCTAssertGreaterThanOrEqual(r, last)
            last = r
        }
    }

    func testRunIsHorizontalOnlyAndSigned() {
        XCTAssertEqual(DuelStick.run(origin: o, touch: at(56, 0)), 1, accuracy: 1e-12)
        XCTAssertEqual(DuelStick.run(origin: o, touch: at(-56, 0)), -1, accuracy: 1e-12)
        XCTAssertEqual(DuelStick.run(origin: o, touch: at(0, -56)), 0)
        XCTAssertEqual(DuelStick.run(origin: o, touch: at(28, -50)), DuelStick.response(0.5), accuracy: 1e-12,
                       "pushing up-right still runs by the horizontal part alone")
    }

    func testJumpGestureThresholdsAndRearm() {
        var held = false
        var presses = 0
        func feed(_ v: Double) {
            let s = DuelStick.jumpState(wasHeld: held, vertical: v)
            held = s.held
            if s.pressed { presses += 1 }
        }
        feed(-0.5)
        XCTAssertEqual(presses, 0, "-0.5 is not past -0.55")
        XCTAssertFalse(held)
        feed(-0.56)
        XCTAssertEqual(presses, 1)
        XCTAssertTrue(held)
        feed(-0.9); feed(-0.4)
        XCTAssertEqual(presses, 1, "holding up does not press again")
        XCTAssertTrue(held, "still held beyond -0.35")
        feed(-0.6)
        XCTAssertEqual(presses, 1, "not re-armed until it comes back above -0.35")
        feed(-0.34)
        XCTAssertFalse(held, "released above -0.35")
        feed(-0.56)
        XCTAssertEqual(presses, 2, "re-armed")
        XCTAssertFalse(DuelStick.jumpState(wasHeld: false, vertical: .nan).pressed)
    }

    func testVerticalAndDownThreshold() {
        XCTAssertEqual(DuelStick.vertical(origin: o, touch: at(0, 28)), 0.5, accuracy: 1e-12)
        XCTAssertEqual(DuelStick.vertical(origin: o, touch: at(0, -200)), -1)
        XCTAssertLessThan(DuelStick.move(origin: o, touch: at(0, 0.6 * 56)).y, 0.6, "exactly 0.6 is not down")
        XCTAssertEqual(DuelStick.move(origin: o, touch: at(0, 0.61 * 56)).y, 1, "past 0.6 is my = 1")
        XCTAssertEqual(DuelStick.move(origin: o, touch: at(0, 56)).y, 1)
        let up = DuelStick.move(origin: o, touch: at(0, -56))
        XCTAssertEqual(up.y, -1, accuracy: 1e-12, "up is negative, for the roll direction")
        XCTAssertEqual(up.x, 0)
        // Nothing the stick sends while pushed up ever counts as down for the movement code.
        for k in 0...100 {
            let v = -1 + Double(k) / 100 * 1.6
            XCTAssertFalse(DuelStick.move(origin: o, touch: at(0, v * 56)).y > PerkDuel.Tuning.stickDown && v <= DuelStick.downOn)
        }
        XCTAssertEqual(DuelStick.move(origin: Vec2(.nan, 0), touch: o), .zero)
    }

    func testFollowedOriginTrailsPastTravel() {
        XCTAssertEqual(DuelStick.followedOrigin(origin: o, touch: at(30, 0)), o)
        let moved = DuelStick.followedOrigin(origin: o, touch: at(100, 0))
        XCTAssertEqual(moved.x, 244, accuracy: 1e-9)
        XCTAssertEqual(moved.distance(to: at(100, 0)), DuelStick.travel, accuracy: 1e-9)
    }

    // MARK: Aim

    func testAimPowerFromDragLength() {
        XCTAssertNil(DuelStick.aim(origin: o, touch: at(13.9, 0)), "inside the 14 pt threshold")
        let floor = DuelStick.aim(origin: o, touch: at(14, 0))
        XCTAssertEqual(floor?.length ?? 0, 0.55, accuracy: 1e-12)
        XCTAssertEqual(DuelStick.aim(origin: o, touch: at(0, -35))?.length ?? 0, 0.55 + 0.45 * 0.5, accuracy: 1e-12)
        XCTAssertEqual(DuelStick.aim(origin: o, touch: at(56, 0))?.length ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(DuelStick.aim(origin: o, touch: at(300, 0))?.length ?? 0, 1, accuracy: 1e-12)
        let dir = DuelStick.aim(origin: o, touch: at(30, -40))!
        XCTAssertEqual(dir.angle, Vec2(30, -40).angle, accuracy: 1e-12, "push toward where the pea should go")
        XCTAssertEqual(DuelStick.power(dragLength: 42), 0.55 + 0.45 * (28.0 / 42), accuracy: 1e-12)
    }

    func testTapAgainstDrag() {
        XCTAssertTrue(DuelStick.isTap(duration: 0.1, dragged: false))
        XCTAssertFalse(DuelStick.isTap(duration: 0.18, dragged: false), "0.18 s is a hold")
        XCTAssertFalse(DuelStick.isTap(duration: 0.05, dragged: true), "a drag is never a tap")

        var touch = DuelAimTouch(downAt: 10, at: o)
        touch.move(to: at(5, 5))
        XCTAssertFalse(touch.dragged)
        XCTAssertNil(touch.aimed)
        XCTAssertFalse(touch.fires(at: 10.1), "not flicking yet: it may still be a tap")
        XCTAssertTrue(touch.isTap(liftedAt: 10.12))
        XCTAssertTrue(touch.fires(at: 10.19), "held still past the tap time: a hold")
        XCTAssertFalse(touch.isTap(liftedAt: 10.2))

        touch.move(to: at(40, 0))
        XCTAssertTrue(touch.dragged)
        XCTAssertTrue(touch.fires(at: 10.01), "a drag flicks at once")
        XCTAssertFalse(touch.isTap(liftedAt: 10.05))
        let aimed = touch.aimed
        touch.move(to: at(3, 0))
        XCTAssertEqual(touch.aimed, aimed, "easing back to the centre keeps the aim")
    }

    // MARK: Aim assist and auto-flick

    private let me = Vec2(100, floorY - 14)
    private let rival = Vec2(320, floorY - 14)

    private func lowArc(_ world: World, power: Double = 1) -> Double {
        let (speed, gravity) = DuelAimAssist.flight(PerkDuel.Stats(), power: power)
        return Ballistics.solve(from: me + PerkDuel.Tuning.muzzleOffset, to: rival, speed: speed, gravity: gravity)!.low
    }

    func testAimAssistNudgesAtMostHalfTheGap() {
        let world = flatRoom()
        var nudged = 0
        // Powers whose low and high arcs are far apart (at 0.75 they are 6 degrees apart, both within the cone).
        for power in [0.9, 0.95, 1.0] {
            let target = lowArc(world, power: power)
            for k in -16...16 {
                let off = Double(k) * 0.5 * .pi / 180
                let aim = Vec2(angle: target + off) * power
                let out = DuelAimAssist.assisted(aim, from: me, rivals: [(seat: 1, pos: rival)], stats: PerkDuel.Stats(),
                                                 world: world)
                XCTAssertEqual(out.length, power, accuracy: 1e-9, "power is kept")
                let gap = AngleMath.shortestDifference(from: aim.angle, to: target)
                let moved = AngleMath.shortestDifference(from: aim.angle, to: out.angle)
                XCTAssertLessThanOrEqual(abs(moved), abs(gap) * DuelAimAssist.strength + 1e-9, "never more than half the gap")
                if abs(moved) > 1e-9 {
                    nudged += 1
                    XCTAssertEqual(moved.sign, gap.sign, "toward the arc")
                }
                if abs(off) > DuelAimAssist.cone + 1e-6 {
                    XCTAssertEqual(moved, 0, accuracy: 1e-12, "outside 6 degrees: untouched")
                }
            }
        }
        XCTAssertGreaterThan(nudged, 10, "the assist does act near the arc")
    }

    func testAimAssistNeedsAClearArc() {
        // A wall far taller than any arc stands between the two.
        let walled = flatRoom([.slab(200, -2000, 220, floorY)])
        let (speed, gravity) = DuelAimAssist.flight(PerkDuel.Stats(), power: 1)
        let solved = Ballistics.solve(from: me + PerkDuel.Tuning.muzzleOffset, to: rival, speed: speed, gravity: gravity)!.low
        let aim = Vec2(angle: solved + 0.03)
        let out = DuelAimAssist.assisted(aim, from: me, rivals: [(seat: 1, pos: rival)], stats: PerkDuel.Stats(), world: walled)
        XCTAssertEqual(out.angle, aim.angle, accuracy: 1e-12)
        XCTAssertNil(DuelAimAssist.autoFlickTarget(from: me, rivals: [(seat: 1, pos: rival)], stats: PerkDuel.Stats(), world: walled))
        XCTAssertEqual(DuelAimAssist.autoFlickTarget(from: me, rivals: [(seat: 1, pos: rival)], stats: PerkDuel.Stats(),
                                                     world: flatRoom()), 1)
    }

    func testAutoFlickPicksTheNearestReachableRival() {
        let world = flatRoom()
        let far = Vec2(420, floorY - 14), near = Vec2(250, floorY - 14), outOfRange = Vec2(1150, floorY - 14)
        XCTAssertEqual(DuelAimAssist.autoFlickTarget(from: me, rivals: [(seat: 2, pos: far), (seat: 3, pos: near)],
                                                     stats: PerkDuel.Stats(), world: world), 3)
        XCTAssertNil(DuelAimAssist.autoFlickTarget(from: me, rivals: [(seat: 2, pos: outOfRange)], stats: PerkDuel.Stats(),
                                                   world: world), "beyond the longest arc")
    }

    func testNoAssistInARivalsPepperCloud() {
        let cloud = PerkDuel.ObjectView(kind: .pepperCloud, x: 110, y: floorY - 20, owner: 1)
        XCTAssertTrue(DuelAimAssist.inRivalPepper([cloud], mySeat: 0, at: me))
        XCTAssertFalse(DuelAimAssist.inRivalPepper([cloud], mySeat: 1, at: me), "my own cloud does not count")
        XCTAssertFalse(DuelAimAssist.inRivalPepper([cloud], mySeat: 0, at: Vec2(300, floorY - 14)))
    }

    // MARK: Layout (spec 3.5)

    func testLayoutOnTheSmallestScreen() {
        let l = DuelControlsLayout(screen: Vec2(667, 375), safe: ScreenInsets())
        func check(_ box: AABB, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ name: String) {
            XCTAssertEqual(box.min.x, x0, accuracy: 0.2, name); XCTAssertEqual(box.min.y, y0, accuracy: 0.2, name)
            XCTAssertEqual(box.max.x, x1, accuracy: 0.2, name); XCTAssertEqual(box.max.y, y1, accuracy: 0.2, name)
        }
        check(l.moveZone, 0, 52, 300, 375, "move zone")
        check(l.aimZone, 300, 52, 667, 375, "aim zone")
        check(l.roll, 581, 289, 649, 357, "roll")
        check(l.jump, 579, 203, 651, 275, "jump")
        check(l.score, 213.5, 6, 453.5, 42, "score")
        check(l.toggles, 571, 4, 659, 48, "toggles")
        check(l.chrome, 0, 0, 92, 48, "chrome")
        XCTAssertEqual(l.moveRest, Vec2(96, 291))
        XCTAssertEqual(l.aimRest, Vec2(517, 291))
        XCTAssertEqual(l.score.min.x - l.chrome.max.x, 121.5, accuracy: 0.01)
        XCTAssertEqual(l.toggles.min.x - l.score.max.x, 117.5, accuracy: 0.01)
        // Roll and Jump sit inside the aim zone and do not overlap each other.
        XCTAssertTrue(l.roll.min.x >= l.aimZone.min.x && l.jump.max.y < l.roll.min.y)
    }

    func testLayoutMeasuresFromTheSafeEdges() {
        let safe = ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)
        let l = DuelControlsLayout(screen: Vec2(852, 393), safe: safe)
        XCTAssertEqual(l.roll.max.x, 852 - 59 - 52 + 34, accuracy: 1e-9)
        XCTAssertEqual(l.roll.max.y, 393 - 21 - 52 + 34, accuracy: 1e-9)
        XCTAssertEqual(l.moveRest, Vec2(59 + 96, 393 - 21 - 84))
        XCTAssertEqual(l.chrome.min.x, 59)
        XCTAssertEqual(l.moveZone.min.x, 0, "a thumb may land in the inset")
        XCTAssertEqual(l.moveZone.max.x, 59 + 0.45 * (852 - 118), accuracy: 1e-9)
        XCTAssertEqual(l.aimZone.max.x, 852)
        XCTAssertEqual((l.score.min.x + l.score.max.x) / 2, 426, accuracy: 1e-9)
    }

    func testRestingRingsClearTheButtons() {
        for (screen, safe) in [(Vec2(667, 375), ScreenInsets()),
                               (Vec2(852, 393), ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)),
                               (Vec2(956, 440), ScreenInsets(top: 0, leading: 62, bottom: 21, trailing: 62))] {
            let l = DuelControlsLayout(screen: screen, safe: safe)
            let ringRadius = DuelStick.travel + 14
            // The aim ring's centre is clear of Roll and Jump, so a thumb on its centre aims rather than rolls.
            for button in [l.roll, l.jump] {
                let c = (button.min + button.max) * 0.5
                XCTAssertGreaterThan(c.distance(to: l.aimRest), (button.max.x - button.min.x) / 2 + 20)
            }
            // The move ring sits inside its zone.
            XCTAssertGreaterThanOrEqual(l.moveRest.x - ringRadius, l.moveZone.min.x)
            XCTAssertLessThanOrEqual(l.moveRest.x + ringRadius, l.moveZone.max.x)
            XCTAssertGreaterThanOrEqual(l.moveRest.y - ringRadius, l.moveZone.min.y)
        }
    }
}
