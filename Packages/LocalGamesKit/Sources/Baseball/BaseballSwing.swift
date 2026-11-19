import Foundation
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// The batter's wooden spoon and how it moves, kept platform-free so the pose is unit-tested
/// (`BaseballSwingTests`); `SpoonBallScene` builds the spoon from these sizes and poses it from `pose`.
///
/// The spoon is one rigid piece of light wood (docs/ART_DIRECTION.md section 9): a round handle with a knob at its
/// end and an oval bowl, `length` long from the knob to the tip, held at the hands (its pivot, local x = 0) and
/// lying along local +x. It is built once at that size and only ever turned and moved: nothing scales it, so it
/// is the same length in every frame of every swing, wherever the ring is aimed.
///
/// (The handle used to be stretched every frame so the bowl sat on the aim ring: from 1 unit long for a
/// ring beside the batter to over 11 for the far corner, and a spoon that shot out mid-swing when someone else's
/// aim arrived with their swing.)
///
/// How the rigid spoon still lines up with the ring: the swing's arc moves to the ring instead. The hands ride
/// up and down the batter's side with the ring's height, so at the moment of contact the spoon lies level across
/// the plate at the height of the ring, pointing through its middle; and for a ring on the far side of the zone
/// the batter takes a short step toward the plate (`maxStep`), so the bowl reaches it. Loading the swing cocks
/// the spoon up and back over the shoulder; the release brings it round through that line and on into the
/// follow-through. All rotations: yaw about +y, then tilt about +z, the same order the scene applies.
public enum SpoonBallSwing {
    typealias F = SpoonBallFraming

    // MARK: The spoon (world units along the spoon, from the hands)

    /// The handle's knob, behind the hands.
    public static let butt: Float = -0.45
    /// The handle's radius and the knob's.
    public static let handleRadius: Float = 0.2
    public static let knobRadius: Float = 0.24
    /// The hands' grip, a slightly fatter ball at the pivot.
    public static let gripRadius: Float = 0.27
    /// The middle of the bowl, and the bowl's half-length, half-width (facing the batting camera) and half-depth.
    public static let bowlCentre: Float = 7.0
    public static let bowlHalf = SIMD3<Float>(1.3, 0.9, 0.3)
    /// Where the handle ends, a little inside the bowl so the two read as one piece.
    public static var handleEnd: Float { bowlCentre - bowlHalf.x + 0.35 }
    /// The bowl's far end.
    public static var tip: Float { bowlCentre + bowlHalf.x }
    /// The whole spoon, knob to tip: 9.0, one and a half times a piece's height (a real wooden spoon is about
    /// three times a salt shaker's, so this is a small one).
    public static var length: Float { tip - butt + knobRadius }

    // MARK: Timing (drawing only: the rules time the swing from the tap)

    /// Seconds a swing takes, and where in it the spoon is when the thumb lets go (just before level).
    public static let seconds = 0.26
    public static let atTap = 0.36
    /// Where in the swing the spoon is level across the plate (the moment of contact).
    public static let contact: Float = 0.42

    // MARK: The pose

    /// The spoon cocked over the shoulder, fully loaded: yaw (back toward the catcher) and tilt (up).
    public static let cockedYaw: Float = -.pi / 2 - 0.65
    public static let cockedTilt: Float = 1.2
    /// The hands' height range in the world: never into the plate's rim below, never over the piece's cap above.
    public static let handsLow: Float = 1.9
    public static let handsHigh: Float = 6.0
    /// The lowest the bowl's middle goes at the line (its bottom edge then clears the plate's rim).
    public static var bowlFloor: Float { F.plateRimTop + 0.08 + bowlHalf.y }
    /// The batter's step toward the plate for a ring on the far side, at most: as far as keeps the piece's foot
    /// (fully shuffled) `footClear` short of the cookie cutter's edge. 1.02 for a salt shaker, 1.64 for the
    /// slimmer pepper mill (whose hands sit closer in at its waist).
    public static func maxStep(_ kind: SpoonBallPieces.Kind) -> Float {
        -F.zoneOuter - footClear - (F.batterSpot.x + 0.2 + SpoonBallPieces.footRadius(kind))
    }
    public static let footClear: Float = 1.05
    /// The highest the spoon's tip rises in the follow-through (world units).
    public static let followCeiling: Float = 12
    /// How far out from the piece's side the hands are (beyond its body at that height).
    public static let handsOut: Float = 0.2

    /// Where everything is in one frame.
    public struct Pose: Equatable, Sendable {
        /// The batter's feet (the piece's origin).
        public var feet: SIMD3<Float>
        /// The piece's lean toward the plate (radians; negative leans back away from it).
        public var lean: Float
        /// The hands: the spoon's pivot.
        public var hands: SIMD3<Float>
        /// The spoon's turn about +y (0: pointing across the plate, toward first base) and its tilt up about +z.
        public var yaw: Float
        public var tilt: Float

