import Foundation
import GameCore
import RealtimeKit

// MARK: - Pitch flight (the same on every phone; platform-free, tested in BaseballPitchFlightTests)

/// A released pitch flies like a real one: it leaves the pitcher's hand (`Baseball.releaseWorld`, beside and a
/// little in front of the pitcher, at shoulder height) and from then on only a steady acceleration acts on it:
/// gravity, plus the push of its own spin (`PitchKind.spinAcceleration`, the Magnus force, scaled by how well the
/// wind-up went). With no drag the path is a single parabola in 3D, written in closed form: smooth at every
/// instant, no kinks, no snaps, no straightening out. The ball runs along it on a smooth time curve (below).
///
/// **It eases into the plate.** The batter watches the pitch come straight at the camera, where the ball's size is
/// what shows its speed, and a ball at a steady speed grows slowly far off and then rushes the last stretch (its
/// size grows with one over its distance from the eye): the first phone playtest's "the second half of the pitch
/// comes in too fast to react to". So the ball runs along that same parabola on a gentle time curve
/// (`PitchFlight.progress`): it leaves the hand at its old speed, is a touch quicker through the middle (at most
/// 1.13 times) and eases into the plate, crossing at `plateSpeedShare` (0.6) of its average speed. How fast it
/// grows on screen as it crosses falls from 2.7 times its average growth to 1.6 (the toy batting camera, 3.6
/// behind the plate). Only the speed along the way changes: the path in space (its bends, its float, the preview's
/// arc) is the one it always was, and it leaves the hand and crosses the zone where and when it did, so the
/// swing's timing (judged on the pitch clock, `plateTime`), its windows and the timing ring (`ringClosure`, linear
/// in time) are as they were. Halfway in time it is 55% of the way there.
///
/// **The zone crossing is the single source of truth.** The path is solved backward from where the
/// `PitchRecord` says the ball crosses the zone plane (`x`, `y` in zone units, at z = 0) and when (`flight`
/// seconds after the release): `Baseball.PitchFlight.offset(after:)` is exactly zero there, so the ball every phone
/// draws, the closing ring, `spoonOffset` and `contact` all agree on where the ball is at the plate.
///
/// The three pitches read out of the hand (world units, a pitch's gravity `PitchFlight.gravity`, 16, down; the
/// speeds toward the plate are averages and out of the hand, and the bends halfway along the path), Good:
/// - **Sizzler** (0.8 s, 21 units/s toward the plate): heavy backspin holds it up (12 of lift, net 4 down) with a
///   touch of arm-side run; it leaves the hand nearly on the line to its spot and bends least (under half a unit of
///   arc at halfway).
/// - **Swirl** (1.0 s, 17 units/s): sidespin sweeps it 26 units/s^2 toward the third-base side, so it leaves the
///   hand heading out toward first base and curls back across (over 3 units off the straight line at halfway).
/// - **Simmer** (1.2 s, 14 units/s): little spin (net 12 down), so gravity has longer to work: it leaves the hand
///   lofted, floats up (over 2 units over the straight line at halfway) and drops late, fading a little to the arm
///   side.
extension Baseball {
    /// Where the pitcher lets go (world units): beside the pitcher on the first-base side at shoulder height, two
    /// units in front of the mound's middle, on the release plane (`SpoonBallFraming.releaseZ`). It is the drawn
    /// pitcher's throwing hand at the release (`SpoonBallFigure.pitching` holds the ball in that hand through the
    /// wind-up), so it is sized to the pitcher (`SpoonBallProportions`): written at today's size, scaled about the
    /// middle of the mound's top, where the pitcher stands, and carried onto the drawn cookie's top
    /// (`SpoonBallFraming.onMound`), so it keeps its height over the pitcher's feet. It does not move with the
    /// zone's fit (`SpoonBallProportions.zoneFit`): the pitcher is the same size either way, only the zone it throws
    /// to is not.
    public static var releaseWorld: SIMD3<Double> {
        SpoonBallFraming.onMound(SIMD3<Double>(3.3, 6.2, Double(-17 as Float)))
    }

