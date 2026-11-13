import Foundation
import GameCore
import RealtimeKit
import simd

/// The tabletop cameras that show Spoon Ball, and the sizes of the toy, kept platform-free (plain `SIMD3` maths)
/// so the framing is unit-tested; `SpoonBallScene` draws from these numbers.
///
/// World mapping: field point (x, y) (home at the origin, +y out to centre field, +x toward right field) sits at
/// world (x, height, -y), so a camera behind home looks down -z over the diamond. One world unit is one field
/// unit; kitchen props are built at 1.7 units per real centimetre (`figureUnit`); the pieces are Kickabout's salt
/// shakers and pepper mills, both `SpoonBallPieces.pieceHeight` (6) tall, the salt on a 2.4 foot and the mill on
/// 1.8: toys against the board (a foot is under a fifth of the 27 between bases, where the old 8.7 / 11.4 tall
/// pieces stood on 3.5 feet and crowded the infield). The mug fence stands 101.5 out. The strike zone is an
/// upright chalk frame over the plate (the plane z = 0), centred `zoneY` up.
///
/// Three shot kinds, one per moment (`shotKind`), with a short critically damped move between them
/// (`SpoonBallCamera`). Screens below are the smallest landscape phone, 667 x 375 pt (no insets), and an
/// 852 x 393 pt one (Dynamic Island: 59 pt insets left and right, 21 pt home bar).
///
/// The HUD these shots are framed round (`SpoonBallHUD`): along the top only the app's two chrome circles
/// (top-left, 92 x 48) and the compact scoreboard (top-right, 176 x 42 under a 4 pt margin, so it ends 46 pt
/// down, `SpoonBallHUD.scoreboardSize`); who is up, the call and the pitch note stack in one bottom-left column
/// (`SpoonBallHUD.columnWidth` wide, its top 182 pt above the bottom of the safe area); my controls in the
/// bottom-right. Nothing a player watches, and no piece, sits under any of them, and a far piece is either wholly
/// below the top strip or wholly above the top edge, never half under it.
///
/// **Field** (`field`): high behind home plate, centred (vertical field of view 38 degrees, 35 down, eye
/// (0, 76, 68) looking at (0, 0, -40)), used once the ball is in play and between half-innings. Pulled back a
/// little from the last pass (42 degrees, 38 down, from (0, 65, 48)), so the nearest piece (the catcher) stands
/// clear of the bottom edge and the whole mug fence sits below the scoreboard; the pieces are smaller there now
/// (an outfielder about 23 pt tall), but the diamond reads as a board with toys on it. Focal length
/// 375 / 2 / tan(19 deg) = 545 pt on the SE:
///
///                                       667 x 375        852 x 393
///     catcher's foot front / head       (334, 337) / (334, 303)   (426, 353) / (426, 317)  above the home bar
///     left / centre / right fielder feet (208, 139) / (334, 117) / (459, 139)   (294, 146) / (426, 123) / (558, 146)
///     their heads                       (207, 116) / (334, 95) / (460, 116)
///     mug tops at the corners / 30 deg / centre   (72 / 595, 78) / (164 / 503, 56) / (334, 40)
///
/// The mugs' tops clear the scoreboard (x > 479, y < 46) and the chrome; fielders, bases and a runner coming home
/// down the third-base line stay clear of the bottom-left column (x < 214, y > 193) and the catch disc.
///
/// **Batting** (`batting`) and **pitching** (`pitching`): the same shot, on every phone while a pitch is aimed
/// and thrown, so the batter and the pitcher see one picture and left and right mean the same thing on both (the
/// aim pad is drawn as seen from behind the plate). A raised view from behind the batter and the plate, centred
/// and square on, looking out at the pitcher: 41 degrees down, eye (0, 35, 28) looking at (0, 2, -10), field of
/// view 40. The pitch comes toward the player and grows as it arrives, the plate ring sits nearest the camera,
/// and nothing stands between the camera and the plate: the catcher steps aside to the first-base side
/// (`catcherCloseSpot`), mirroring the batter on the third-base side. The pitcher is a third further from the
/// camera than the batter (depth 1.33 x), so with every piece the same height the pitcher reads smaller by
/// perspective alone: a third narrower (the batter is 1.35 x as wide on screen), and from 41 degrees up no taller
/// (the near batter is seen more from above, so on screen it is only about 1.05 x the pitcher's height); the
/// infielders are smaller again.
/// Framing this whole infield below the top strip is why the turn pill moved to the bottom-left column: the
/// short-stop's and third baseman's heads stood where it was. Focal length 375 / 2 / tan(20 deg) = 515 pt on the
/// SE:
///
///                                       667 x 375        852 x 393
///     pitcher feet / head               (334, 149) / (334, 89)    (426, 157) / (426, 93)
///     first / third baseman head        (515 / 152, 55)           (616 / 236, 58)   below the 46 pt strip
///     second baseman / short-stop head  (399 / 268, 26)           (494 / 358, 28)   in the free top middle
///     outfielders' feet                 above the top edge (y < 0): out of the picture altogether
///     the ball in the pitcher's hand    (371, 105)       (466, 110)  beside the body, never over the head
///     zone frame top-left / bottom-right (298, 227) / (366, 272)  (389, 237) / (460, 285)
///     plate / closed ring near point    (334, 277) / (334, 311)   (426, 291) / (426, 326)
///     open ring (r 6.1) near point      (334, 340)       (426, 357)
///     batter's silhouette box           x 218 to 285, y 213 to 308 (SE)
///     catcher's silhouette box          x 377 to 444, y 215 to 311 (SE)
///
/// Everything a player watches sits in a centred column clear of the scoreboard, the swing disc and power picker
/// (x > 543, y > 103 on the SE), the bottom-left column (x < 214, y > 193), the pitch chips (x < 190, y > 175) and
/// the pad and gauge (x > 470, y > 195). `BaseballFramingTests` checks every one, on both phones.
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

        /// 1 in a close shot (the catcher steps aside), 0 in the field shot.
        public var closeness: Float { self == .field ? 0 : 1 }
    }

    /// The whole field, from high behind home plate (ball in play, between half-innings).
    public static let field = Shot(eye: [0, 76, 68], look: [0, 0, -40], fieldOfView: 38)
    /// The pitch, from raised behind the batter and the plate, centred, looking out at the pitcher.
    public static let batting = Shot(eye: [0, 35, 28], look: [0, 2, -10], fieldOfView: 40)
    /// The pitcher's phone sees the same picture (the aim pad is drawn the same way round).
    public static let pitching = batting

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

    /// World units per real centimetre for kitchen props at true size.
    public static let figureUnit: Float = 1.7
    /// The tallest piece's height (the pepper mill) and the widest foot (the salt shaker), `SpoonBallPieces`.
    public static let figureHeight: Float = SpoonBallPieces.tallest
    public static let figureRadius: Float = SpoonBallPieces.widestFoot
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
    /// x = -2.7, a piece's foot reaches 2.4 from its centre) and, in the pitch shot, of the closed ring (3.4).
    public static let batterSpot = SIMD3<Float>(-6.4, boardTop, 0.8)
    /// How far the batter is turned from facing the plate toward the camera behind it (radians about +y, so the
    /// spout or crank still points at the plate and the painted chevron shows).
    public static let batterTurn: Float = -0.4
    /// The batter's hands (the spoon's pivot) and the spoon's reach from them to the bowl: level across the plate
    /// at the moment of contact, the bowl reaches x = 0.
    public static let spoonPivot = SIMD3<Float>(-4.4, zoneY, 0.5)
    public static let spoonReach: Float = 4.4

    /// Where the catcher stands while the pitch shot is up: beside the plate on the first-base side (mirroring
    /// the batter), clear of the closed ring (x 3.4) and the zone frame on screen, so nothing stands between the
    /// camera and the plate. They glide between here and their field spot as the camera moves.
    public static let catcherCloseSpot = SIMD3<Float>(6.0, boardTop, 1.0)
    /// The catcher's glove (where a pitch let go by, or missed, ends up): just in front of them, toward the plate.
    public static let mitt = SIMD3<Float>(3.6, zoneY - 1.0, 1.0)
    /// Where the pitcher holds the tomato before the throw: out to the side at the hip (beside the body as the
    /// pitch camera sees it, never over the head), on the first-base side. The pitch leaves from here and blends
    /// onto its true line over the first `handBlend` of the flight.
    public static let handSpot = SIMD3<Float>(3.9, 5.2, -19)
    public static let handBlend: Double = 0.18

    /// The drawn position of a pitch at `depth` (0 at the hand ... 1 at the plate): the true line, eased out of
    /// the pitcher's hand over the first `handBlend` of the flight. Drawing only; the timing never changes.
    public static func drawnPitch(_ point: Baseball.PitchPoint) -> SIMD3<Float> {
        let line = pitchWorld(point)
        guard point.released else { return handSpot }
        let u = Float(min(max(point.depth / handBlend, 0), 1))
        let w = (1 - u) * (1 - u)
        return line + (handSpot - pitchWorld(Baseball.PitchPoint(x: Baseball.releasePoint.x, y: Baseball.releasePoint.y,
                                                                 depth: 0, released: true))) * w
    }
    /// The spoon's resting pose (cocked up and back over the shoulder): yaw about +y and tilt up, in radians.
    public static let spoonRestYaw: Float = -.pi / 2 - 0.35
    public static let spoonRestTilt: Float = 1.05

    /// The ring on the plate the batter swings to: its radius once closed.
    public static let plateRingRadius: Float = 3.4
    /// How much wider a fielding chance's ring starts than it ends (in the field shot, far from the camera).
    public static let ringSpread: Float = 3.2
    /// How much wider the plate's ring starts: less than the glove's, because the close shot is near enough
    /// that a 3.2x ring would start off the bottom of the screen; it opens to 6.1 at the release (its nearest
    /// point 340 pt down a 375 pt screen in the batting shot, in the free bottom middle).
    public static let plateRingSpread: Float = 0.8

    // MARK: The spoon ring (the batter's aim)

    /// Where the middle of the spoon ring sits in the world for an aim `aim` (zone units), just in front of the
    /// zone frame's pane (toward the camera), so it is drawn over the chalk.
    public static func aimWorld(_ aim: Vec2) -> SIMD3<Float> {
        SIMD3(Float(aim.x) * zoneScale, zoneY + Float(aim.y) * zoneScale, 0.12)
    }

    /// The spoon ring's half-width and half-height in the world for a swing of `power` (the rules' reach oval).
    public static func aimRadii(power: Double) -> SIMD2<Float> {
        let s = Float(Baseball.reachScale(power: power)) * zoneScale
        return SIMD2(Float(Baseball.reachWidth) * s, Float(Baseball.reachHeight) * s)
    }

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
    /// plate in the field shot (about 102 from the camera), up to `maxBoost` times. In the close shots the ball is
    /// always nearer than that, so it is drawn at true size.
    public static func ballBoost(distance: Float, nearDistance: Float = 102, maxBoost: Float = 1.6) -> Float {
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
    /// 0 in the field shot ... 1 in a close one: how far the catcher has stepped aside.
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
