import Foundation
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// The tabletop cameras that show Spoon Ball, and the sizes of the toy, kept platform-free (plain `SIMD3` maths)
/// so the framing is unit-tested; `SpoonBallScene` draws from these numbers and `SpoonBallLayout` (below) places
/// the batting HUD.
///
/// World mapping: field point (x, y) (home at the origin, +y out to centre field, +x toward right field) sits at
/// world (x, height, -y), so a camera behind home looks down -z over the diamond. One world unit is one field
/// unit. The set is a bread board (the infield, `boardSide` 52 across, turned to a diamond) on a blue gingham
/// cloth (`clothSide` 120, a diamond centred 65 out) on a walnut counter that ends at a tiled back wall
/// (`backWallZ`); the outfield wall is a bar of chocolate, sixteen panels `wallHeight` tall on the rules' fence
/// circle; home is a plate (`plateRadius`) and the strike zone a square cookie cutter standing across it (the
/// plane z = 0, centred `zoneY` up, `zoneScale` world units per zone unit). The pieces are Kickabout's salt
/// shakers and pepper mills, both `SpoonBallPieces.pieceHeight` (6) tall.
///
/// Three shot kinds, one per moment (`shotKind`), with a short critically damped move between them
/// (`SpoonBallCamera`). Screens below are the smallest landscape phone, 667 x 375 pt (no insets), and an
/// 852 x 393 pt one (Dynamic Island: 59 pt insets left and right, 21 pt home bar).
///
/// **Field** (`field`): high behind home plate, centred (field of view 38, 35 degrees down, eye (0, 76, 68)
/// looking at (0, 0, -40)), used once the ball is in play and between half-innings. Fielders, bases and the
/// catcher are where they always were; the chocolate wall is a dark arc from the foul corners through centre
/// field, well under the scoreboard, with the two utensil crocks (the foul poles) at its ends, cloth beyond it
/// for home runs to land on, and a band of tile along the top edge. The bottom-left column (who is up, the call,
/// the pitch note) and the catch disc are as before.
///
/// **Batting** (`batting`): the strike-zone view, for the batter and everyone watching while a pitch is aimed and
/// thrown: eye (0, 16.2, 22) looking at (0, 7.3, 0), field of view 42, 22 degrees down. The owner asked for this
/// view by name, so this one shot is exempt from the 35 degree minimum elevation of the tabletop grammar. The
/// picture is three rows. Top: backsplash tile behind the HUD (chrome, a one-row turn strip, the scoreboard), the
/// chocolate wall just under it, then the outfielders on the cloth. Middle: the infielders, the pitcher (feet
/// clear above the cutter's top bar) and the cookie-cutter zone, about 124 pt wide inside on the SE, with the
/// batter a supporting piece to its left holding a wooden spoon across it. Bottom: the aim pad (bottom-left), the
/// catcher's cap and shoulders with the oven mitt beside the plate, and the Swing disc (bottom-right) with the
/// call slot over it. On the 667 x 375 phone:
///
///     zone, inside the cutter           about x 272 to 396 at the top, y 182 to 287
///     pitcher                           feet about y 166, top y 99
///     batter (its whole silhouette)     about x 130 to 229, y 196 to 336
///     catcher                           cap's middle about y 315, cut by the bottom edge below the shoulders
///     chocolate wall                    top edge y 42 to 48 across the middle
///     back wall's foot                  about y 36
///     ball                              13 pt at the release, 22 pt at the plate
///
/// **Pitching** (`pitching`): the pitcher's own phone while aiming and throwing: a raised view from behind the
/// plate, centred and square on, 42.6 degrees down, eye (0, 37, 29) looking at (0, 2, -9), field of view 41. The
/// zone frame is about 73 pt wide inside, left of the pad and above the catcher; the mitt rests beside the plate.
///
/// **Chase** (`chase(at:)`): a fielding chance in the outfield with the ball in the air long enough (`chases`)
/// brings every phone's camera in from the field shot to about half the distance, along the ball's line, with
/// the glove spot just below the middle of the screen, until the catch or the drop has read (`chaseHold`); then
/// it pulls back out to the field shot for the runners. `BaseballFieldingFeelTests` checks it.
///
/// **Infield** (`infield`): while a throw is picked on a ground ball, and through the throw, every phone frames
/// the diamond: eye (0, 64, 46) looking at (0, 0, -11), field of view 40, 48 degrees down. The four bases are
/// where the throw targets sit (`throwTargetPoint`); on the 667 x 375 phone first is at about (442, 151),
/// second (334, 84), third (225, 151) and home (334, 239), so 76 pt targets stay clear of the app chrome, the
/// scoreboard and the bottom-left column (top at y 193), and well apart. A tag-up throw (home or second, from a
/// deep catch) keeps the field shot, which shows the catch and both bases: second at (334, 190), home (334, 311).
/// `BaseballThrowTests` checks both.
///
/// `BaseballFramingTests` checks these, on both phones.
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
        /// The diamond, for a throw picked on a ground ball: `infield`.
        case infield
        /// Closer in on a fielding chance in the outfield, at the glove spot (field units): `chase(at:)`.
        case chase(x: Double, y: Double)

        public var shot: Shot {
            switch self {
            case .field: return SpoonBallFraming.field
            case .infield: return SpoonBallFraming.infield
            case .batting: return SpoonBallFraming.batting
            case .pitching: return SpoonBallFraming.pitching
            case let .chase(x, y): return SpoonBallFraming.chase(at: Vec2(x, y))
            }
        }

        /// 1 in the behind-the-plate batting shot, 0 in the others: how far the things that only suit that view
        /// have come in (the smaller ball; the batter's mark token is hidden).
        public var behindPlate: Float { self == .batting ? 1 : 0 }
    }

    /// The whole field, from high behind home plate (ball in play, between half-innings).
    public static let field = Shot(eye: [0, 76, 68], look: [0, 0, -40], fieldOfView: 38)
    /// The strike-zone view: behind home plate, over the crouching catcher, straight out at the pitcher through
    /// the cookie-cutter zone. 22 degrees down: exempt from the 35 degree minimum because the owner asked for
    /// exactly this view. 22 back and 16.2 up, so the near pieces (batter, catcher) are supporting pieces beside
    /// a zone about 124 pt wide, the pitcher's feet clear the zone's top bar, and the far wall ends just under
    /// the HUD.
    public static let batting = Shot(eye: [0, 16.2, 22.0], look: [0, 7.3, 0], fieldOfView: 42)
    /// The pitcher's own view while aiming and throwing: raised behind the plate, looking out at the mound.
    public static let pitching = Shot(eye: [0, 37, 29], look: [0, 2, -9], fieldOfView: 41)
    /// The diamond from behind home, closer and steeper than the field shot, while a throw is picked on a ground
    /// ball (the bases big enough to be the tap targets).
    public static let infield = Shot(eye: [0, 64, 46], look: [0, 0, -11], fieldOfView: 40)

    /// The shot a throw choice is picked in: the infield for a ground ball; the field for a tag-up from a deep
    /// catch, so the fielder with the ball stays in the picture.
    public static func throwShot(for choice: Baseball.ThrowChoice) -> ShotKind {
        choice.isTagUp ? .field : .infield
    }

    /// Diameter (points) of a throw target: a ring round the base, big enough for a child's thumb.
    public static let throwTargetSize: Float = 76

    /// Where base `base` (1 first ... 4 home) is on a landscape screen `width` x `height` in shot `kind`: the
    /// centre of its throw target.
    public static func throwTargetPoint(_ base: Int, in kind: ShotKind, width: Float, height: Float) -> SIMD2<Float>? {
        throwTargetPoint(base, in: kind.shot, width: width, height: height)
    }

    /// The same for the camera where it is now (`SpoonBallCamera.shot`, which may still be gliding to the throw's
    /// shot), so the targets drawn over the field stay on the bases while it moves.
    public static func throwTargetPoint(_ base: Int, in shot: Shot, width: Float, height: Float) -> SIMD2<Float>? {
        shot.project(world(Baseball.basePosition(base), height: boardTop), width: width, height: height)
    }

    /// The chase shot for a fielding chance whose glove spot is at `glove` (field units): still from behind home
    /// and above, along the ball's line (so it flies away from the camera, as in the field shot), but about half
    /// as far away, looking at a point most of the way out and a little up, so the glove spot sits just below the
    /// middle of the screen with room above it for the ball coming down. The fielder and the ring closing on
    /// them read at about twice the size they do in the field shot, so a child can see when to tap. 35 degrees
    /// down (the tabletop grammar's minimum).
    public static func chase(at glove: Vec2) -> Shot {
        let reach = glove.length
        let dir = reach > 0.01 ? glove * (1 / reach) : Vec2(0, 1)
        let target = dir * (reach * 0.85)
        let back = dir * (reach * 0.85 - chaseBack)
        return Shot(eye: SIMD3(Float(back.x), chaseHeight, Float(-back.y)),
                    look: SIMD3(Float(target.x), chaseLookHeight, Float(-target.y)), fieldOfView: 42)
    }

    /// How far behind its target, and how high, the chase shot's camera sits, and how high it looks.
    public static let chaseBack: Double = 55
    public static let chaseHeight: Float = 49
    public static let chaseLookHeight: Float = 10

    /// A fielding chance is worth the chase shot when it is in the outfield (far from the camera in the field
    /// shot, so small there) and the ball is in the air long enough for the camera to get there and settle
    /// first. Infield chances and quick line drives stay in the field shot, which already shows the infield big.
    public static func chases(_ chance: Baseball.FieldChance) -> Bool {
        chance.point.length >= chaseFrom && chance.time >= chaseMinimumTime
    }

    public static let chaseFrom: Double = 50
    public static let chaseMinimumTime: Double = 1.1
    /// The chase shot holds this long after the ball reaches the glove (so the catch or the drop reads), then
    /// pulls back out to the field shot to show the runners.
    public static let chaseHold: Double = 0.7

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
            let time = client.playTime(at: now)
            guard time >= contactHold else { return close }
            // A throw being picked, and the throw: the diamond (after the chase shot has shown a deep catch). Timed
            // on the play clock, which only runs forward (not the drawn play's, which goes back to the throw when
            // the settled play arrives late), so once the camera has left the catch it never goes back to it. The
            // choice opens as it leaves (`Baseball.throwOpens`).
            if let choice = view.throwChoice ?? view.hit?.choice {
                if let chance = view.chance ?? view.hit?.chance, chases(chance), time < chance.time + chaseHold {
                    return .chase(x: chance.x, y: chance.y)
                }
                return throwShot(for: choice)
            }
            // Held while the call is coming, then for `chaseHold` of the drawn play (which is held back at the glove
            // when the call is late, see `BaseballClient.motionTime`), so the catch or the drop is always seen close.
            if let chance = view.chance ?? view.hit?.chance, chases(chance),
               view.hit == nil || client.motionTime(at: now) < chance.time + chaseHold {
                return .chase(x: chance.x, y: chance.y)
            }
            return .field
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
    /// The bread-board infield's top (the batter, the bases and the infielders stand on it).
    public static let boardTop: Float = 0.6
    /// The cloth's top (the outfield).
    public static let placematTop: Float = 0.25
    /// Balls in play are drawn this much lower than the field maths says, so even a towering fly stays on screen
    /// (its shadow on the cloth shows where it is).
    public static let flightHeightScale: Float = 0.75

    // MARK: The set

    /// The bread board: a square turned to a diamond, centred halfway to second base. Its half-diagonal is 36.8,
    /// so the batter's box (x -10.8 to -5.2) and the catcher stand on it; the juice groove is a square of side
    /// `grooveSide` inside it, round the baselines.
    public static let boardSide: Float = 52
    public static let grooveSide: Float = 48.4
    /// The board's centre (world x, z).
    public static var boardCentreZ: Float { -Float(Baseball.basePosition(2).y / 2) }
    /// Whether world (x, z) is on the board (inside `inset` of its edge).
    public static func isOnBoard(x: Float, z: Float, side: Float = boardSide) -> Bool {
        abs(x) + abs(z - boardCentreZ) <= side / 2 * Float(2).squareRoot()
    }
    /// Half the batter's box (a flour rectangle round the batter's feet).
    public static let boxHalf = SIMD2<Float>(2.8, 3.2)
    /// Home plate is a plate: its radius, the top of its rim and of its well, and the well's radius (the pitch's
    /// shadow rides on the well while it is over it).
    public static let plateRadius: Float = 3.06
    public static let plateRimTop: Float = 1.14
    public static let plateWellTop: Float = 0.79
    public static let plateWellRadius: Float = 2.0
    /// The cookie cutter's band (the strike-zone frame): how wide it is on its face, so its outer edge is
    /// `zoneOuter` from the zone's middle.
    public static let cutterBand: Float = 0.33
    public static var zoneOuter: Float { zoneScale + cutterBand }
    /// The chocolate wall: `wallPanels` panels between the foul lines, their inner faces on the rules' fence
    /// circle (so their centres are `wallRadius` out), `wallHeight` tall, standing on the cloth.
    public static let wallRadius: Float = 99
    public static let wallHeight: Float = 4.4
    public static let wallDepth: Float = 2.0
    public static let wallPanels = 16
    public static let wallPanelWidth: Float = 9.75
    /// The bearing (degrees from centre field, + toward right field) of the middle of wall panel `index`.
    public static func wallBearing(panel index: Int) -> Double {
        -45 + 90 * (Double(index) + 0.5) / Double(wallPanels)
    }
    /// The wall panel a ball leaving at `bearing` degrees passes over.
    public static func wallPanel(forBearing bearing: Double) -> Int {
        min(max(Int(((bearing + 45) / 90 * Double(wallPanels)).rounded(.down)), 0), wallPanels - 1)
    }
    /// The foul poles (two utensil crocks): how far out along the foul lines, and how tall with their spoons.
    public static let poleDistance: Double = 104
    public static let poleHeight: Float = 13.5
    /// The gingham cloth: a square of `clothSide` turned to a diamond, its centre `-clothCentreZ` out from home.
    /// Its two near edges run parallel to the foul lines, 14.1 outside them.
    public static let clothSide: Float = 120
    public static let clothCentreZ: Float = -65
    /// Whether world (x, z) is on the cloth.
    public static func isOnCloth(x: Float, z: Float) -> Bool {
        abs(x) + abs(z - clothCentreZ) <= clothSide / 2 * Float(2).squareRoot()
    }
    /// The tiled back wall of the kitchen, where the counter ends.
    public static let backWallZ: Float = -170

    // MARK: Strike zone and pitch

    /// Strike zone: centre height above the table and world units per zone unit.
    public static let zoneY: Float = 4.6
    public static let zoneScale: Float = 3.0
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

    /// The batter's feet: beside the plate on the third-base side, well clear of the zone (the cutter's edge is at
    /// x = -3.33, a piece's foot reaches 2.4 from its centre), so the piece is a supporting one in the batting
    /// shot and the spoon (with a short step toward the plate, `SpoonBallSwing.maxStep`) does the reaching. At
    /// x = -8.0 its whole silhouette (foot ring and all) is right of the aim pad by 8 pt and left of the zone by 30
    /// on the smallest phone, and in the pitching shot it is right of the bottom-left column.
    public static let batterSpot = SIMD3<Float>(-8.0, boardTop, 0.3)
    /// How far the batter is turned from facing the plate toward the camera behind it (radians about +y, so the
    /// spout or crank still points at the plate and the painted chevron shows).
    public static let batterTurn: Float = -0.4
    /// How far behind the zone plane the batter's hands are (the spoon's pivot): half a unit, so the spoon (0.3
    /// deep at its bowl) lies behind the aim ring and its dot, never over them. The rest of the spoon's pose is
    /// `SpoonBallSwing`.
    public static let spoonHandsZ: Float = -0.5

    /// The batter shuffles in the box with the aim (world units along x), so the piece is alive while aiming.
    public static func batterShuffle(aim: Vec2) -> Float {
        min(max(Float(aim.x) * 0.15, -0.2), 0.2)
    }

    /// The catcher crouches (in every shot): this much of a piece's full height, standing at
    /// `Baseball.fielderHomes[1]`, 5.5 behind the plate. The batting camera sees its cap and shoulders from above
    /// and behind, under the zone.
    public static let catcherCrouch: Float = 0.55
    public static var catcherHeight: Float { figureHeight * catcherCrouch }
    /// The catcher's feet in the world.
    public static var catcherSpot: SIMD3<Float> { world(Baseball.fielderHomes[1], height: boardTop) }
    /// The catcher's oven mitt (its middle; it is 1.6 wide and 2.0 tall): at rest beside the plate, and where it
    /// slides to under a pitch crossing at world x (a pitch let go by, or missed, ends up in it).
    public static let mittRest = SIMD3<Float>(3.4, 1.7, 3.0)
    public static let mittHalf = SIMD2<Float>(0.8, 1.0)
    public static func mittCatch(_ x: Float) -> SIMD3<Float> {
        SIMD3(min(max(x, -2.6), 2.6), 1.7, 2.6)
    }
    /// Seconds a pitch nobody hit takes from the plate into the mitt.
    public static let mittSeconds = 0.3
    /// A pitch nobody hit, `seconds` after it crossed the plate at `plate`: straight on into the oven mitt (which has
    /// slid under where it crossed), then held there. The same path whether or not the call has arrived yet, so the
    /// ball never carries on along its curve past the plate and then jumps back to start again.
    public static func pastPlate(_ plate: SIMD3<Float>, after seconds: Double) -> SIMD3<Float> {
        let u = Float(min(max(seconds / mittSeconds, 0), 1))
        return plate + (mittCatch(plate.x) + [0, 0.2, -0.3] - plate) * u
    }
    /// Where the pitcher holds the tomato before the throw: out to the side at the hip (beside the body as the
    /// pitch camera sees it, never over the head), on the first-base side. The pitch leaves from here and blends
    /// onto its true line over the first `handBlend` of the flight.
    public static let handSpot = SIMD3<Float>(3.9, 5.2, -19)
    public static let handBlend: Double = 0.18

    /// The lowest a pitch (or its crossing mark) is drawn at ball scale `scale`: resting on the plate's well, so a
    /// pitch in the dirt never sinks into the plate and vanishes. Drawing only.
    public static func pitchFloor(ballScale scale: Float = plateBallScale) -> Float {
        plateWellTop + ballRadius * scale
    }

    /// The drawn position of a pitch at `depth` (0 at the hand ... 1 at the plate): the true line, eased out of
    /// the pitcher's hand over the first `handBlend` of the flight, and never lower than the plate allows for a
    /// ball drawn at `ballScale`. Drawing only; the timing never changes.
    public static func drawnPitch(_ point: Baseball.PitchPoint, ballScale: Float = plateBallScale) -> SIMD3<Float> {
        var line = pitchWorld(point)
        guard point.released else { return handSpot }
        let u = Float(min(max(point.depth / handBlend, 0), 1))
        let w = (1 - u) * (1 - u)
        line += (handSpot - pitchWorld(Baseball.PitchPoint(x: Baseball.releasePoint.x, y: Baseball.releasePoint.y,
                                                             depth: 0, released: true))) * w
        line.y = max(line.y, pitchFloor(ballScale: ballScale))
        return line
    }

    /// How much wider a fielding chance's ring starts than it ends (in the field shot, far from the camera).
    public static let ringSpread: Float = 3.2

    // MARK: The closing ring (when to let go, and where the pitch is now)

    /// The flight depth at which the closing ring appears.
    public static let closingRingFrom: Double = 0.35

    /// The batter's read: a chalk ring on the zone plane at the ball's current zone position, which closes to
    /// exactly the ball's drawn size as the ball crosses. Its radius (world units) at flight `depth`.
    public static func closingRingRadius(depth: Double) -> Float {
        let u = Float(min(max((depth - closingRingFrom) / (1 - closingRingFrom), 0), 1))
        return ballRadius * plateBallScale * (1 + 2.2 * (1 - u))
    }

    /// The closing ring's opacity at flight `depth`: 0.35 as it appears, full as the ball crosses.
    public static func closingRingOpacity(depth: Double) -> Float {
        let u = Float(min(max((depth - closingRingFrom) / (1 - closingRingFrom), 0), 1))
        return 0.35 + 0.65 * u
    }

    /// The ring of light that spreads from the point of contact: its starting radius.
    public static let contactRingRadius: Float = 2.4

    // MARK: The spoon ring (the batter's aim)

    /// Where the middle of the spoon ring sits in the world for an aim `aim` (zone units), just in front of the
    /// cutter's face (toward the camera), so it is drawn over the frame.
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
    /// the field camera. At 0.5 it is 1.1 across at the plate: 22 pt on the SE (a sixth of the zone) and 13 pt at
    /// the release, so it still grows on the way in and its crossing point reads.
    public static let plateBallScale: Float = 0.5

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