    /// Where the pitcher lets go from either side of the mound: `releaseWorld`, or its mirror across the mound's
    /// middle for a pitch thrown from the third-base side (`PitchRecord.third`, a right-handed pitcher).
    public static func releaseWorld(third: Bool) -> SIMD3<Double> {
        let r = releaseWorld
        return third ? SIMD3(-r.x, r.y, r.z) : r
    }

    /// The world point where `pitch` crosses the zone plane: its record's `x`, `y` (zone units) at z = 0.
    public static func plateCrossing(_ pitch: PitchRecord) -> SIMD3<Double> {
        let s = Double(SpoonBallFraming.zoneScale)
        return SIMD3(pitch.x * s, Double(SpoonBallFraming.zoneY) + pitch.y * s, 0)
    }

    /// A released pitch's flight in the world, in closed form (see the comment above `releaseWorld`'s extension).
    public struct PitchFlight: Sendable, Hashable {
        /// The pull down on a pitch (world units per second squared): two thirds of a batted ball's
        /// (`Baseball.gravity`). Pitches here are slow (a second or more from the hand), so full gravity would loop
        /// them far over the zone like lobs; this keeps the arcs a real pitch's shape, and a Hanging Simmer's float
        /// under the HUD's top row. Scaled with the people (`SpoonBallProportions.figure`), as the spin push is:
        /// a pitch's drop and break are the pitcher's throw, so they keep their shape against the pitcher and the
        /// hand they leave (`releaseWorld`) whatever size the people are drawn. They do not follow the zone's fit:
        /// the batter's own zone is smaller than the designed one, so against it the same throw starts further
        /// out and bends further, as a real pitch does (only where it crosses, in zone units, is the zone's).
        public static let gravity: Double = 16

        /// How fast the ball crosses the plate as a share of its average speed (see the comment above
        /// `releaseWorld`'s extension): it eases in from its old speed out of the hand to this. 1 is a steady speed
        /// along the path (as it was before the playtest).
        public static let plateSpeedShare = 0.6

        /// How far along its path (0 at the hand, 1 at the plate, in the path's own steady time) the ball is a share
        /// `tau` of the way through its flight time, and how fast that share runs (1: the path's own speed):
        /// u = tau + k tau^2 - k tau^3 with k = 1 - `plateSpeedShare`, so it leaves the hand at speed 1, runs at
        /// most 1 + k / 3 through the middle and reaches the plate at `plateSpeedShare`, exactly on time. Before
        /// the release and past the plate it runs on at its end speeds, so the velocity never jumps.
        public static func progress(_ tau: Double) -> (u: Double, rate: Double) {
            let k = 1 - plateSpeedShare
            if tau <= 0 { return (tau, 1) }
            if tau >= 1 { return (1 + plateSpeedShare * (tau - 1), plateSpeedShare) }
            return (tau + k * tau * tau * (1 - tau), 1 + 2 * k * tau - 3 * k * tau * tau)
        }

        /// Where it crosses the zone plane (world), its velocity there (eased in: `plateSpeedShare` of the path's
        /// own), and the steady acceleration that bends its path.
        public var plate: SIMD3<Double>
        public var plateVelocity: SIMD3<Double>
        public var acceleration: SIMD3<Double>
        /// Seconds from the hand to the plate.
        public var duration: Double
        /// The path's own velocity at the plate (the parabola run at a steady time, before `progress`).
        public var pathPlateVelocity: SIMD3<Double>
        /// Where it leaves the hand (`Baseball.releaseWorld(third:)`).
        public var release: SIMD3<Double>

        public init(_ pitch: PitchRecord) {
            let t = pitch.flight
            plate = Baseball.plateCrossing(pitch)
            acceleration = (SIMD3(0, -Self.gravity, 0) + pitch.kind.spinAcceleration * pitch.breakScale)
                * Double(SpoonBallProportions.figure)
            duration = t
            // From release + v0 t + a t^2 / 2 = plate, written from the plate end.
            release = Baseball.releaseWorld(third: pitch.fromThird)
            pathPlateVelocity = (plate - release + acceleration * (0.5 * t * t)) / t
            plateVelocity = pathPlateVelocity * Self.plateSpeedShare
        }

        /// Displacement from the plate crossing `t` seconds after the release: exactly zero at `duration`.
        public func offset(after t: Double) -> SIMD3<Double> { offset(fromPlate: t - duration) }

