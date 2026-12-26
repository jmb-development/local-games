import Foundation
#if canImport(simd)
import simd
#endif

/// The kitchen games' miniature toy person as numbers (docs/ART_DIRECTION.md section 9): a small, chunky figure, kept
/// platform-free so its proportions and its pose maths are unit-tested on Linux (`ToyFigureTests`).
/// `ToyFigureLook` (AppUI) builds it in RealityKit from these sizes and `ToyFigureRig` poses it from `pose`. Spoon
/// Ball was its first user (`SpoonBallFigure` is this type, with Spoon Ball's own poses added in Baseball).
///
/// The people on screen are now the tiny people (`TinyPerson`): this is the body their poses are worked out for. A game
/// fills in a `Drive` in these proportions, and `TinyPerson.pose(game:)` does the same at the tiny person's size.
///
/// The figure stands on y = 0 in its own frame and faces +X (its right is +Z, its left -Z), `height` (6) tall to
/// the top of its cap. Every size here is in the figure's own units; a game draws it at its own people-to-table
/// scale (`Placement.scale`, `ToyFigureLook.figure(palette:outfit:scale:)`). Parts, from the ground up: two rubber
/// shoes pointing forward, legs (thigh and shin) in the team's deep colour, a rounded torso in the team colour
/// (optionally with a cream band round it, a team's non-colour cue), arms (a team-colour sleeve and a bare forearm
/// ending in a round hand), a round head with two dot eyes, and (optionally) a team cap whose deep-coloured brim
/// points the way the figure looks. Optionally an oven mitt on one hand (`Outfit`).
///
/// Everything moves by turning a few joints (`Pose`): the hips (crouch and bob), the chest (lean and twist), the
/// head (turn), and each arm and leg, solved as a two-bone limb reaching for a target (`limb`). Nothing is ever
/// scaled, so a part is the same size in every frame.
public enum ToyFigure {
    // MARK: Proportions (the figure's own units)

    /// The top of the cap.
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
    /// The rounding of the shoe's edges, and how far its middle hangs below the ankle (the foot's joint).
    public static let shoeCorner: Float = 0.15
    public static let shoeDrop: Float = 0.12
    /// The torso, about the hips: from `torsoBottom` to `torsoTop` above them, `torsoDepth` front to back and
    /// `torsoWidth` across.
    public static let torsoBottom: Float = -0.25
    public static let torsoTop: Float = 1.85
    public static let torsoDepth: Float = 1.05
    public static let torsoWidth: Float = 1.55
    /// The rounding of the torso's edges (`ToyFigureMesh`'s chest).
    public static let torsoCorner: Float = 0.42
    /// A torso as rounded boxes in the chest's frame: each one's middle, half-sizes and the rounding of its edges.
    public typealias Torso = [(centre: SIMD3<Float>, half: SIMD3<Float>, corner: Float)]
    /// The plain figure's torso (`Person.torso` for a person's).
    public static var torso: Torso {
        [([0, (torsoTop + torsoBottom) / 2, 0], [torsoDepth / 2, (torsoTop - torsoBottom) / 2, torsoWidth / 2],
          torsoCorner)]
    }

