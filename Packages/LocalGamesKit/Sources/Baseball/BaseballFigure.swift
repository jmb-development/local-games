import Foundation
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// Spoon Ball's players as numbers: a small, chunky toy person (docs/ART_DIRECTION.md section 9, the Spoon Ball
/// exemption from the peg figurine), kept platform-free so its proportions and its pose maths are unit-tested
/// (`BaseballFigureTests`). `SpoonBallFigureLook` builds it in RealityKit from these sizes and poses it from `pose`.
///
/// The figure stands on y = 0 in its own frame and faces +X (its right is +Z, its left -Z), `height` (6) tall to
/// the top of its cap, like the salt shakers and pepper mills it replaces. Every size here is in the figure's own
/// units; the scene draws it at the people's scale (`SpoonBallProportions.figure`, through `Placement.scale`), and
/// the few sizes below that meet the world (how far a fielder stands back from the ball, the catcher's shuffle
/// and its mitt's cuff, the pitcher's step) are world units at that scale. Parts, from the ground up: two rubber
/// shoes pointing forward, legs (thigh and shin) in the team's deep colour, a rounded torso in the team colour
/// (the Basils with a cream band round it, their non-colour cue), arms (a team-colour sleeve and a bare forearm
/// ending in a round hand), a round head with two dot eyes, and a team cap whose deep-coloured brim points the way
/// the figure looks. Fielders wear an oven mitt on the glove hand; the batter holds the wooden spoon in both
/// hands; the catcher's glove hand goes into the catcher's own big oven mitt.
///
/// Everything moves by turning a few joints (`Pose`): the hips (crouch and bob), the chest (lean and twist), the
/// head (turn), and each arm and leg, solved as a two-bone limb reaching for a target (`limb`). Nothing is ever
/// scaled, so a part is the same size in every frame.
public enum SpoonBallFigure {
    // MARK: Proportions (world units)

    /// The top of the cap (in the world, `SpoonBallPieces.pieceHeight`).
    public static let height: Float = 6
    /// The hips (the middle of the pelvis) standing, and how far apart the two hip joints are from the middle.
    public static let hipY: Float = 2.1
    public static let hipHalf: Float = 0.42
    /// Thigh and shin (hip to knee, knee to ankle) and the legs' radius.
    public static let thigh: Float = 0.95
    public static let shin: Float = 0.85
    public static let legRadius: Float = 0.3
    /// The ankle's height standing (the top of the shoe).
    public static var ankleY: Float { hipY - thigh - shin }
    /// A shoe: length (along +X), height and width, and how far its middle is ahead of the ankle.
    public static let shoe = SIMD3<Float>(1.0, 0.36, 0.56)
    public static let shoeAhead: Float = 0.18
    /// The torso, about the hips: from `torsoBottom` to `torsoTop` above them, `torsoDepth` front to back and
    /// `torsoWidth` across.
    public static let torsoBottom: Float = -0.25
    public static let torsoTop: Float = 1.85
    public static let torsoDepth: Float = 1.05
    public static let torsoWidth: Float = 1.55
    /// The cream band round the Basils' torso: its middle above the hips and its height.
    public static let bandMiddle: Float = 0.95
    public static let bandHeight: Float = 0.38
    /// The band's rounded edges: no more than half its height (a rounder box would not fit its own corners).
    public static var bandCorner: Float { bandHeight / 2 }
    /// The shoulder joints above the hips and out to each side.
    public static let shoulderUp: Float = 1.55
    public static let shoulderHalf: Float = 0.95
    /// Upper arm (shoulder to elbow), forearm (elbow to the middle of the hand), the arms' radius and the hand's.
    public static let upperArm: Float = 1.05
    public static let foreArm: Float = 1.15
    public static let armRadius: Float = 0.27
    public static let handRadius: Float = 0.3
    /// How far a shoulder may come along toward a hand's target that is past the arm's length (a shrug or a
    /// reach), so the hands stay on the spoon in the most stretched swings.
    public static let shoulderGive: Float = 0.3
    /// The neck joint above the hips (the head turns about it) and the head: its middle above the neck, its radius.
    public static let neckUp: Float = 1.92
    public static let headUp: Float = 0.93
    public static let headRadius: Float = 0.95
    /// The eyes: their middles from the head's middle (ahead, up, apart: low on the face, half sunk in it, so the
    /// game's 26 to 35 degree cameras see them under the brim) and their radius.
    public static let eye = SIMD3<Float>(0.786, -0.35, 0.36)
    public static let eyeRadius: Float = 0.21
    /// The cap's crown (a squashed ball over the top of the head): its middle above the head's middle and its
    /// half-sizes, so its top is the figure's `height`.
    public static let crownLift: Float = 0.5
    public static let crownHalf = SIMD3<Float>(1.0, 0.55, 1.0)
    /// The brim: its middle from the head's middle (ahead and up: high, at the crown's widest, clear of the
    /// eyes' line of sight up to the cameras), its size (length ahead, thickness, width) and how far it tips down
    /// at the front (radians).
    public static let brimCentre = SIMD2<Float>(1.12, 0.5)
    public static let brimSize = SIMD3<Float>(1.2, 0.14, 1.3)
    public static let brimDip: Float = 0.08
    /// A fielder's oven mitt, in the glove forearm's own frame (the forearm runs down its -Y from the elbow; +X is
    /// the way the palm faces): its middle, its half-sizes (thick, long, wide), the thumb's middle and half-sizes,
    /// and the blue cuff round the wrist.
    public static let mittCentre = SIMD3<Float>(0.12, -1.3, 0)
    public static let mittHalf = SIMD3<Float>(0.34, 0.74, 0.56)
    public static let thumbCentre = SIMD3<Float>(0.1, -1.0, 0.55)
    public static let thumbHalf = SIMD3<Float>(0.24, 0.32, 0.24)
    public static let cuffAt: Float = -0.78
    public static let cuffRadius: Float = 0.42
    public static let cuffHeight: Float = 0.3

    /// The figure's reach round its feet standing (shoes, arms at its sides, the mitt): what `footRadius` means.
    /// Only the cap's brim, up at head height, reaches a little further (still well inside the contact shadow).
    public static let standingRadius: Float = 1.7

    /// A figure's head, cap included, is this tall from the neck (for the crouch sums).
    public static var headTop: Float { headUp + crownLift + crownHalf.y }

    // MARK: Pose

