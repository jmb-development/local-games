import XCTest
import simd
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// The pitch's flight (`Baseball.PitchFlight`, `SpoonBallPitchPath`) and the host's scatter
/// (`SpoonBallPitchAccuracy`).
final class BaseballPitchFlightTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming
    typealias Path = SpoonBallPitchPath

    /// Every kind and grade, to the corners, the middle, out of the zone and into the dirt.
    private var pitches: [B.PitchRecord] {
        var all: [B.PitchRecord] = []
        let spots: [(Double, Double)] = [(0, 0), (1.1, 1.1), (-1.1, 1.1), (1.1, -1.1), (-1.1, -1.1), (1.9, 0.4),
                                         (-1.9, -0.3), (0.3, 1.9), (0.2, -1.4), (-0.5, -1.9)]
        var n = 0
        for kind in B.PitchKind.allCases {
            for grade in [nil, B.PitchGrade.perfect, .good, .hanging, .wild] {
                for (x, y) in spots {
                    n += 1
                    all.append(B.PitchRecord(number: n, kind: kind, x: x, y: y, aimX: x, aimY: y, grade: grade))
                }
            }
        }
        return all
    }

    private func length(_ v: SIMD3<Float>) -> Float { (v * v).sum().squareRoot() }
    private func length(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }

    // MARK: Continuity

    /// From the wind-up through the release and the plate to the catch, sampled every 1/120 s: the drawn ball never
    /// jumps (each step is short), its velocity never jumps (the change in one step is bounded by the steady
    /// acceleration of whatever part of the path it is on) and there is no kink at the release or the plate.
    func testThePathIsOneSmoothCurve() {
        let h = 1.0 / 120
        for pitch in pitches {
            let flight = B.PitchFlight(pitch)
            let catchAt = pitch.plateTime + Path.catchSeconds(pitch)
            var points: [SIMD3<Float>] = []
            var t = 0.0
            while t <= catchAt - h { points.append(Path.drawn(pitch, at: t)); t += h }
            var worstFlight: Float = 0
            for k in 1..<(points.count - 1) {
                let second = length(points[k + 1] - 2 * points[k] + points[k - 1])
                let first = length(points[k + 1] - points[k])
                XCTAssertLessThan(first, 0.4, "\(pitch.kind) \(pitch.x),\(pitch.y) \(String(describing: pitch.grade)): no jump at \(k)")
                // Wind-up whip and catch included: at most a few hundred units/s^2 (a 1 unit/s kink is 0.008).
                XCTAssertLessThan(second, 0.06, "\(pitch.kind) \(pitch.x),\(pitch.y): bounded at step \(k)")
                let time = Double(k) * h
                if time > B.windup + h, time < pitch.plateTime - h {
                    worstFlight = max(worstFlight, second)
                }
            }
            // In flight the second difference is the path's steady acceleration (times at most 1.14 squared, the
            // time curve's fastest) plus the time curve's own easing (the path's speed, fastest at an end, times at
            // most 4 (1 - share) / duration), times h^2; the floor eases a dirt ball.
            let pathSpeed = Float(max(length(flight.releaseVelocity), length(flight.pathPlateVelocity)))
            let ease = pathSpeed * Float(4 * (1 - B.PitchFlight.plateSpeedShare) / flight.duration)
            let a = Float((flight.acceleration * flight.acceleration).sum().squareRoot()) * 1.3 + ease
            let vy = max(abs(flight.plateVelocity.y), abs(flight.releaseVelocity.y))
            let floorBend = Float(vy * vy) / (2 * Float(Path.floorBlend))
            XCTAssertLessThanOrEqual(worstFlight, (a + floorBend) * Float(h * h) * 1.05 + 1e-5,
                                     "\(pitch.kind) \(pitch.x),\(pitch.y): no kink in flight")
            // No kink at the release or the plate: the velocity just before matches just after.
            for joint in [B.windup, pitch.plateTime] {
                let e = 1e-4
                let before = (Path.drawn(pitch, at: joint - e) - Path.drawn(pitch, at: joint - 2 * e)) / Float(e)
                let after = (Path.drawn(pitch, at: joint + 2 * e) - Path.drawn(pitch, at: joint + e)) / Float(e)
                XCTAssertLessThan(length(after - before), 0.6, "\(pitch.kind) \(pitch.x),\(pitch.y) at \(joint)")
            }
        }
    }

    /// The flight in closed form: its velocity is the derivative of its position, and its acceleration is
    /// gravity plus the kind's spin push, scaled by the wind-up.
    func testTheFlightIsGravityPlusSpin() {
        for pitch in pitches {
            let flight = B.PitchFlight(pitch)
            // Sized with the people (`SpoonBallProportions.figure`, 1 today): the pitcher's throw.
            let expected = (SIMD3<Double>(0, -B.PitchFlight.gravity, 0) + pitch.kind.spinAcceleration * pitch.breakScale)
                * Double(SpoonBallProportions.figure)
            XCTAssertEqual(flight.acceleration, expected)
            XCTAssertEqual(flight.acceleration.z, 0, "nothing bends its path toward the plate")
            for k in 0...10 {
                let t = flight.duration * Double(k) / 10
                let e = 1e-5
                let numeric = (flight.position(after: t + e) - flight.position(after: t - e)) / (2 * e)
                let diff = numeric - flight.velocity(after: t)
                // At the hand and the plate the time curve (`progress`) meets its straight runs on, so the
                // velocity is continuous there but its rate of change is not: a central difference straddling the
                // joint is off by about e times that step.
                XCTAssertLessThan((diff * diff).sum().squareRoot(), k == 0 || k == 10 ? 2e-4 : 1e-5)
            }
        }
    }

    /// It eases into the plate along the very same path (the playtest's "the second half comes in too fast"):
    /// it leaves the hand at the path's own speed, is never more than 1.14 times it, and crosses the plate at
    /// `plateSpeedShare` of it, exactly when and where the record says; between, it only ever moves on toward the
    /// plate, and every point it passes is on the path. Seen from the batting camera, it grows on screen as it
    /// crosses at well under twice its average growth (it was 2.7 times at a steady speed).
    func testItEasesIntoThePlateAlongTheSamePath() {
        let share = B.PitchFlight.plateSpeedShare
        XCTAssertLessThan(share, 0.75)
        XCTAssertGreaterThan(share, 0.45)
        XCTAssertEqual(B.PitchFlight.progress(0).u, 0)
        XCTAssertEqual(B.PitchFlight.progress(0).rate, 1)
        XCTAssertEqual(B.PitchFlight.progress(1).u, 1, accuracy: 1e-12)
        XCTAssertEqual(B.PitchFlight.progress(1).rate, share, accuracy: 1e-12)
        var last = -1.0
        for k in 0...200 {
            let tau = Double(k) / 200
            let (u, rate) = B.PitchFlight.progress(tau)
            XCTAssertGreaterThan(u, last, "always on toward the plate")
            XCTAssertLessThanOrEqual(rate, 1 + (1 - share) / 3 + 1e-9)
            XCTAssertGreaterThanOrEqual(rate, share - 1e-9)
            let e = 1e-6
            let numeric = (B.PitchFlight.progress(tau + e).u - B.PitchFlight.progress(tau - e).u) / (2 * e)
            XCTAssertEqual(numeric, rate, accuracy: 1e-5)
            last = u
        }
        for pitch in pitches {
            let flight = B.PitchFlight(pitch)
            XCTAssertEqual(flight.plateVelocity, flight.pathPlateVelocity * share)
            XCTAssertEqual(flight.velocity(after: flight.duration), flight.plateVelocity)
            let t = flight.duration
            let pathRelease = flight.pathPlateVelocity - flight.acceleration * t
            XCTAssertLessThan(length(flight.releaseVelocity - pathRelease), 1e-9, "out of the hand as before")
            // Every point is the path's, a little further along in time.
            for k in 1...9 {
                let p = flight.position(after: t * Double(k) / 10)
                let u = B.PitchFlight.progress(Double(k) / 10).u
                let onPath = flight.plate + flight.pathPlateVelocity * ((u - 1) * t)
                    + flight.acceleration * (0.5 * (u - 1) * (u - 1) * t * t)
                XCTAssertLessThan(length(p - onPath), 1e-6)
                XCTAssertGreaterThanOrEqual(u, Double(k) / 10)
            }
        }
        // How fast it grows on screen as it crosses, against its average growth, from the toy batting camera's
        // depth behind the plate (one over the distance from the eye).
        let eye = Double(F.toyBatting.eye.z)
        let depth = -B.releaseWorld.z
        let average = log((eye + depth) / eye)
        XCTAssertLessThan(share * depth / eye / average, 1.7, "it doesn't rush the last stretch")
        XCTAssertGreaterThan(depth / eye / average, 2.5, "as a steady speed did")
    }

    // MARK: Release and crossing

    /// The pitch leaves the pitcher's hand (beside the pitcher, at shoulder height, on the release plane) and
    /// crosses the zone plane exactly where and when its record says.
    func testItLeavesTheHandAndCrossesAtTheRecord() {
        let r = B.releaseWorld
        let mound = F.world(B.fielderHomes[0], height: 0)
        XCTAssertEqual(Float(r.z), F.releaseZ, "on the release plane, in front of the mound")
        XCTAssertGreaterThan(Float(r.x) - mound.x, F.figureRadius, "out to the pitcher's side")
        XCTAssertGreaterThan(hypot(Float(r.x) - mound.x, Float(r.z) - mound.z), F.figureRadius + F.ballRadius,
                             "clear of the pitcher's body")
        XCTAssertGreaterThan(Float(r.y), F.zoneY + F.zoneScale * 0.4, "from up at the shoulder, not the zone's middle")
        XCTAssertLessThan(Float(r.y), F.moundTop + F.figureHeight, "below the top of the piece")
        XCTAssertEqual(B.releasePoint.x * Double(F.zoneScale), r.x, accuracy: 1e-12)
        XCTAssertEqual(B.releasePoint.y * Double(F.zoneScale) + Double(F.zoneY), r.y, accuracy: 1e-12)
        for pitch in pitches {
            let flight = B.PitchFlight(pitch)
            let start = flight.position(after: 0) - r
            XCTAssertLessThan((start * start).sum().squareRoot(), 1e-9, "starts at the hand")
            XCTAssertEqual(flight.duration, pitch.flight)
            XCTAssertEqual(flight.position(after: pitch.flight), B.plateCrossing(pitch), "crosses at the record")
            XCTAssertEqual(flight.position(after: pitch.flight).z, 0)
            // The drawn ball: in the hand at rest, at the release as it leaves, and on the crossing at the plate.
            XCTAssertEqual(Path.drawn(pitch, at: 0), F.handSpot)
            XCTAssertLessThan(length(Path.drawn(pitch, at: B.windup) - SIMD3(Float(r.x), Float(r.y), Float(r.z))), 1e-4)
            let point = B.pitchPoint(pitch, at: pitch.plateTime)
            XCTAssertEqual(point.x, pitch.x)
            XCTAssertEqual(point.y, pitch.y)
            XCTAssertEqual(point.depth, 1)
            let cross = Path.drawn(pitch, at: pitch.plateTime)
            XCTAssertEqual(cross, Path.plate(pitch))
            let trueY = F.zoneY + Float(pitch.y) * F.zoneScale
            if trueY >= F.pitchFloor() + Path.floorBlend {
                XCTAssertEqual(cross, [Float(pitch.x) * F.zoneScale, trueY, 0], "exactly the record's spot")
            } else {
                XCTAssertEqual(cross.x, Float(pitch.x) * F.zoneScale)
                XCTAssertEqual(cross.y, max(trueY, F.pitchFloor()), accuracy: Path.floorBlend / 4 + 1e-5, "resting on the plate")
            }
        }
    }

    /// Away from the hand (where the old drawing eased off the resting spot) the drawn ball is exactly the
    /// framing's `drawnPitch` of `pitchPoint`, so the framing tests that keep that line on screen cover it.
    func testTheDrawnBallIsTheFramingsLine() {
        for pitch in pitches where pitch.y > -0.9 {
            for k in 2...10 {
                let t = B.windup + pitch.flight * Double(k) / 10
                let framing = F.drawnPitch(B.pitchPoint(pitch, at: t))
                XCTAssertLessThan(length(Path.drawn(pitch, at: t) - framing), 1e-4, "\(pitch.kind) at \(k)")
            }
        }
    }

    /// The ball is drawn where the contact maths thinks it is: at the moment it crosses, its zone position is the
    /// record's, so a spoon ring there meets it dead centre, and a swing on time there is Perfect.
    func testTheContactMathMeetsTheDrawnBall() throws {
        for pitch in pitches where pitch.y >= -1.0 {
            let drawn = Path.drawn(pitch, at: pitch.plateTime)
            let seen = Vec2(Double(drawn.x / F.zoneScale), Double((drawn.y - F.zoneY) / F.zoneScale))
            XCTAssertEqual(seen.x, pitch.x, accuracy: 1e-5)
            XCTAssertEqual(seen.y, pitch.y, accuracy: 1e-5)
            let swing = B.Swing(pitch: pitch.number, time: pitch.plateTime, height: seen.y, power: 0.5, x: seen.x)
            let offset = B.spoonOffset(pitch: pitch, swing: swing, difficulty: .easy)
            XCTAssertEqual(offset.spot, 0, accuracy: 1e-4)
            let contact = try XCTUnwrap(B.contact(pitch: pitch, swing: swing, difficulty: .easy))
            XCTAssertEqual(contact.grade, .perfect)
            // The spoon ring for that aim sits on the drawn ball (just in front of the cutter).
            let ring = F.aimWorld(seen)
            XCTAssertLessThan(abs(ring.x - drawn.x) + abs(ring.y - drawn.y), 1e-4)
        }
    }

    // MARK: The three pitches

    /// The Sizzler is fast and nearly straight, the Swirl sweeps across, the Simmer is slow and drops; and each
    /// shows it out of the hand.
    func testTheThreeKindsFlyDifferently() {
        checkTheThreeKinds()
    }

    /// The same look at every knob: the people at today's size and at 0.4, the zone as designed and fitted to the
    /// batter. Every check is written against the pitch's own geometry (the pitcher's size, the hand it leaves, the
    /// line from that hand to its spot), so it is the same check at each.
    func testTheThreeKindsFlyDifferentlyAtEveryKnob() {
        defer {
            SpoonBallProportions.trying = nil
            SpoonBallProportions.tryingZoneFit = nil
        }
        for (fit, scale) in [(Float(0), Float(1)), (1, 1), (0, 0.4), (1, 0.4)] {
            SpoonBallProportions.tryingZoneFit = fit
            SpoonBallProportions.trying = scale
            checkTheThreeKinds("fit \(fit), people at \(scale)")
        }
    }

    private func checkTheThreeKinds(_ knobs: String = "today") {
        func flight(_ kind: B.PitchKind, x: Double = 0, y: Double = 0) -> B.PitchFlight {
            B.PitchFlight(B.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y, grade: .good))
        }
        let sizzler = flight(.sizzler), swirl = flight(.swirl), simmer = flight(.simmer)
        // A pitch's drop and break are the pitcher's throw, sized with the people (`SpoonBallProportions.figure`,
        // exactly 1 today); speeds toward the plate are the hand's depth over the host's flight time.
        let k = Double(SpoonBallProportions.figure)
        // Speed toward the plate (the Swirl's and the Simmer's whole speed out of the hand is a little more: the
        // Swirl starts out wide, the Simmer lofted), and the fastball is fastest overall too.
        XCTAssertGreaterThan(sizzler.releaseVelocity.z, swirl.releaseVelocity.z * 1.2, knobs)
        XCTAssertGreaterThan(swirl.releaseVelocity.z, simmer.releaseVelocity.z * 1.15, knobs)
        // Speeds toward the plate are the hand's depth over the host's flight time: in units of that depth (17
        // today, so exactly 20 and 15), since the hand moves with the pitcher's size about the mound.
        let depth = -B.releaseWorld.z / 17
        XCTAssertGreaterThan(sizzler.releaseVelocity.z, 20 * depth, knobs)
        XCTAssertLessThan(simmer.releaseVelocity.z, 15 * depth, knobs)
        XCTAssertGreaterThan(sizzler.releaseSpeed, max(swirl.releaseSpeed, simmer.releaseSpeed), knobs)
        // Break, halfway in, off the straight line from the hand to the spot, at the pitcher's size (today's
        // numbers times the people's scale).
        XCTAssertLessThan(abs(sizzler.midwayBend.x), 0.3 * k, knobs)
        XCTAssertLessThan(abs(sizzler.midwayBend.y), 1.1 * k, "the Sizzler's backspin keeps it on a flat line: \(knobs)")
        XCTAssertGreaterThan(abs(swirl.midwayBend.x), 3 * k, "the Swirl sweeps half a piece's height and more: \(knobs)")
        XCTAssertGreaterThan(abs(swirl.midwayBend.x), 8 * abs(sizzler.midwayBend.x), knobs)
        XCTAssertGreaterThan(simmer.midwayBend.y, 2 * k, "the Simmer floats over its line (a third of a piece) and drops late: \(knobs)")
        XCTAssertGreaterThan(simmer.midwayBend.y, 5 * sizzler.midwayBend.y, knobs)
        XCTAssertLessThan(simmer.acceleration.y, sizzler.acceleration.y - 6 * k, "and drops harder: \(knobs)")
        // Out of the hand: the Swirl heads out to the first-base side (it breaks back toward third), the Simmer
        // is lofted, the Sizzler leaves nearly on its line.
        let toSpot = B.plateCrossing(B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)) - B.releaseWorld
        XCTAssertLessThan(toSpot.x, 0, knobs)
        XCTAssertGreaterThan(swirl.releaseVelocity.x, 5 * k, "the Swirl starts out wide: \(knobs)")
        XCTAssertLessThan(swirl.acceleration.x, -20 * k, "and sweeps back across: \(knobs)")
        // Lofted: climbing out of the hand above its straight line to the spot, at the people's proportions (rise
        // in the pitcher's size, depth in the hand's). Today that line falls 1.6 over 17, so this is exactly
        // today's 0.35 above level at today's knobs; with the zone fitted lower the line falls more, and the
        // Simmer still climbs as far above it.
        func loft(_ f: B.PitchFlight) -> Double {
            let line = f.plate - B.releaseWorld
            return (f.releaseVelocity.y / f.releaseVelocity.z - line.y / line.z) * depth / k
        }
        XCTAssertGreaterThan(loft(simmer), 0.35 + 1.6 / 17, "lofted: \(knobs)")
        XCTAssertLessThan(sizzler.releaseVelocity.y / sizzler.releaseVelocity.z, simmer.releaseVelocity.y / simmer.releaseVelocity.z / 3, knobs)
        // And for every spot in the zone: the Swirl leaves the hand heading away from the zone, out past the hand
        // by half a unit of the pitcher's size and more, before it sweeps back in onto its spot; the Simmer leaves
        // the hand climbing.
        for x in [-1.0, 0, 1] {
            for y in [-1.0, 0, 1] {
                let swirl = flight(.swirl, x: x, y: y), simmer = flight(.simmer, x: x, y: y)
                XCTAssertGreaterThan(swirl.releaseVelocity.x, 0, "the Swirl heads out wide to \(x), \(y): \(knobs)")
                var widest = -Double.infinity
                for j in 0...100 { widest = max(widest, swirl.position(after: swirl.duration * Double(j) / 100).x) }
                XCTAssertGreaterThan(widest - B.releaseWorld.x, 0.5 * k, "out past the hand to \(x), \(y): \(knobs)")
                XCTAssertGreaterThan(simmer.releaseVelocity.y, 0, "the Simmer climbs out of the hand to \(x), \(y): \(knobs)")
            }
        }
        // The grade still shapes it: a perfect Swirl bends more than a good one, a hanging one hardly at all.
        func bend(_ grade: B.PitchGrade) -> Double {
            abs(B.PitchFlight(B.PitchRecord(number: 1, kind: .swirl, x: 0.5, y: 0, aimX: 0.5, aimY: 0, grade: grade)).midwayBend.x)
        }
        XCTAssertGreaterThan(bend(.perfect), bend(.good), knobs)
        XCTAssertGreaterThan(bend(.good), 1.8 * bend(.hanging), knobs)
        // Each turns about its own axis: backspin, sidespin.
        XCTAssertGreaterThan(abs(B.PitchFlight.spinAxis(.sizzler)!.x), 0.9)
        XCTAssertGreaterThan(abs(B.PitchFlight.spinAxis(.swirl)!.y), 0.9)
    }

    /// The ball leaves the drawn pitcher's own hand at every knob: through the wind-up and at the release the
    /// pitcher's throwing hand (the left; the mitt is on the right) is on the drawn tomato, placed as the scene
    /// places the pitcher (a step to the first-base side of the mound's middle, at the people's scale, rocking).
    func testTheBallLeavesThePitchersHand() {
        defer {
            SpoonBallProportions.trying = nil
            SpoonBallProportions.tryingZoneFit = nil
        }
        typealias Fig = SpoonBallFigure
        for (fit, scale) in [(Float(0), Float(1)), (1, 1), (0, 0.4), (1, 0.4)] {
            SpoonBallProportions.tryingZoneFit = fit
            SpoonBallProportions.trying = scale
            let mound = F.moundCentre
            let feet = SIMD3<Float>(mound.x + Fig.pitcherStep, mound.y, mound.z)
            for kind in B.PitchKind.allCases {
                let pitch = B.PitchRecord(number: 1, kind: kind, x: 0.5, y: -0.5, aimX: 0.5, aimY: -0.5, grade: .good)
                for j in 0...20 {
                    let t = B.windup * Double(j) / 20
                    let place = Fig.Placement(feet: feet, yaw: Fig.pitcherYaw, tip: Fig.pitcherRock(time: t), scale: scale)
                    let ball = place.local(Path.drawn(pitch, at: t))
                    let pose = Fig.pose(Fig.pitching(ball: ball, time: t))
                    // In the hand (its middle well within the hand: drawn right back, the arm is at full
                    // stretch), and exactly on it at the release.
                    let gap = simd_distance(pose.handLeft, ball), what = "\(kind) at \(t), fit \(fit), people at \(scale)"
                    XCTAssertLessThan(gap, j == 20 ? 1e-3 : Fig.handRadius / 2, what)
                }
                let release = B.releaseWorld
                XCTAssertLessThan(simd_distance(Path.drawn(pitch, at: B.windup),
                                                SIMD3<Float>(Float(release.x), Float(release.y), Float(release.z))), 1e-4)
            }
        }
    }

    /// The flight is a pure function of the record: the same record draws the same path on every phone.
    func testTheFlightDependsOnlyOnTheRecord() throws {
        let pitch = B.PitchRecord(number: 4, kind: .swirl, x: 0.62, y: -0.31, aimX: 0.5, aimY: -0.2, grade: .good)
        let decoded = try GameCoding.decode(B.PitchRecord.self, from: GameCoding.encode(pitch))
        for k in 0...40 {
            let t = Double(k) * 0.05
            XCTAssertEqual(Path.drawn(pitch, at: t), Path.drawn(decoded, at: t))
            XCTAssertEqual(B.pitchPoint(pitch, at: t), B.pitchPoint(decoded, at: t))
        }
    }

    // MARK: Accuracy

    /// The scatter radius grows with the miss on both sides of the Perfect band and never shrinks; it is capped;
    /// Easy is small (a perfect release within a twentieth of a zone unit, a Good one inside half a spoon ring) and
    /// Pro is never kinder.
    func testScatterGrowsWithTheMissAndIsBounded() {
        let easy = SpoonBallPitchAccuracy.easy, pro = SpoonBallPitchAccuracy.pro
        for kind in B.PitchKind.allCases {
            for table in [easy, pro] {
                var last = 0.0
                for k in 0...100 {
                    // Outward from the sweet spot, toward boiling over.
                    let release = min(kind.sweetSpot + Double(k) / 100, 1)
                    let r = table.radius(release: release, kind: kind)
                    XCTAssertGreaterThanOrEqual(r, last - 1e-12)
                    XCTAssertLessThanOrEqual(r, table.cap * kind.driftScale + 1e-12)
                    last = r
                }
                last = 0
                for k in 0...100 {
                    let release = max(kind.sweetSpot - Double(k) / 100, 0)
                    let r = table.radius(release: release, kind: kind)
                    XCTAssertGreaterThanOrEqual(r, last - 1e-12, "hanging")
                    last = r
                }
            }
            XCTAssertLessThanOrEqual(easy.radius(release: kind.sweetSpot, kind: kind), 0.05 * kind.driftScale)
            XCTAssertLessThanOrEqual(easy.radius(release: kind.sweetSpot + kind.goodBand * 0.999, kind: kind),
                                     B.reachWidth * kind.driftScale * 0.6)
            for k in 0...100 {
                let release = Double(k) / 100
                XCTAssertGreaterThanOrEqual(pro.radius(release: release, kind: kind), easy.radius(release: release, kind: kind))
            }
        }
    }

    /// The host's scatter: the same seed and the same aim give the same pitch; it lands within the radius; and
    /// over many seeds the miss grows with the mistiming.
    func testTheHostScatterIsSeededBoundedAndGrows() throws {
        let kind = B.PitchKind.sizzler
        let releases = [kind.sweetSpot, kind.sweetSpot + kind.goodBand * 0.9, kind.sweetSpot - kind.goodBand - 0.2,
                        kind.sweetSpot + kind.goodBand + 0.05, 1.0]
        var means: [Double] = []
        for release in releases {
            var total = 0.0
            for seed in 1...120 as ClosedRange<UInt64> {
                func throwIt(seed: UInt64) throws -> B.PitchRecord {
                    var sim = Table(playerCount: 2, seed: seed)
                    try sim.send(.pitch(BaseballClient.aim(kind: kind, target: Vec2(0.3, -0.2), release: release)), as: sim[1])
                    return try XCTUnwrap(sim.state.pitch)
                }
                let a = try throwIt(seed: seed), b = try throwIt(seed: seed)
                XCTAssertEqual(a, b, "seeded on the host")
                // Where the scatter centred (a hanging pitch sags toward the middle first).
                var centre = Vec2(0.3, -0.2)
                if a.grade == .hanging {
                    let pull = min(0.75, 0.35 + 0.6 * (kind.sweetSpot - kind.goodBand - BaseballClient.aim(
                        kind: kind, target: centre, release: release).release!))
                    centre = Vec2.lerp(centre, Vec2(0, 0.1), pull)
                }
                let r = BaseballClient.aim(kind: kind, target: centre, release: release).release!
                let miss = hypot(a.x - centre.x, a.y - centre.y)
                XCTAssertLessThanOrEqual(miss, SpoonBallPitchAccuracy.easy.radius(release: r, kind: kind) + 0.01)
                total += miss
            }
            means.append(total / 120)
        }
        for k in 1..<means.count { XCTAssertGreaterThan(means[k], means[k - 1], "\(means)") }
        XCTAssertLessThan(means[0], 0.05, "a perfect release goes where it was aimed")
        // Different seeds scatter differently.
        var a = Table(playerCount: 2, seed: 1), b = Table(playerCount: 2, seed: 2)
        let aim = BaseballClient.aim(kind: .swirl, target: Vec2(0, 0), release: 0.82)
        try a.send(.pitch(aim), as: a[1])
        try b.send(.pitch(aim), as: b[1])
        XCTAssertNotEqual(a.state.pitch?.x, b.state.pitch?.x)
    }

    /// Computer pitchers use the same gauge and scatter: the better the bot, the closer its pitches land to
    /// where it aimed.
    @MainActor
    func testBetterBotsPitchCloserToTheirAim() async throws {
        func averageMiss(_ skill: BotSkill) -> Double {
            var total = 0.0, count = 0
            for seed in 1...3 as ClosedRange<UInt64> {
                let arena = BotArena<Baseball>(skills: [skill, skill], seed: seed)
                var seen = 0
                while arena.step(until: 3600) {
                    guard let pitch = arena.state.pitch, pitch.number != seen else { continue }
                    seen = pitch.number
                    guard pitch.grade != nil, pitch.grade != .hanging else { continue }
                    total += hypot(pitch.x - pitch.aimX, pitch.y - pitch.aimY)
                    count += 1
                }
                XCTAssertNotNil(arena.result, "the game settles")
            }
            return total / Double(max(count, 1))
        }
        let expert = averageMiss(.expert), easy = averageMiss(.easy)
        XCTAssertLessThan(expert, easy * 0.8, "expert \(expert), easy \(easy)")
    }

    // MARK: Past the plate

    /// After the plate, for every kind and grade: the ball keeps going the way it was going side to side (it never
    /// turns back toward a spot), it never goes below the floor (there or anywhere in flight), and it ends in the
    /// mitt, which has gone across to meet it, unless it is heading past the catcher's reach.
    func testPastThePlateItKeepsItsLineIntoTheMitt() {
        for pitch in pitches {
            let name = "\(pitch.kind) \(pitch.x),\(pitch.y) \(pitch.grade?.title ?? "-")"
            let floor = F.pitchFloor()
            var t = B.windup
            while t < pitch.plateTime {
                XCTAssertGreaterThanOrEqual(Path.drawn(pitch, at: t).y, floor - 1e-4, "\(name) in flight at \(t)")
                t += 1.0 / 240
            }
            let side = B.PitchFlight(pitch).plateVelocity.x
            let end = Path.catchSeconds(pitch)
            var last = Path.drawn(pitch, at: pitch.plateTime)
            for k in 1...120 {
                let p = Path.drawn(pitch, at: pitch.plateTime + end * Double(k) / 100)
                XCTAssertGreaterThanOrEqual(p.y, floor - 1e-4, "\(name): off the floor past the plate at \(k)")
                XCTAssertGreaterThanOrEqual(Float(side.sign == .minus ? -1 : 1) * (p.x - last.x), -1e-5,
                                            "\(name): never turns back sideways at \(k)")
                XCTAssertGreaterThanOrEqual(p.z, last.z - 1e-5, "\(name): never back toward the pitcher at \(k)")
                last = p
            }
            // It rests where it was heading: in the mitt's pocket when the catcher can reach it.
            let mitt = Path.mitt(pitch)
            XCTAssertLessThanOrEqual(abs(mitt.x), Path.catcherReach)
            let rest = Path.drawn(pitch, at: pitch.plateTime + end + 0.2)
            // The pocket is a person's size into the mitt (`pocketBase`; exactly today's 0.2 up, 0.3 in at scale 1).
            let pocket = SpoonBallProportions.person(SIMD3<Float>(0, 0.2, -0.3))
            XCTAssertEqual(rest.z, mitt.z + pocket.z, accuracy: 1e-4)
            if abs(rest.x) <= Path.catcherReach {
                XCTAssertLessThan(length(rest - (mitt + pocket)), 1e-4, "\(name): in the pocket")
            } else {
                XCTAssertEqual(mitt.x, rest.x.sign == .minus ? -Path.catcherReach : Path.catcherReach,
                               "\(name): the mitt stretches as far as it goes")
            }
        }
    }

    /// Every pitch thrown into the zone (any kind, any grade but wild) ends in the catcher's pocket, never beside the
    /// glove: the catcher reaches as far as any of them is heading.
    func testEveryStrikeEndsInTheGlove() {
        for pitch in pitches where abs(pitch.x) <= 1.1 && abs(pitch.y) <= 1.1 && pitch.grade != .wild {
            let rest = Path.drawn(pitch, at: pitch.plateTime + Path.catchSeconds(pitch) + 0.2)
            XCTAssertLessThanOrEqual(abs(rest.x), Path.catcherReach,
                                     "\(pitch.kind) \(pitch.x),\(pitch.y) \(pitch.grade?.title ?? "-") lands beside the glove")
        }
    }

    /// Wherever the mitt goes it stays under the zone in the batting shot: it never covers a strike. The low
    /// strike-zone camera at the toy scale puts the catcher and the mitt away (`SpoonBallFraming.hidesCatcher`),
    /// so there it can't; the mitt's slide is checked against today's batting shot, which keeps the catcher.
    func testTheMittNeverCoversTheZone() throws {
        XCTAssertEqual(F.hidesCatcher(eye: F.batting.eye), SpoonBallFraming.toyShare > 0.5)
        SpoonBallProportions.trying = 1
        SpoonBallProportions.tryingZoneFit = 0
        defer {
            SpoonBallProportions.trying = nil
            SpoonBallProportions.tryingZoneFit = nil
        }
        XCTAssertFalse(F.hidesCatcher(eye: F.batting.eye))
        for size in [SIMD2<Float>(667, 375), SIMD2<Float>(852, 393)] {
            let bottom = try XCTUnwrap(F.batting.project([0, F.zoneY - F.zoneScale, 0], width: size.x, height: size.y))
            for x in [-Path.catcherReach, 0, Path.catcherReach] {
                for dx in [-F.mittHalf.x, F.mittHalf.x] {
                    let top = SIMD3<Float>(x + dx, F.mittCatch(0).y + F.mittHalf.y, F.mittCatch(0).z)
                    let s = try XCTUnwrap(F.batting.project(top, width: size.x, height: size.y))
                    XCTAssertGreaterThan(s.y, bottom.y, "the mitt at \(x) on \(size)")
                }
            }
        }
    }

    // MARK: On screen (667 x 375)

    /// On the smallest phone, the whole drawn pitch (the wind-up in the hand, the early flight, the plate and on
    /// into the mitt), for every kind thrown Perfect, Good and Hanging to the zone's corners, stays on screen and
    /// clear of the HUD in both close shots; and a Hanging Simmer's float peaks under the top row of the HUD.
    func testTheDrawnPitchStaysOnScreenAndClearOfTheHUD() throws {
        let size = SIMD2<Float>(667, 375)
        let layout = SpoonBallLayout(size: CGSize(width: 667, height: 375))
        let battingHUD = layout.battingHUD.map { ($0.rect.insetBy(dx: -2, dy: -2), $0.name) }
        // The pitching shot's HUD on this phone (as `BaseballFramingTests` lays it out): the chrome, the
        // scoreboard, the pitch chips and the pad.
        let pitchingHUD = [(CGRect(x: 0, y: 0, width: 94, height: 50), "chrome"),
                           (CGRect(x: 477, y: 0, width: 190, height: 48), "scoreboard"),
                           (CGRect(x: 0, y: 175, width: 190, height: 200), "chips"),
                           (CGRect(x: 470, y: 195, width: 197, height: 180), "pad")]
        let spots: [(Double, Double)] = [(1.2, 1.2), (-1.2, 1.2), (1.2, -1.2), (-1.2, -1.2), (0, 0)]
        for (shot, hud) in [(F.batting, battingHUD), (F.pitching, pitchingHUD)] {
            for kind in B.PitchKind.allCases {
                for grade in [B.PitchGrade.perfect, .good, .hanging] {
                    for (x, y) in spots {
                        let pitch = B.PitchRecord(number: 1, kind: kind, x: x, y: y, aimX: x, aimY: y, grade: grade)
                        let end = pitch.plateTime + Path.catchSeconds(pitch)
                        for k in 0...60 {
                            let t = end * Double(k) / 60
                            let what = "\(kind) \(grade.title) \(x),\(y) at \(String(format: "%.2f", t))"
                            let s = try XCTUnwrap(shot.project(Path.drawn(pitch, at: t), width: size.x, height: size.y))
                            XCTAssertGreaterThan(s.x, 16, what)
                            XCTAssertLessThan(s.x, size.x - 16, what)
                            XCTAssertGreaterThan(s.y, 16, what)
                            XCTAssertLessThan(s.y, 367, what)
                            for (rect, name) in hud {
                                XCTAssertFalse(rect.contains(CGPoint(x: CGFloat(s.x), y: CGFloat(s.y))),
                                               "\(what) under the \(name) at \(s)")
                            }
                        }
                    }
                }
            }
        }
        // The highest a Hanging Simmer can float (scattered to the top of the pitch limit, at any side), under the
        // whole top row (chrome, turn strip, scoreboard) in both shots, with room for the ball.
        let top = Float(max(layout.chrome.maxY, layout.turnStrip.maxY, layout.scoreboard.maxY, 50))
        for x in [-B.pitchLimit, 0, B.pitchLimit] {
            let simmer = B.PitchRecord(number: 1, kind: .simmer, x: x, y: B.pitchLimit, aimX: 0, aimY: B.aimLimit,
                                       grade: .hanging)
            for shot in [F.batting, F.pitching] {
                var highest = Float.infinity
                var t = B.windup
                while t <= simmer.plateTime {
                    highest = min(highest, try XCTUnwrap(shot.project(Path.drawn(simmer, at: t),
                                                                      width: size.x, height: size.y)).y)
                    t += 0.01
                }
                XCTAssertGreaterThan(highest, top + 8, "the Simmer's peak at \(x) under the HUD's top row")
            }
        }
    }

    // MARK: Fixture

    /// Pitches thrown with a wind-up, recorded on this code (seeds 1 to 4, each kind, let go in the Perfect band, at
    /// the Good band's far edge, hanging and boiled over, aimed at (0.4, -0.3)): the host's scatter is the same
    /// every time. Lines are "seed kind release grade x y". Do not edit by hand.
    func testWindUpPitchesMatchTheRecording() throws {
        var lines: [String] = []
        for seed in 1...4 as ClosedRange<UInt64> {
            for kind in B.PitchKind.allCases {
                for release in [kind.sweetSpot, kind.sweetSpot + kind.goodBand * 0.95, kind.sweetSpot - kind.goodBand - 0.15, 1.0] {
                    var sim = Table(playerCount: 2, seed: seed)
                    let aim = BaseballClient.aim(kind: kind, target: Vec2(0.4, -0.3), release: release)
                    try sim.send(.pitch(aim), as: sim[1])
                    let p = try XCTUnwrap(sim.state.pitch)
                    lines.append("\(seed) \(kind.rawValue) \(aim.release!) \(p.grade!.rawValue) \(p.x) \(p.y)")
                }
            }
        }
        XCTAssertEqual(lines.joined(separator: "\n"), Self.windUpRecording)
    }

    static let windUpRecording = """
    1 sizzler 0.78 p 0.37 -0.32
    1 sizzler 0.904 g 0.23 -0.4
    1 sizzler 0.5 h -0.08 -0.3
    1 sizzler 1.0 w -0.61 -0.89
    1 swirl 0.7 p 0.37 -0.32
    1 swirl 0.842 g 0.27 -0.38
    1 swirl 0.4 h -0.02 -0.27
    1 swirl 1.0 w -0.48 -0.81
    1 simmer 0.62 p 0.38 -0.31
    1 simmer 0.791 g 0.29 -0.36
    1 simmer 0.29 h 0.03 -0.24
    1 simmer 1.0 w -0.35 -0.74
    2 sizzler 0.78 p 0.4 -0.26
    2 sizzler 0.904 g 0.38 -0.08
    2 sizzler 0.5 h 0.19 0.27
    2 sizzler 1.0 w 0.3 0.92
    2 swirl 0.7 p 0.4 -0.27
    2 swirl 0.842 g 0.39 -0.13
    2 swirl 0.4 h 0.2 0.19
    2 swirl 1.0 w 0.31 0.76
    2 simmer 0.62 p 0.4 -0.27
    2 simmer 0.791 g 0.39 -0.16
    2 simmer 0.29 h 0.2 0.13
    2 simmer 1.0 w 0.33 0.6
    3 sizzler 0.78 p 0.36 -0.28
    3 sizzler 0.904 g 0.21 -0.21
    3 sizzler 0.5 h -0.12 0.04
    3 sizzler 1.0 w -0.68 0.23
    3 swirl 0.7 p 0.37 -0.29
    3 swirl 0.842 g 0.25 -0.23
    3 swirl 0.4 h -0.05 0.01
    3 swirl 1.0 w -0.54 0.16
    3 simmer 0.62 p 0.38 -0.29
    3 simmer 0.791 g 0.28 -0.24
    3 simmer 0.29 h 0.01 -0.02
    3 simmer 1.0 w -0.4 0.09
    4 sizzler 0.78 p 0.35 -0.3
    4 sizzler 0.904 g 0.15 -0.32
    4 sizzler 0.5 h -0.22 -0.15
    4 sizzler 1.0 w -0.87 -0.39
    4 swirl 0.7 p 0.36 -0.3
    4 swirl 0.842 g 0.21 -0.31
    4 swirl 0.4 h -0.13 -0.15
    4 swirl 1.0 w -0.7 -0.37
    4 simmer 0.62 p 0.37 -0.3
    4 simmer 0.791 g 0.24 -0.31
    4 simmer 0.29 h -0.06 -0.14
    4 simmer 1.0 w -0.54 -0.36
    """
}