    /// How far `local` (a point in the chest's frame) is outside `torso` (negative inside its nearest part).
    public static func outside(_ local: SIMD3<Float>, torso: Torso) -> Float {
        var nearest = Float.infinity
        for part in torso {
            let q = local - part.centre
            let inner = part.half - part.corner
            let d = SIMD3<Float>(abs(q.x), abs(q.y), abs(q.z)) - inner
            let o = SIMD3<Float>(max(d.x, 0), max(d.y, 0), max(d.z, 0))
            let out = (o.x * o.x + o.y * o.y + o.z * o.z).squareRoot() + min(max(d.x, max(d.y, d.z)), 0) - part.corner
            nearest = min(nearest, out)
        }
        return nearest
    }
    /// The cream band round the torso (`Outfit.band`): its middle above the hips and its height.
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
    /// reach), so two hands stay on something held (Spoon Ball's spoon) in the most stretched reaches.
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
    /// The oven mitt (`Outfit.mitt`), in its forearm's own frame (the forearm runs down its -Y from the elbow; +X is
    /// the way the palm faces): its middle, its half-sizes (thick, long, wide), the thumb lobe's middle and
    /// half-sizes, and the cuff round the wrist. About the size of the hand it covers, a touch bigger (1.04 long and
    /// 0.84 wide against the 0.6 hand; it was a 1.5 by 1.1 block, the owner's "clunky"), and joined on: the cuff
    /// wraps the forearm snugly (just over its 0.3 radius) from halfway down it, and the palm starts inside the
    /// cuff, so there is no step or gap between arm, cuff and mitt.
    public static let mittCentre = SIMD3<Float>(0.06, -1.36, 0)
    public static let mittHalf = SIMD3<Float>(0.28, 0.52, 0.42)
    public static let thumbCentre = SIMD3<Float>(0.13, -1.13, 0.36)
    public static let thumbHalf = SIMD3<Float>(0.13, 0.22, 0.13)
    public static let cuffAt: Float = -0.74
    public static let cuffRadius: Float = 0.34
    public static let cuffHeight: Float = 0.56
    /// The raised lip round the palm's face, so it reads as cupped toward the ball: its middle (just proud of the
    /// palm's face), its radii along and across the palm, and its tube.
    public static let mittLipCentre = SIMD3<Float>(0.26, -1.38, 0)
    public static let mittLipHalf = SIMD2<Float>(0.38, 0.3)
    public static let mittLipTube: Float = 0.07

    /// The figure's reach round its feet standing (shoes, arms at its sides, the mitt): what a game's foot radius
    /// means.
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
        /// The hand that wears the mitt (`Outfit.mitt`; the glove hand, `gloveHand`); the other is the free hand.
        public var gloveSide: Side = .left
        /// Where the glove (mitt) hand reaches (nil: it hangs, or swings with the run).
        public var glove: SIMD3<Float>?
        /// Where the other, free hand reaches (nil: it hangs, or swings with the run).
        public var hand: SIMD3<Float>?
        /// Both hands on one held thing (Spoon Ball's batter on the spoon): the lead (left) and rear (right) hands'
        /// targets, taking over from `glove` and `hand`.
        public var grip: (lead: SIMD3<Float>, rear: SIMD3<Float>)?
        /// How far the legs reach through a stride (1: the run as drawn; a sprint reaches further, and lifts the
        /// back foot higher).
        public var strideReach: Float = 1
        /// Where the ankles go (in the figure's frame), taking over from the run: a slide's legs out in front, a
        /// fielder's split on the bag. Nil: the run.
        public var ankles: (left: SIMD3<Float>, right: SIMD3<Float>)?
        /// Which way each elbow bends (in the figure's frame; the side of the line from shoulder to hand it goes
        /// out on), taking over from the plain bend back and out: a pose that holds the hands across the body
        /// (Spoon Ball's batter) picks elbows that keep the arms outside the torso. Nil: back and out, as always.
        public var elbows: (left: SIMD3<Float>, right: SIMD3<Float>)?
        /// The whole pose seen in a mirror across the figure's middle (`Pose.mirrored`): left and right swapped, so a
        /// pose worked out for one hand is drawn for the other (a left-handed batter). False: as worked out.
        public var mirrored = false
        /// How much the glove hand's and the free hand's targets are real things to touch (1: the ball, a wheel) rather
        /// than a way to hold the arm (0). A figure with other proportions than the toy's (`TinyPerson.pose(game:)`)
        /// puts its hand right on the one, and only makes the same gesture for the other. `grip` is always touched.
        public var touch = SIMD2<Float>(0, 0)

        public init() {}