    /// Which hand.
    public enum Side: Sendable, Equatable {
        case left, right
        /// The side's sign along the figure's +Z (its right).
        public var sign: Float { self == .left ? -1 : 1 }
        public var other: Side { self == .left ? .right : .left }
    }

    /// What drives a figure this frame. All points are in the figure's own frame (the "body" entity's: feet at
    /// the origin, facing +X).
    public struct Drive: Sendable, Equatable {
        /// How much the figure is running (0 standing ... 1 a full run) and where in its stride it is (radians).
        public var run: Float = 0
        public var stride: Float = 0
        /// How far the hips sink (world units; the knees bend to match).
        public var crouch: Float = 0
        /// The chest's lean forward (radians) and its twist (radians about +Y; + turns its front toward -Z,
        /// the left).
        public var lean: Float = 0
        public var twist: Float = 0
        /// The head's turn from the chest (radians about +Y).
        public var look: Float = 0
        /// The hand that wears the mitt (fielders) or goes into the catcher's mitt.
        public var gloveSide: Side = .left
        /// Where the glove hand reaches (nil: it hangs, or swings with the run).
        public var glove: SIMD3<Float>?
        /// Where the throwing hand reaches (nil: it hangs, or swings with the run).
        public var hand: SIMD3<Float>?
        /// The batter's two hands on the spoon: the lead (left) and rear (right) hands' targets.
        public var grip: (lead: SIMD3<Float>, rear: SIMD3<Float>)?

        public init() {}

        public static func == (a: Drive, b: Drive) -> Bool {
            a.run == b.run && a.stride == b.stride && a.crouch == b.crouch && a.lean == b.lean && a.twist == b.twist
                && a.look == b.look && a.gloveSide == b.gloveSide && a.glove == b.glove && a.hand == b.hand
                && a.grip?.lead == b.grip?.lead && a.grip?.rear == b.grip?.rear
        }
    }

    /// One joint: where it is and how it is turned (in the figure's frame).
    public struct Joint: Sendable, Equatable {
        public var position: SIMD3<Float>
        public var rotation: Quat
        public init(_ position: SIMD3<Float>, _ rotation: Quat) {
            self.position = position
            self.rotation = rotation
        }
        /// A point given in the joint's own frame, in the figure's.
        public func point(_ local: SIMD3<Float>) -> SIMD3<Float> { position + rotation.act(local) }
    }

    /// A whole pose: every joint the scene turns. Arms and legs hang down their joint's -Y; the chest and the
    /// head stand up their +Y and face their +X. No arrays: built and applied every frame without allocating.
    public struct Pose: Sendable, Equatable {
        public var chest: Joint
        public var head: Joint
        public var upperLeft: Joint, foreLeft: Joint, upperRight: Joint, foreRight: Joint
        public var thighLeft: Joint, shinLeft: Joint, thighRight: Joint, shinRight: Joint
        /// The middles of the two hands (where the limbs got to; short of the target only past the arm's reach).
        public var handLeft: SIMD3<Float>, handRight: SIMD3<Float>
        public var gloveSide: Side

        public var gloveFore: Joint { gloveSide == .left ? foreLeft : foreRight }
        public var gloveHand: SIMD3<Float> { gloveSide == .left ? handLeft : handRight }
        /// The fielder's mitt's middle and the way its palm faces.
        public var mitt: SIMD3<Float> { gloveFore.point(mittCentre) }
        public var mittFacing: SIMD3<Float> { gloveFore.rotation.act([1, 0, 0]) }
        /// The head's middle, the way the face (and the cap's brim) points, and the brim's tip.
        public var headCentre: SIMD3<Float> { head.point([0, headUp, 0]) }
        public var facing: SIMD3<Float> { head.rotation.act([1, 0, 0]) }
        public var brimTip: SIMD3<Float> {
            head.point([0, headUp, 0] + SIMD3(brimCentre.x + brimSize.x / 2 * cos(brimDip),
                                              brimCentre.y - brimSize.x / 2 * sin(brimDip), 0))
        }
        public var capTop: SIMD3<Float> { head.point([0, headUp + crownLift + crownHalf.y, 0]) }
        /// The lowest point of each shoe's sole.
        public var soleLeft: SIMD3<Float> { shinLeft.point([shoeAhead, -shin - shoe.y / 2 - 0.12, 0]) }
        public var soleRight: SIMD3<Float> { shinRight.point([shoeAhead, -shin - shoe.y / 2 - 0.12, 0]) }
    }

    /// The figure standing still, arms at its sides, looking ahead.
    public static var standing: Pose { pose(Drive()) }