/// Where the batting shot's HUD and controls sit on a landscape screen, in points from the screen's top-left
/// corner. Platform-free, so the views (`SpoonBallHUD`, `BattingControls`) and the framing tests read the same
/// rectangles. Everything is laid out inside the safe area: `leading`, `trailing` and `bottom` are its insets.
///
///                        667 x 375 (no insets)        852 x 393 (59 / 59 / 21)
///     app chrome         x 0 to 92, y 0 to 48          x 59 to 151
///     turn strip         x 141 to 471, y 4 to 34       x 267 to 597
///     scoreboard         x 479 to 655, y 4 to 46       x 605 to 781
///     aim pad            x 12 to 116, y 261 to 365     x 71 to 175, y 258 to 362
///     "Drag to aim"      x 12 to 104, y 233 to 255     x 71 to 163, y 230 to 252
///     call slot          x 475 to 655, y 197 to 257    x 601 to 781, y 194 to 254
///     Swing disc         x 551 to 659, y 259 to 367    x 677 to 785, y 256 to 364
public struct SpoonBallLayout: Sendable, Hashable {
    public var size: CGSize
    public var leading: CGFloat
    public var trailing: CGFloat
    public var bottom: CGFloat

    public init(size: CGSize, leading: CGFloat = 0, trailing: CGFloat = 0, bottom: CGFloat = 0) {
        self.size = size
        self.leading = leading
        self.trailing = trailing
        self.bottom = bottom
    }