        /// Displacement from the plate crossing `d` seconds from it (negative before): exactly zero at `d == 0`.
        public func offset(fromPlate d: Double) -> SIMD3<Double> {
            pathOffset(pathTime(fromPlate: d).seconds)
        }

        public func position(after t: Double) -> SIMD3<Double> { plate + offset(after: t) }
        public func velocity(after t: Double) -> SIMD3<Double> {
            let (p, rate) = pathTime(fromPlate: t - duration)
            return (pathPlateVelocity + acceleration * p) * rate
        }

        /// The path's own displacement from the plate `p` path-seconds from it.
        func pathOffset(_ p: Double) -> SIMD3<Double> { pathPlateVelocity * p + acceleration * (0.5 * p * p) }

        /// The path-seconds from the plate (negative before) the ball is at `d` seconds from it (`progress`), and
        /// how fast path time runs then.
        func pathTime(fromPlate d: Double) -> (seconds: Double, rate: Double) {
            guard duration > 0 else { return (d, 1) }
            let (u, rate) = Self.progress(1 + d / duration)
            return ((u - 1) * duration, rate)
        }

        public var releaseVelocity: SIMD3<Double> { velocity(after: 0) }
        /// The speed it leaves the hand at (world units per second).
        public var releaseSpeed: Double { (releaseVelocity * releaseVelocity).sum().squareRoot() }

        /// How far the pitch is off the straight line from the hand to its spot halfway along its path (world units,
        /// x across and y up): the bend a batter sees. Gravity's part is in `y`.
        public var midwayBend: SIMD2<Double> {
            let mid = plate + pathOffset(-duration / 2)
            let chord = (release + plate) * 0.5
            return SIMD2(mid.x - chord.x, mid.y - chord.y)
        }

        /// The ball's spin axis (a unit vector): the one whose Magnus push is the spin acceleration, for drawing
        /// the tomato turning the way it breaks. Nil for a pitch with no spin push.
        public static func spinAxis(_ kind: PitchKind) -> SIMD3<Double>? {
            let a = kind.spinAcceleration
            // a = w x v with v along +z: w is along z x a.
            let w = SIMD3(-a.y, a.x, 0)
            let length = (w * w).sum().squareRoot()
            return length > 0 ? w / length : nil
        }
    }
}

extension Baseball.PitchKind {
    /// The steady push of the ball's spin (world units per second squared; x toward first base, y up). The
    /// Sizzler's backspin holds it up against gravity, the Swirl's sidespin sweeps it toward third base, the
    /// Simmer's loose spin hardly lifts it and fades it a touch to the arm side.
    public var spinAcceleration: SIMD3<Double> {
        switch self {
        case .sizzler: return SIMD3(2.5, 12, 0)
        case .swirl: return SIMD3(-26, 4, 0)
        case .simmer: return SIMD3(5, 4, 0)
        }
    }

    /// How fast the tomato is drawn turning in flight (radians per second): a hard backspin on the Sizzler, a
    /// lazy tumble on the Simmer.
    public var spinRate: Double {
        switch self {
        case .sizzler: return 34
        case .swirl: return 26
        case .simmer: return 9
        }
    }
}

// MARK: - The drawn ball (drawing only: the rules never see it)

/// The tomato on every phone from the wind-up to the mitt, one smooth curve (positions and velocities match at
/// every joint): in the pitcher's hand drawn back and up during the wind-up (`handPath`), then whipped forward to
/// leave the hand at the release with exactly the flight's own velocity; the flight (`Baseball.PitchFlight`); and,
/// once past the plate, on along its own line into the oven mitt (`intoMitt`), where it stops (the catch).
public enum SpoonBallPitchPath {
    typealias F = SpoonBallFraming

    /// Where the hand draws the ball back to during the wind-up, and when (a fraction of `Baseball.windup`, as the
    /// pitcher piece rocks back): behind and above the resting `SpoonBallFraming.handSpot`, still beside the piece.
    public static var cock: SIMD3<Float> { F.onMound([4.4, 6.6, -20.0]) }
    /// `cock` on either side of the mound (`PitchRecord.third`: mirrored across its middle).
    public static func cock(third: Bool) -> SIMD3<Float> {
        let c = cock
        return third ? SIMD3(-c.x, c.y, c.z) : c
    }
    public static let cockAt = 0.7

