import Foundation
import GameCore
import RealtimeKit
import simd

/// The tabletop cameras that show Spoon Ball, and the sizes of the toy, kept platform-free (plain `SIMD3` maths)
/// so the framing is unit-tested; `SpoonBallScene` draws from these numbers.
///
/// World mapping: field point (x, y) (home at the origin, +y out to centre field, +x toward right field) sits at
/// world (x, height, -y), so a camera behind home looks down -z over the diamond. One world unit is one field
/// unit; the toy is built at 1.7 units per real centimetre (`figureUnit`), so a 4.3 cm peg figure is 7.3 tall,
/// the bases are 16 cm apart and the mug fence stands 60 cm out: a diamond about a metre across on the counter.
/// The strike zone is an upright chalk frame over the plate (the plane z = 0), centred `zoneY` up.
///
/// Three shots, one per moment (`shotKind`), with a short critically damped move between them (`SpoonBallCamera`):
///
/// **Field** (`field`): the high view from behind home plate (vertical field of view 44 degrees, 40 degrees down)
/// that shows every fielder and the fence: used once the ball is in play, and between half-innings. On the
/// smallest landscape screen, 667 x 375 pt (iPhone SE), the focal length is 187.5 / tan(22 deg) = 464 pt:
///
///     home plate (0, 0, 0)          -> (334, 293) pt  depth 85
///     catcher (0, 0.6, 3.5)         -> (334, 307) pt
///     release (0.72, 6.64, -17)     -> (337, 204) pt   so a pitch here travels only ~75 pt (79 pt on 852 x 393),
///                                                      mostly toward the camera, with a 12 pt ball
///     mound (0, 0, -19)             -> (334, 220) pt;  first / third base -> (422 / 245, 220) pt
///     second base (0, 0, -38)       -> (334, 166) pt;  left / right fielder heads (210 / 457, 87) pt
///     fence mugs (r 101.5, 14.3 tall): corners' tops (79 / 588, 53) pt, centre top (334, 15) pt
///
/// That is why the pitch is no longer shown from here: the flight was too short and too head-on to time.
///
/// **Batting** (`batting`): every phone but the pitcher's while a pitch is aimed and thrown. A raised
/// three-quarter view from the first-base side, behind the line of the plate (azimuth 50 degrees off the
/// home-to-mound line, 30 degrees down, 40 from the look point, field of view 40): the pitch crosses the screen
/// on a long diagonal from the pitcher's hand (upper right) to the plate (lower left middle), growing a little as
/// it comes (depth 41 -> 34), at a fairly steady screen speed (the last tenth of the flight moves about 1.4x as
/// far as the first: 25 pt against 17 pt on the SE), so its arrival can be read from its travel, not from a
/// size change. The zone frame stays face-on enough (about 45 pt wide) to see in and out; the batter stands
/// left of the plate facing three-quarters to the camera; nothing is between the camera and the plate but the
/// catcher, who fades back while this shot is up (`closeness`). Side-on (azimuth 80 to 90) was worked out too:
/// the flight is only a little longer, but the zone frame goes edge-on, the batter stands right behind the
/// plate and the in / out of a pitch disappears. A low view from behind the batter keeps the catcher and the
/// zone frame in front of the plate and the flight still mostly head-on. Focal length 187.5 / tan(20 deg) = 515 pt on the SE, 540 pt on 852 x 393:
///
///                                       667 x 375        852 x 393
///     pitcher's hand (release)          (424, 104)       (521, 109)
///     pitcher feet / head               (428, 150) / (437, 68)    (525, 157) / (534, 71)
///     the plate (the ball at contact)   (239, 199)       (327, 209)
///     plate centre on the board         (243, 241)       (332, 253)
///     batter feet / head                (196, 213) / (182, 122)   (282, 223) / (267, 128)
///     zone frame top-left / bottom-right (214, 148) / (265, 252)  (301, 155) / (354, 264)
///     closed ring (r 3.4): left / right / near / far
///                                       (219, 220) / (271, 265) / (198, 261) / (284, 224)
///                                       (306, 231) / (361, 278) / (284, 274) / (374, 234)
///     open ring at the release (r 7.5): lowest point (223, 320) on the SE, (311, 336) on 852 x 393
///     pitch travel on screen            208 pt           218 pt      (was 75 / 79 pt)
///     ball across at the hand / plate   28 / 34 pt       29 / 35 pt  (was 12 pt)
///
/// **Pitching** (`pitching`): the pitcher's phone while aiming and throwing. A catcher's-eye view from just
/// behind home, a little to the first-base side (azimuth 12, 32 degrees down, 44 from the look point), so the
/// strike zone is face-on, big and the same way round as the aim pad (which is drawn as seen from behind the
/// plate), the pitcher stands above it on the mound and the batter to its left; the pitch comes straight at the
/// zone and the target dot. The catcher fades back here too.
///
///                                       667 x 375        852 x 393
///     zone frame corners (TL / BR)      (266, 193) / (344, 266)   (355, 202) / (437, 279)
///     pitcher feet / head               (354, 139) / (356, 70)    (448, 146) / (449, 73)
///     pitcher's hand                    (359, 102)       (453, 107)
///     batter feet / head                (233, 265) / (221, 179)   (321, 278) / (309, 188)
///     closed ring near / far            (295, 301) / (318, 240)   (385, 316) / (410, 252)
///     pitch travel on screen            139 pt           146 pt
///
/// Both close shots go below the tabletop grammar's 35 degree floor (30 and 32 degrees) and stay above its hard
/// minimum of 25: a lower camera is what stretches the pitch across the screen. Every must-see point stays clear
/// of the HUD (`BaseballFramingTests` checks it): the turn pill and Leave corner top-left (x < 300, y < 52 on
/// the SE; x < 410 on 852 x 393, after the Dynamic Island inset), the scoreboard top-right (x > 470 / 600,
/// y < 72), the swing disc bottom-right (x > 543, y > 251 on the SE; x > 669, y > 249 on 852 x 393), the notes
/// along the bottom (y > H - 50) and, for the pitcher, the pitch chips bottom-left (x < 190 / 245, y > 185 /
/// 170) and the pad and gauge bottom-right (x > 470 / 595, y > 195).
public enum SpoonBallFraming {
    // MARK: Shots