    /// The app's Leave and menu circles (top-left of the safe area).
    public static let chromeSize = CGSize(width: 92, height: 48)
    /// The margin from the sides of the safe area to the HUD, and from its top.
    public static let sideMargin: CGFloat = 12
    public static let topMargin: CGFloat = 4
    public static let scoreboardSize = CGSize(width: 176, height: 42)
    public static let turnStripSize = CGSize(width: 330, height: 30)
    public static let turnStripGap: CGFloat = 8
    /// The field and pitching shots' bottom-left column (`SpoonBallHUD`: who is up, the call slot, the pitch
    /// note: 56 + 8 + 66 + 8 + 34), its width and height and how far its bottom is above the safe area's.
    public static let columnSize = CGSize(width: 200, height: 172)
    public static let columnBottom: CGFloat = 10
    /// The batter's aim pad: a square this big, `sideMargin` in and `padBottom` up.
    public static let padSide: CGFloat = 104
    public static let padBottom: CGFloat = 10
    /// The "Drag to aim" label above the pad.
    public static let padLabelSize = CGSize(width: 92, height: 22)
    public static let padLabelGap: CGFloat = 6
    /// The Swing disc and its margin from the corner of the safe area.
    public static let discSize: CGFloat = 108
    public static let discMargin: CGFloat = 8
    /// The call slot in the batting shot, just over the Swing disc.
    public static let callSlotSize = CGSize(width: 180, height: 60)
    public static var callSlotBottom: CGFloat { discMargin + discSize + 2 }