    /// The pitch's drawn floor is reached smoothly over this much height either side of it (world units), so a
    /// pitch in the dirt skims onto the plate's well without a kink. A pitch crossing this much above the floor or
    /// more is drawn exactly where the rules say it crosses.
    public static var floorBlend: Float { SpoonBallProportions.person(0.3) }

    /// The ball `time` seconds after the pitch view arrived (the pitch clock), drawn at ball scale `ballScale`.
    public static func drawn(_ pitch: Baseball.PitchRecord, at time: Double,
                             ballScale: Float = SpoonBallFraming.plateBallScale) -> SIMD3<Float> {
        let flight = Baseball.PitchFlight(pitch)
        if time < Baseball.windup { return handPath(flight, at: time) }
        // Timed from the plate on the pitch clock, so the crossing is exact at `plateTime`.
        let toPlate = time - pitch.plateTime
        if toPlate <= 0 { return inFlight(pitch, flight, fromPlate: toPlate, ballScale: ballScale).position }
        return intoMitt(pitch, flight, after: toPlate, ballScale: ballScale)
    }

    /// Where the drawn ball crosses the plate: the rules' crossing, unless it is in the dirt (then resting on the
    /// plate's well).
    public static func plate(_ pitch: Baseball.PitchRecord,
                             ballScale: Float = SpoonBallFraming.plateBallScale) -> SIMD3<Float> {
        inFlight(pitch, Baseball.PitchFlight(pitch), fromPlate: 0, ballScale: ballScale).position
    }

    /// The ring on the zone plane where a pitch crosses, exactly as the spoon ring is placed for that aim (Float
    /// maths, the same as `SpoonBallFraming.aimWorld` without its lift).
    static func crossing(_ pitch: Baseball.PitchRecord) -> SIMD3<Float> {
        SIMD3(Float(pitch.x) * F.zoneScale, F.zoneY + Float(pitch.y) * F.zoneScale, 0)
    }

    /// The flight `toPlate` seconds from the plate (negative before it), as drawn: the crossing plus the flight's
    /// offset from it (exactly zero at the plate), with the smooth floor; and its velocity.
    static func inFlight(_ pitch: Baseball.PitchRecord, _ flight: Baseball.PitchFlight, fromPlate toPlate: Double,
                         ballScale: Float) -> (position: SIMD3<Float>, velocity: SIMD3<Float>) {
        let d = flight.offset(fromPlate: toPlate), v = flight.velocity(after: flight.duration + toPlate)
        var p = crossing(pitch) + SIMD3<Float>(Float(d.x), Float(d.y), Float(d.z))
        let (y, slope) = smoothFloor(p.y, floor: F.pitchFloor(ballScale: ballScale))
        p.y = y
        return (p, SIMD3(Float(v.x), Float(v.y) * slope, Float(v.z)))
    }

    /// `y` kept off the floor, eased onto it over `floorBlend` either side: unchanged above, the floor below, and
    /// a parabola between that meets both with the same slope. Returns the height and its slope against `y`.
    static func smoothFloor(_ y: Float, floor: Float) -> (Float, Float) {
        let r = floorBlend
        if y >= floor + r { return (y, 1) }
        if y <= floor - r { return (floor, 0) }
        let u = y - floor + r
        return (floor + u * u / (4 * r), u / (2 * r))
    }