    /// A camera: where it is, what it looks at and its vertical field of view in degrees.
    public struct Shot: Sendable, Hashable {
        public var eye: SIMD3<Float>
        public var look: SIMD3<Float>
        public var fieldOfView: Float

        public init(eye: SIMD3<Float>, look: SIMD3<Float>, fieldOfView: Float) {
            self.eye = eye
            self.look = look
            self.fieldOfView = fieldOfView
        }

        /// Degrees below the horizontal.
        public var elevation: Float {
            let d = look - eye
            return atan2(-d.y, (d.x * d.x + d.z * d.z).squareRoot()) * 180 / .pi
        }

        /// Degrees round from straight behind home plate (+ toward the first-base side).
        public var azimuth: Float {
            let d = eye - look
            return atan2(d.x, d.z) * 180 / .pi
        }

        /// Where world point `p` lands on a landscape screen `width` x `height` points (origin top-left), or nil
        /// when it is behind the camera.
        public func project(_ p: SIMD3<Float>, width: Float, height: Float) -> SIMD2<Float>? {
            depthAndPoint(p, width: width, height: height)?.point
        }

        /// The distance along the view direction to `p`, and where it lands on screen.
        public func depthAndPoint(_ p: SIMD3<Float>, width: Float, height: Float) -> (depth: Float, point: SIMD2<Float>)? {
            let forward = simd_normalize(look - eye)
            let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
            let up = simd_cross(right, forward)
            let d = p - eye
            let z = simd_dot(d, forward)
            guard z > 0.01 else { return nil }
            let t = tan(fieldOfView / 2 * .pi / 180)
            let aspect = width / height
            let u = simd_dot(d, right) / z / (t * aspect)
            let v = simd_dot(d, up) / z / t
            return (z, SIMD2((u + 1) / 2 * width, (1 - v) / 2 * height))
        }
    }