    private var right: CGFloat { size.width - trailing }
    private var floor: CGFloat { size.height - bottom }

    public var chrome: CGRect {
        CGRect(x: leading, y: 0, width: Self.chromeSize.width, height: Self.chromeSize.height)
    }
    public var scoreboard: CGRect {
        CGRect(x: right - Self.sideMargin - Self.scoreboardSize.width, y: Self.topMargin,
               width: Self.scoreboardSize.width, height: Self.scoreboardSize.height)
    }
    public var turnStrip: CGRect {
        CGRect(x: scoreboard.minX - Self.turnStripGap - Self.turnStripSize.width, y: Self.topMargin,
               width: Self.turnStripSize.width, height: Self.turnStripSize.height)
    }
    public var aimPad: CGRect {
        CGRect(x: leading + Self.sideMargin, y: floor - Self.padBottom - Self.padSide, width: Self.padSide,
               height: Self.padSide)
    }
    public var aimLabel: CGRect {
        CGRect(x: aimPad.minX, y: aimPad.minY - Self.padLabelGap - Self.padLabelSize.height,
               width: Self.padLabelSize.width, height: Self.padLabelSize.height)
    }
    public var callSlot: CGRect {
        CGRect(x: right - Self.sideMargin - Self.callSlotSize.width,
               y: floor - Self.callSlotBottom - Self.callSlotSize.height, width: Self.callSlotSize.width,
               height: Self.callSlotSize.height)
    }
    public var column: CGRect {
        CGRect(x: leading + Self.sideMargin, y: floor - Self.columnBottom - Self.columnSize.height,
               width: Self.columnSize.width, height: Self.columnSize.height)
    }
    public var swingDisc: CGRect {
        CGRect(x: right - Self.discMargin - Self.discSize, y: floor - Self.discMargin - Self.discSize,
               width: Self.discSize, height: Self.discSize)
    }