    /// In the pitcher's hand during the wind-up: from the resting spot, eased back to `cock` as the piece rocks
    /// back, then whipped forward to the release, arriving there at the flight's own release velocity.
    static func handPath(_ flight: Baseball.PitchFlight, at time: Double) -> SIMD3<Float> {
        let back = Baseball.windup * cockAt
        let third = flight.release.x < 0
        let hand = F.handSpot(third: third), cock = cock(third: third)
        if time <= 0 { return hand }
        if time <= back {
            let u = Float(time / back)
            return hand + (cock - hand) * (u * u * (3 - 2 * u))
        }
        let span = Baseball.windup - back
        let s = Float(min((time - back) / span, 1))
        let r = flight.position(after: 0), v = flight.releaseVelocity * span
        let release = SIMD3<Float>(Float(r.x), Float(r.y), Float(r.z))
        let tangent = SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z))
        // Cubic Hermite from rest at `cock` to the release with the release velocity.
        let s2 = s * s, s3 = s2 * s
        return cock * (2 * s3 - 3 * s2 + 1) + release * (-2 * s3 + 3 * s2) + tangent * (s3 - s2)
    }

    /// A height `y` on the zone plane as the ball there is drawn at ball scale `ballScale` (the same smooth floor),
    /// for the rings and marks drawn at the ball.
    public static func floored(_ y: Float, ballScale: Float = SpoonBallFraming.plateBallScale) -> Float {
        smoothFloor(y, floor: F.pitchFloor(ballScale: ballScale)).0
    }

    // MARK: Into the mitt

    /// How far either side of the plate's middle the crouching catcher's mitt reaches (world units, its middle).
    public static var catcherReach: Float { SpoonBallProportions.person(6.2) }

    /// Where the pitch is heading as it crosses: the plate crossing (before any floor), its velocity there, the
    /// seconds it takes on at that speed to reach the mitt's depth, and the side-to-side spot it reaches there.
    static func heading(_ pitch: Baseball.PitchRecord, _ flight: Baseball.PitchFlight)
        -> (plate: SIMD3<Float>, velocity: SIMD3<Float>, seconds: Float, x: Float) {
        let v = flight.plateVelocity
        let velocity = SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z))
        let plate = crossing(pitch)
        let seconds = (pocketBase.z - plate.z) / max(velocity.z, 1)
        return (plate, velocity, seconds, plate.x + velocity.x * seconds)
    }

    /// The mitt's pocket depth and height (the ball sits a little in front of and above the mitt's middle, as at
    /// the end of `SpoonBallFraming.pastPlate`).
    static var pocketBase: SIMD3<Float> { F.mittCatch(0) + SpoonBallProportions.person(SIMD3<Float>(0, 0.2, -0.3)) }

    /// Where the catcher's mitt goes for `pitch`: at the mitt's usual height and depth, across to where the pitch
    /// is heading (so the ball keeps its line into the glove), as far as `catcherReach`.
    public static func mitt(_ pitch: Baseball.PitchRecord) -> SIMD3<Float> {
        let x = heading(pitch, Baseball.PitchFlight(pitch)).x
        var m = F.mittCatch(0)
        m.x = min(max(x, -catcherReach), catcherReach)
        return m
    }

    /// Seconds from the plate to the catch for `pitch` (the ball then rests in the mitt): `SpoonBallFraming
    /// .mittSeconds`, or less for a pitch fast enough to carry well past the mitt in that time.
    public static func catchSeconds(_ pitch: Baseball.PitchRecord) -> Double {
        Double(min(Float(F.mittSeconds), 2.9 * heading(pitch, Baseball.PitchFlight(pitch)).seconds))
    }

    /// Past the plate (`t` seconds after crossing): on along the flight's own line to the spot it is heading for at
    /// the mitt's depth (the mitt goes there too, `mitt`, unless that is beyond the catcher's reach), leaving the
    /// plate at the flight's velocity (no kink), never turning back sideways and never through the floor, then
    /// held there (the catch). A cubic in time from the plate, with the floor applied after, as in flight.
    static func intoMitt(_ pitch: Baseball.PitchRecord, _ flight: Baseball.PitchFlight, after t: Double,
                         ballScale: Float) -> SIMD3<Float> {
        let (plate, velocity, seconds, x) = heading(pitch, flight)
        let end = SIMD3<Float>(x, pocketBase.y, pocketBase.z)
        let span = min(Float(F.mittSeconds), 2.9 * seconds)
        let s = min(max(Float(t) / span, 0), 1)
        let s2 = s * s, s3 = s2 * s
        // Side to side and in depth the tangents keep it monotone (start at most 2.9 times, end once the average).
        var p = plate * (2 * s3 - 3 * s2 + 1) + velocity * span * (s3 - 2 * s2 + s) + end * (-2 * s3 + 3 * s2)
            + (end - plate) * (s3 - s2)
        p.y = smoothFloor(p.y, floor: F.pitchFloor(ballScale: ballScale)).0
        return p
    }
}

// MARK: - The pitcher's preview (drawing only, on the pitcher's own phone)