    /// Which shot a phone is in.
    public enum ShotKind: Sendable, Hashable {
        case field, batting, pitching

        public var shot: Shot {
            switch self {
            case .field: return SpoonBallFraming.field
            case .batting: return SpoonBallFraming.batting
            case .pitching: return SpoonBallFraming.pitching
            }
        }

        /// 1 in a close shot (the catcher fades back), 0 in the field shot.
        public var closeness: Float { self == .field ? 0 : 1 }
    }

    /// The whole field, from high behind home plate (ball in play, between half-innings).
    public static let field = Shot(eye: [0, 69.4, 52.7], look: [0, 0, -30], fieldOfView: 44)
    /// The pitch across the screen, from the first-base side (everyone but the pitcher, while a pitch is up).
    public static let batting = Shot(eye: [26.0, 21.5, 13.8], look: [-0.5, 1.5, -8.5], fieldOfView: 40)
    /// The catcher's-eye view of the zone (the pitcher, while aiming and throwing).
    public static let pitching = Shot(eye: [7.8, 25.3, 27.5], look: [0, 2, -9], fieldOfView: 40)

    /// After my own contact, how long the batting shot holds (so the burst at the plate reads) before it pulls
    /// out to follow the ball. Everyone else pulls out this long after the play arrives.
    public static let contactHold: Double = 0.12

    /// The shot this phone wants now: the pitcher's view while I pitch, the batting view for everyone else while a
    /// pitch is being aimed or thrown (and while a ball / strike / foul call is up, so it doesn't bounce out and
    /// back between pitches), and the field once the ball is in play.
    public static func shotKind(for client: BaseballClient, at now: Double) -> ShotKind {
        guard let view = client.view, !view.finished else { return .field }
        let close: ShotKind = view.pitcher == client.me ? .pitching : .batting
        switch view.phase {
        case .aim:
            return close
        case .pitch:
            // My own hit leaves the spoon at once (before the host's play arrives).
            if client.myContact != nil, let at = client.mySwingAt, now - at >= contactHold { return .field }
            return close
        case .play:
            guard view.hit != nil || view.chance != nil else { return close }
            return client.playTime(at: now) >= contactHold ? .field : close
        case .switchSides, .over:
            return .field
        }
    }

    // MARK: Field shot (kept by name: the tests and the scene's static framing use them)

    public static var eye: SIMD3<Float> { field.eye }
    public static var look: SIMD3<Float> { field.look }
    /// Vertical field of view of the field shot, degrees (the tabletop grammar: 38 to 45).
    public static var fieldOfView: Float { field.fieldOfView }

    // MARK: The toy's sizes

    /// World units per real centimetre for toy pieces (figures) and kitchen props at true size.
    public static let figureUnit: Float = 1.7
    /// A standing figurine's height and its base's radius (`KitchenProps.figure`: 4.3 cm, base 1.4 cm).
    public static let figureHeight: Float = 4.3 * figureUnit
    public static let figureRadius: Float = 1.4 * figureUnit
    /// The cherry tomato's kit unit: a 2.2-wide ball, oversized so it reads at the far end of the field.
    public static let tomatoUnit: Float = 0.85
    /// The tomato's radius (`KitchenProps.cherryTomato` is 1.3 cm in radius).
    public static let ballRadius: Float = 1.3 * tomatoUnit
    /// The cutting-board infield's top (the batter, the bases and the infielders stand on it).
    public static let boardTop: Float = 0.6
    /// The placemat's top (the outfield).
    public static let placematTop: Float = 0.25
    /// Balls in play are drawn this much lower than the field maths says, so even a towering fly stays on screen
    /// (its shadow on the cloth shows where it is).
    public static let flightHeightScale: Float = 0.75