        public static func == (a: Drive, b: Drive) -> Bool {
            a.run == b.run && a.stride == b.stride && a.crouch == b.crouch && a.lean == b.lean && a.twist == b.twist
                && a.look == b.look && a.gloveSide == b.gloveSide && a.glove == b.glove && a.hand == b.hand
                && a.grip?.lead == b.grip?.lead && a.grip?.rear == b.grip?.rear && a.strideReach == b.strideReach
                && a.ankles?.left == b.ankles?.left && a.ankles?.right == b.ankles?.right
                && a.elbows?.left == b.elbows?.left && a.elbows?.right == b.elbows?.right && a.mirrored == b.mirrored
                && a.touch == b.touch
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
        /// The feet: at each ankle (the shin's end), the shoe hanging from it (`shoeAhead` ahead, its middle
        /// `shoeDrop` below). Square to the shin, unless turned at the ankle to keep the shoe out of the table.
        public var footLeft: Joint, footRight: Joint
        /// The middles of the two hands (where the limbs got to; short of the target only past the arm's reach).
        public var handLeft: SIMD3<Float>, handRight: SIMD3<Float>
        public var gloveSide: Side

        public var gloveFore: Joint { gloveSide == .left ? foreLeft : foreRight }
        public var gloveHand: SIMD3<Float> { gloveSide == .left ? handLeft : handRight }
        /// The mitt's middle and the way its palm faces.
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
        public var soleLeft: SIMD3<Float> { footLeft.point([shoeAhead, -shoeDrop - shoe.y / 2, 0]) }
        public var soleRight: SIMD3<Float> { footRight.point([shoeAhead, -shoeDrop - shoe.y / 2, 0]) }

        /// This pose seen in a mirror across the figure's middle (the plane z = 0 of its frame): each joint of one
        /// side put where the mirror shows the other side's, turned as the mirror shows it. Still only turns (a
        /// mirrored turn is a turn), so the meshes are never flipped: the limbs, round about their own length, look
        /// the same, and the head keeps its own face and hair, turned to the mirrored way.
        public var mirrored: Pose {
            Pose(chest: Self.mirror(chest), head: Self.mirror(head),
                 upperLeft: Self.mirror(upperRight), foreLeft: Self.mirror(foreRight),
                 upperRight: Self.mirror(upperLeft), foreRight: Self.mirror(foreLeft),
                 thighLeft: Self.mirror(thighRight), shinLeft: Self.mirror(shinRight),
                 thighRight: Self.mirror(thighLeft), shinRight: Self.mirror(shinLeft),
                 footLeft: Self.mirror(footRight), footRight: Self.mirror(footLeft),
                 handLeft: Self.mirror(handRight), handRight: Self.mirror(handLeft), gloveSide: gloveSide.other)
        }
        /// A point, and a joint, in the mirror across z = 0.
        public static func mirror(_ p: SIMD3<Float>) -> SIMD3<Float> { SIMD3(p.x, p.y, -p.z) }
        public static func mirror(_ j: Joint) -> Joint {
            Joint(mirror(j.position), Quat(x: -j.rotation.x, y: -j.rotation.y, z: j.rotation.z, w: j.rotation.w))
        }
    }

    /// The figure standing still, arms at its sides, looking ahead.
    public static var standing: Pose { pose(Drive()) }

    /// Where `drive` puts the chest: at the hips, sunk by the crouch and a small bob in each stride, leaned and twisted.
    static func chest(_ drive: Drive) -> Joint {
        let run = min(max(drive.run, 0), 1)
        let bob = run * 0.14 * abs(cos(drive.stride))
        let hips = SIMD3<Float>(0, hipY - min(max(drive.crouch, 0), hipY - ankleY - 0.35) - bob, 0)
        let lean = drive.lean + run * 0.22
        return Joint(hips, Quat(angle: drive.twist, axis: [0, 1, 0]) * Quat(angle: -lean, axis: [0, 0, 1]))
    }