        /// The unit vector along the spoon (yaw about +y applied after tilt about +z).
        public var direction: SIMD3<Float> {
            SIMD3(cos(tilt) * cos(yaw), sin(tilt), -cos(tilt) * sin(yaw))
        }

        /// A point `x` along the spoon from the hands, in the world.
        public func point(along x: Float) -> SIMD3<Float> { hands + direction * x }

        public var bowl: SIMD3<Float> { point(along: SpoonBallSwing.bowlCentre) }
        public var tipPoint: SIMD3<Float> { point(along: SpoonBallSwing.tip) }
        public var buttPoint: SIMD3<Float> { point(along: SpoonBallSwing.butt - SpoonBallSwing.knobRadius) }
    }

    /// The piece's radius at height `h` above its feet (the body, or the cap above it).
    static func sideRadius(_ kind: SpoonBallPieces.Kind, at h: Float) -> Float {
        if let r = SpoonBallPieces.bodyRadius(kind, at: h) { return r }
        // Above the body: the cap (the salt's steel collar, the mill's wooden cap).
        return (kind == .saltShaker ? 11.2 : 10.9) * SpoonBallPieces.scale(kind)
    }

    /// The step toward the plate for a ring at `aim` (world units along +x, 0 ... `maxStep(kind)`).
    public static func step(aim: Vec2, kind: SpoonBallPieces.Kind) -> Float {
        let line = contactLine(aim: aim, kind: kind, step: 0)
        let reach = line.hands.x + bowlCentre * cos(line.tilt)
        return min(max(F.aimWorld(aim).x - reach, 0), maxStep(kind))
    }

    /// The hands and the spoon's tilt at the moment of contact for a ring at `aim`, with the batter stepped
    /// `step` toward the plate (and the piece upright).
    static func contactLine(aim: Vec2, kind: SpoonBallPieces.Kind, step: Float) -> (hands: SIMD3<Float>, tilt: Float) {
        let ring = F.aimWorld(aim)
        let feet = F.batterSpot + SIMD3(F.batterShuffle(aim: aim) + step, 0, 0)
        let y = min(max(ring.y, handsLow), handsHigh)
        let hands = SIMD3<Float>(feet.x + sideRadius(kind, at: y - feet.y) + handsOut, y, F.spoonHandsZ)
        // Through the ring's middle (only so steep for a ring above or below the hands' range right beside them,
        // so it doesn't swing wildly with a small drag there), but never with the bowl down in the plate.
        let toward = atan2(ring.y - hands.y, max(ring.x - hands.x, 3))
        let floor = asin(min(max((bowlFloor - hands.y) / bowlCentre, -1), 1))
        return (hands, max(toward, floor))
    }

    /// The batter and the spoon for a ring at `aim`: `load` (0 ... 1) cocks the spoon back before the swing (the
    /// count-in as the pitch comes, or my own hold); `progress` is how far through the swing (nil before it; past
    /// 1 it holds the follow-through).
    public static func pose(aim: Vec2, kind: SpoonBallPieces.Kind, load: Float, progress: Double?) -> Pose {
        let stepped = step(aim: aim, kind: kind)
        let line = contactLine(aim: aim, kind: kind, step: stepped)
        let l = min(max(load, 0), 1)
        let eased = l * l * (3 - 2 * l)
        var cock = eased
        var yaw = cockedYaw * eased
        var follow: Float = 0
        var lean: Float = -0.16 * eased
        if let progress {
            let p = Float(min(max(progress, 0), 1))
            cock = max(0, 1 - p / contact)
            yaw = p <= contact ? cockedYaw * cock : (p - contact) / (1 - contact) * 2.2
            follow = p < 0.45 ? 0 : 0.7 * (p - 0.45) / 0.55
            lean = 0.12 * sin(p * .pi)
        }
        // The follow-through rises, but its tip never higher than `followCeiling` (under the HUD's top row).
        let lifted = line.tilt * (1 - cock) + cockedTilt * cock
        let room = asin(min(max((followCeiling - line.hands.y) / tip, -1), 1))
        let tilt = min(lifted + follow, max(lifted, min(room, 1.5)))
        // The hands go with the piece as it leans (it leans along its own facing, turned `batterTurn`).
        let feet = F.batterSpot + SIMD3(F.batterShuffle(aim: aim) + stepped, 0, 0)
        let up = line.hands.y - feet.y
        let along = SIMD3<Float>(cos(F.batterTurn), 0, -sin(F.batterTurn))
        var hands = line.hands + along * (up * sin(lean))
        hands.y -= up * (1 - cos(lean))
        return Pose(feet: feet, lean: lean, hands: hands, yaw: yaw, tilt: tilt)
    }
}