/// While the pitcher aims (a pitch picked and a target placed, through the wind-up hold), their own phone draws
/// where that pitch will go: a dotted tomato-red arc from the hand to the target, along the pitch's own flight
/// (`Baseball.PitchFlight`), so each pitch reads by its shape before it is thrown. The dots are evenly spaced in the
/// pitch's time, so they close up a little toward the target, where it eases in. The Sizzler's dots run nearly
/// straight and far apart (it is quick); the Swirl's leave the hand heading out toward first base and curl back
/// across; the Simmer's float up, close together, and drop late. It is the pitch thrown well (a Good release's
/// break, no scatter): where the pitcher asked for, not where the gauge will send it.
///
/// Only the pitcher sees it: the aim lives on the pitcher's own phone (`BaseballClient.aimTarget`) and reaches
/// nobody else until the pitch is thrown, so the batter never sees where it is going. Once thrown the preview goes
/// (the ball itself is in the air, with its fading beads behind it, `SpoonBallScene.trailStep`).
public enum SpoonBallPitchPreview {
    typealias F = SpoonBallFraming

    /// How many dots, from the hand end to the target.
    public static let dots = 14

    /// The dots `me` draws now: only the pitcher's own phone, only while aiming with a target placed (`target`,
    /// `BaseballClient.aimTarget`, which reaches no other phone); nothing for anyone else, so the batter never
    /// sees where the pitch is going.
    public static func shown(view: Baseball.PublicView, me: PlayerID, kind: Baseball.PitchKind,
                             target: Vec2?) -> [SIMD3<Float>] {
        guard view.pitcher == me, view.phase == .aim, let target else { return [] }
        return points(kind: kind, aim: target, third: view.pitcherThird == true)
    }
    /// The share of the flight before the first dot: clear of the pitcher's hand and the tomato held in it.
    public static let from = 0.14

    /// The pitch the preview draws: `kind` at the target `aim` (zone units, clamped to where a pitch may be aimed),
    /// with no grade (a Good release's break and flight time).
    public static func pitch(kind: Baseball.PitchKind, aim: Vec2, third: Bool = false) -> Baseball.PitchRecord {
        let limit = Baseball.aimLimit
        let x = min(max(aim.x, -limit), limit), y = min(max(aim.y, -limit), limit)
        return Baseball.PitchRecord(number: 0, kind: kind, x: x, y: y, aimX: x, aimY: y, third: third)
    }

    /// The dots' middles in the world, evenly spaced in time from `from` of the flight to the plate (the last one
    /// on the target, where the pitch crosses as drawn: resting on the plate for one aimed in the dirt), drawn as
    /// the ball is (`SpoonBallPitchPath`).
    public static func points(kind: Baseball.PitchKind, aim: Vec2, third: Bool = false) -> [SIMD3<Float>] {
        let record = pitch(kind: kind, aim: aim, third: third)
        let flight = Baseball.PitchFlight(record)
        return (0..<dots).map { k in
            let u = from + (1 - from) * Double(k) / Double(dots - 1)
            return SpoonBallPitchPath.inFlight(record, flight, fromPlate: (u - 1) * flight.duration,
                                               ballScale: F.plateBallScale).position
        }
    }

    /// A dot's radius (world units) `distance` from a camera with vertical field of view `fieldOfView` (degrees):
    /// `dotShare` of the tomato's, but never under `dotMinimumScreen` of the screen's height, so the far end
    /// still reads from behind the mound.
    public static func dotRadius(distance: Float, fieldOfView: Float) -> Float {
        max(F.ballRadius * dotShare, dotMinimumScreen * 2 * tan(fieldOfView * .pi / 360) * distance)
    }
    public static let dotShare: Float = 0.45
    /// A dot's least radius, as a share of the screen's height: about 2.3 pt on the SE (a dot 4.5 pt across).
    public static let dotMinimumScreen: Float = 0.006
    /// The dots' opacity: the near end fainter (it starts over the pitcher's arm), the target end solid.
    public static func dotOpacity(_ index: Int) -> Float {
        0.55 + 0.4 * Float(index) / Float(max(dots - 1, 1))
    }
}

// MARK: - Pitching accuracy (the host's scatter)