    /// Solves `drive` into a pose.
    public static func pose(_ drive: Drive) -> Pose {
        let run = min(max(drive.run, 0), 1)
        let chest = chest(drive), hips = chest.position, chestTurn = chest.rotation
        let lean = drive.lean + run * 0.22
        // The head turns from the chest and tips back up against most of the lean, so it keeps looking ahead.
        let head = Joint(chest.point([0, neckUp, 0]),
                         Quat(angle: drive.twist + drive.look, axis: [0, 1, 0]) * Quat(angle: -lean * 0.25, axis: [0, 0, 1]))

        // Legs: each ankle where the stride puts it (a step ahead, lifted on the way forward), the knee bending
        // forward.
        func leg(_ side: Side) -> (Joint, Joint, Joint) {
            let phase = drive.stride + (side == .left ? 0 : .pi)
            let hip = hips + SIMD3(0, 0, side.sign * hipHalf)
            let reach = drive.strideReach
            var ankle = SIMD3<Float>(run * 0.75 * reach * sin(phase),
                                     ankleY + run * 0.42 * reach * max(0, cos(phase)),
                                     side.sign * (hipHalf + 0.04))
            if let ankles = drive.ankles { ankle = side == .left ? ankles.left : ankles.right }
            let (knee, reached) = limb(from: hip, to: ankle, upper: thigh, lower: shin, bend: [1, 0, 0])
            let thighJoint = Joint(hip, frame(down: knee - hip, forward: [1, 0, 0]))
            let shinJoint = Joint(knee, frame(down: reached - knee, forward: [1, 0, 0]))
            // The foot turns at the ankle only as far as keeps the shoe out of the table (`footOnTable`): the run's
            // foot behind rolls flat or onto its toe instead of digging it in. Set ankles (a slide, a squat) keep
            // the shoe square to the shin, as they were worked out.
            let foot = drive.ankles == nil ? footOnTable(shin: shinJoint) : footFollowing(shin: shinJoint)
            return (thighJoint, shinJoint, foot)
        }
        let (thighLeft, shinLeft, footLeft) = leg(.left)
        let (thighRight, shinRight, footRight) = leg(.right)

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
            // Elbows bend back and out (or where the drive says).
            let bend = drive.elbows.map { side == .left ? $0.left : $0.right }
                ?? chestTurn.act(SIMD3(-1, -0.3, side.sign * 0.7))
            let (elbow, hand) = limb(from: shoulder, to: target, upper: upperArm, lower: foreArm, bend: bend)
            // The forearm's +X (the palm, and the mitt's face) looks the way the arm reaches, toward the front.
            let ahead = chestTurn.act(simd_normalize(SIMD3<Float>(1, 0.5, 0)))
            return (Joint(shoulder, frame(down: elbow - shoulder, forward: ahead)),
                    Joint(elbow, frame(down: hand - elbow, forward: ahead)), hand)
        }
        let (upperLeft, foreLeft, handLeft) = arm(.left)
        let (upperRight, foreRight, handRight) = arm(.right)
        let pose = Pose(chest: chest, head: head, upperLeft: upperLeft, foreLeft: foreLeft, upperRight: upperRight,
                    foreRight: foreRight, thighLeft: thighLeft, shinLeft: shinLeft, thighRight: thighRight,
                    shinRight: shinRight, footLeft: footLeft, footRight: footRight, handLeft: handLeft,
                    handRight: handRight, gloveSide: drive.gloveSide)
        return drive.mirrored ? pose.mirrored : pose
    }

    /// The foot square to `shin`, at its end: the shoe as it always hung.
    public static func footFollowing(shin: Joint) -> Joint { Joint(shin.point([0, -Self.shin, 0]), shin.rotation) }

    /// The lowest point of the shoe on `foot` (figure y): the lowest corner of its box (the mesh rounds those
    /// corners off, so the shoe itself is a little higher).
    public static func shoeBottom(_ foot: Joint) -> Float {
        let y = -shoeDrop - shoe.y / 2, x = shoe.x / 2
        return min(foot.point([shoeAhead + x, y, 0]).y, foot.point([shoeAhead - x, y, 0]).y)
    }

    /// The foot at the end of `shin` turned at the ankle (about the figure's sideways axis) by the least that
    /// keeps the shoe's toe and heel on or over the table (y = 0 in the figure's frame): with the shoe square to a
    /// sloping shin, the run's foot behind dug its toe in (a sprint's 0.3 under) and a bent knee over a planted
    /// foot did too. Pitched no more than the ankle's height lets each end go down; never turned the other way.
    /// Continuous in the shin, so a foot never snaps. Not for a body tipped over its feet (the table is not y = 0
    /// there): a dive or a slide sets its own.
    public static func footOnTable(shin: Joint) -> Joint {
        var foot = footFollowing(shin: shin)
        let forward = foot.rotation.act([1, 0, 0])
        let pitch = atan2(-forward.y, max(simd_length(SIMD2(forward.x, forward.z)), 1e-5))   // + toe down
        // How far each end of the shoe may tip down with the ankle at its height: its bottom corner `ahead` along
        // the shoe and `drop` below the ankle.
        func most(ahead: Float) -> Float {
            let drop = shoeDrop + shoe.y / 2
            let r = (ahead * ahead + drop * drop).squareRoot(), room = foot.position.y / r
            return room >= 1 ? .pi / 2 : asin(max(room, -1)) - atan2(drop, ahead)
        }
        let toe = most(ahead: shoeAhead + shoe.x / 2)
        let heel = most(ahead: shoe.x / 2 - shoeAhead)
        let allowed = min(max(pitch, -heel), toe)
        guard abs(allowed - pitch) > 1e-6 else { return foot }
        // Turned about the sideways axis through the ankle: + lifts the toe.
        let side = simd_normalize(simd_cross(SIMD3<Float>(forward.x, 0, forward.z), [0, 1, 0]))
        foot.rotation = Quat(angle: allowed - pitch, axis: -side) * foot.rotation
        return foot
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

    /// How far a hand reaches from its shoulder (before the shoulder gives).
    public static var armReach: Float { upperArm + foreArm }

    // MARK: In the scene (where the scene puts a figure, and what it drives it with)

    /// Where a figure stands on the table and how it is turned: its feet, its turn about +Y (0 faces the world's
    /// +X), the forward tip of its body (a dive, a rock), a lift of the body (a trot's hop) and its scale (the
    /// game's people-to-table scale, or less for a figure drawn smaller). Turns world points into the body's frame,
    /// where poses live, and back. The scene sets the same numbers on the figure's entity (`yaw`, `scale`) and its
    /// "body" (`tip`, `lift`; `ToyFigureState.place`).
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

        public var turn: Quat { Quat(angle: yaw, axis: [0, 1, 0]) }
        public var tipTurn: Quat { Quat(angle: -tip, axis: [0, 0, 1]) }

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

    /// The same turn, never faster than `most` radians a second: a big turn (a runner turning round) is a pivot
    /// over a few frames rather than a third of the way round in the first one.
    public static func turn(_ yaw: Float, toward target: Float, delta: Float, most: Float) -> Float {
        let eased = turn(yaw, toward: target, delta: delta)
        let cap = most * max(delta, 0)
        let change = wrapped(eased - yaw)
        return abs(change) > cap ? wrapped(yaw + (change < 0 ? -cap : cap)) : eased
    }

    /// How far the head turns from the body to look at something (beyond, the body has to turn).
    public static let maxLook: Float = 1.2

    /// The head's turn from a body turned `yaw` to look toward `target` (a turn about +Y).
    public static func look(from yaw: Float, toward target: Float) -> Float {
        min(max(wrapped(target - yaw), -maxLook), maxLook)
    }
}