    // MARK: Strike zone and pitch

    /// Strike zone: centre height above the table and world units per zone unit.
    public static let zoneY: Float = 4.0
    public static let zoneScale: Float = 2.4
    /// Where the pitcher lets go (z), just in front of the mound at field y = 19.
    public static let releaseZ: Float = -17

    /// A pitch point (zone units, depth 0 at the hand ... 1 at the plate) in the world.
    public static func pitchWorld(_ point: Baseball.PitchPoint) -> SIMD3<Float> {
        SIMD3(Float(point.x) * zoneScale, zoneY + Float(point.y) * zoneScale, releaseZ * (1 - Float(point.depth)))
    }

    /// A field point at `height` in the world.
    public static func world(_ p: Vec2, height: Float) -> SIMD3<Float> {
        SIMD3(Float(p.x), height, -Float(p.y))
    }

    // MARK: Batter and spoon

    /// The batter's feet: beside the plate on the third-base side, clear of the zone frame (its edge is at
    /// x = -2.7, the figure's base reaches 2.4 from its centre).
    public static let batterSpot = SIMD3<Float>(-5.4, boardTop, 0.8)
    /// The batter's hands (the spoon's pivot) and the spoon's reach from them to the bowl: level across the plate
    /// at the moment of contact, the bowl reaches x = 0.
    public static let spoonPivot = SIMD3<Float>(-4.2, zoneY, 0.5)
    public static let spoonReach: Float = 4.2
    /// The spoon's resting pose (cocked up and back over the shoulder): yaw about +y and tilt up, in radians.
    public static let spoonRestYaw: Float = -.pi / 2 - 0.35
    public static let spoonRestTilt: Float = 1.05

    /// The ring on the plate the batter swings to: its radius once closed.
    public static let plateRingRadius: Float = 3.4
    /// How much wider a fielding chance's ring starts than it ends (in the field shot, far from the camera).
    public static let ringSpread: Float = 3.2
    /// How much wider the plate's ring starts: less than the glove's, because the close shots are near enough
    /// that a 3.2x ring would start off the bottom of the screen; it opens to 7.5 at the release (its nearest
    /// point 320 pt down a 375 pt screen in the batting shot).
    public static let plateRingSpread: Float = 1.2

    /// A timing ring's radius for a closure `c` (0 at the start, 1 at the moment, `Baseball.ringClosure`).
    public static func ringRadius(closure c: Double, base: Float = plateRingRadius, spread: Float = ringSpread) -> Float {
        base * (1 + spread * Float(max(0, 1 - c)))
    }

    /// The plate's timing ring for a closure `c`.
    public static func approachRadius(closure c: Double) -> Float {
        ringRadius(closure: c, base: plateRingRadius, spread: plateRingSpread)
    }

    /// How strongly the plate lights up (the "now" mark, 0 ... 1) at closure `c` for a pitch of `flight`
    /// seconds: a faint warm-up over the last quarter-second, full inside the Perfect timing band, gone a fifth
    /// of a second after.
    public static func plateGlow(closure c: Double, flight: Double) -> Float {
        let late = (c - 1) * flight   // seconds from the moment
        let perfect = Baseball.timingWindow(flight: flight) * Baseball.perfectFraction
        if abs(late) <= perfect { return 1 }
        if late < 0 { return Float(max(0, 1 - (-late - perfect) / 0.25)) * 0.55 }
        return Float(max(0, 1 - (late - perfect) / 0.2))
    }

    // MARK: Projection (for tests and the framing comment)

    /// Where world point `p` lands in the field shot on a landscape screen `width` x `height` points.
    public static func project(_ p: SIMD3<Float>, width: Float, height: Float) -> SIMD2<Float>? {
        field.project(p, width: width, height: height)
    }

