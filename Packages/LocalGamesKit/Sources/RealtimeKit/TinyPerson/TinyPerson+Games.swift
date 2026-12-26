import Foundation
#if canImport(simd)
import simd
#endif

/// How a tiny person plays a pose worked out for the toy person. Every game says what its people do with a
/// `ToyFigure.Drive`, in the toy's proportions: longer arms and legs, a smaller head. A tiny person makes the same
/// gestures at its own size, and puts its hands right on what is really there (`Drive.touch`, `Drive.grip`): it moves its
/// hips toward the thing, takes a step, and at the very last stretches its arms a little.
extension TinyPerson {
    /// Its legs and arms against the toy person's.
    public static let legShare = (hipY - ankleY) / (ToyFigure.hipY - ToyFigure.ankleY)
    public static let armShare = (upperArm + foreArm) / ToyFigure.armReach
    /// How far a hand reaches before the hips go after it, how far they go, and how much longer an arm is then drawn.
    static let easyReach: Float = 1.34
    static let mostShift = SIMD2<Float>(0.75, 0.45)
    public static let mostStretch: Float = 1.3
    /// How much of the hips' way the feet step after them.
    static let stepShare: Float = 0.75

    /// `drive`, a game's pose for the toy person, as this figure does it.
    public static func pose(game drive: ToyFigure.Drive) -> Pose {
        var d = drive
        d.mirrored = false
        d.crouch = drive.crouch * legShare
        if let set = drive.ankles { d.ankles = (ankle(set.left, .left), ankle(set.right, .right)) }

        let toy = ToyFigure.chest(drive), chest = chest(d)
        // A gesture: the same way from the shoulder, as far as these arms go, and clear of the head and the body.
        func fit(_ target: SIMD3<Float>, _ side: ToyFigure.Side, touch: Float) -> SIMD3<Float> {
            // Even a real thing is only held beside the head, never in it.
            let target = clear(target, of: chest.point([0, neckUp + headUp, 0]), half: [1.22, 1.16, 1.30])
            guard touch < 1 else { return target }
            let from = toy.point([0, ToyFigure.shoulderUp, side.sign * ToyFigure.shoulderHalf])
            let way = target - from
            var p = chest.point([0, shoulderUp, side.sign * shoulderHalf]) + way * armShare
            // Hanging, a little further out and forward: these arms go round a wider shirt.
            p += chest.rotation.act([0.14, 0.05, side.sign * 0.19]) * TinyField.ease(0.9, 1.8, -chest.rotation.conjugate.act(way).y)
            p = clear(p, of: chest.point([0, neckUp + headUp, 0]), half: [1.34, 1.30, 1.42])
            p = chest.point(clear(chest.rotation.conjugate.act(p - chest.position), of: [0, 0.35, 0], half: [0.86, 1.05, 0.92]))
            return p + (target - p) * max(touch, 0)
        }
        var reaches: [(ToyFigure.Side, SIMD3<Float>, Float)] = []
        if let grip = drive.grip {
            reaches = [(.left, grip.lead, 1), (.right, grip.rear, 1)]
        } else {
            if let glove = drive.glove {
                d.glove = fit(glove, drive.gloveSide, touch: drive.touch.x)
                if drive.touch.x > 0 { reaches.append((drive.gloveSide, d.glove!, drive.touch.x)) }
            }
            if let hand = drive.hand {
                d.hand = fit(hand, drive.gloveSide.other, touch: drive.touch.y)
                if drive.touch.y > 0 { reaches.append((drive.gloveSide.other, d.hand!, drive.touch.y)) }
            }
        }
        guard !reaches.isEmpty else {
            let pose = solve(d)
            return drive.mirrored ? pose.mirrored : pose
        }

        // The hips go after whichever hand is furthest from what it is to touch.
        var shift = SIMD3<Float>.zero
        for _ in 0..<6 {
            for (side, target, weight) in reaches {
                let way = target - shift - chest.point([0, shoulderUp, side.sign * shoulderHalf]), far = simd_length(way)
                if far > easyReach { shift += way / far * (far - easyReach) * weight * 0.7 }
            }
            let flat = simd_length(SIMD2(shift.x, shift.z))
            if flat > mostShift.x { shift *= SIMD3(mostShift.x / flat, 1, mostShift.x / flat) }
            shift.y = min(max(shift.y, -mostShift.y), 0)
        }
        shift.y = max(shift.y, ankleY + 0.3 - chest.position.y)
        let stretch = 1 + (mostStretch - 1) * (reaches.map(\.2).max() ?? 0)
        var pose = solve(d, shift: shift, step: SIMD3(shift.x, 0, shift.z) * stepShare, stretch: stretch)
        if drive.grip != nil {
            // Hands up beside a big head: it tips, leans and steps back until the arms pass in front of it.
            // The feet go all of that way, so the legs stay under the shirt.
            let reached = shift
            var tipped = SIMD2<Float>.zero
            for _ in 0..<12 {
                let away = headroom(pose)
                guard simd_length_squared(away) > 1e-5 else { break }
                let ahead = Quat(angle: d.twist, axis: [0, 1, 0]).act([1, 0, 0]), back = -simd_dot(away, ahead)
                d.lean = max(d.lean - back * 0.5 / (neckUp + headUp), drive.lean - mostLeanBack)
                d.lean = min(d.lean, drive.lean + 0.2)
                shift += away - ahead * (-back * 0.5)
                shift.y = max(min(shift.y, max(d.crouch, 0)), ankleY + 0.3 - chest.position.y)
                let flat = simd_length(SIMD2(shift.x, shift.z))
                if flat > mostDuck { shift *= SIMD3(mostDuck / flat, 1, mostDuck / flat) }
                tipped += SIMD2(away.x, away.z) * 0.4 / headUp
                tipped *= min(1, mostTip / max(simd_length(tipped), 1e-4))
                let step = reached * stepShare + shift - reached
                pose = solve(d, shift: shift, step: SIMD3(step.x, 0, step.z), stretch: stretch)
                if simd_length(tipped) > 1e-4 {
                    let axis = simd_normalize(SIMD3(tipped.y, 0, -tipped.x))
                    pose.head.rotation = Quat(angle: simd_length(tipped), axis: axis) * pose.head.rotation
                }
            }
        }
        return drive.mirrored ? pose.mirrored : pose
    }

