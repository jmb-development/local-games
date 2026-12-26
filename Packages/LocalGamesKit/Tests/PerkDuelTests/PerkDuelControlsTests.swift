import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The thumb controls' arithmetic (spec 3.1, 3.2, 3.5): stick curve, down, aim power, tap against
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
        XCTAssertEqual(DuelStick.response(0.85), 1, accuracy: 1e-12, "full strength before the rim")
        // Half-way along the live range (0.1...0.85): 60% linear, 40% quadratic.
        XCTAssertEqual(DuelStick.response(0.475), 0.6 * 0.5 + 0.4 * 0.25, accuracy: 1e-12)
        XCTAssertGreaterThan(DuelStick.response(0.5), 0.4, "a half push already runs at a useful pace")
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

    func testRestingAimTurnsWithTheFigure() {
        let up = Vec2(angle: -0.4)          // up and to the right
        XCTAssertEqual(PerkDuel.restingAim(up, facing: 1), up)
        let turned = PerkDuel.restingAim(up, facing: -1)
        XCTAssertEqual(turned.x, -up.x, accuracy: 1e-12)
        XCTAssertEqual(turned.y, up.y, accuracy: 1e-12, "the lift of the spoon is kept")
        XCTAssertEqual(PerkDuel.restingAim(Vec2(0, -1), facing: -1), Vec2(0, -1), "straight up stays")
        XCTAssertEqual(PerkDuel.restingAim(Vec2(-1, 0), facing: -1), Vec2(-1, 0))
    }

    func testTheSpoonTurnsWithTheRunUnlessAiming() {
        var s = combatState(players: 2)
        // Aim up-right, then let go and run left: the spoon swings round to the left, keeping its lift.
        control(&s, 0, DuelInput(aim: Vec2(angle: -0.5), fire: false))
        simulate(&s, steps: 2)
        XCTAssertGreaterThan(s.fighters[0].aim.x, 0)
        control(&s, 0, DuelInput(mx: -1))
        simulate(&s, steps: 6) { st, _ in st.fighters[0].input = DuelInput(mx: -1) }
        XCTAssertEqual(s.fighters[0].body.facing, -1)
        XCTAssertLessThan(s.fighters[0].aim.x, 0, "the spoon points the way the figure runs")
        XCTAssertEqual(s.fighters[0].aim.y, Vec2(angle: -0.5).y, accuracy: 1e-9)
        // While the aim thumb is down the spoon stays on the aim, whichever way the figure runs.
        simulate(&s, steps: 6) { st, _ in st.fighters[0].input = DuelInput(mx: -1, aim: Vec2(1, 0), fire: true) }
        XCTAssertGreaterThan(s.fighters[0].aim.x, 0)
    }

    func testCameraLooksAheadOfARunner() {
        let p = Vec2(100, 50)
        XCTAssertNil(DuelCamera.leadPoint(position: p, velocity: Vec2(20, 0), bounds: nil), "walking pace: no lead")
        XCTAssertEqual(DuelCamera.leadPoint(position: p, velocity: Vec2(150, -300), bounds: nil)?.x ?? 0, 152.5,
                       accuracy: 1e-9)
        XCTAssertEqual(DuelCamera.leadPoint(position: p, velocity: Vec2(150, 0), bounds: nil)?.y, 50, "sideways only")
        XCTAssertEqual(DuelCamera.leadPoint(position: p, velocity: Vec2(-900, 0), bounds: nil)?.x ?? 0, 10,
                       accuracy: 1e-9, "at most 90 u ahead")
        let box = AABB(min: Vec2(60, 0), max: Vec2(400, 300))
        XCTAssertEqual(DuelCamera.leadPoint(position: p, velocity: Vec2(-900, 0), bounds: box)?.x ?? 0, 60,
                       accuracy: 1e-9, "never past the play area")
        XCTAssertNil(DuelCamera.leadPoint(position: Vec2(.nan, 0), velocity: Vec2(200, 0), bounds: nil))
        XCTAssertEqual(DuelCamera.leadPoint(position: Vec2(100, 900), velocity: Vec2(200, 0), bounds: box)?.y ?? 0, 300,
                       accuracy: 1e-9, "a figure below the table never drags the view down")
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

    func testAimAndReleaseWithACancelInTheMiddle() {
        var touch = DuelAimTouch(downAt: 10, at: o)
        touch.move(to: at(5, 0))
        XCTAssertNil(touch.releaseAim, "not aimed yet: letting go here is a tap, not an aimed flick")
        XCTAssertFalse(touch.isAiming)
        touch.move(to: at(40, -20))
        XCTAssertTrue(touch.isAiming)
        XCTAssertEqual(touch.releaseAim, touch.aimed, "letting go flicks along the aim")
        touch.move(to: at(4, 2))
        XCTAssertTrue(touch.isCancelling, "back in the middle")
        XCTAssertNil(touch.releaseAim, "letting go in the middle cancels")
        XCTAssertFalse(touch.isTap(liftedAt: 10.05), "a cancelled drag is not a tap either")
        touch.move(to: at(-30, 0))
        XCTAssertFalse(touch.isCancelling)
        XCTAssertLessThan(try XCTUnwrap(touch.releaseAim).x, 0, "aiming again after a cancel works")
    }

    func testAThumbSlidingOnFromJumpTakesOverTheAim() {
        // The aim pad's thumb is aiming; the same thumb (or the other) lands on Jump and slides on.
        var pad = DuelAimTouch(downAt: 1, at: at(0, 0))
        pad.move(to: at(40, -10))
        var jump = DuelAimTouch(downAt: 2, at: at(-90, 20))
        XCTAssertEqual(DuelAimTouch.leading([pad, jump]), pad, "a press that has not slid keeps the pad's aim")
        jump.move(to: at(-90 + 30, 20 - 30))
        XCTAssertEqual(DuelAimTouch.leading([pad, jump]), jump, "sliding on from Jump aims")
        XCTAssertEqual(DuelAimTouch.leading([pad, nil]), pad)
        XCTAssertEqual(DuelAimTouch.leading([nil, jump]), jump)
        XCTAssertNil(DuelAimTouch.leading([nil, nil]))
        // Neither has slid: the newest, which does not fire.
        let a = DuelAimTouch(downAt: 1, at: o), b = DuelAimTouch(downAt: 3, at: o)
        XCTAssertEqual(DuelAimTouch.leading([a, b]), b)
        XCTAssertFalse(DuelAimTouch.leading([a, b])!.dragged)
    }

    func testAThumbOnJumpOnlyAimsOnceItSlidesPastTheRim() {
        // Holding Jump for height while the thumb rolls a little must not start flicking.
        var jump = DuelAimTouch(downAt: 2, at: o, arming: DuelStick.buttonArm)
        jump.move(to: o + Vec2(18, -4))
        XCTAssertFalse(jump.dragged, "18 pt is past the pad's threshold but still on the button")
        XCTAssertNil(jump.aimed)
        jump.move(to: o + Vec2(26, -12))
        XCTAssertTrue(jump.dragged, "past the rim it aims")
        // Once aiming, easing back toward where it landed keeps aiming, as on the pad.
        jump.move(to: o + Vec2(4, 0))
        XCTAssertTrue(jump.dragged)
        // The pad itself still aims from its own threshold.
        var pad = DuelAimTouch(downAt: 1, at: o)
        pad.move(to: o + Vec2(18, -4))
        XCTAssertTrue(pad.dragged)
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

    private static let phones: [(screen: Vec2, safe: ScreenInsets)] = [
        (Vec2(667, 375), ScreenInsets()),
        (Vec2(852, 393), ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)),
        (Vec2(874, 402), ScreenInsets(top: 0, leading: 62, bottom: 21, trailing: 62)),
        (Vec2(956, 440), ScreenInsets(top: 0, leading: 62, bottom: 21, trailing: 62)),
    ]

    private func inside(_ a: AABB, _ b: AABB) -> Bool {
        a.min.x >= b.min.x - 1e-9 && a.min.y >= b.min.y - 1e-9 && a.max.x <= b.max.x + 1e-9 && a.max.y <= b.max.y + 1e-9
    }

    private func overlaps(_ a: AABB, _ b: AABB) -> Bool {
        a.min.x < b.max.x && b.min.x < a.max.x && a.min.y < b.max.y && b.min.y < a.max.y
    }

    func testLayoutOnTheSmallestScreen() {
        let l = DuelControlsLayout(screen: Vec2(667, 375), safe: ScreenInsets())
        func check(_ box: AABB, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ name: String) {
            XCTAssertEqual(box.min.x, x0, accuracy: 0.2, name); XCTAssertEqual(box.min.y, y0, accuracy: 0.2, name)
            XCTAssertEqual(box.max.x, x1, accuracy: 0.2, name); XCTAssertEqual(box.max.y, y1, accuracy: 0.2, name)
        }
        check(l.moveZone, 0, 52, 300, 375, "move zone")
        check(l.aimZone, 300, 52, 667, 375, "aim zone")
        check(l.jump, 479, 289, 547, 357, "jump")
        check(l.roll, 517, 226, 573, 282, "roll")
        check(l.score, 213.5, 6, 453.5, 42, "score")
        check(l.notice, 173.5, 48, 493.5, 72, "notice")
        check(l.toggles, 571, 4, 659, 48, "toggles")
        check(l.chrome, 0, 0, 92, 48, "chrome")
        XCTAssertEqual(l.moveRest, Vec2(84, 315))
        XCTAssertEqual(l.aimRest, Vec2(619, 323))
        XCTAssertEqual(l.score.min.x - l.chrome.max.x, 121.5, accuracy: 0.01)
        XCTAssertEqual(l.toggles.min.x - l.score.max.x, 117.5, accuracy: 0.01)
        // Jump and Roll sit inside the aim zone, Roll above Jump, with room between the discs: both act the moment
        // a thumb lands, so a thumb aimed at one must not land on the other.
        XCTAssertTrue(l.jump.min.x >= l.aimZone.min.x && l.roll.max.y < l.jump.min.y)
        let gap = ((l.roll.min + l.roll.max) * 0.5).distance(to: (l.jump.min + l.jump.max) * 0.5)
            - (DuelControlsLayout.rollSize + DuelControlsLayout.jumpSize) / 2
        XCTAssertGreaterThanOrEqual(gap, 12)
        // The aim hint is in the corner, outside both buttons; Jump's right edge is 46 pt clear of its left edge.
        XCTAssertGreaterThan(l.aimRest.x, l.roll.max.x)
        XCTAssertGreaterThan(l.aimRest.x, l.jump.max.x)
        XCTAssertEqual((l.aimRest.x - DuelControlsLayout.hintSize / 2) - l.jump.max.x, 46, accuracy: 1e-9)
        XCTAssertGreaterThan(DuelControlsLayout.jumpSize, DuelControlsLayout.rollSize, "Jump is the big one")
    }

    func testLayoutMeasuresFromTheSafeEdges() {
        let safe = ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)
        let l = DuelControlsLayout(screen: Vec2(852, 393), safe: safe)
        XCTAssertEqual(l.jump.max.x, 852 - 59 - 154 + 34, accuracy: 1e-9)
        XCTAssertEqual(l.jump.max.y, 393 - 21 - 52 + 34, accuracy: 1e-9)
        XCTAssertEqual(l.moveRest, Vec2(59 + 84, 393 - 21 - 60))
        XCTAssertEqual(l.aimRest, Vec2(852 - 59 - 48, 393 - 21 - 52))
        XCTAssertEqual(l.roll.min.y, 393 - 21 - 149, accuracy: 1e-9)
        XCTAssertEqual(l.chrome.min.x, 59)
        XCTAssertEqual(l.moveZone.min.x, 0, "a thumb may land in the inset")
        XCTAssertEqual(l.moveZone.max.x, 59 + 0.45 * (852 - 118), accuracy: 1e-9)
        XCTAssertEqual(l.aimZone.max.x, 852)
        XCTAssertEqual((l.score.min.x + l.score.max.x) / 2, 426, accuracy: 1e-9)
        XCTAssertEqual((l.notice.min.x + l.notice.max.x) / 2, 426, accuracy: 1e-9)
    }

    func testThePeasGaugeCountsWholePipsAndRefillsWhileReloading() {
        XCTAssertEqual(DuelAmmoGauge(ammo: 5, magazine: 5, reload: nil),
                       DuelAmmoGauge.make(pips: 5, filled: 5, reloading: false))
        XCTAssertEqual(DuelAmmoGauge(ammo: 2, magazine: 5, reload: nil).filled, 2)
        XCTAssertEqual(DuelAmmoGauge(ammo: 0, magazine: 5, reload: nil).filled, 0)
        // Reloading: pips refill one at a time, left to right.
        XCTAssertEqual(DuelAmmoGauge(ammo: 0, magazine: 5, reload: 0.1).filled, 0)
        XCTAssertEqual(DuelAmmoGauge(ammo: 0, magazine: 5, reload: 0.45).filled, 2)
        XCTAssertTrue(DuelAmmoGauge(ammo: 0, magazine: 5, reload: 0.45).reloading)
        // A big bowl: eight pips as a share, and the number beside them.
        // A part-full bowl reloading by itself still shows the peas it has, and tops up from there.
        XCTAssertEqual(DuelAmmoGauge(ammo: 3, magazine: 5, reload: 0).filled, 3)
        XCTAssertEqual(DuelAmmoGauge(ammo: 3, magazine: 5, reload: 0.5).filled, 4)
        XCTAssertEqual(DuelAmmoGauge(ammo: 3, magazine: 5, reload: 1).filled, 5)
        // One pea left in a big bowl still shows a pip.
        XCTAssertEqual(DuelAmmoGauge(ammo: 1, magazine: 12, reload: nil).filled, 1)
        XCTAssertEqual(DuelAmmoGauge(ammo: 0, magazine: 12, reload: 0.5).number, 6, "the number counts up while reloading")
        let big = DuelAmmoGauge(ammo: 9, magazine: 12, reload: nil)
        XCTAssertEqual(big.pips, 8)
        XCTAssertEqual(big.filled, 6)
        XCTAssertEqual(big.number, 9)
        XCTAssertNil(DuelAmmoGauge(ammo: 5, magazine: 5, reload: nil).number)
    }

    func testThePeasGaugeSitsRoundTheAimHintClearOfTheButtons() {
        for (screen, safe) in Self.phones {
            let l = DuelControlsLayout(screen: screen, safe: safe)
            let r = DuelAmmoGauge.pip / 2
            for n in 1...DuelAmmoGauge.maxPips {
                let pips = l.ammoPips(n)
                XCTAssertEqual(pips.count, n)
                for p in pips {
                    XCTAssertEqual(p.distance(to: l.aimRest), DuelAmmoGauge.radius, accuracy: 1e-9)
                    // Outside the resting hint, on the aim zone, and clear of both buttons.
                    XCTAssertGreaterThan(p.distance(to: l.aimRest) - r, DuelControlsLayout.hintSize / 2 + 4)
                    let pip = AABB(min: p - Vec2(r, r), max: p + Vec2(r, r))
                    XCTAssertTrue(inside(pip, l.aimZone))
                    for button in [l.roll, l.jump] {
                        let c = (button.min + button.max) * 0.5
                        XCTAssertGreaterThan(c.distance(to: p) - r - (button.max.x - button.min.x) / 2, 8, "\(n) pips on \(screen)")
                    }
                    XCTAssertTrue(inside(pip, l.ammoBox))
                }
                // Neighbours never touch.
                for (a, b) in zip(pips, pips.dropFirst()) { XCTAssertGreaterThan(a.distance(to: b), DuelAmmoGauge.pip + 3) }
            }
        }
        XCTAssertEqual(DuelControlsLayout(screen: Vec2(667, 375), safe: ScreenInsets()).ammoPips(0), [])
    }

    func testRestingControlsStayInTheCameraThumbCorners() {
        // The camera never frames a figure under its thumb corners, so every resting control must lie inside them:
        // then nothing a player tracks is ever under a hint or a button.
        for (screen, safe) in Self.phones {
            let l = DuelControlsLayout(screen: screen, safe: safe)
            let corners = DuelCamera.keepOuts(screen: screen, safe: safe)
            XCTAssertEqual(corners.count, 2)
            let controls = l.restingControls
            XCTAssertTrue(inside(controls[0], corners[0]), "move hint in the leading corner on \(screen)")
            for (k, box) in controls.enumerated().dropFirst() {
                XCTAssertTrue(inside(box, corners[1]), "control \(k) in the trailing corner on \(screen)")
            }
            // Generous room from the safe edges (and so from the home indicator).
            let right = screen.x - safe.trailing, bottom = screen.y - safe.bottom
            for box in controls {
                XCTAssertGreaterThanOrEqual(right - box.max.x, 18 - 1e-9)
                XCTAssertGreaterThanOrEqual(bottom - box.max.y, 18 - 1e-9)
                XCTAssertGreaterThanOrEqual(box.min.x - safe.leading, 18 - 1e-9)
            }
            // Nothing rests over the middle half of the safe play area (ART_DIRECTION 5a).
            let w = right - safe.leading, hgt = bottom - safe.top
            let middle = AABB(min: Vec2(safe.leading + w * 0.25, safe.top + hgt * 0.25),
                              max: Vec2(safe.leading + w * 0.75, safe.top + hgt * 0.75))
            for box in controls + l.topHUD { XCTAssertFalse(overlaps(box, middle), "\(box) over the middle on \(screen)") }
        }
    }

    func testAFigureUnderAHintOrTheNoticeIsSeen() {
        let l = DuelControlsLayout(screen: Vec2(667, 375), safe: ScreenInsets())
        XCTAssertEqual(l.noticeLow, AABB(min: Vec2(173.5, 345), max: Vec2(493.5, 369)))
        XCTAssertEqual(l.cover([]), DuelHUDCover())
        // A figure standing over the aim hint (593...645 x 297...349).
        let onAim = AABB(min: Vec2(610, 290), max: Vec2(640, 330))
        XCTAssertEqual(l.cover([onAim]), DuelHUDCover(aimHint: true))
        // A figure high in the middle is in the notice's place: the notice goes low.
        let high = AABB(min: Vec2(320, 50), max: Vec2(350, 90))
        let c = l.cover([high])
        XCTAssertTrue(c.notice)
        XCTAssertTrue(c.noticeGoesLow)
        // Both places taken: it stays up top.
        let low = AABB(min: Vec2(320, 330), max: Vec2(350, 360))
        XCTAssertFalse(l.cover([high, low]).noticeGoesLow)

        // A first-time hint there is two lines tall: a figure just under the line is in its way.
        let justUnder = AABB(min: Vec2(l.notice.min.x + 100, l.notice.max.y + 10),
                             max: Vec2(l.notice.min.x + 130, l.notice.max.y + 50))
        XCTAssertFalse(l.cover([justUnder]).notice)
        XCTAssertTrue(l.cover([justUnder], hintUp: true).noticeGoesLow)
        // Boxes from a camera: a figure drawn at the aim hint's centre covers it.
        let cam = DuelCamera(center: Vec2(400, 200), scale: 1.5)
        let frame = DuelCamera.frameRect(screen: l.screen, safe: l.safe)
        let world = cam.center + (l.aimRest - frame.center) / cam.scale
        let boxes = DuelControlsLayout.figureBoxes([world], camera: cam, screen: l.screen, safe: l.safe)
        XCTAssertTrue(l.cover(boxes).aimHint)
        XCTAssertFalse(l.cover(boxes).moveHint)
    }

    func testTheNoticesLowPlaceIsClearOfTheRestingControls() {
        for (screen, safe) in Self.phones {
            let l = DuelControlsLayout(screen: screen, safe: safe)
            for box in l.restingControls {
                XCTAssertFalse(overlaps(box, AABB(min: Vec2(l.noticeLow.min.x + 30, l.noticeLow.min.y),
                                                  max: Vec2(l.noticeLow.max.x - 30, l.noticeLow.max.y))),
                               "\(box) on \(screen)")
            }
            XCTAssertLessThanOrEqual(l.noticeLow.max.y, screen.y - safe.bottom)
        }
    }

    func testTheScoreCapsuleHoldsTheClockWithoutSqueezingIt() {
        // Two players race to 5, three or four to 4 (`Tuning.winsToTake`); the clock inset is fixed at 52 pt.
        XCTAssertEqual(DuelScoreMetrics.clockWidth, 52)
        for players in 2...4 {
            let wins = PerkDuel.Tuning.winsToTake(players: players)
            let w = DuelScoreMetrics.width(players: players, winsToTake: wins, clock: true)
            XCTAssertLessThanOrEqual(w, DuelScoreMetrics.maxWidth, "\(players) players: \(w) pt")
        }
        XCTAssertEqual(DuelScoreMetrics.width(players: 2, winsToTake: 5, clock: true), 238)
        XCTAssertEqual(DuelScoreMetrics.width(players: 4, winsToTake: 4, clock: true), 224)
        // Two heavy 15 pt monospaced digits are about 2 x 9.4 pt: the 22 pt box holds them.
        XCTAssertGreaterThanOrEqual(DuelScoreMetrics.clockDigitsWidth, 2 * 15 * 0.63)
    }

    func testFullRingOnTheAimHintClearsTheButtons() {
        for (screen, safe) in Self.phones {
            let l = DuelControlsLayout(screen: screen, safe: safe)
            let ringRadius = DuelStick.travel + 14
            // A thumb landing on the aim hint opens a full ring that touches neither Roll nor Jump, and starting
            // there aims rather than rolls.
            for button in [l.roll, l.jump] {
                let c = (button.min + button.max) * 0.5
                XCTAssertGreaterThan(c.distance(to: l.aimRest), ringRadius + (button.max.x - button.min.x) / 2)
            }
            XCTAssertFalse(overlaps(l.roll, l.jump))
            // Hints sit inside their zones, below the top band.
            let h = DuelControlsLayout.hintSize / 2
            XCTAssertTrue(inside(AABB(min: l.moveRest - Vec2(h, h), max: l.moveRest + Vec2(h, h)), l.moveZone))
            XCTAssertTrue(inside(AABB(min: l.aimRest - Vec2(h, h), max: l.aimRest + Vec2(h, h)), l.aimZone))
            XCTAssertTrue(inside(l.roll, l.aimZone) && inside(l.jump, l.aimZone))
        }
    }

    func testTopHUDLeavesTheNoticeAndTheBandClear() {
        for (screen, safe) in Self.phones {
            let l = DuelControlsLayout(screen: screen, safe: safe)
            // Chrome, score and toggles stay in the top band the camera keeps figures out of.
            for box in l.topHUD {
                XCTAssertLessThanOrEqual(box.max.y, safe.top + DuelControlsLayout.topBand)
                XCTAssertLessThanOrEqual(box.max.y, safe.top + DuelCamera.frameTop)
            }
            // The notice has its own slot under the capsule: never over it, the chrome or the toggles.
            XCTAssertGreaterThan(l.notice.min.y, l.score.max.y)
            for box in l.topHUD { XCTAssertFalse(overlaps(l.notice, box)) }
            XCTAssertGreaterThan(l.notice.min.x, l.chrome.max.x)
            XCTAssertLessThan(l.notice.max.x, l.toggles.min.x)
        }
    }
}
