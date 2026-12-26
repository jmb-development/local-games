import Foundation
#if canImport(simd)
import simd
#endif

extension TinyPerson {
    public typealias Joint = ToyFigure.Joint

    /// Where every bone is and how it is turned, in the figure's frame. No arrays, so posing a figure allocates nothing.
    public struct Pose: Sendable, Equatable {
        public var hips: Joint, chest: Joint, head: Joint
        public var upperLeft: Joint, foreLeft: Joint, upperRight: Joint, foreRight: Joint
        public var thighLeft: Joint, shinLeft: Joint, thighRight: Joint, shinRight: Joint
        public var footLeft: Joint, footRight: Joint
        /// The middles of the two hands.
        public var handLeft: SIMD3<Float>, handRight: SIMD3<Float>
        /// How much longer than itself each arm is drawn (1: not at all), reaching for something just past its length.
        public var stretchLeft: Float = 1, stretchRight: Float = 1

        /// How much longer `bone` is drawn, along itself.
        public func stretch(_ bone: Bone) -> Float {
            switch bone {
            case .upperLeft, .foreLeft: return stretchLeft
            case .upperRight, .foreRight: return stretchRight
            default: return 1
            }
        }

        public subscript(_ bone: Bone) -> Joint {
            switch bone {
            case .hips: return hips
            case .chest: return chest
            case .head: return head
            case .upperLeft: return upperLeft
            case .foreLeft: return foreLeft
            case .upperRight: return upperRight
            case .foreRight: return foreRight
            case .thighLeft: return thighLeft
            case .shinLeft: return shinLeft
            case .thighRight: return thighRight
            case .shinRight: return shinRight
            case .footLeft: return footLeft
            case .footRight: return footRight
            }
        }
    }

    /// The pose the meshes are built in: standing square, the arms held out from the sides so the sleeves are clear of
    /// the shirt.
    public static let rest: Pose = {
        let out = TinyField.radians(42)
        let hips = Joint([0, hipY, 0], .identity)
        func arm(_ s: Float) -> (Joint, Joint, SIMD3<Float>) {
            let down = SIMD3<Float>(0, -cos(out), s * sin(out))
            let turn = ToyFigure.frame(down: down, forward: [1, 0, 0])
            let shoulder = SIMD3<Float>(0, hipY + shoulderUp, s * shoulderHalf)
            let elbow = shoulder + down * upperArm
            return (Joint(shoulder, turn), Joint(elbow, turn), elbow + down * foreArm)
        }
        func leg(_ s: Float) -> (Joint, Joint, Joint) {
            let hip = SIMD3<Float>(0, hipY - 0.02, s * hipHalf), ankle = SIMD3<Float>(0, ankleY, s * (hipHalf + 0.04))
            let turn = ToyFigure.frame(down: ankle - hip, forward: [1, 0, 0])
            return (Joint(hip, turn), Joint(hip + turn.act([0, -thigh, 0]), turn), Joint(ankle, .identity))
        }
        let l = arm(-1), r = arm(1), ll = leg(-1), lr = leg(1)
        return Pose(hips: hips, chest: hips, head: Joint([0, hipY + neckUp, 0], .identity), upperLeft: l.0, foreLeft: l.1,
                    upperRight: r.0, foreRight: r.1, thighLeft: ll.0, shinLeft: ll.1, thighRight: lr.0, shinRight: lr.1,
                    footLeft: ll.2, footRight: lr.2, handLeft: l.2, handRight: r.2)
    }()

    /// The figure standing at ease: arms a little out and bent, feet apart and turned out.
    public static var standing: Pose { pose(ToyFigure.Drive()) }

    /// Solves `drive` (the same as the toy person's, its targets in this figure's frame and reach) into a pose.
    public static func pose(_ drive: ToyFigure.Drive) -> Pose { solve(drive) }