    /// How far a batter leans back and steps away from hands that would be in its face.
    static let mostLeanBack: Float = 0.5, mostDuck: Float = 0.95, mostTip: Float = 0.38

    /// Which way, and how far, the head has to go for the forearms to be clear of it.
    static func headroom(_ pose: Pose) -> SIMD3<Float> {
        let centre = pose.head.point([0, headUp, 0]), half = SIMD3<Float>(1.18, 1.14, 1.24)
        var sum = SIMD3<Float>.zero, all: Float = 0, most: Float = 0
        for (elbow, hand) in [(pose.foreLeft.position, pose.handLeft), (pose.foreRight.position, pose.handRight)] {
            for k in 0...6 {
                let q = pose.head.rotation.conjugate.act(elbow + (hand - elbow) * Float(k) / 6 - centre) / half
                let far = simd_length(q)
                guard far < 1 else { continue }
                let out = half * (far > 1e-3 ? q / far : SIMD3(1, 0, 0)) - q * half
                sum -= pose.head.rotation.act(out) * (1 - far)
                all += simd_length(out) * (1 - far)
                most = max(most, simd_length(out))
            }
        }
        // Less when the arms push it different ways, so it never jumps from one side to the other.
        guard all > 1e-6 else { return .zero }
        return sum / all * most
    }

    /// Where the toy person's `ankle` goes on these legs.
    static func ankle(_ p: SIMD3<Float>, _ side: ToyFigure.Side) -> SIMD3<Float> {
        SIMD3(p.x * 0.82, ankleY + (p.y - ToyFigure.ankleY) * 0.90,
              side.sign * (hipHalf + 0.04) + (p.z - side.sign * (ToyFigure.hipHalf + 0.04)) * 0.85)
    }