    /// Every HUD rectangle of the batting shot, named.
    public var battingHUD: [(rect: CGRect, name: String)] {
        [(chrome, "chrome"), (turnStrip, "turn strip"), (scoreboard, "scoreboard"), (aimPad, "aim pad"),
         (aimLabel, "aim label"), (callSlot, "call slot"), (swingDisc, "Swing disc")]
    }

    // MARK: The pad's mapping

    /// The spoon ring's spot (zone units, +y up) for a touch at (`x`, `y`) points from the top-left of a pad
    /// `side` across: absolute, the pad spanning the ring's whole range, clamped to it.
    public static func aimPoint(x: Double, y: Double, side: Double) -> Vec2 {
        let limit = Baseball.batLimit, s = max(side, 1)
        let px = ((x / s) * 2 - 1) * limit, py = -((y / s) * 2 - 1) * limit
        return Vec2(min(max(px, -limit), limit), min(max(py, -limit), limit))
    }

    /// Where a ring at `aim` is drawn on a pad `side` across (points from its top-left): the inverse of
    /// `aimPoint`, clamped to the pad.
    public static func padPoint(_ aim: Vec2, side: Double) -> (x: Double, y: Double) {
        let limit = Baseball.batLimit
        let u = min(max(aim.x / limit, -1), 1), v = min(max(aim.y / limit, -1), 1)
        return ((u + 1) / 2 * side, (1 - v) / 2 * side)
    }
}

extension SpoonBallLayout {
    // Written out because `CGSize` isn't `Hashable` in Linux Foundation, so the synthesized version doesn't build there.
    public static func == (a: SpoonBallLayout, b: SpoonBallLayout) -> Bool {
        a.size.width == b.size.width && a.size.height == b.size.height && a.leading == b.leading
            && a.trailing == b.trailing && a.bottom == b.bottom
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(size.width)
        hasher.combine(size.height)
        hasher.combine(leading)
        hasher.combine(trailing)
        hasher.combine(bottom)
    }
}