    /// Where `drive` puts the chest: at the hips, sunk by the crouch and a small bob in each stride, leaned and twisted.
    static func chest(_ drive: ToyFigure.Drive) -> Joint {
        let run = min(max(drive.run, 0), 1)
        let bob = run * 0.12 * abs(cos(drive.stride))
        let at = SIMD3<Float>(0, hipY - min(max(drive.crouch, 0), hipY - ankleY - 0.3) - bob, 0)
        // Running, the shoulders turn against the legs.
        let twist = drive.twist - run * 0.2 * sin(drive.stride)
        return Joint(at, Quat(angle: twist, axis: [0, 1, 0]) * Quat(angle: -drive.lean - run * 0.2, axis: [0, 0, 1]))
    }

    /// `pose`, the hips moved by `shift` over the feet (the feet stepping `step` of the way after them), and an arm that
    /// still falls short of its target drawn up to `stretch` times its length.
    static func solve(_ drive: ToyFigure.Drive, shift: SIMD3<Float> = .zero, step: SIMD3<Float> = .zero,
                      stretch: Float = 1) -> Pose {
        let run = min(max(drive.run, 0), 1), lean = drive.lean + run * 0.2
        var chest = chest(drive)
        chest.position += shift
        let turn = chest.rotation
        let hips = Joint(chest.position, Quat(angle: drive.twist * 0.5 + run * 0.1 * sin(drive.stride), axis: [0, 1, 0])
            * Quat(angle: -lean * 0.45, axis: [0, 0, 1]))
        let head = Joint(chest.point([0, neckUp, 0]), Quat(angle: drive.twist + drive.look, axis: [0, 1, 0])
            * Quat(angle: -lean * 0.25, axis: [0, 0, 1]))

        // Standing, the feet come round with the hips most of the way.
        let stance = drive.ankles == nil ? drive.twist * 0.35 * (1 - run) : 0
        func leg(_ side: ToyFigure.Side) -> (Joint, Joint, Joint) {
            let phase = drive.stride + (side == .left ? 0 : .pi)
            let hip = hips.point([0, -0.02, side.sign * hipHalf])
            let still = 1 - run
            var ankle = SIMD3<Float>(run * 0.62 * drive.strideReach * sin(phase) + still * 0.02,
                                     ankleY + run * 0.40 * drive.strideReach * max(0, cos(phase)),
                                     side.sign * (hipHalf + 0.04 + still * 0.07))
            if stance != 0 { ankle = Quat(angle: stance, axis: [0, 1, 0]).act(ankle) }
            if let set = drive.ankles { ankle = side == .left ? set.left : set.right }
            ankle += step
            let (knee, end) = ToyFigure.limb(from: hip, to: ankle, upper: thigh, lower: shin,
                                             bend: hips.rotation.act([1, 0, side.sign * 0.15]))
            let thighJoint = Joint(hip, ToyFigure.frame(down: knee - hip, forward: [1, 0, 0]))
            let shinJoint = Joint(knee, ToyFigure.frame(down: end - knee, forward: [1, 0, 0]))
            return (thighJoint, shinJoint, foot(at: end, shin: shinJoint, toe: side.sign * still * 0.16 - stance))
        }
        func arm(_ side: ToyFigure.Side) -> (Joint, Joint, SIMD3<Float>, Float) {
            var shoulder = chest.point([0, shoulderUp, side.sign * shoulderHalf])
            var target: SIMD3<Float>
            if let grip = drive.grip {
                target = side == .left ? grip.lead : grip.rear
            } else if side == drive.gloveSide, let glove = drive.glove {
                target = glove
            } else if side != drive.gloveSide, let hand = drive.hand {
                target = hand
            } else {
                // Hanging a little out and bent, or pumping against the leg on that side as it runs.
                let swing = run * sin(drive.stride + (side == .left ? .pi : 0))
                target = chest.point([0.24 + 0.62 * swing, shoulderUp - 1.24 + run * 0.62 + 0.18 * abs(swing),
                                      side.sign * (shoulderHalf + 0.36 - run * 0.14)])
            }
            let reach = upperArm + foreArm, over = simd_distance(target, shoulder) - reach
            if over > 0 { shoulder += simd_normalize(target - shoulder) * min(over, 0.22) }
            let long = min(max(simd_distance(target, shoulder) / (reach - 0.002), 1), stretch)
            let bend = drive.elbows.map { side == .left ? $0.left : $0.right } ?? turn.act(SIMD3(-1, -0.3, side.sign * 0.7))
            let (elbow, hand) = ToyFigure.limb(from: shoulder, to: target, upper: upperArm * long, lower: foreArm * long,
                                               bend: bend)
            let ahead = turn.act(simd_normalize(SIMD3<Float>(1, 0.5, 0)))
            return (Joint(shoulder, ToyFigure.frame(down: elbow - shoulder, forward: ahead)),
                    Joint(elbow, ToyFigure.frame(down: hand - elbow, forward: ahead)), hand, long)
        }
        let ll = leg(.left), lr = leg(.right), al = arm(.left), ar = arm(.right)
        let pose = Pose(hips: hips, chest: chest, head: head, upperLeft: al.0, foreLeft: al.1, upperRight: ar.0,
                        foreRight: ar.1, thighLeft: ll.0, shinLeft: ll.1, thighRight: lr.0, shinRight: lr.1,
                        footLeft: ll.2, footRight: lr.2, handLeft: al.2, handRight: ar.2,
                        stretchLeft: al.3, stretchRight: ar.3)
        return drive.mirrored ? pose.mirrored : pose
    }