    /// Solves `drive` into a pose.
    public static func pose(_ drive: Drive) -> Pose {
        let run = min(max(drive.run, 0), 1)
        // The hips: sunk by the crouch, and a small bob in each stride.
        let bob = run * 0.14 * abs(cos(drive.stride))
        let hips = SIMD3<Float>(0, hipY - min(max(drive.crouch, 0), hipY - ankleY - 0.35) - bob, 0)
        let lean = drive.lean + run * 0.22
        let chestTurn = Quat(angle: drive.twist, axis: [0, 1, 0]) * Quat(angle: -lean, axis: [0, 0, 1])
        let chest = Joint(hips, chestTurn)
        // The head turns from the chest and tips back up against most of the lean, so it keeps looking ahead.
        let head = Joint(chest.point([0, neckUp, 0]),
                         Quat(angle: drive.twist + drive.look, axis: [0, 1, 0]) * Quat(angle: -lean * 0.25, axis: [0, 0, 1]))

        // Legs: each ankle where the stride puts it (a step ahead, lifted on the way forward), the knee bending
        // forward.
        func leg(_ side: Side) -> (Joint, Joint) {
            let phase = drive.stride + (side == .left ? 0 : .pi)
            let hip = hips + SIMD3(0, 0, side.sign * hipHalf)
            let ankle = SIMD3<Float>(run * 0.75 * sin(phase), ankleY + run * 0.42 * max(0, cos(phase)),
                                     side.sign * (hipHalf + 0.04))
            let (knee, reached) = limb(from: hip, to: ankle, upper: thigh, lower: shin, bend: [1, 0, 0])
            let thighJoint = Joint(hip, frame(down: knee - hip, forward: [1, 0, 0]))
            let shinJoint = Joint(knee, frame(down: reached - knee, forward: [1, 0, 0]))
            return (thighJoint, shinJoint)
        }
        let (thighLeft, shinLeft) = leg(.left)
        let (thighRight, shinRight) = leg(.right)

        // Arms: to their targets, or hanging and swinging against the legs.
        let throwSide = drive.gloveSide.other
        func arm(_ side: Side) -> (Joint, Joint, SIMD3<Float>) {
            var shoulder = chest.point([0, shoulderUp, side.sign * shoulderHalf])
            var target: SIMD3<Float>
            if let grip = drive.grip {
                target = side == .left ? grip.lead : grip.rear
            } else if side == drive.gloveSide, let glove = drive.glove {
                target = glove
            } else if side == throwSide, let hand = drive.hand {
                target = hand
            } else {
                // Hanging a little out from the side, swinging against the leg on that side as it runs.
                let phase = drive.stride + (side == .left ? .pi : 0)
                let swing = run * sin(phase)
                target = chest.point([0.15 + 0.95 * swing, shoulderUp - 1.95 + run * 0.55 + 0.25 * abs(swing),
                                      side.sign * (shoulderHalf + 0.25)])
            }
            // Past the arm's length the shoulder itself comes up and along toward the target a little (a shrug,
            // a reach), never more than `shoulderGive`.
            let over = simd_distance(target, shoulder) - armReach
            if over > 0 { shoulder += simd_normalize(target - shoulder) * min(over, shoulderGive) }
            // Elbows bend back and out.
            let bend = chestTurn.act(SIMD3(-1, -0.3, side.sign * 0.7))
            let (elbow, hand) = limb(from: shoulder, to: target, upper: upperArm, lower: foreArm, bend: bend)
            // The forearm's +X (the palm, and the mitt's face) looks the way the arm reaches, toward the front.
            let ahead = chestTurn.act(simd_normalize(SIMD3<Float>(1, 0.5, 0)))
            return (Joint(shoulder, frame(down: elbow - shoulder, forward: ahead)),
                    Joint(elbow, frame(down: hand - elbow, forward: ahead)), hand)
        }
        let (upperLeft, foreLeft, handLeft) = arm(.left)
        let (upperRight, foreRight, handRight) = arm(.right)
        return Pose(chest: chest, head: head, upperLeft: upperLeft, foreLeft: foreLeft, upperRight: upperRight,
                    foreRight: foreRight, thighLeft: thighLeft, shinLeft: shinLeft, thighRight: thighRight,
                    shinRight: shinRight, handLeft: handLeft, handRight: handRight, gloveSide: drive.gloveSide)
    }

