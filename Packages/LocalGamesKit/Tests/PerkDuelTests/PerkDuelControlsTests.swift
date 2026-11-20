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

    func testJumpGestureThresholdsAndRearm() {
        var held = false
        var presses = 0
        func feed(_ v: Double) {
            let s = DuelStick.jumpState(wasHeld: held, vertical: v)
            held = s.held
            if s.pressed { presses += 1 }
        }
        feed(-0.45)
        XCTAssertEqual(presses, 0, "-0.45 is not past -0.5")
        XCTAssertFalse(held)
        feed(-0.51)
        XCTAssertEqual(presses, 1)
        XCTAssertTrue(held)
        feed(-0.9); feed(-0.35)
        XCTAssertEqual(presses, 1, "holding up does not press again")
        XCTAssertTrue(held, "still held beyond -0.3")
        feed(-0.6)
        XCTAssertEqual(presses, 1, "not re-armed until it comes back above -0.3")
        feed(-0.29)
        XCTAssertFalse(held, "released above -0.3")
        feed(-0.51)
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

    func testDoubleTapOnTheMoveSideRolls() {
        var taps = DuelMoveTaps()
        XCTAssertFalse(taps.touchDown(at: 10), "a first touch never rolls")
        taps.lift(at: 10.1, downAt: 10, moved: 4, rolled: false)
        XCTAssertTrue(taps.touchDown(at: 10.3), "tap, then down again within 0.3 s")
        taps.lift(at: 10.35, downAt: 10.3, moved: 2, rolled: true)
        XCTAssertFalse(taps.touchDown(at: 10.4), "the rolling touch starts no new double tap")

        // Too slow, too far, held too long: no roll.
        taps.lift(at: 20.1, downAt: 20, moved: 4, rolled: false)
        XCTAssertFalse(taps.touchDown(at: 20.45))
        taps.lift(at: 30.1, downAt: 30, moved: 20, rolled: false)
        XCTAssertFalse(taps.touchDown(at: 30.2), "a push that ran is not a tap")
        taps.lift(at: 40.5, downAt: 40, moved: 2, rolled: false)
        XCTAssertFalse(taps.touchDown(at: 40.6), "a long press is not a tap")
        taps.lift(at: .nan, downAt: 50, moved: 2, rolled: false)
        XCTAssertFalse(taps.touchDown(at: 50.1))
    }

    func testAJumpNeedsASteepPush() {
        XCTAssertEqual(DuelStick.jumpPush(origin: o, touch: at(0, -40), held: false), -40.0 / 56, accuracy: 1e-12)
        XCTAssertEqual(DuelStick.jumpPush(origin: o, touch: at(50, -35), held: false), 0, "running up a little is not a jump")
        XCTAssertLessThan(DuelStick.jumpPush(origin: o, touch: at(20, -50), held: false), DuelStick.jumpOn)
        XCTAssertEqual(DuelStick.jumpPush(origin: o, touch: at(50, -35), held: true), -35.0 / 56, accuracy: 1e-12,
                       "once held, the real push keeps it held")
    }

    // MARK: Flicks of the left thumb

    /// A left thumb on the move stick, sampled at 120 Hz as a drag gesture reports it.
    private struct Thumb {
        var flicks: DuelMoveFlicks
        var origin: Vec2
        var at: Vec2
        var t: Double
        var jumps = 0
        var dashes: [Int] = []
        var buttonHeld = false

        init(_ p: Vec2, t: Double = 10) {
            flicks = DuelMoveFlicks(downAt: t, at: p)
            origin = p
            at = p
            self.t = t
        }

        /// Moves in a straight line to `p` (screen points) over `seconds`.
        mutating func go(to p: Vec2, over seconds: Double) {
            let n = max(1, Int((seconds * 120).rounded()))
            let from = at
            for k in 1...n {
                let q = from + (p - from) * (Double(k) / Double(n))
                t += seconds / Double(n)
                origin = DuelStick.followedOrigin(origin: origin, touch: q)
                at = q
                let r = flicks.move(to: q, origin: origin, at: t, otherHeld: buttonHeld)
                if r.jump { jumps += 1 }
                if let d = r.dash { dashes.append(d) }
            }
        }

        /// Moves to `p` over `seconds` the way a real thumb does (slow, fast, slow: minimum jerk), reported at `hz`
        /// with the first report `phase` of a report gap after the move starts (0 < phase <= 1). The clock ends
        /// on the report that arrives once the thumb has stopped.
        mutating func ease(to p: Vec2, over seconds: Double, hz: Double = 60, phase: Double = 1) {
            let dt = 1 / hz, from = at, start = t
            var s = phase * dt
            while true {
                let u = min(1, s / seconds)
                let k = u * u * u * (10 - 15 * u + 6 * u * u)
                step(to: from + (p - from) * k, at: start + s)
                if u >= 1 { break }
                s += dt
            }
        }

        private mutating func step(to q: Vec2, at time: Double) {
            t = time
            guard q != at else { return }
            origin = DuelStick.followedOrigin(origin: origin, touch: q)
            at = q
            let r = flicks.move(to: q, origin: origin, at: t, otherHeld: buttonHeld)
            if r.jump { jumps += 1 }
            if let d = r.dash { dashes.append(d) }
        }

        /// Holds still for `seconds` (a still thumb sends nothing).
        mutating func rest(_ seconds: Double) { t += seconds }

        var held: Bool { flicks.jumpHeld(at: t) }
    }

    func testAnUpwardFlickJumpsWhileRunning() {
        // Running right: the thumb pushed right and held there, then flicked up a little, still leaning right.
        var thumb = Thumb(o)
        thumb.go(to: at(40, 0), over: 0.12)
        thumb.rest(0.4)
        XCTAssertEqual(thumb.jumps, 0)
        thumb.go(to: at(46, -20), over: 0.06)
        XCTAssertEqual(thumb.jumps, 1, "20 pt up in 0.06 s, 17 degrees off vertical")
        XCTAssertEqual(thumb.flicks.steepHeld, false, "the stick itself is not pushed up steeply")
        XCTAssertTrue(thumb.held)
        thumb.rest(0.15)
        XCTAssertTrue(thumb.held, "held for full height")
        thumb.rest(0.6)
        XCTAssertTrue(thumb.held, "held while the thumb stays up (glide)")
        thumb.go(to: at(46, -14), over: 0.05)
        XCTAssertTrue(thumb.held, "6 pt back down is not yet a release")
        thumb.go(to: at(46, -10), over: 0.05)
        XCTAssertFalse(thumb.held, "10 pt back down lets go")
        XCTAssertEqual(thumb.jumps, 1)
    }

    func testAQuickFlickIsHeldForAFullJumpEvenIfTheThumbDropsAtOnce() {
        var thumb = Thumb(o)
        thumb.rest(0.3)
        thumb.go(to: at(0, -20), over: 0.05)
        XCTAssertEqual(thumb.jumps, 1)
        thumb.go(to: at(0, 0), over: 0.05)
        XCTAssertTrue(thumb.held, "within the minimum hold")
        // Long enough that the rise is past the jump cut (`jumpCutSpeed`): letting go no longer shortens it.
        XCTAssertGreaterThan(DuelMoveFlicks.jumpHoldMin, (T.jumpSpeed - T.jumpCutSpeed) / T.gravity)
        thumb.rest(DuelMoveFlicks.jumpHoldMin)
        XCTAssertFalse(thumb.held)
    }

    func testFlickAndLiftIsStillAFullJump() {
        var thumb = Thumb(o)
        thumb.rest(0.3)
        thumb.go(to: at(0, -20), over: 0.04)
        XCTAssertEqual(thumb.jumps, 1)
        thumb.flicks.lift()
        thumb.rest(0.05)
        XCTAssertTrue(thumb.held, "the minimum hold outlasts the thumb")
        thumb.rest(DuelMoveFlicks.jumpHoldMin)
        XCTAssertFalse(thumb.held, "and then lets go")
        // A steep push lets go the moment the thumb lifts.
        var steep = Thumb(o)
        steep.go(to: at(0, -40), over: 0.3)
        steep.rest(0.3)
        XCTAssertTrue(steep.held)
        steep.flicks.lift()
        XCTAssertFalse(steep.held)
    }

    func testTheFlickAngleLimit() {
        func flick(degreesFromUp a: Double, rise: Double = 20) -> Int {
            var thumb = Thumb(o)
            thumb.rest(0.3)
            let r = a * .pi / 180
            thumb.go(to: at(rise * tan(r), -rise), over: 0.06)
            return thumb.jumps
        }
        XCTAssertEqual(flick(degreesFromUp: 0), 1)
        XCTAssertEqual(flick(degreesFromUp: 45), 1)
        XCTAssertEqual(flick(degreesFromUp: 48), 1)
        XCTAssertEqual(flick(degreesFromUp: 55), 0, "too flat: a run start a little above level")
        XCTAssertEqual(flick(degreesFromUp: 62), 0)
        XCTAssertEqual(flick(degreesFromUp: 0, rise: 16), 0, "too small")
    }

    func testRunningWithARaisedThumbNeverJumps() {
        // A quick run start up and to the right (68 degrees off vertical), then a slow drift further up while
        // running: the steep push is not steep, and nothing rises fast enough to be a flick.
        var thumb = Thumb(o)
        thumb.go(to: at(50, -20), over: 0.1)
        thumb.rest(0.3)
        thumb.go(to: at(50, -34), over: 1.0)
        thumb.go(to: at(52, -30), over: 0.2)
        thumb.go(to: at(48, -30), over: 0.3)
        XCTAssertEqual(thumb.jumps, 0)
        XCTAssertFalse(thumb.held)
        XCTAssertEqual(thumb.dashes, [])
    }

    func testFlickEaseDownFlickIsTheAirJump() {
        var thumb = Thumb(o)
        thumb.rest(0.3)
        thumb.go(to: at(10, -20), over: 0.05)
        thumb.go(to: at(10, -24), over: 0.05)
        XCTAssertEqual(thumb.jumps, 1)
        // A little back down and a small rise: not past the release, so no second jump.
        thumb.go(to: at(10, -19), over: 0.05)
        thumb.go(to: at(10, -40), over: 0.06)
        XCTAssertEqual(thumb.jumps, 1, "never re-armed")
        // Down past the release, then up again.
        thumb.go(to: at(10, -20), over: 0.1)
        XCTAssertFalse(thumb.flicks.flickHeld(at: thumb.t + DuelMoveFlicks.jumpHoldMin))
        thumb.rest(0.1)
        thumb.go(to: at(10, -40), over: 0.06)
        XCTAssertEqual(thumb.jumps, 2)
    }

    func testASteepFlickPressesOnce() {
        // Straight up 34 pt fast: both the steep push (past -0.5) and a flick. One jump.
        var thumb = Thumb(o)
        thumb.rest(0.3)
        thumb.go(to: at(0, -34), over: 0.05)
        XCTAssertEqual(thumb.jumps, 1)
        thumb.rest(0.5)
        XCTAssertTrue(thumb.held)
        // The steep push still re-arms above -0.3 and presses again past -0.5 (the air jump, as before).
        thumb.go(to: at(0, -10), over: 0.1)
        thumb.rest(0.3)
        XCTAssertFalse(thumb.held)
        thumb.go(to: at(0, -32), over: 0.2)
        XCTAssertEqual(thumb.jumps, 2)
    }

    func testAFlickWhileTheJumpButtonIsHeldIsTheSameJump() {
        var thumb = Thumb(o)
        thumb.buttonHeld = true
        thumb.rest(0.3)
        thumb.go(to: at(0, -20), over: 0.05)
        XCTAssertEqual(thumb.jumps, 0)
    }

    func testASidewaysFlickFromARestingThumbDashes() {
        for way in [1.0, -1.0] {
            var thumb = Thumb(o)
            thumb.rest(0.2)
            thumb.ease(to: at(30 * way, 4), over: 0.06)
            XCTAssertEqual(thumb.dashes, [Int(way)], "way \(way)")
            XCTAssertEqual(thumb.jumps, 0)
            thumb.go(to: at(56 * way, 4), over: 0.05)
            XCTAssertEqual(thumb.dashes, [Int(way)], "one dash per flick")
        }
    }

    func testStartingARunNeverDashes() {
        // Touch down and slide at once, as fast as you like.
        var quick = Thumb(o)
        quick.go(to: at(50, 0), over: 0.05)
        XCTAssertEqual(quick.dashes, [])
        // Down, a short wait (under `settleTime`), then a fast slide.
        var shortWait = Thumb(o)
        shortWait.rest(0.1)
        shortWait.go(to: at(50, 0), over: 0.06)
        XCTAssertEqual(shortWait.dashes, [])
        // Down, rest, then an ordinary slide into a run (30 pt in 0.25 s).
        var slide = Thumb(o)
        slide.rest(0.4)
        slide.go(to: at(30, 0), over: 0.25)
        XCTAssertEqual(slide.dashes, [])
        // Resting jitter of a few points is still resting.
        var jitter = Thumb(o)
        jitter.go(to: at(3, 2), over: 0.05)
        jitter.rest(0.1)
        jitter.go(to: at(-2, 1), over: 0.05)
        jitter.rest(0.1)
        jitter.ease(to: at(28, 1), over: 0.05)
        XCTAssertEqual(jitter.dashes, [1])
    }

    func testTurningARunAroundIsNotADash() {
        // Running right with the thumb held at the rim, then swung fast to the left: a turn.
        var thumb = Thumb(o)
        thumb.go(to: at(50, 0), over: 0.15)
        thumb.rest(0.5)
        thumb.go(to: at(-30, 0), over: 0.08)
        XCTAssertEqual(thumb.dashes, [])
        // Running right, a further fast flick right (past the rim, the stick trails): a dash right.
        var on = Thumb(o)
        on.go(to: at(56, 0), over: 0.15)
        on.rest(0.5)
        on.ease(to: at(90, 0), over: 0.06)
        XCTAssertEqual(on.dashes, [1])
        // Running right, pushed on past the rim at an ordinary pace: still a run.
        var further = Thumb(o)
        further.go(to: at(45, 0), over: 0.15)
        further.rest(0.5)
        further.ease(to: at(80, 0), over: 0.15)
        XCTAssertEqual(further.dashes, [])
    }

    func testADiagonalFlickIsOneOrTheOther() {
        // 45 degrees above level: a jump; 25 degrees: a dash; never both.
        for (deg, jumps, dashes) in [(45.0, 1, 0), (25.0, 0, 1), (55.0, 1, 0)] {
            var thumb = Thumb(o)
            thumb.rest(0.3)
            let r = deg * .pi / 180
            thumb.ease(to: at(36 * cos(r), -36 * sin(r)), over: 0.06)
            XCTAssertEqual(thumb.jumps, jumps, "\(deg)")
            XCTAssertEqual(thumb.dashes.count, dashes, "\(deg)")
        }
    }

    /// Every phase of the touch reports against the move, at 60 and 120 Hz.
    private func eachReporting(_ body: (Double, Double) -> Void) {
        for hz in [60.0, 120.0] {
            for k in 1...8 { body(hz, Double(k) / 8) }
        }
    }

    func testARealSidewaysFlickDashesAtAnyReportRate() {
        // A thumb speeding up and slowing down, as thumbs do: 30 pt in 0.06 s, 36 pt in 0.08 s, 40 pt in 0.1 s.
        for (distance, seconds) in [(30.0, 0.05), (30.0, 0.06), (36.0, 0.08), (40.0, 0.1)] {
            for way in [1.0, -1.0] {
                eachReporting { hz, phase in
                    var thumb = Thumb(o)
                    thumb.rest(0.3)
                    thumb.ease(to: at(distance * way, 3), over: seconds, hz: hz, phase: phase)
                    XCTAssertEqual(thumb.dashes, [Int(way)], "\(distance) pt in \(seconds) s at \(hz) Hz, \(phase)")
                    XCTAssertEqual(thumb.jumps, 0)
                }
            }
        }
    }

    func testAFullPushFromRestStartsARunNotADash() {
        // A resting, centred thumb pushed to the rim over 0.15 s or more: an ordinary run start, however the
        // touches fall.
        for (distance, seconds) in [(56.0, 0.15), (40.0, 0.15), (56.0, 0.2), (56.0, 0.3), (30.0, 0.25)] {
            for way in [1.0, -1.0] {
                eachReporting { hz, phase in
                    var thumb = Thumb(o)
                    thumb.rest(0.4)
                    thumb.ease(to: at(distance * way, 0), over: seconds, hz: hz, phase: phase)
                    XCTAssertEqual(thumb.dashes, [], "\(distance) pt in \(seconds) s at \(hz) Hz, \(phase)")
                    XCTAssertEqual(thumb.jumps, 0)
                }
                var even = Thumb(o)
                even.rest(0.4)
                even.go(to: at(distance * way, 0), over: seconds)
                XCTAssertEqual(even.dashes, [], "steady \(distance) pt in \(seconds) s")
            }
        }
    }

    func testSpeedingUpFromAWalkIsNotADash() {
        // Walking with the thumb part way out, then pushed on to the rim. (A 40 pt push in 0.1 s is a flick.)
        for (out, list) in [(17.0, [0.15, 0.2]), (20.0, [0.15, 0.2]), (25.0, [0.1, 0.15, 0.2]), (30.0, [0.1, 0.15, 0.2])] {
            for seconds in list {
                eachReporting { hz, phase in
                    var thumb = Thumb(o)
                    thumb.ease(to: at(out, 0), over: 0.2, hz: hz, phase: phase)
                    thumb.rest(0.4)
                    thumb.ease(to: at(56, 0), over: seconds, hz: hz, phase: phase)
                    XCTAssertEqual(thumb.dashes, [], "from \(out) pt over \(seconds) s at \(hz) Hz, \(phase)")
                }
            }
        }
    }

    func testAFlickUpJumpsWithTheRunningThumbALittleLow() {
        for (from, to) in [(at(40, 5), at(40, -15)), (at(40, 10), at(40, -14)), (at(56, 6), at(56, -14)),
                           (at(40, 10), at(60, -20))] {
            eachReporting { hz, phase in
                var thumb = Thumb(o)
                thumb.ease(to: from, over: 0.15, hz: hz, phase: phase)
                thumb.rest(0.4)
                XCTAssertEqual(thumb.jumps, 0)
                thumb.ease(to: to, over: 0.06, hz: hz, phase: phase)
                XCTAssertEqual(thumb.jumps, 1, "\(from) to \(to) at \(hz) Hz, \(phase)")
            }
        }
    }

    func testAThumbThatShiftedOnItsRestStillDashes() {
        // Thumbs drift a few points after landing; a flick from there is still a flick.
        for drift in [2.0, 3.0, 4.0, 5.5] {
            for way in [1.0, -1.0] {
                eachReporting { hz, phase in
                    var thumb = Thumb(o)
                    thumb.go(to: at(drift * way, 1), over: 0.2)
                    thumb.rest(0.3)
                    thumb.ease(to: at((drift + 30) * way, 2), over: 0.06, hz: hz, phase: phase)
                    XCTAssertEqual(thumb.dashes, [Int(way)], "drift \(drift), way \(way), \(hz) Hz, \(phase)")
                }
            }
        }
        // Or shifted away from the flick: the flick counts from where the thumb sat.
        for drift in [4.0, 5.5] {
            for way in [1.0, -1.0] {
                eachReporting { hz, phase in
                    var thumb = Thumb(o)
                    thumb.go(to: at(-drift * way, 1), over: 0.2)
                    thumb.rest(0.3)
                    thumb.ease(to: at((30 - drift) * way, 2), over: 0.06, hz: hz, phase: phase)
                    XCTAssertEqual(thumb.dashes, [Int(way)], "drift back \(drift), way \(way), \(hz) Hz, \(phase)")
                }
            }
        }
        // And from a walking or running thumb, a real flick on is a dash.
        for out in [20.0, 26.0, 38.0, 45.0] {
            eachReporting { hz, phase in
                var thumb = Thumb(o)
                thumb.ease(to: at(out, 0), over: 0.2, hz: hz, phase: phase)
                thumb.rest(0.4)
                thumb.ease(to: at(out + 30, 0), over: 0.06, hz: hz, phase: phase)
                XCTAssertEqual(thumb.dashes, [1], "from \(out) pt at \(hz) Hz, \(phase)")
            }
        }
    }

    func testADriftedThumbCanStillDashBack() {
        // The thumb has crept 8 pt right of where it landed, then flicks left: a dash, not a turn.
        var thumb = Thumb(o)
        thumb.go(to: at(8, 0), over: 0.3)
        thumb.rest(0.3)
        thumb.ease(to: at(-24, 2), over: 0.05)
        XCTAssertEqual(thumb.dashes, [-1])
    }

    func testComingBackUpFromAPushDownIsNotAJump() {
        var thumb = Thumb(o)
        thumb.rest(0.3)
        thumb.go(to: at(0, 40), over: 0.15)
        thumb.rest(0.2)
        thumb.go(to: at(0, 0), over: 0.08)
        XCTAssertEqual(thumb.jumps, 0, "back to the centre")
        thumb.go(to: at(4, -4), over: 0.03)
        XCTAssertEqual(thumb.jumps, 0, "a little past the centre")
        XCTAssertFalse(thumb.held)
        // Snapping back up from the bottom of the stick and overshooting the centre is still not a flick.
        for depth in [40.0, 56.0] {
            for over in [8.0, 12.0, 16.0] {
                eachReporting { hz, phase in
                    var snap = Thumb(o)
                    snap.ease(to: at(0, depth), over: 0.15, hz: hz, phase: phase)
                    snap.rest(0.3)
                    snap.ease(to: at(0, -over), over: 0.1, hz: hz, phase: phase)
                    XCTAssertEqual(snap.jumps, 0, "from \(depth) down to \(over) up, \(hz) Hz, \(phase)")
                }
            }
        }
    }

    func testTurningFromAPartialPushIsNotADash() {
        for way in [1.0, -1.0] {
            var thumb = Thumb(o)
            thumb.rest(0.3)
            thumb.go(to: at(15 * way, 0), over: 0.1)
            thumb.rest(0.3)
            thumb.go(to: at(-30 * way, 0), over: 0.1)
            XCTAssertEqual(thumb.dashes, [], "way \(way)")
        }
    }

    func testPuttingTheThumbStraightBackDownKeepsAFlickedJump() {
        var thumb = Thumb(o)
        thumb.rest(0.3)
        thumb.go(to: at(0, -22), over: 0.04)
        XCTAssertEqual(thumb.jumps, 1)
        thumb.flicks.lift()
        thumb.rest(0.03)
        // Down again at once, somewhere else on the stick.
        thumb.flicks = DuelMoveFlicks(downAt: thumb.t, at: at(10, 5), after: thumb.flicks)
        XCTAssertTrue(thumb.held, "what is left of the minimum hold carries over")
        thumb.rest(DuelMoveFlicks.jumpHoldMin)
        XCTAssertFalse(thumb.held)
        // A steep push carries nothing over: it let go when the thumb lifted.
        var steep = Thumb(o)
        steep.go(to: at(0, -40), over: 0.3)
        steep.flicks.lift()
        steep.flicks = DuelMoveFlicks(downAt: steep.t, at: o, after: steep.flicks)
        XCTAssertFalse(steep.held)
    }

    func testFlickLiftFlickIsTwoJumps() {
        // The second flick on a new touch, inside the first one's minimum hold, is the air jump.
        for gap in [0.03, 0.06, 0.1] {
            var thumb = Thumb(o)
            thumb.rest(0.3)
            thumb.ease(to: at(0, -24), over: 0.05)
            thumb.flicks.lift()
            thumb.rest(gap)
            thumb.flicks = DuelMoveFlicks(downAt: thumb.t, at: o, after: thumb.flicks)
            thumb.at = o
            thumb.origin = o
            thumb.ease(to: at(0, -24), over: 0.05)
            XCTAssertEqual(thumb.jumps, 2, "gap \(gap)")
            XCTAssertTrue(thumb.held)
        }
    }

    func testAStickRollWaitsBrieflyForADirection() {
        XCTAssertFalse(DuelMoveTaps.rollGoes(move: .zero, pendingSince: 1, now: 1.02, lifted: false))
        XCTAssertTrue(DuelMoveTaps.rollGoes(move: Vec2(-0.5, 0), pendingSince: 1, now: 1.02, lifted: false))
        XCTAssertTrue(DuelMoveTaps.rollGoes(move: .zero, pendingSince: 1, now: 1.09, lifted: false))
        XCTAssertTrue(DuelMoveTaps.rollGoes(move: .zero, pendingSince: 1, now: 1.01, lifted: true))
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
        check(l.roll, 477, 289, 545, 357, "roll")
        check(l.jump, 517, 225, 573, 281, "jump")
        check(l.score, 213.5, 6, 453.5, 42, "score")
        check(l.notice, 173.5, 48, 493.5, 72, "notice")
        check(l.toggles, 571, 4, 659, 48, "toggles")
        check(l.chrome, 0, 0, 92, 48, "chrome")
        XCTAssertEqual(l.moveRest, Vec2(84, 315))
        XCTAssertEqual(l.aimRest, Vec2(619, 323))
        XCTAssertEqual(l.score.min.x - l.chrome.max.x, 121.5, accuracy: 0.01)
        XCTAssertEqual(l.toggles.min.x - l.score.max.x, 117.5, accuracy: 0.01)
        // Roll and Jump sit inside the aim zone and do not overlap each other.
        XCTAssertTrue(l.roll.min.x >= l.aimZone.min.x && l.jump.max.y < l.roll.min.y)
        // The aim hint is in the corner, outside both buttons; Roll's right edge is 48 pt clear of its left edge.
        XCTAssertGreaterThan(l.aimRest.x, l.roll.max.x)
        XCTAssertGreaterThan(l.aimRest.x, l.jump.max.x)
        XCTAssertEqual((l.aimRest.x - DuelControlsLayout.hintSize / 2) - l.roll.max.x, 48, accuracy: 1e-9)
    }

    func testLayoutMeasuresFromTheSafeEdges() {
        let safe = ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)
        let l = DuelControlsLayout(screen: Vec2(852, 393), safe: safe)
        XCTAssertEqual(l.roll.max.x, 852 - 59 - 156 + 34, accuracy: 1e-9)
        XCTAssertEqual(l.roll.max.y, 393 - 21 - 52 + 34, accuracy: 1e-9)
        XCTAssertEqual(l.moveRest, Vec2(59 + 84, 393 - 21 - 60))
        XCTAssertEqual(l.aimRest, Vec2(852 - 59 - 48, 393 - 21 - 52))
        XCTAssertEqual(l.jump.min.y, 393 - 21 - 150, accuracy: 1e-9)
        XCTAssertEqual(l.chrome.min.x, 59)
        XCTAssertEqual(l.moveZone.min.x, 0, "a thumb may land in the inset")
        XCTAssertEqual(l.moveZone.max.x, 59 + 0.45 * (852 - 118), accuracy: 1e-9)
        XCTAssertEqual(l.aimZone.max.x, 852)
        XCTAssertEqual((l.score.min.x + l.score.max.x) / 2, 426, accuracy: 1e-9)
        XCTAssertEqual((l.notice.min.x + l.notice.max.x) / 2, 426, accuracy: 1e-9)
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
            for box in l.restingControls where box != l.roll {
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