    /// The foot at the end of `shin`: flat on the table when it is down there, following the shin as it lifts.
    static func foot(at ankle: SIMD3<Float>, shin: Joint, toe: Float) -> Joint {
        let ahead = shin.rotation.act([1, 0, 0])
        let pitch = atan2(ahead.y, max(simd_length(SIMD2(ahead.x, ahead.z)), 1e-4))
        let up = TinyField.ease(0, 0.35, ankle.y - ankleY)
        // The toes may point down only as far as the ankle's height lets them.
        let most = asin(min(max((ankle.y - 0.05) / 0.85, 0), 1)) - asin(min((ankleY - 0.05) / 0.85, 1))
        return Joint(ankle, Quat(angle: -toe, axis: [0, 1, 0]) * Quat(angle: max(pitch * up, -max(most, 0)), axis: [0, 0, 1]))
    }
}

extension TinyPerson.Pose {
    /// Whether every bone is within a hair of where `other` has it: under half a point on a phone, even for the biggest person
    /// a game draws.
    public func looksLike(_ other: TinyPerson.Pose) -> Bool {
        // Half the angle between two turns, squared (a turn and its negative are the same turn).
        func apart(_ a: Quat, _ b: Quat) -> Float {
            let p = SIMD4(a.x, a.y, a.z, a.w), q = SIMD4(b.x, b.y, b.z, b.w)
            return min(simd_length_squared(p - q), simd_length_squared(p + q))
        }
        for bone in TinyPerson.Bone.allCases {
            let a = self[bone], b = other[bone]
            guard simd_length_squared(a.position - b.position) < 0.004 * 0.004,
                  apart(a.rotation, b.rotation) < 0.002 * 0.002,
                  abs(stretch(bone) - other.stretch(bone)) < 0.004 else { return false }
        }
        return true
    }

    /// This pose seen in a mirror across the figure's middle (`ToyFigure.Pose.mirrored`).
    public var mirrored: TinyPerson.Pose {
        let m = { (j: ToyFigure.Joint) in ToyFigure.Pose.mirror(j) }
        return TinyPerson.Pose(hips: m(hips), chest: m(chest), head: m(head), upperLeft: m(upperRight), foreLeft: m(foreRight),
                               upperRight: m(upperLeft), foreRight: m(foreLeft), thighLeft: m(thighRight),
                               shinLeft: m(shinRight), thighRight: m(thighLeft), shinRight: m(shinLeft),
                               footLeft: m(footRight), footRight: m(footLeft),
                               handLeft: ToyFigure.Pose.mirror(handRight), handRight: ToyFigure.Pose.mirror(handLeft),
                               stretchLeft: stretchRight, stretchRight: stretchLeft)
    }
}