    /// A two-bone limb from `root` toward `target`: the middle joint (bent toward `bend`) and the end, which is
    /// the target itself when it is within reach, otherwise as far toward it as the limb goes.
    public static func limb(from root: SIMD3<Float>, to target: SIMD3<Float>, upper a: Float, lower b: Float,
                            bend: SIMD3<Float>) -> (middle: SIMD3<Float>, end: SIMD3<Float>) {
        let d = target - root
        let length = simd_length(d)
        let dir = length > 1e-5 ? d / length : SIMD3<Float>(0, -1, 0)
        let reach = min(max(length, abs(a - b) + 0.02), a + b - 0.002)
        let cosA = min(max((a * a + reach * reach - b * b) / (2 * a * reach), -1), 1)
        var side = bend - dir * simd_dot(bend, dir)
        if simd_length(side) < 1e-4 {
            side = simd_cross(dir, abs(dir.x) < 0.9 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 0, 1))
        }
        side = simd_normalize(side)
        let middle = root + dir * (a * cosA) + side * (a * (1 - cosA * cosA).squareRoot())
        return (middle, root + dir * reach)
    }

    /// A turn whose -Y runs along `down` and whose +X leans toward `forward`.
    public static func frame(down: SIMD3<Float>, forward: SIMD3<Float>) -> Quat {
        let y = simd_length(down) > 1e-6 ? -simd_normalize(down) : SIMD3<Float>(0, 1, 0)
        var x = forward - y * simd_dot(forward, y)
        if simd_length(x) < 1e-4 { x = simd_cross(y, SIMD3<Float>(0, 0, 1)) }
        if simd_length(x) < 1e-4 { x = SIMD3<Float>(1, 0, 0) }
        x = simd_normalize(x)
        let z = simd_cross(x, y)
        return Quat(columns: x, y, z)
    }

    // MARK: Running

    /// Stride: one full cycle (two steps) per this much ground, and never more than `maxCadence` cycles a second.
    public static let strideLength: Float = 3.2
    public static let maxCadence: Float = 3.2

    /// How much a figure moving at `speed` (world units a second) runs: none at a shuffle, full from a jog.
    public static func running(speed: Float) -> Float {
        let u = min(max((speed - 1.2) / 3, 0), 1)
        return u * u * (3 - 2 * u)
    }

    /// The stride after `delta` seconds at `speed`. A figure that stops eases its stride back to a standing
    /// phase.
    public static func advance(stride: Float, speed: Float, delta: Float) -> Float {
        let cadence = min(speed / strideLength, maxCadence)
        let s = stride + 2 * .pi * cadence * max(delta, 0)
        return s.truncatingRemainder(dividingBy: 2 * .pi)
    }

    // MARK: Throwing and catching

    /// The throwing hand through a throw at `progress` (0 ... 1, in the figure's frame): drawn back up behind the
    /// shoulder, whipped through ahead and high, and down across the body in the follow-through.
    public static func throwHand(_ progress: Float, side: Side) -> SIMD3<Float> {
        let s = side.sign
        let back = SIMD3<Float>(-1.3, hipY + shoulderUp + 1.0, s * (shoulderHalf + 0.5))
        let through = SIMD3<Float>(1.7, hipY + shoulderUp + 0.4, s * 0.4)
        let follow = SIMD3<Float>(1.1, hipY + 0.2, -s * 0.5)
        let rest = SIMD3<Float>(0.15, hipY + shoulderUp - 1.95, s * (shoulderHalf + 0.25))
        let p = min(max(progress, 0), 1)
        func ease(_ u: Float) -> Float { let c = min(max(u, 0), 1); return c * c * (3 - 2 * c) }
        if p < 0.2 { return rest + (back - rest) * ease(p / 0.2) }
        if p < 0.45 { return back + (through - back) * ease((p - 0.2) / 0.25) }
        if p < 0.7 { return through + (follow - through) * ease((p - 0.45) / 0.25) }
        return follow + (rest - follow) * ease((p - 0.7) / 0.3)
    }

    /// The chest's twist through a throw: turned away as the arm draws back, through and past as it comes over.
    public static func throwTwist(_ progress: Float, side: Side) -> Float {
        let p = min(max(progress, 0), 1)
        let turn = p < 0.25 ? -0.55 * sin(p / 0.25 * .pi / 2) : -0.55 + 1.0 * min((p - 0.25) / 0.3, 1)
        let settle = p < 0.7 ? 1 : 1 - (p - 0.7) / 0.3
        // + twists the front toward the left (-Z), which brings the right shoulder forward: drawing back the right
        // arm turns the front to the right (the right shoulder back), and the throw turns it round to the left.
        return side.sign * turn * settle
    }

    /// Seconds a throw takes from the release on (the follow-through and settling back).
    public static let throwSeconds: Float = 0.5
    /// Where in a throw the ball leaves the hand.
    public static let throwRelease: Float = 0.42

    /// How far a fielder reaches with the mitt: the glove hand's reach from its shoulder.
    public static var armReach: Float { upperArm + foreArm }

    /// The glove hand's target for a ball at `ball` (the figure's frame): straight at it within reach, the mitt
    /// held out toward it beyond (the arm points at the ball), and the ready spot (in front of the chest, mitt up)
    /// when `weight` is 0.
    public static func gloveTarget(ball: SIMD3<Float>, weight: Float, side: Side) -> SIMD3<Float> {
        let ready = SIMD3<Float>(1.05, hipY + shoulderUp - 0.35, side.sign * 0.55)
        let w = min(max(weight, 0), 1)
        return ready + (ball - ready) * (w * w * (3 - 2 * w))
    }

    // MARK: The batter

    /// Where along the spoon the batter's hands are (from the spoon's pivot; toward the knob is negative). The
    /// batter bats right-handed (on the third-base side), so the lead hand, the left, is the bottom one, just
    /// behind the pivot toward the knob, and the rear hand, the right, is above it toward the bowl: both on the
    /// handle, ahead of the knob. World units along the spoon, sized with it (`SpoonBallProportions`).
    public static var leadGrip: Float { SpoonBallProportions.person(-0.19) }
    public static var rearGrip: Float { SpoonBallProportions.person(0.27) }

    /// The batter's body frame (the figure's "body": its feet at `pose.feet`, turned `batterTurn` and leaned by
    /// the swing's lean): a point in the world, in that frame.
    public static func batterLocal(_ world: SIMD3<Float>, pose: SpoonBallSwing.Pose) -> SIMD3<Float> {
        batterBody(pose).conjugate.act(world - pose.feet) / SpoonBallProportions.figure
    }

    /// The batter's body turn in the world: `batterTurn` about +Y, then the lean about `SpoonBallSwing.leanAxis`.
    public static func batterBody(_ pose: SpoonBallSwing.Pose) -> Quat {
        Quat(angle: SpoonBallFraming.batterTurn, axis: [0, 1, 0]) * Quat(angle: -pose.lean, axis: SpoonBallSwing.leanAxis)
    }

    /// The batter's drive for a swing pose: both hands on the spoon's handle; the hips sink for a low ring and
    /// the chest leans over it; the chest twists back as the spoon is cocked and round through the swing (with
    /// the spoon's own turn), so the swing reads in the body, not only in the spoon; the head turns to the
    /// pitcher.
    public static func batting(_ pose: SpoonBallSwing.Pose) -> Drive {
        var drive = Drive()
        let lead = batterLocal(pose.point(along: leadGrip), pose: pose)
        let rear = batterLocal(pose.point(along: rearGrip), pose: pose)
        let mid = (lead + rear) / 2
        drive.grip = (lead, rear)
        // Front of the chest toward the hands, plus a share of the spoon's own turn.
        let toward = atan2(-mid.z, max(mid.x, 0.2))
        drive.twist = min(max(0.75 * toward + 0.3 * pose.yaw, -1.0), 1.25)
        drive.look = min(max(1.1 - drive.twist, -0.3), 1.3)
        drive.gloveSide = .left
        // Bend just enough to reach: the crouch for the hands' height, then more crouch and lean until both
        // hands are on the handle (a low ring far across the plate is a deep reach, bent over at the waist).
        let base = battingCrouch(handsUp: mid.y)
        // k from 0 to 1 bends down and over; from 0 to -1, for hands up high, straightens up and leans back.
        let reachUp = mid.y > hipY + shoulderUp
        func bent(_ k: Float) -> Drive {
            var d = drive
            let k = reachUp ? -k : k
            d.crouch = base + (maxBattingCrouch - base) * max(k, 0)
            d.lean = 0.06 + 0.3 * min(base / 0.8, 1) + (k > 0 ? maxBattingBend : 0.35) * k
            let k2 = abs(k)
            // Reaching, the chest comes round to face the hands whatever the spoon is doing.
            d.twist = drive.twist + (min(max(toward, -1.0), 1.25) - drive.twist) * min(max(k2 * 2 - 1, 0), 1)
            d.look = min(max(1.1 - d.twist, -0.3), 1.3)
            return d
        }
        var best = bent(0), bestGap = gripGap(best)
        var step = 1
        while bestGap >= gripAim, step <= bendSteps {
            let d = bent(Float(step) / Float(bendSteps)), gap = gripGap(d)
            if gap < bestGap {
                best = d
                bestGap = gap
            }
            step += 1
        }
        // Still short (the right hand, the upper one, out to a high far ring): the chest turns on round toward
        // the plate, bringing the right shoulder in after it.
        let bent = best
        step = 1
        while bestGap >= gripAim, step <= twistSteps {
            var d = bent
            d.twist = bent.twist + maxReachTwist * Float(step) / Float(twistSteps)
            d.look = min(max(1.1 - d.twist, -0.3), 1.3)
            let gap = gripGap(d)
            if gap < bestGap {
                best = d
                bestGap = gap
            }
            step += 1
        }
        return best
    }
    /// How far, and how finely, the chest turns on to reach the spoon when bending is not enough.
    static let twistSteps = 12
    public static let maxReachTwist: Float = 0.8

    /// How finely, and how far, the batter bends to reach the hands' spot.
    static let bendSteps = 12
    public static let maxBattingCrouch: Float = 1.25
    public static let maxBattingBend: Float = 0.75
    /// How far a hand may be from its spot on the handle (inside the hand's own radius, so it still grips), and
    /// how near the batter bends and turns to bring it (well inside that, so no swing grips by a hair).
    public static let gripTolerance: Float = 0.06
    static let gripAim: Float = 0.035

    /// How far the batter's hands are from their spots on the handle in `drive`.
    public static func gripGap(_ drive: Drive) -> Float {
        guard let grip = drive.grip else { return 0 }
        let p = pose(drive)
        return max(simd_distance(p.handLeft, grip.lead), simd_distance(p.handRight, grip.rear))
    }

    /// How far the batter's hips sink for hands `handsUp` above the feet: none at the belt and above, down to a
    /// deep crouch for the lowest ring.
    public static func battingCrouch(handsUp: Float) -> Float {
        let u = min(max((2.6 - handsUp) / 1.7, 0), 1)
        return 0.8 * u * u * (3 - 2 * u)
    }

    /// How far toward the plate from the batter's feet the hands are at height `h` above the feet
    /// (`SpoonBallSwing` puts them there): out at arm's length, furthest down low (bent over a low ring), closest
    /// at the belt, a little further out at the chest.
    public static func handsAhead(at h: Float) -> Float {
        let belt = hipY + 0.9
        if h <= belt {
            let u = min(max((belt - h) / 1.6, 0), 1)
            return 1.35 + 0.55 * u * u * (3 - 2 * u)
        }
        let u = min(max((h - belt) / 1.6, 0), 1)
        return 1.35 + 0.15 * u * u * (3 - 2 * u)
    }

    // MARK: The catcher

    /// The catcher's crouch: hips sunk this far and the chest leant forward; and the whole figure drawn at
    /// `catcherScale`, so the crouch is `SpoonBallFraming.catcherHeight` tall (under the strike zone in the
    /// batting shot). Only the catcher is smaller: a full-size person cannot crouch that low.
    public static let catcherSink: Float = 1.4
    public static let catcherLean: Float = 0.6
    public static var catcherScale: Float { SpoonBallProportions.person(catcherShrink) }
    /// The catcher's crouch drawn smaller than the other people by this much.
    static let catcherShrink: Float = height * SpoonBallFraming.catcherCrouch / crouchedHeight
    /// The catcher's size when it is `away` from its spot behind the plate (field units): `catcherScale` there,
    /// growing smoothly to full size (the people's scale) by `catcherGrows` away, so a catcher out fielding a ball
    /// is as big as every other fielder (only the crouch behind the plate needs it smaller).
    public static func catcherScale(away: Float) -> Float {
        catcherScale + (SpoonBallProportions.figure - catcherScale) * catcherGrown(away: away)
    }
    /// How far grown the catcher is `away` from its spot (0 crouched at home, 1 a full-size fielder).
    static func catcherGrown(away: Float) -> Float {
        let u = min(max((away - catcherHome) / catcherGrows, 0), 1)
        return u * u * (3 - 2 * u)
    }
    /// Where a catcher `away` from its spot is drawn, for the rules' spot `field` (world, on the board): with the
    /// people smaller (`SpoonBallProportions`) the crouch is drawn nearer the plate (`SpoonBallFraming
    /// .catcherSpot`) than the rules' home, so leaving it the catcher eases from there onto the rules' spot as it
    /// grows, instead of jumping. Exactly `field` at today's size.
    public static func catcherDrawn(_ field: SIMD3<Float>, away: Float) -> SIMD3<Float> {
        let home = SpoonBallFraming.world(Baseball.fielderHomes[1], height: SpoonBallFraming.boardTop)
        let shift = (SpoonBallFraming.catcherSpot - home) * (1 - catcherGrown(away: away))
        return field + SIMD3(shift.x, 0, shift.z)
    }
    /// Where the popped-up catcher holds the ball on a steal before it throws (world): up out of the crouch at its
    /// spot behind the plate (`SpoonBallFraming.catcherSpot`, at the crouch's size, `catcherScale`), facing the
    /// pitcher, the glove ready in front of the chest (`gloveTarget`), between the hands so it is in reach of
    /// either. The steal's throw is drawn from here (`Baseball.stealHand`), so at every size of the people the
    /// ball is in the catcher's hands before the throw and its `BallWatch` sees it held, then thrown.
    public static var catcherThrowSpot: SIMD3<Float> {
        let ready = gloveTarget(ball: .zero, weight: 0, side: .left)
        return Placement(feet: SpoonBallFraming.catcherSpot, yaw: catcherYaw, scale: catcherScale)
            .world(SIMD3(ready.x, ready.y, 0))
    }

    /// How near its spot the catcher still counts as at home (the scene poses it crouched there), and how much
    /// further away it is at full size.
    public static let catcherHome: Float = 0.5
    public static let catcherGrows: Float = 2.5

    /// How tall the catcher's crouch is at full size (the top of the cap).
    public static var crouchedHeight: Float {
        var d = Drive()
        d.crouch = catcherSink
        d.lean = catcherLean
        return pose(d).capTop.y
    }

    /// The catcher's turn about +Y: facing the pitcher (the world's -Z).
    public static let catcherYaw: Float = .pi / 2
    /// Where the catcher's glove hand goes into the big oven mitt (`SpoonBallLook.ovenMitt`, upright, its face
    /// to the pitcher): the cuff, below the mitt's middle and a little toward the catcher.
    public static var catcherCuff: SIMD3<Float> { SpoonBallProportions.person(SIMD3<Float>(0, -0.95, 0.15)) }
    /// How far the catcher shuffles across behind the mitt (world x; the mitt sits off the right hand), and lunges
    /// forward at most, to keep it in reach.
    public static var catcherAcross: (left: Float, right: Float) {
        (SpoonBallProportions.person(-0.3), SpoonBallProportions.person(1.5))
    }
    public static var catcherLunge: Float { SpoonBallProportions.person(0.8) }
    public static let catcherMaxLean: Float = 1.0

    /// A world point in the catcher's own (scaled) frame, its feet at `feet`.
    public static func catcherLocal(_ world: SIMD3<Float>, feet: SIMD3<Float>) -> SIMD3<Float> {
        Quat(angle: -catcherYaw, axis: [0, 1, 0]).act(world - feet) / catcherScale
    }

    /// The catcher behind the plate for the big mitt at `mitt` (its middle, in the world): where its feet go
    /// (a shuffle across behind the mitt and, only as far as it must, a lunge forward from `spot`) and its drive
    /// (crouched, the right hand in the mitt's cuff, the chest leaning in as far as that needs, looking out at the
    /// pitcher). The glove hand is the right one: the mitt rests on the first-base side.
    public static func catcher(mitt: SIMD3<Float>, spot: SIMD3<Float>) -> (feet: SIMD3<Float>, drive: Drive) {
        let cuff = mitt + catcherCuff
        let across = min(max(cuff.x - spot.x, catcherAcross.left), catcherAcross.right)
        var best: (SIMD3<Float>, Drive)?
        var bestGap = Float.greatestFiniteMagnitude
        for i in 0...4 {
            let lunge = catcherLunge * Float(i) / 4
            let feet = SIMD3<Float>(cuff.x - across, spot.y, spot.z - lunge)
            for j in 0...4 {
                var d = Drive()
                d.crouch = catcherSink
                d.lean = catcherLean + (catcherMaxLean - catcherLean) * Float(j) / 4
                d.gloveSide = .right
                d.glove = catcherLocal(cuff, feet: feet)
                let p = pose(d)
                let gap = simd_distance(p.handRight, d.glove!)
                if gap < bestGap {
                    best = (feet, d)
                    bestGap = gap
                }
                if gap < catcherTolerance { return (feet, d) }
            }
        }
        return best!
    }

    /// How far the catcher's hand may be from the cuff (inside the cuff, so it is in the mitt).
    public static let catcherTolerance: Float = 0.12

    // MARK: Watching the ball (throws and catches, from where the ball is drawn)

    /// Whether a figure has the ball and when it let it go, from the ball's distance to its hands each frame: the
    /// throw animation needs no message from the host, so it plays the same on every phone and under lag.
    public struct BallWatch: Sendable, Equatable {
        /// Seconds the ball has been in hand, and seconds since it left (nil: no throw under way).
        public var held: Float = 0
        public var since: Float?

        public init() {}

        /// Held within `holdDistance` for at least `holdSeconds`, then gone past `releaseDistance`: a throw.
        public static var holdDistance: Float { SpoonBallProportions.person(1.8) }
        public static let holdSeconds: Float = 0.12
        public static var releaseDistance: Float { SpoonBallProportions.person(2.4) }

        /// Updates with the ball `distance` from the figure's hands (nil: no ball) after `delta` seconds, and
        /// returns how far through a throw the figure is (nil: none).
        public mutating func update(distance: Float?, delta: Float) -> Float? {
            if let s = since {
                let next = s + max(delta, 0)
                since = next < throwSeconds ? next : nil
            }
            if let distance, distance < Self.holdDistance {
                held += max(delta, 0)
            } else {
                if held >= Self.holdSeconds, let distance, distance > Self.releaseDistance { since = 0 }
                if distance == nil || distance! > Self.releaseDistance { held = 0 }
            }
            return since.map { 0.12 + 0.88 * $0 / throwSeconds }
        }
    }

    /// How hard a fielder reaches for a ball `distance` away (0 ... 1): from `reachFrom` in to `reachFull`.
    public static func reachWeight(distance: Float) -> Float {
        let u = min(max((reachFrom - distance) / (reachFrom - reachFull), 0), 1)
        return u * u * (3 - 2 * u)
    }
    public static var reachFrom: Float { SpoonBallProportions.person(8) }
    public static var reachFull: Float {
        // With the zone fitted the tomato is drawn smaller, so one on the table lies lower: in full reach still.
        // Eased in with the fit by how much lower the fully fitted tomato lies (its radius against today's goes as
        // the fitted zone's half against the designed one's), so the extra reach is linear in the fit.
        let today = SpoonBallProportions.person(3)
        let shrink = 1 - SpoonBallFraming.fittedZone.half / SpoonBallFraming.designedZone.half
        let lower = SpoonBallProportions.person(1.3 * 0.85) * shrink
        return today + max(lower, 0) * SpoonBallProportions.fit
    }

    // MARK: In the scene (where the scene puts a figure, and what it drives it with)

    /// Where a figure stands on the table and how it is turned: its feet, its turn about +Y (0 faces the world's
    /// +X), the forward tip of its body (a dive, the pitcher's rock), a lift of the body (a trot's hop) and its
    /// scale (the catcher is drawn smaller). Turns world points into the body's frame, where poses live, and back.
    /// The scene sets the same numbers on the figure's entity (`yaw`, `scale`) and its "body" (`tip`, `lift`).
    public struct Placement: Sendable, Equatable {
        public var feet: SIMD3<Float>
        public var yaw: Float
        public var tip: Float
        public var lift: Float
        public var scale: Float

        public init(feet: SIMD3<Float>, yaw: Float, tip: Float = 0, lift: Float = 0, scale: Float = 1) {
            self.feet = feet
            self.yaw = yaw
            self.tip = tip
            self.lift = lift
            self.scale = scale
        }

        var turn: Quat { Quat(angle: yaw, axis: [0, 1, 0]) }
        var tipTurn: Quat { Quat(angle: -tip, axis: [0, 0, 1]) }

        /// A world point in the body's frame.
        public func local(_ world: SIMD3<Float>) -> SIMD3<Float> {
            tipTurn.conjugate.act(turn.conjugate.act(world - feet) / scale - SIMD3(0, lift, 0))
        }

        /// A point in the body's frame in the world.
        public func world(_ local: SIMD3<Float>) -> SIMD3<Float> {
            feet + turn.act((tipTurn.act(local) + SIMD3(0, lift, 0)) * scale)
        }

        /// The way the figure faces, flat on the table.
        public var forward: SIMD3<Float> { turn.act([1, 0, 0]) }
    }

    /// The turn (about +Y) that faces the world direction `d` (flat), or nil when `d` is too short to say.
    public static func yaw(facing d: SIMD3<Float>) -> Float? {
        guard d.x * d.x + d.z * d.z > 0.01 else { return nil }
        return atan2(-d.z, d.x)
    }

    /// An angle wrapped into -pi ... pi.
    public static func wrapped(_ a: Float) -> Float {
        var r = a.truncatingRemainder(dividingBy: 2 * .pi)
        if r > .pi { r -= 2 * .pi } else if r < -.pi { r += 2 * .pi }
        return r
    }

    /// A turn eased the short way round toward `target` after `delta` seconds (about nine tenths of the way in a
    /// fifth of a second), so a figure never snaps round.
    public static func turn(_ yaw: Float, toward target: Float, delta: Float) -> Float {
        wrapped(yaw + wrapped(target - yaw) * min(1, max(delta, 0) * turnRate))
    }
    public static let turnRate: Float = 12

    /// How far the head turns from the body to look at something (beyond, the body has to turn).
    public static let maxLook: Float = 1.2

    /// The head's turn from a body turned `yaw` to look toward `target` (a turn about +Y).
    public static func look(from yaw: Float, toward target: Float) -> Float {
        min(max(wrapped(target - yaw), -maxLook), maxLook)
    }

    /// How far in front of a fielder the ball is when it has it: the scene draws a ball at the glove at the
    /// fielder's own spot, so the figure stands this far back from it (`steppedBack`), the ball in the mitt.
    public static var fieldAhead: Float { SpoonBallProportions.person(1.25) }
    /// How near the ball (flat) a fielder starts to step back from it.
    public static var stepBackFrom: Float { SpoonBallProportions.person(2.5) }

    /// Where a fielder whose spot is `feet`, facing `yaw`, stands for the ball at `ball`: the same spot until the
    /// ball comes within `stepBackFrom`, then eased back so the ball ends up `fieldAhead` in front of it, in reach
    /// of the mitt. Only the feet's x and z change.
    public static func steppedBack(feet: SIMD3<Float>, ball: SIMD3<Float>, yaw: Float) -> SIMD3<Float> {
        let d = SIMD2<Float>(ball.x - feet.x, ball.z - feet.z)
        let distance = (d * d).sum().squareRoot()
        guard distance < stepBackFrom else { return feet }
        let forward = SIMD2<Float>(cos(yaw), -sin(yaw))
        let ahead = (d * forward).sum()
        let w = min((stepBackFrom - distance) / SpoonBallProportions.person(1), 1)
        let back = w * min(0, ahead - fieldAhead)
        return feet + SIMD3(forward.x * back, 0, forward.y * back)
    }

    /// A fielder's drive: running from its speed (`run`, `stride`), the head turned `look`, and for the ball at
    /// `ball` (the body's frame) the mitt held ready in front of the chest, or reached out toward it by `weight`
    /// (`reachWeight`), down into a crouch for a low one; or, through a throw at `throwing` (`BallWatch`), the
    /// other arm coming through and the chest turning with it. No ball: arms at its sides, or swinging as it runs.
    public static func fielding(ball: SIMD3<Float>?, weight: Float, side: Side, throwing: Float?, run: Float,
                                stride: Float, look: Float) -> Drive {
        var d = Drive()
        d.run = run
        d.stride = stride
        d.look = look
        d.gloveSide = side
        if let throwing {
            d.hand = throwHand(throwing, side: side.other)
            d.twist = throwTwist(throwing, side: side.other)
            d.look = min(max(look - d.twist, -maxLook), maxLook)
            d.glove = gloveTarget(ball: .zero, weight: 0, side: side)
            return d
        }
        // Running flat out after a ball still far away, the arms pump instead.
        guard let ball, weight > 0 || run < 0.5 else { return d }
        let glove = gloveTarget(ball: ball, weight: weight, side: side)
        d.glove = glove
        // Down for a low ball: the hips sink and the chest leans over it.
        let low = min(max((hipY + 0.9 - glove.y) / 1.6, 0), 1) * min(max(weight, 0), 1)
        d.crouch = 1.1 * low
        d.lean = 0.45 * low
        return d
    }

    /// A fielder laid out for a ball (`down` of the way over; the scene tips the whole figure forward by its
    /// placement's `tip` and lifts it `layoutLift` of `down` off the table, so it reads as a dive, not a topple):
    /// not running, the glove arm stretched out past the head the way the body lies, toward the ball (`ball`, in
    /// the body's frame) if there is one, the head along the arm.
    public static func layingOut(ball: SIMD3<Float>?, down: Float, side: Side) -> Drive {
        var d = Drive()
        d.gloveSide = side
        let shoulder = SIMD3<Float>(0, hipY + shoulderUp, side.sign * shoulderHalf)
        // Out past the head along the body, a little ahead of it.
        var aim = simd_normalize(SIMD3<Float>(0.35, 1, 0))
        if let ball, simd_length(ball - shoulder) > 0.01 {
            aim = simd_normalize(aim + simd_normalize(ball - shoulder))
        }
        let w = min(max(down, 0), 1)
        let stretched = shoulder + aim * armReach * 1.1
        let ready = gloveTarget(ball: .zero, weight: 0, side: side)
        d.glove = ready + (stretched - ready) * w
        return d
    }

    /// How far a laid-out fielder is lifted off the table at full length (figure units).
    public static let layoutLift: Float = 0.4
    /// How far a piece that laid out leans over at full length (radians from upright).
    public static let layoutTilt: Float = 1.2

    /// The lay-out's tip (`Baseball.layoutPose`): forward about the feet by `down` of `layoutTilt`, never so far
    /// that any of the figure reaches the outfield wall's inner face: diving from `p` (field units) `toward`, at
    /// the placement's `scale`, its glove arm stretched whichever way (`layingOut`), the mitt's far edge, the
    /// cap and its brim all stay `wallAir` inside the wall. The scene puts this in the placement's tip.
    public static func layoutTip(down: Float, toward: Vec2, at p: Vec2, side: Side, scale: Float) -> Float {
        let wanted = layoutTilt * min(max(down, 0), 1)
        guard toward.length > 1e-9 else { return wanted }
        let pose = pose(layingOut(ball: nil, down: down, side: side))
        let steps = 24
        for i in 0...steps {
            let tip = wanted * Float(steps - i) / Float(steps)
            if layoutFits(pose, tip: tip, at: p, toward: toward, scale: scale) { return tip }
        }
        return 0
    }
    /// The air a laid-out figure keeps from the wall (world units), on top of the reach measured to its limit (the
    /// shrug and the mitt's far corner): a real margin, so nothing ever touches the wall.
    public static let wallAir: Float = 0.1

    /// Whether laid-out `pose`, tipped `tip` forward at `p` diving `toward` at `scale`, stays `wallAir` inside the
    /// wall: its glove arm's whole reach round the shoulder (whichever way it aims for a ball, the mitt's far edge
    /// included), both hands, and the head, the cap and its brim.
    static func layoutFits(_ pose: Pose, tip: Float, at p: Vec2, toward: Vec2, scale: Float) -> Bool {
        let c = cos(tip), s = sin(tip)
        let dir = toward / toward.length
        // The figure's +X is `toward` on the field, its +Z (its right) a quarter turn clockwise of it.
        let ahead = SIMD2<Float>(Float(dir.x), Float(dir.y)), right = SIMD2<Float>(Float(dir.y), -Float(dir.x))
        let feet = SIMD2<Float>(Float(p.x), Float(p.y))
        let limit = Float(Baseball.fenceDistance) - wallAir
        func inside(_ q: SIMD3<Float>, _ radius: Float) -> Bool {
            let flat = feet + (ahead * (q.x * c + q.y * s) + right * q.z) * scale
            return simd_length(flat) + radius * scale <= limit
        }
        // Measured generously: from the unshrugged shoulder, so the shrug's `shoulderGive` goes on the reach, and
        // out to the mitt's far corner, not just its widest half.
        let shoulder = pose.gloveSide == .left ? pose.upperLeft.position : pose.upperRight.position
        let arm = shoulderGive + upperArm + simd_length(mittCentre) + simd_length(mittHalf)
        return inside(shoulder, arm) && inside(pose.capTop, crownHalf.x) && inside(pose.brimTip, 0)
            && inside(pose.headCentre, headRadius) && inside(pose.handLeft, 0.3) && inside(pose.handRight, 0.3)
    }

    // MARK: The pitcher

    /// The pitcher stands this far to the side of the cookie's middle (toward the world's +X, the first-base
    /// side, where the tomato is held: `SpoonBallFraming.handSpot`), so its throwing hand has the ball through the
    /// whole wind-up and out to the release without stretching.
    public static var pitcherStep: Float { SpoonBallProportions.person(1.7) }
    /// Facing home (the world's +Z); the mitt on the right hand, so the throwing hand (the left) is on the +X side.
    public static let pitcherYaw: Float = -.pi / 2
    public static let pitcherGlove: Side = .right

    /// The pitcher's rock through the wind-up at `time` on the pitch clock (the body's forward tip): back as the
    /// arm draws back, forward through the release, and settling.
    public static func pitcherRock(time: Double) -> Float {
        let u = time / Baseball.windup
        guard u > 0 else { return 0 }
        if u < 1 {
            return u < 0.7 ? -0.35 * Float(sin(u / 0.7 * .pi / 2)) : -0.35 + 0.8 * Float((u - 0.7) / 0.3)
        }
        return Float(max(0, 0.45 - (u - 1) * 1.2))
    }

    /// The pitcher at `time` on the pitch clock (0 or less: waiting with the ball), the tomato at `ball` (the
    /// body's frame) while it is drawn in the hand: the throwing hand holds it through the wind-up (the ball's own
    /// path draws it back and whips it to the release), then follows it a moment and carries on through and down
    /// across the body; the chest turns away and back through with it. The mitt stays ready in front.
    public static func pitching(ball: SIMD3<Float>?, time: Double) -> Drive {
        var d = Drive()
        d.gloveSide = pitcherGlove
        let side = pitcherGlove.other
        d.glove = gloveTarget(ball: .zero, weight: 0, side: pitcherGlove)
        let windup = Float(Baseball.windup), t = Float(time), cockAt = Float(SpoonBallPitchPath.cockAt)
        let progress: Float
        if t < windup {
            let u = max(t, 0) / windup
            progress = u < cockAt ? 0.2 * u / cockAt : 0.2 + (throwRelease - 0.2) * (u - cockAt) / (1 - cockAt)
            d.hand = ball ?? throwHand(progress, side: side)
        } else {
            let age = t - windup
            progress = min(throwRelease + (1 - throwRelease) * age / throwSeconds, 1)
            var hand = throwHand(progress, side: side)
            if let ball, age < letGoSeconds {
                let u = age / letGoSeconds
                hand = ball + (hand - ball) * (u * u * (3 - 2 * u))
            }
            d.hand = hand
        }
        d.twist = throwTwist(progress, side: side)
        // The eyes stay on home plate as the chest turns.
        d.look = min(max(-d.twist, -maxLook), maxLook)
        return d
    }
    /// How long the pitcher's hand follows the tomato after letting go.
    public static let letGoSeconds: Float = 0.1
}