    /// `p` moved out of a ball of `half` its sizes round `centre`, if it is in it.
    static func clear(_ p: SIMD3<Float>, of centre: SIMD3<Float>, half: SIMD3<Float>) -> SIMD3<Float> {
        let q = (p - centre) / half, far = simd_length(q)
        guard far < 1 else { return p }
        return centre + half * (far > 1e-3 ? q / far : SIMD3(1, 0, 0))
    }

    // MARK: The oven mitt

    /// The oven mitt over `side`'s hand, in its forearm's frame: a quilted palm and a thumb, on a cuff in the trim's
    /// colour. The hand stays inside it.
    public static func mitt(_ side: ToyFigure.Side, _ detail: Detail) -> TinyMesh {
        var m = TinyMesh()
        let s = side.sign, bind = TinyMesh.Bind.to(.fore(side)), palm = P(0.05, -0.86, 0)
        let glove: TinyField.Field = { p in
            let d = F.join(F.ellipsoid(p, palm, [0.28, 0.40, 0.40]), F.ellipsoid(p, [0.06, -1.08, 0], [0.24, 0.26, 0.34]), 0.12)
            return F.join(d, F.cone(p, [0.10, -0.70, -s * 0.34], [0.16, -0.90, -s * 0.52], 0.16, 0.15), 0.06)
        }
        globe(&m, centre: palm, turn: .identity, field: glove, stacks: detail(16, 9), sides: detail(24, 14), .spare, bind)
        let X = P(1, 0, 0), Z = P(0, 0, 1)
        m.loft([(-0.30, 0.235), (-0.36, 0.27), (-0.52, 0.30), (-0.62, 0.27)].map { (y: Float, r: Float) in
            TinyMesh.Ring(c: P(0.01, y, 0), u: X, v: Z, r: SIMD2(r, r * 1.06))
        }, sides: detail(20, 12), .trim, bind, capStart: true)
        m.shade(by: { min(glove($0), F.cone($0, [0.01, -0.32, 0], [0.01, -0.60, 0], 0.25, 0.29)) }, face: { _ in .zero })
        return m
    }

    // MARK: On the ground

    /// The lowest any of `pose` comes once the figure is tipped `tip` forward about its feet, leaned `roll` to the side
    /// and lifted `lift` (the figure's units): its shoes, knees, seat, back, hands and head.
    public static func lowest(_ pose: Pose, tip: Float = 0, roll: Float = 0, lift: Float = 0) -> Float {
        let turn = Quat(angle: -tip, axis: [0, 0, 1]) * Quat(angle: roll, axis: [1, 0, 0])
        func y(_ p: SIMD3<Float>, _ radius: Float) -> Float { turn.act(p).y - radius }
        var low = min(y(pose.shinLeft.position, 0.32), y(pose.shinRight.position, 0.32))
        for foot in [pose.footLeft, pose.footRight] {
            low = min(low, y(foot.point([-0.30, 0.14 - ankleY, 0]), 0.14), y(foot.point([0.68, 0.16 - ankleY, 0]), 0.16))
        }
        low = min(low, y(pose.handLeft, 0.22), y(pose.handRight, 0.22), y(pose.hips.point([0, -0.08, 0]), 0.42))
        // The shirt's hem, in front and behind (it hangs from the hips more than the chest).
        for x: Float in [-0.60, 0.60] { low = min(low, y(pose.hips.point([x, -0.27, 0]), 0.09)) }
        low = min(low, y(pose.chest.point([-0.05, 0.3, 0]), 0.56), y(pose.chest.point([0, 0.95, 0]), 0.45))
        return min(low, y(pose.head.point([0, headUp, 0]), 1.12)) + lift
    }

    /// The lift that rests a figure so posed and tipped on the ground.
    public static func settle(_ pose: Pose, tip: Float = 0, roll: Float = 0) -> Float { -lowest(pose, tip: tip, roll: roll) }
}