    /// The field shot's elevation in degrees (the tabletop grammar: 35 to 55).
    public static var elevation: Float { field.elevation }

    /// How much bigger to draw the ball `distance` from the camera, so it never looks smaller than it does at the
    /// plate in the field shot (about 83 from the camera), up to `maxBoost` times. In the close shots the ball is
    /// always nearer than that, so it is drawn at true size.
    public static func ballBoost(distance: Float, nearDistance: Float = 83, maxBoost: Float = 1.6) -> Float {
        min(max(distance / nearDistance, 1), maxBoost)
    }
}

/// The scene camera moving between shots: a critically damped spring per coordinate (no overshoot, no swing
/// round), so a move starts gently and settles in about half a second (`stiffness` 9: 3 % left at 0.55 s).
/// Pure, so the settle is unit-tested; the scene steps it once per display frame.
public struct SpoonBallCamera: Sendable {
    public private(set) var eye: SIMD3<Float>
    public private(set) var look: SIMD3<Float>
    public private(set) var fieldOfView: Float
    /// 0 in the field shot ... 1 in a close one: the catcher fades back by this much.
    public private(set) var closeness: Float
    private var eyeVelocity = SIMD3<Float>(repeating: 0)
    private var lookVelocity = SIMD3<Float>(repeating: 0)
    private var fovVelocity: Float = 0
    private var closenessVelocity: Float = 0

    /// Angular frequency of the spring (per second).
    public static let stiffness: Float = 9

    public init(_ kind: SpoonBallFraming.ShotKind = .field) {
        let shot = kind.shot
        eye = shot.eye
        look = shot.look
        fieldOfView = shot.fieldOfView
        closeness = kind.closeness
    }

    /// Steps `dt` seconds toward `kind`'s shot; `cut` jumps straight there (Reduce Motion, the first frame).
    public mutating func follow(_ kind: SpoonBallFraming.ShotKind, dt: Double, cut: Bool = false) {
        let shot = kind.shot
        if cut {
            self = SpoonBallCamera(kind)
            return
        }
        let h = Float(min(max(dt, 0), 0.1))
        Self.spring(&eye, &eyeVelocity, toward: shot.eye, dt: h)
        Self.spring(&look, &lookVelocity, toward: shot.look, dt: h)
        var fov = SIMD3<Float>(fieldOfView, closeness, 0)
        var fovV = SIMD3<Float>(fovVelocity, closenessVelocity, 0)
        Self.spring(&fov, &fovV, toward: SIMD3(shot.fieldOfView, kind.closeness, 0), dt: h)
        fieldOfView = fov.x
        closeness = min(max(fov.y, 0), 1)
        fovVelocity = fovV.x
        closenessVelocity = fovV.y
    }

    /// The exact critically damped step for a fixed target: x(t) = (x0 + (v0 + w x0) t) e^(-w t).
    private static func spring(_ x: inout SIMD3<Float>, _ v: inout SIMD3<Float>, toward target: SIMD3<Float>, dt: Float) {
        let w = stiffness
        let offset = x - target
        let decay = exp(-w * dt)
        let temp = (v + w * offset) * dt
        v = (v - w * temp) * decay
        x = target + (offset + temp) * decay
    }

    /// The camera as a shot (for projection).
    public var shot: SpoonBallFraming.Shot {
        SpoonBallFraming.Shot(eye: eye, look: look, fieldOfView: fieldOfView)
    }

    /// Whether it has arrived at `kind`'s shot (within a hundredth of a unit).
    public func isSettled(on kind: SpoonBallFraming.ShotKind) -> Bool {
        let shot = kind.shot
        return simd_distance(eye, shot.eye) < 0.01 && simd_distance(look, shot.look) < 0.01
            && abs(fieldOfView - shot.fieldOfView) < 0.01
    }
}