/// A rotation as a unit quaternion (x, y, z, w), so the pose maths runs on Linux too; the scene turns it into a
/// `simd_quatf(ix:iy:iz:r:)`.
public struct Quat: Sendable, Equatable {
    public var x: Float, y: Float, z: Float, w: Float

    public init(x: Float, y: Float, z: Float, w: Float) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    public static let identity = Quat(x: 0, y: 0, z: 0, w: 1)

    /// `angle` radians about the unit `axis`.
    public init(angle: Float, axis: SIMD3<Float>) {
        let a = simd_normalize(axis), s = sin(angle / 2)
        self.init(x: a.x * s, y: a.y * s, z: a.z * s, w: cos(angle / 2))
    }

    /// The rotation whose columns are `c0`, `c1`, `c2` (orthonormal, right-handed).
    public init(columns c0: SIMD3<Float>, _ c1: SIMD3<Float>, _ c2: SIMD3<Float>) {
        let trace = c0.x + c1.y + c2.z
        if trace > 0 {
            let s = (trace + 1).squareRoot() * 2
            self.init(x: (c1.z - c2.y) / s, y: (c2.x - c0.z) / s, z: (c0.y - c1.x) / s, w: s / 4)
        } else if c0.x > c1.y && c0.x > c2.z {
            let s = (1 + c0.x - c1.y - c2.z).squareRoot() * 2
            self.init(x: s / 4, y: (c1.x + c0.y) / s, z: (c2.x + c0.z) / s, w: (c1.z - c2.y) / s)
        } else if c1.y > c2.z {
            let s = (1 + c1.y - c0.x - c2.z).squareRoot() * 2
            self.init(x: (c1.x + c0.y) / s, y: s / 4, z: (c2.y + c1.z) / s, w: (c2.x - c0.z) / s)
        } else {
            let s = (1 + c2.z - c0.x - c1.y).squareRoot() * 2
            self.init(x: (c2.x + c0.z) / s, y: (c2.y + c1.z) / s, z: s / 4, w: (c0.y - c1.x) / s)
        }
        let n = (x * x + y * y + z * z + w * w).squareRoot()
        x /= n
        y /= n
        z /= n
        w /= n
    }

    public var conjugate: Quat { Quat(x: -x, y: -y, z: -z, w: w) }

    public static func * (a: Quat, b: Quat) -> Quat {
        Quat(x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
             y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
             z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
             w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z)
    }

    /// `v` turned by this rotation.
    public func act(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let u = SIMD3(x, y, z)
        let t = 2 * simd_cross(u, v)
        return v + w * t + simd_cross(u, t)
    }
}