/// How far a pitch lands from where it was aimed, by how well the wind-up gauge was let go. The host draws the
/// scatter from its own seeded RNG (`State.rng`), so every phone gets the same `PitchRecord`: a uniform direction
/// and a distance between `spread` of the radius and the whole of it. The radius (zone units, times the pitch's
/// `PitchKind.driftScale`) grows with how far the needle was from the Perfect band's centre and never shrinks:
/// small anywhere in the Perfect band, rising across the Good band, then on with the miss: let go early (hanging)
/// it grows by `perMiss`, and boiled over (wild) it sails at least `wild` off. Everything is capped at `cap`.
///
/// `easy` is today's game, kept small and forgiving for six-year-olds: a well-timed pitch goes where it was aimed,
/// so the location the pitcher picks is the location they get. `pro` is the stricter table; the match's level picks
/// one (`SpoonBallDifficulty.Tuning.pitchAccuracy`).
public struct SpoonBallPitchAccuracy: Sendable, Hashable {
    /// Radius anywhere in the Perfect band.
    public var perfect: Double
    /// Radius at the Good band's edge (straight up from `perfect` across the band).
    public var goodEdge: Double
    /// More radius per unit of needle beyond the Good band (a hanging pitch).
    public var perMiss: Double
    /// A boiled-over pitch's least radius, and its growth per unit of needle beyond the Good band.
    public var wild: Double
    public var wildPerMiss: Double
    /// The most any pitch scatters (before `driftScale`).
    public var cap: Double
    /// The least fraction of the radius a pitch lands off (and of a wild one).
    public var spread: Double
    public var wildSpread: Double

    public init(perfect: Double, goodEdge: Double, perMiss: Double, wild: Double, wildPerMiss: Double, cap: Double,
                spread: Double, wildSpread: Double) {
        self.perfect = perfect
        self.goodEdge = goodEdge
        self.perMiss = perMiss
        self.wild = wild
        self.wildPerMiss = wildPerMiss
        self.cap = cap
        self.spread = spread
        self.wildSpread = wildSpread
    }

    /// Easy (the default): a perfect release lands within 0.04 of the spot, a Good one within 0.22 (about half the
    /// spoon ring), and even a boiled-over one rarely more than a ball's width outside the zone from the middle.
    public static let easy = SpoonBallPitchAccuracy(perfect: 0.04, goodEdge: 0.22, perMiss: 1.0, wild: 0.9,
                                                    wildPerMiss: 1.5, cap: 1.2, spread: 0.5, wildSpread: 0.8)
    /// Pro: the same gauge and bands, but a Good release can miss by a whole spoon ring and a mistimed one by much
    /// more.
    public static let pro = SpoonBallPitchAccuracy(perfect: 0.06, goodEdge: 0.4, perMiss: 2.0, wild: 1.1,
                                                   wildPerMiss: 2.5, cap: 1.6, spread: 0.55, wildSpread: 0.85)

    /// The scatter radius (zone units) for letting go of `kind`'s gauge at `release`.
    public func radius(release: Double, kind: Baseball.PitchKind) -> Double {
        let off = abs(release - kind.sweetSpot)
        let past = max(0, off - kind.goodBand)
        var r: Double
        if off <= kind.perfectBand {
            r = perfect
        } else if off <= kind.goodBand {
            r = perfect + (goodEdge - perfect) * (off - kind.perfectBand) / (kind.goodBand - kind.perfectBand)
        } else if release > kind.sweetSpot {
            r = max(goodEdge, wild + wildPerMiss * past)
        } else {
            r = goodEdge + perMiss * past
        }
        return min(r, cap) * kind.driftScale
    }

    /// Where a pitch aimed at `centre` lands for letting go at `release`, drawn from `rng` (the host's).
    public func scatter(_ centre: Vec2, release: Double, kind: Baseball.PitchKind, rng: inout GameRNG) -> Vec2 {
        let wildPitch = Baseball.pitchGrade(release: release, kind: kind) == .wild
        let angle = Double.random(in: 0..<(2 * .pi), using: &rng)
        let least = wildPitch ? wildSpread : spread
        let distance = radius(release: release, kind: kind) * Double.random(in: least...1, using: &rng)
        return Vec2(centre.x + cos(angle) * distance, centre.y + sin(angle) * distance)
    }
}
