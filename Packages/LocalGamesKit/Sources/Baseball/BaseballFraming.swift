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
/// The HUD these shots are framed round (`SpoonBallHUD`): along the top the app's two chrome circles (top-left,
/// 92 x 48) and the compact scoreboard (top-right, 176 x 42 under a 4 pt margin, so it ends 46 pt down,
/// `SpoonBallHUD.scoreboardSize`). In the field and pitching shots, who is up, the call and the pitch note stack
/// in one bottom-left column (`SpoonBallHUD.columnWidth` wide, its top 182 pt above the bottom of the safe area)
/// and my controls sit bottom-right. In the batting shot the batter's piece stands where that column would be,
/// so the same things sit clear of it: a one-row turn strip top-centre beside the scoreboard (over the far mug
/// fence; it also says how the pitch came out), and the call slot on the right, between first base and the
/// Swing disc. Nothing a player watches, and no piece, sits under any of them.
///
/// **Field** (`field`): high behind home plate, centred (vertical field of view 38 degrees, 35 down, eye
/// (0, 76, 68) looking at (0, 0, -40)), used once the ball is in play and between half-innings. Focal length
/// 375 / 2 / tan(19 deg) = 545 pt on the SE:
///
///                                       667 x 375        852 x 393
///     catcher (crouched) top / foot rear  (334, 316) / (334, 347)   (426, 331) / (426, 363)  above the home bar
///     left / centre / right fielder feet (208, 139) / (334, 117) / (459, 139)   (294, 146) / (426, 123) / (558, 146)
///     their heads                       (207, 116) / (334, 95) / (460, 116)
///     mug tops at the corners / 30 deg / centre   (72 / 595, 78) / (164 / 503, 56) / (334, 40)
///
/// The mugs' tops clear the scoreboard (x > 479, y < 46) and the chrome; fielders, bases and a runner coming home
/// down the third-base line stay clear of the bottom-left column (x < 214, y > 193) and the catch disc.
///
/// **Batting** (`batting`): the strike-zone view, for the batter and everyone watching while a pitch is aimed and
/// thrown. The camera sits low behind home plate, just above and behind the crouching catcher, and looks straight
/// out at the pitcher through the zone frame: eye (0, 10.5, 15) looking at (0, 5.1, 0), field of view 45, which
/// is 19.8 degrees down. The owner asked for this view by name, so this one shot is exempt from the 35 degree
/// minimum elevation of the tabletop grammar (noted in the ktg-look skill); at 20 degrees the whole field still
/// fits under the top edge (only the tops of the far mugs run off it), so no horizon shows. The zone frame is
/// upright and square to the camera, 15 in front of it; the pitcher stands 34 away, so by perspective alone is
/// under half the batter's size; the pitch comes straight at the camera and grows as it arrives (drawn at 0.55 of
/// its field size here, `plateBallScale`, so it is a quarter of the zone wide at the plate and its crossing
/// point reads); the batter stands beside the zone on the third-base side with the spoon held out to the aim
/// ring; the catcher crouches 5.5 behind the plate and its top shows under the zone, never over it. Focal length
/// 375 / 2 / tan(22.5 deg) = 453 pt on the SE:
///
///                                       667 x 375                               852 x 393
///     zone frame, inside the chalk      x 263 to 404 at the top (141 wide), 270 to 397 at the bottom (127),
///                                       y 152 to 275                            353 to 499 / 360 to 492, y 159 to 288
///     zone frame, outer edge            x 254 to 413, y 144 to 281              x 343 to 509, y 150 to 295
///     pitcher's silhouette box          x 302 to 365, y 65 to 154               x 393 to 459, y 68 to 162
///     the ball in the hand / at the plate  (386, 100) 16 pt wide / 34 pt wide   (481, 105) 17 pt / 35 pt
///     batter's silhouette box           x 84 to 230, y 142 to 344               x 165 to 317, y 149 to 360
///     catcher's top                     y 289 (8 pt under the zone's outer edge)  y 303
///     first / third baseman             x 528 to 585 / 82 to 139, y 68 to 137   x 629 to 690 / 162 to 223, y 71 to 144
///     first base / a runner leading off it  (577, 159) / x 468 to 527, y 73 to 151   (682, 167) / y 77 to 158
///     outfielders' heads                y 47 (centre) and 51 (the right fielder's, x 518 to 549, under the
///                                       scoreboard's bottom edge at 46)          y 50 and 53
///     timing frame, open (half 4.64)    x 191 to 476, top y 85                  x 277 to 575, top y 89
///
/// The HUD in this shot: the turn strip (330 x 30) ends 8 pt left of the scoreboard and 34 pt down, over the far
/// mugs and above every head; the call slot (200 x 66) sits on the right between y 189 and 255 on the SE (186 and
/// 252 on the wide phone), below first base and anyone standing near it and above the Swing disc (108 pt, 8 pt
/// from the corner), right of x 455 (the zone's outer edge ends at 413). Seen from this low, a nearer piece can
/// stand in front of a farther one (a runner leading off third in front of the third baseman): that is the view,
/// not a framing fault.
///
/// **Pitching** (`pitching`): the pitcher's own phone while aiming and throwing: a raised view from behind the
/// plate, centred and square on, 42.6 degrees down, eye (0, 37, 29) looking at (0, 2, -9), field of view 41 (it
/// was (0, 35, 28) looking at z = -10 with 40; raised and tipped a touch so the catcher, now always crouched
/// behind the plate, stands wholly above the bottom edge and the home bar: its foot's rear is 343 pt down the SE
/// and 360 down the wide phone, its top 19 pt below the zone frame). The far infielders stand where they did
/// (the first baseman's head 51 pt down, below the 46 pt strip), the outfielders are above the top edge, and the
/// zone frame is 62 pt wide.
///
/// `BaseballFramingTests` checks every one of these, on both phones.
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

        /// 1 in the behind-the-plate batting shot, 0 in the others: how far the things that only suit that view
        /// have come in (the smaller ball, the batter's mark beside the box).
        public var behindPlate: Float { self == .batting ? 1 : 0 }
    }

    /// The whole field, from high behind home plate (ball in play, between half-innings).
    public static let field = Shot(eye: [0, 76, 68], look: [0, 0, -40], fieldOfView: 38)
    /// The strike-zone view: low behind home plate, over the crouching catcher, straight out at the pitcher
    /// through the zone frame. 20 degrees down: exempt from the 35 degree minimum because the owner asked for
    /// exactly this view (see the type comment for the arithmetic).
    public static let batting = Shot(eye: [0, 10.5, 15], look: [0, 5.1, 0], fieldOfView: 45)
    /// The pitcher's own view while aiming and throwing: raised behind the plate, looking out at the mound.
    public static let pitching = Shot(eye: [0, 37, 29], look: [0, 2, -9], fieldOfView: 41)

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

    /// Whether this phone's HUD is laid out for the batting shot (the turn strip top-centre, the call slot on the
    /// right) rather than in the bottom-left column: whenever the batting shot is the one wanted,
    /// from the views alone (the shot itself holds a moment longer after contact).
    public static func showsBattingHUD(_ view: Baseball.PublicView, me: PlayerID) -> Bool {
        guard !view.finished, view.pitcher != me else { return false }
        switch view.phase {
        case .aim, .pitch: return true
        case .play: return view.hit == nil && view.chance == nil
        case .switchSides, .over: return false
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
    /// x = -2.7, a piece's foot reaches 2.4 from its centre).
    public static let batterSpot = SIMD3<Float>(-6.4, boardTop, 0.3)
    /// How far the batter is turned from facing the plate toward the camera behind it (radians about +y, so the
    /// spout or crank still points at the plate and the painted chevron shows).
    public static let batterTurn: Float = -0.4
    /// The batter's hands (the spoon's pivot) for a ring in the middle of the zone, and the spoon's reach from
    /// them to the bowl: held level across the plate, the bowl is on the middle of the spoon ring.
    public static let spoonPivot = SIMD3<Float>(-4.4, zoneY, 0.5)
    public static let spoonReach: Float = 4.4
    /// How far the hands follow the ring toward the batter and away from them (world units): within this the
    /// bowl sits exactly on the ring's middle; beyond it the hands stay at the body and the bowl is still inside
    /// the ring (its half-width is over 1.9, and the bowl is then at most 1.84 from its middle).
    public static let spoonFollow: ClosedRange<Float> = -2.4...2.0

    /// Where the batter's hands are for a spoon ring at `aim` (zone units): the spoon held level from here puts
    /// its bowl on the ring.
    public static func spoonPivot(aim: Vec2) -> SIMD3<Float> {
        let x = min(max(Float(aim.x) * zoneScale, spoonFollow.lowerBound), spoonFollow.upperBound)
        return SIMD3(spoonPivot.x + x, zoneY + Float(aim.y) * zoneScale, spoonPivot.z)
    }

    /// The catcher crouches (in every shot): this much of a piece's full height, standing at
    /// `Baseball.fielderHomes[1]`, 5.5 behind the plate. Low and far enough back that the batting camera sees
    /// the whole zone frame over them.
    public static let catcherCrouch: Float = 0.55
    public static var catcherHeight: Float { figureHeight * catcherCrouch }
    /// The catcher's feet in the world.
    public static var catcherSpot: SIMD3<Float> { world(Baseball.fielderHomes[1], height: boardTop) }
    /// The catcher's glove (where a pitch let go by, or missed, ends up): just in front of them, toward the plate.
    public static let mitt = SIMD3<Float>(0, 3.0, 3.4)
    /// Where the batter's mark token lies, from the batter's feet (world axes). In the field and pitching shots:
    /// toward the camera and the plate, outside the batter's box. In the batting shot that spot is under the
    /// bottom edge, so it lies beside the box on the far side from the plate instead.
    public static let batterTokenOffset = SIMD3<Float>(1.0, 0, 4.2)
    public static let batterTokenOffsetBehindPlate = SIMD3<Float>(-3.8, 0, 0.5)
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

    /// How much wider a fielding chance's ring starts than it ends (in the field shot, far from the camera).
    public static let ringSpread: Float = 3.2

    // MARK: The timing frame (when to let go)

    /// The batter's timing cue: a frame in the zone plane that closes on the zone frame as the pitch comes in and
    /// meets it as the ball crosses the plate. Its half-size once closed (just outside the zone frame's edge,
    /// 2.7) and how much wider it starts (4.64 at the release: inside the screen on every phone in the batting
    /// shot, and it has no bottom bar, because the board is only 3.4 under the zone's middle).
    public static let timingFrameClosed: Float = 2.9
    public static let timingFrameSpread: Float = 0.6

    /// The timing frame's half-size for a closure `c` (0 at the release, 1 as the ball crosses; closed after).
    public static func timingFrameHalf(closure c: Double) -> Float {
        ringRadius(closure: c, base: timingFrameClosed, spread: timingFrameSpread)
    }

    /// The ring of light that spreads from the point of contact: its starting radius.
    public static let contactRingRadius: Float = 2.4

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
    public static func ringRadius(closure c: Double, base: Float, spread: Float = ringSpread) -> Float {
        base * (1 + spread * Float(max(0, 1 - c)))
    }

    /// How strongly the zone lights up (the "now" mark, 0 ... 1) at closure `c` for a pitch of `flight` seconds:
    /// a faint warm-up over the last quarter-second, full inside the Perfect timing band of a half-power swing,
    /// gone a fifth of a second after.
    public static func zoneGlow(closure c: Double, flight: Double) -> Float {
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
    /// always nearer than that.
    public static func ballBoost(distance: Float, nearDistance: Float = 102, maxBoost: Float = 1.6) -> Float {
        min(max(distance / nearDistance, 1), maxBoost)
    }

    /// The tomato in the batting shot is drawn at this much of its field size: it is oversized so it reads from
    /// the field camera, and from 15 away it would be 61 pt wide at the plate, nearly half the zone. At 0.55 it is
    /// 34 pt there (a quarter of the zone) and 16 pt in the pitcher's hand, so it still grows twofold on the way.
    public static let plateBallScale: Float = 0.55

    /// The scale to draw the ball at: the far boost, times the batting shot's smaller size as that shot comes in
    /// (`behindPlate` 0 ... 1).
    public static func ballScale(distance: Float, behindPlate: Float) -> Float {
        ballBoost(distance: distance) * (1 + (plateBallScale - 1) * min(max(behindPlate, 0), 1))
    }
}

/// The scene camera moving between shots: a critically damped spring per coordinate (no overshoot, no swing
/// round), so a move starts gently and settles in about half a second (`stiffness` 9: 3 % left at 0.55 s).
/// Pure, so the settle is unit-tested; the scene steps it once per display frame.
public struct SpoonBallCamera: Sendable {
    public private(set) var eye: SIMD3<Float>
    public private(set) var look: SIMD3<Float>
    public private(set) var fieldOfView: Float
    /// 0 ... 1: how far the batting shot has come in (`ShotKind.behindPlate`).
    public private(set) var behindPlate: Float
    private var eyeVelocity = SIMD3<Float>(repeating: 0)
    private var lookVelocity = SIMD3<Float>(repeating: 0)
    private var fovVelocity: Float = 0
    private var behindPlateVelocity: Float = 0

    /// Angular frequency of the spring (per second).
    public static let stiffness: Float = 9

    public init(_ kind: SpoonBallFraming.ShotKind = .field) {
        let shot = kind.shot
        eye = shot.eye
        look = shot.look
        fieldOfView = shot.fieldOfView
        behindPlate = kind.behindPlate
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
        var fov = SIMD3<Float>(fieldOfView, behindPlate, 0)
        var fovV = SIMD3<Float>(fovVelocity, behindPlateVelocity, 0)
        Self.spring(&fov, &fovV, toward: SIMD3(shot.fieldOfView, kind.behindPlate, 0), dt: h)
        fieldOfView = fov.x
        behindPlate = min(max(fov.y, 0), 1)
        fovVelocity = fovV.x
        behindPlateVelocity = fovV.y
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
