import Foundation
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// Spoon Ball's players as numbers: poses in the proportions the kitchen games share (`ToyFigure`, RealtimeKit:
/// docs/ART_DIRECTION.md section 9), drawn on the tiny people (`TinyPerson.pose(game:)`), with Spoon Ball's own poses added here, kept platform-free so they are
/// unit-tested (`BaseballFigureTests`). `SpoonBallLook.figure` builds them in RealityKit through `TinyPersonLook`.
///
/// `SpoonBallFigure` is `ToyFigure`: the proportions, `Pose`, `Drive`, the run and `Placement` are the shared
/// figure's. What only baseball uses is here: throwing and the ball watch, the glove reach, the batter's grip on
/// the spoon, the catcher's crouch into the big oven mitt, fielding, laying out and the pitcher. The scene draws
/// the figure at the people's scale (`SpoonBallProportions.figure`, through `Placement.scale`), and the few sizes
/// below that meet the world (how far a fielder stands back from the ball, the catcher's shuffle and its mitt's
/// cuff, the pitcher's step) are world units at that scale. Fielders wear an oven mitt on the glove hand; the
/// batter holds the wooden spoon in both hands; the catcher's glove hand goes into the catcher's own big oven mitt.
public typealias SpoonBallFigure = ToyFigure

extension ToyFigure {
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

    /// The batter's turn about +Y in the world: `SpoonBallFraming.batterTurn` for a right-handed batter (on the
    /// third-base side, facing the plate along +X), its mirror for a left-handed one (facing it along -X).
    public static func batterTurn(left: Bool) -> Float {
        left ? .pi - SpoonBallFraming.batterTurn : SpoonBallFraming.batterTurn
    }

    /// The axis the batter's body leans about (`SpoonBallSwing.leanAxis`, the world's z in the turned body's
    /// frame), for either side: with the turn above, a lean about it is the mirror of the right-handed one.
    public static func leanAxis(left: Bool) -> SIMD3<Float> {
        let a = SpoonBallSwing.leanAxis
        return left ? SIMD3(-a.x, a.y, a.z) : a
    }

    /// The batter's body turn in the world for either side (`batterBody`; a left-handed batter's `pose` is the
    /// mirrored one, `SpoonBallSwing.Pose.mirrored`).
    public static func batterBody(_ pose: SpoonBallSwing.Pose, left: Bool) -> Quat {
        Quat(angle: batterTurn(left: left), axis: [0, 1, 0]) * Quat(angle: -pose.lean, axis: leanAxis(left: left))
    }

    /// The drive for a batter on either side, from the pose worked out for a right-handed batter (`righty`, the
    /// pose `SpoonBallSwing.pose(...left:)` mirrors for a left-handed one): a left-handed batter's is the same
    /// drive, drawn mirrored (`Drive.mirrored`), so the lead hand (the right) is the bottom one on the handle.
    /// `torso`: the batter's own torso (`ToyFigure.Person.torso`: a stocky build, a round middle, broad
    /// shoulders), so the arms clear the body that is drawn; nil, the plain figure's.
    public static func batting(_ righty: SpoonBallSwing.Pose, left: Bool,
                               torso: Torso? = nil) -> Drive {
        var d = batting(righty, torso: torso)
        d.mirrored = left
        return d
    }

    /// The batter's drive for a swing pose: both hands on the spoon's handle; the hips sink for a low ring and
    /// the chest leans over it; the chest faces the hands, with a little of the spoon's own turn (back as it is
    /// cocked, round through the swing), so the swing reads in the body and both arms reach the handle outside
    /// the chest (`cleared`; the turn was 0.3 of the spoon's and 0.75 toward the hands, which held the chest
    /// turned away from hands out in front of the lead shoulder, and the rear arm went through it); the head turns
    /// to the pitcher.
    public static func batting(_ pose: SpoonBallSwing.Pose,
                               torso: Torso? = nil) -> Drive {
        var drive = Drive()
        let lead = batterLocal(pose.point(along: leadGrip), pose: pose)
        let rear = batterLocal(pose.point(along: rearGrip), pose: pose)
        let mid = (lead + rear) / 2
        drive.grip = (lead, rear)
        // Front of the chest toward the hands, plus a little of the spoon's own turn.
        let toward = atan2(-mid.z, max(mid.x, 0.2))
        drive.twist = min(max(0.95 * toward + 0.12 * pose.yaw, -1.0), 1.25)
        drive.look = min(max(1.1 - drive.twist, -0.3), 1.3)
        drive.gloveSide = .left
        // Bend just enough to reach: the crouch for the hands' height, then more crouch and lean until both
        // hands are on the handle (a low ring far across the plate is a deep reach, bent over at the waist).
        let base = max(battingCrouch(handsUp: mid.y), min(pose.crouch, maxBattingCrouch))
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
                if gap < gripAim {
                    // Just enough: the least bend between this step and the last that reaches (`reachingFrom`), so
                    // the bend follows the hands smoothly instead of jumping a whole step at a time.
                    (best, bestGap) = reachingFrom(Float(step - 1) / Float(bendSteps), Float(step) / Float(bendSteps),
                                                   reached: (d, gap), bent)
                } else {
                    best = d
                    bestGap = gap
                }
            }
            step += 1
        }
        // Still short (the right hand, the upper one, out to a high far ring): the chest turns on round toward
        // the plate, bringing the right shoulder in after it.
        let bent = best
        func turned(_ k: Float) -> Drive {
            var d = bent
            d.twist = bent.twist + maxReachTwist * k
            d.look = min(max(1.1 - d.twist, -0.3), 1.3)
            return d
        }
        step = 1
        while bestGap >= gripAim, step <= twistSteps {
            let d = turned(Float(step) / Float(twistSteps)), gap = gripGap(d)
            if gap < bestGap {
                if gap < gripAim {
                    (best, bestGap) = reachingFrom(Float(step - 1) / Float(twistSteps), Float(step) / Float(twistSteps),
                                                   reached: (d, gap), turned)
                } else {
                    best = d
                    bestGap = gap
                }
            }
            step += 1
        }
        return cleared(best, torso: torso ?? ToyFigure.torso)
    }

    /// The least of a bend or turn `make(k)` between `short` (not reaching the handle) and `far` (which reaches it,
    /// `reached`) that still brings both hands to it, found by halving: a search in whole steps holds a bend until
    /// the hands have moved a step's worth and then jumps it, which shows as a twitch in the body every few frames.
    static func reachingFrom(_ short: Float, _ far: Float, reached: (Drive, Float),
                             _ make: (Float) -> Drive) -> (Drive, Float) {
        var lo = short, hi = far, found = reached
        for _ in 0..<refineSteps {
            let mid = (lo + hi) / 2, d = make(mid), gap = gripGap(d)
            if gap < gripAim {
                hi = mid
                found = (d, gap)
            } else {
                lo = mid
            }
        }
        return found
    }
    /// How many halvings refine a step of the batter's bend, turn or elbow to its edge (to an eighth of a step:
    /// the scene eases the body over what is left, `eased`, and each halving costs a pose solve every frame).
    static let refineSteps = 3

    /// The batter's body followed from last frame's (`previous`) toward this frame's solved `target` over `delta`
    /// seconds (`SpoonBallSwing.bodyFollow`): the crouch, the bend, the turn of the chest and the head, and the way
    /// each elbow bends. The hands' grip is this frame's, exactly, so both hands stay on the spoon; only the body
    /// under them is eased. The searches that solve the body move in small steps and pick between bends, which
    /// drawn as solved showed as twitches, and the tap goes from the load to contact in one frame.
    public static func eased(_ previous: Drive?, toward target: Drive, delta: Double) -> Drive {
        guard let previous, previous.mirrored == target.mirrored else { return target }
        func mix(_ k: Float) -> Drive {
            var d = target
            d.crouch = previous.crouch + (target.crouch - previous.crouch) * k
            d.lean = previous.lean + (target.lean - previous.lean) * k
            d.twist = previous.twist + (target.twist - previous.twist) * k
            d.look = previous.look + (target.look - previous.look) * k
            if let a = previous.elbows, let b = target.elbows {
                func bend(_ x: SIMD3<Float>, _ y: SIMD3<Float>) -> SIMD3<Float> {
                    let m = x + (y - x) * k
                    return simd_length(m) > 1e-4 ? simd_normalize(m) : y
                }
                d.elbows = (bend(simd_normalize(a.left), simd_normalize(b.left)),
                            bend(simd_normalize(a.right), simd_normalize(b.right)))
            }
            return d
        }
        // Never so far behind that a hand comes off the handle: the body catches up as much as the grip needs
        // (a low ring met from the load drops the hips most of the way in a frame or two).
        var k = SpoonBallSwing.bodyFollow(delta)
        var d = mix(k)
        let allowed = max(gripTolerance, gripGap(target))
        for _ in 0..<4 where gripGap(d) > allowed {
            k += (1 - k) * 0.5
            d = mix(k)
        }
        return gripGap(d) > allowed ? target : d
    }

    /// `drive` with the arms kept outside the torso: elbows that clear it (`clearElbows`), and, when no elbow can
    /// (the hands held across the chest from a shoulder, so the arm from that shoulder runs through it), the chest
    /// turned the least either way that lets them, the hands where they were (the grip still held). The coil the
    /// swing gives the chest is a look; an arm through the body is a fault.
    static func cleared(_ drive: Drive, torso: Torso = ToyFigure.torso) -> Drive {
        var best = drive, bestScore = Float.infinity
        // A turn may not loosen the grip past what the bend and turn above settled for.
        let held = max(gripAim, gripGap(drive))
        // Leaning in a little more brings the shoulders toward the hands, so straight arms can bend and their elbows
        // go out round a wider torso (a stocky build, broad shoulders).
        for extra in clearLeans {
            for k in 0...(2 * clearTurnSteps) {
                let turn = Float((k + 1) / 2) * clearTurnStep * (k % 2 == 1 ? 1 : -1)
                var d = drive
                d.lean = drive.lean + extra
                d.twist = drive.twist + turn
                d.look = min(max(1.1 - d.twist, -0.3), 1.3)
                let plain = pose(d)
                if k > 0 || extra > 0, gripGap(d, plain) > held { continue }
                let (elbows, sink) = clearElbows(d, plain, torso: torso)
                d.elbows = elbows
                if sink <= elbowSlack {
                    // The least turn (or, unturned, the least extra lean) that clears, between this step and the one
                    // before it: whole steps turned the chest a step's worth back and forth from frame to frame.
                    if turn != 0 {
                        let sign: Float = turn > 0 ? 1 : -1
                        return clearedEdge(from: abs(turn) - clearTurnStep, to: abs(turn), found: d, held: held,
                                           torso: torso) { m in
                            var e = drive
                            e.lean = drive.lean + extra
                            e.twist = drive.twist + sign * m
                            return e
                        }
                    }
                    if let i = clearLeans.firstIndex(of: extra), i > 0 {
                        return clearedEdge(from: clearLeans[i - 1], to: extra, found: d, held: held,
                                           torso: torso) { m in
                            var e = drive
                            e.lean = drive.lean + m
                            return e
                        }
                    }
                    return d
                }
                // None clear yet: the least sunk, a turn or a lean costing a little (so the chest never swings round
                // or folds over far for a hair less).
                let score = sink + clearTurnCost * abs(turn) + clearLeanCost * extra
                if score < bestScore {
                    best = d
                    bestScore = score
                }
            }
        }
        return best
    }
    /// Halving between `from` (not clear) and `to` (clear, `found`), the drive `make(m)` nearest `from` whose arms
    /// still clear the torso with the grip held.
    static func clearedEdge(from: Float, to: Float, found: Drive, held: Float, torso: Torso,
                            _ make: (Float) -> Drive) -> Drive {
        var lo = from, hi = to, best = found
        for _ in 0..<refineSteps {
            let mid = (lo + hi) / 2
            var d = make(mid)
            d.look = min(max(1.1 - d.twist, -0.3), 1.3)
            let plain = pose(d)
            let (elbows, sink) = clearElbows(d, plain, torso: torso)
            if sink <= elbowSlack, gripGap(d, plain) <= held {
                d.elbows = elbows
                best = d
                hi = mid
            } else {
                lo = mid
            }
        }
        return best
    }

    /// The extra leans tried, and what a radian of lean is worth in sinking.
    static let clearLeans: [Float] = [0, 0.12, 0.24, 0.36]
    static let clearLeanCost: Float = 0.12
    /// How far, and how finely, the chest may turn from the swing's coil to clear the arms (radians), and what a
    /// radian of it is worth in sinking (world units in the figure's frame).
    static let clearTurnStep: Float = 0.08
    static let clearTurnSteps = 12
    static let clearTurnCost: Float = 0.12

    /// Elbows for a batter's `drive` (solved as `plain`) that keep both arms outside the torso (the Nov 23 playtest:
    /// in the stance and through the swing both arms went through the chest, the rig's plain bend putting each
    /// elbow back and out, so the lead forearm crossed the chest from behind it), and how deep the deeper arm
    /// still sinks. Each arm, on its own, takes the bend round the line from its shoulder to its hand that sinks it
    /// least into the torso (`armSink`), nearest the way it would rather bend when two are both clear: the lead
    /// elbow down in front of the chest, the rear one down, out and back. Where the elbow goes never moves the
    /// hands, so the grip is unchanged.
    static func clearElbows(_ drive: Drive, _ plain: Pose, torso: Torso = ToyFigure.torso)
        -> (elbows: (left: SIMD3<Float>, right: SIMD3<Float>), sink: Float) {
        let chest = plain.chest
        var chosen = (left: chest.rotation.act(leadElbow), right: chest.rotation.act(rearElbow))
        var deepest: Float = 0
        for side in [Side.left, .right] {
            // The shoulder and the target as `pose` has them (the shrug toward a far target included).
            var shoulder = chest.point([0, shoulderUp, side.sign * shoulderHalf])
            let target = drive.grip.map { side == .left ? $0.lead : $0.rear }
                ?? (side == .left ? plain.handLeft : plain.handRight)
            let over = simd_distance(target, shoulder) - armReach
            if over > 0 { shoulder += simd_normalize(target - shoulder) * min(over, shoulderGive) }
            let line = target - shoulder
            let along = simd_length(line) > 1e-5 ? simd_normalize(line) : SIMD3<Float>(0, -1, 0)
            let preferred = side == .left ? chosen.left : chosen.right
            // The plane round the line: `u` toward the preferred bend, `v` a quarter-turn on.
            var u = preferred - along * simd_dot(preferred, along)
            if simd_length(u) < 1e-4 { u = simd_cross(along, chest.rotation.act([0, 0, 1])) }
            u = simd_normalize(u)
            let v = simd_cross(along, u)
            var best = u, bestScore = Float.infinity, bestSink: Float = 0
            for k in 0..<elbowSteps where bestScore > 0 {
                let a = Float(k) / Float(elbowSteps) * 2 * .pi
                let bend = u * cos(a) + v * sin(a)
                let (elbow, hand) = limb(from: shoulder, to: target, upper: upperArm, lower: foreArm, bend: bend)
                let sink = armSink(chest: chest, shoulder: shoulder, elbow: elbow, hand: hand, torso: torso)
                // Clear first; between clear bends, the one nearest the preferred.
                let score = max(sink - elbowSlack, 0) * 100 + (1 - cos(a))
                if score < bestScore {
                    best = bend
                    bestScore = score
                    bestSink = sink
                }
            }
            // Clear but not the preferred bend itself: the clear bend nearest it, between the step found and the
            // one before it toward the preferred (so the elbow slides round as the hands move, rather than hopping
            // a step of the circle at a time).
            if bestScore < 100, bestScore > 0 {
                let found = atan2(simd_dot(best, v), simd_dot(best, u))
                let stepAngle = 2 * Float.pi / Float(elbowSteps)
                var lo = found - (found > 0 ? stepAngle : -stepAngle), hi = found
                for _ in 0..<refineSteps {
                    let mid = (lo + hi) / 2
                    let bend = u * cos(mid) + v * sin(mid)
                    let (elbow, hand) = limb(from: shoulder, to: target, upper: upperArm, lower: foreArm, bend: bend)
                    let sink = armSink(chest: chest, shoulder: shoulder, elbow: elbow, hand: hand, torso: torso)
                    if sink <= elbowSlack {
                        hi = mid
                        best = bend
                        bestSink = sink
                    } else {
                        lo = mid
                    }
                }
            }
            deepest = max(deepest, bestSink)
            if side == .left { chosen.left = best } else { chosen.right = best }
        }
        return (chosen, deepest)
    }
    /// The bends the batter's elbows prefer, in the chest's frame: the lead (left) elbow down and forward in front of
    /// the chest, the rear (right) one down, out and back.
    static let leadElbow = SIMD3<Float>(0.5, -1, -0.35)
    static let rearElbow = SIMD3<Float>(-0.35, -1, 0.6)
    /// How finely the elbow's bend is tried round the line from shoulder to hand, and how far into the torso an arm
    /// may sink and still count as clear (the sleeve's round edge brushing the chest; the arms hang at about 0).
    static let elbowSteps = 24
    public static let elbowSlack: Float = 0.06

    /// How deep `side`'s arm sinks into the torso in `pose`, at most (0: not at all): the sleeve past the shoulder's
    /// ball, and the forearm and the hand (counted `foreWeight` times), against the torso as built (its rounded
    /// boxes in the chest's frame, `ToyFigure.Torso`).
    public static func armSink(_ pose: Pose, side: Side,
                               torso: Torso = ToyFigure.torso) -> Float {
        let upper = side == .left ? pose.upperLeft : pose.upperRight
        let fore = side == .left ? pose.foreLeft : pose.foreRight
        return armSink(chest: pose.chest, shoulder: upper.position, elbow: fore.position,
                       hand: side == .left ? pose.handLeft : pose.handRight, torso: torso)
    }

    /// How deep an arm from `shoulder` through `elbow` to `hand` sinks into the torso of a chest at `chest`.
    static func armSink(chest: Joint, shoulder: SIMD3<Float>, elbow: SIMD3<Float>, hand: SIMD3<Float>,
                        torso: Torso = ToyFigure.torso) -> Float {
        let back = chest.rotation.conjugate
        func outside(_ p: SIMD3<Float>) -> Float { ToyFigure.outside(back.act(p - chest.position), torso: torso) }
        var sleeve: Float = 0, fore: Float = 0
        for k in 4...10 {
            let t = Float(k) / 10
            sleeve = max(sleeve, armRadius - outside(shoulder + (elbow - shoulder) * t))
        }
        for k in 0...10 {
            let t = Float(k) / 10
            fore = max(fore, armRadius - outside(elbow + (hand - elbow) * t))
        }
        fore = max(fore, handRadius - outside(hand))
        // A forearm or hand in the chest shows far more than a sleeve pressed on it (the sleeve meets the body at
        // the shoulder anyway): it counts three times over.
        return max(sleeve, foreWeight * fore)
    }
    /// How much more a forearm or hand in the torso counts than a sleeve (`armSink`).
    static let foreWeight: Float = 3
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
    public static func gripGap(_ drive: Drive) -> Float { gripGap(drive, pose(drive)) }

    /// `gripGap` for `drive` already solved as `p`.
    static func gripGap(_ drive: Drive, _ p: Pose) -> Float {
        guard let grip = drive.grip else { return 0 }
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
    public static var catcherCuff: SIMD3<Float> {
        SpoonBallProportions.person(SIMD3<Float>(0, -0.95, 0.15) * SpoonBallFraming.catcherMittSize)
    }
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
                d.touch.x = 1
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

    // MARK: Fielding

    /// The lowest any part of `pose` placed at `place` comes (world y): the shoes' toes and heels, the knees, both
    /// hands, the mitt's tip, face, back and edges, the chest's corners, the head and the cap. A fielder bending to
    /// pick up a ball or lunging for one keeps this at or above the table (`groundLift`).
    public static func lowestPoint(_ pose: Pose, place: Placement) -> Float {
        var low = Float.greatestFiniteMagnitude
        func at(_ p: SIMD3<Float>, _ radius: Float = 0) { low = min(low, place.world(p).y - radius * place.scale) }
        for (leg, foot) in [(pose.shinLeft, pose.footLeft), (pose.shinRight, pose.footRight)] {
            let sole = -shoeDrop - shoe.y / 2
            at(foot.point([shoeAhead + shoe.x / 2, sole, 0]))
            at(foot.point([shoeAhead - shoe.x / 2, sole, 0]))
            at(leg.position, legRadius)
        }
        at(pose.handLeft, handRadius)
        at(pose.handRight, handRadius)
        low = min(low, lowestMitt(pose, place: place))
        for x in [-torsoDepth / 2, torsoDepth / 2] {
            for y in [torsoBottom, torsoTop] {
                for z in [-torsoWidth / 2, torsoWidth / 2] { at(pose.chest.point([x, y, z])) }
            }
        }
        at(pose.headCentre, headRadius)
        at(pose.capTop)
        at(pose.brimTip)
        return low
    }

    /// The lowest the mitt and the hand in it come (world y): its tip, face, back, edges and thumb.
    public static func lowestMitt(_ pose: Pose, place: Placement) -> Float {
        var low = place.world(pose.gloveHand).y - handRadius * place.scale
        let fore = pose.gloveFore
        for k in [SIMD3<Float>(0, -1, 0), [0, 1, 0], [1, 0, 0], [-1, 0, 0], [0, 0, 1], [0, 0, -1]] {
            low = min(low, place.world(fore.point(mittCentre + k * mittHalf)).y)
        }
        return min(low, place.world(fore.point(thumbCentre)).y - thumbHalf.y * place.scale)
    }

    /// How far to lift a figure posed `pose` at `place` (body units, as `Placement.lift`) so that nothing of it is
    /// below `ground` (world y): 0 when it is all clear already.
    public static func groundLift(_ pose: Pose, place: Placement, ground: Float) -> Float {
        let under = ground - lowestPoint(pose, place: place)
        return under > 0 ? under / place.scale : 0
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
        let near = min(max(weight, 0), 1)
        d.touch.x = near * near * (3 - 2 * near)
        // Down for a low ball: the hips sink and the chest leans over it, the feet set wide and a little ahead so
        // the shins stay upright (a fielder's squat). With the feet under the hips the shins tipped forward and the
        // toes went into the table.
        let low = min(max((hipY + 0.9 - glove.y) / 1.6, 0), 1) * min(max(weight, 0), 1)
        d.crouch = 1.1 * low
        d.lean = 0.45 * low
        if low > 0 { d.ankles = squatAnkles(d, low: low) }
        return clearOfTable(d)
    }

    /// How far each foot sets out to the side in a full squat (figure units, past the hips' own width).
    static let squatSpread: Float = 0.4

    /// The ankles for `d`'s crouch, `low` of the way into a squat: where the run (`d.run`, `d.stride`) would put
    /// them, eased toward a wide stance with each foot straight under its knee, so the shin is upright and the
    /// shoe flat. Running flat out the run's own stride stays; stopped, the squat is whole.
    static func squatAnkles(_ d: Drive, low: Float) -> (left: SIMD3<Float>, right: SIMD3<Float>) {
        let run = min(max(d.run, 0), 1)
        // The feet go straight under the knees at any depth of crouch (shins upright all the way down), set out
        // wider the deeper it goes.
        let settle = 1 - min(run / 0.6, 1)
        let bob = run * 0.14 * abs(cos(d.stride))
        let hipHeight = hipY - min(max(d.crouch, 0), hipY - ankleY - 0.35) - bob
        func ankle(_ side: Side) -> SIMD3<Float> {
            let phase = d.stride + (side == .left ? 0 : .pi)
            let reach = d.strideReach
            let stride = SIMD3<Float>(run * 0.75 * reach * sin(phase), ankleY + run * 0.42 * reach * max(0, cos(phase)),
                                      side.sign * (hipHalf + 0.04))
            // The squat: the knee straight over the ankle, the thigh from the hip to it.
            let spread = squatSpread * settle * min(max(low, 0), 1)
            let rise = ankleY + shin - hipHeight
            let ahead = max(0, thigh * thigh - rise * rise - (spread + 0.04) * (spread + 0.04)).squareRoot()
            let squat = SIMD3<Float>(ahead, ankleY, side.sign * (hipHalf + 0.04 + spread))
            return stride + (squat - stride) * settle
        }
        return (ankle(.left), ankle(.right))
    }

    /// The air a fielder's lowest part keeps over the table (figure units).
    static let tableAir: Float = 0.04

    /// `d` with the glove hand raised just enough that the mitt, the hands and everything else of the figure
    /// standing on the table stay `tableAir` above it: the mitt scoops a ball on the ground from just over it,
    /// never through the cloth.
    static func clearOfTable(_ d: Drive) -> Drive {
        guard d.glove != nil else { return d }
        var d = d
        let place = Placement(feet: .zero, yaw: 0)
        for _ in 0..<4 {
            let under = tableAir - lowestMitt(pose(d), place: place)
            guard under > 1e-4 else { break }
            d.glove!.y += under
        }
        return d
    }

    // MARK: Running the bases, sliding, and the work at the bag

    /// A sprint reaches this much further each stride than the shared run (`Drive.strideReach`), and covers
    /// `sprintStrideLength` of ground (figure units) a full stride at that reach (two steps, each foot as far as
    /// the leg gets toward its sweep of `0.75 * sprintReach` either way: measured in `BaseballPlaysTests`), up to
    /// `sprintMaxCadence` strides a second: the stride is matched to the speed, so the feet keep up with the
    /// ground instead of the figure gliding over it. (The shared run's 3.2 units a stride, capped at 3.2 a second,
    /// left a runner's feet covering about a third of the ground he did.)
    public static let sprintReach: Float = 1.45
    public static let sprintStrideLength: Float = 3.7
    public static let sprintMaxCadence: Float = 4.5

    /// The stride after `delta` seconds at `speed` (figure units a second), matched to it (`sprintStrideLength`).
    public static func sprintAdvance(stride: Float, speed: Float, delta: Float) -> Float {
        let cadence = min(max(speed, 0) / sprintStrideLength, sprintMaxCadence)
        return (stride + 2 * .pi * cadence * max(delta, 0)).truncatingRemainder(dividingBy: 2 * .pi)
    }

    /// The reach a figure running `run` (0 ... 1) strides with: the sprint's at full run.
    public static func sprintStride(_ run: Float) -> Float { 1 + (sprintReach - 1) * min(max(run, 0), 1) }

    /// Arms pumping with a sprint: bent at the elbow, each hand driving up in front and back past the hip against
    /// its own leg (`stride`), by how much it runs.
    public static func pump(_ d: inout Drive) {
        let run = min(max(d.run, 0), 1)
        guard run > 0.3 else { return }
        let k = (run - 0.3) / 0.7
        func hand(_ side: Side) -> SIMD3<Float> {
            let swing = sin(d.stride + (side == .left ? .pi : 0))
            let rest = SIMD3<Float>(0.15, hipY + shoulderUp - 1.95, side.sign * (shoulderHalf + 0.25))
            let driven = SIMD3<Float>(0.35 + 0.85 * swing, hipY + shoulderUp - 1.15 + 0.45 * max(swing, 0),
                                      side.sign * (shoulderHalf + 0.05))
            return rest + (driven - rest) * k
        }
        if d.glove == nil { d.glove = hand(d.gloveSide) }
        if d.hand == nil { d.hand = hand(d.gloveSide.other) }
    }

    /// A runner on the bases: the sprint (`sprintStride`, `pump`), leaning into it.
    public static func sprinting(run: Float, stride: Float, look: Float = 0) -> Drive {
        var d = Drive()
        d.run = run
        d.stride = stride
        d.look = look
        d.strideReach = sprintStride(run)
        d.lean = 0.16 * min(max(run, 0), 1)
        pump(&d)
        return d
    }

    /// A feet-first slide: how far back the figure lies (`slideTip`, radians, about its feet: the scene puts
    /// `-slideTip * down` in the placement's tip) and how far the body drops (`slideDrop`, figure units, in its
    /// lift), so the hips sit just off the ground.
    public static let slideTip: Float = 0.95
    public static let slideDrop: Float = 0.67

    /// The slide `down` of the way in (0 running ... 1 down): the lead leg straight out along the ground ahead,
    /// the other tucked under it, the arms up and back for balance. The ankles are set in the body's frame for the
    /// body lying back by `slideTip` and dropped by `slideDrop` (worked so the lead leg lies along the table: the
    /// hips at about 0.55 above it and the lead shoe on it 1.75 ahead of them).
    public static func sliding(down: Float, side: Side = .left) -> Drive {
        let k = min(max(down, 0), 1)
        var d = Drive()
        d.gloveSide = side
        let stand = { (s: Side) in SIMD3<Float>(0, ankleY, s.sign * (hipHalf + 0.04)) }
        let lead = SIMD3<Float>(0.86, 0.55, Side.right.sign * (hipHalf + 0.02))
        let tuck = SIMD3<Float>(0.36, 1.24, Side.left.sign * (hipHalf + 0.1))
        d.ankles = (left: stand(.left) + (tuck - stand(.left)) * k, right: stand(.right) + (lead - stand(.right)) * k)
        let up = SIMD3<Float>(-0.2, hipY + shoulderUp + 1.0, 0)
        d.glove = up + SIMD3(0, 0, side.sign * (shoulderHalf + 0.35))
        d.hand = up + SIMD3(0.5, -0.3, side.other.sign * (shoulderHalf + 0.35))
        d.look = 0.1
        if k < 1 {
            let rest = gloveTarget(ball: .zero, weight: 0, side: side)
            d.glove = rest + (d.glove! - rest) * k
        }
        return d
    }

    /// A fielder on the bag stretching for a throw (`k`, 0 ... 1, facing it): the glove-side foot out toward it in
    /// a lunge, the other on the bag, the glove arm reached out at chest height, leaning in (`stretchTip` of
    /// placement tip, `stretchDrop` down).
    public static let stretchTip: Float = 0.3
    public static let stretchDrop: Float = 0.35
    public static func stretching(_ k: Float, side: Side) -> Drive {
        let k = min(max(k, 0), 1)
        var d = Drive()
        d.gloveSide = side
        let stand = { (s: Side) in SIMD3<Float>(0, ankleY, s.sign * (hipHalf + 0.04)) }
        let lunge = SIMD3<Float>(1.35, ankleY + 0.05, side.sign * (hipHalf + 0.15))
        let back = SIMD3<Float>(-0.75, ankleY + 0.1, side.other.sign * (hipHalf + 0.1))
        d.ankles = (left: side == .left ? stand(.left) + (lunge - stand(.left)) * k : stand(.left) + (back - stand(.left)) * k,
                    right: side == .right ? stand(.right) + (lunge - stand(.right)) * k : stand(.right) + (back - stand(.right)) * k)
        let ready = gloveTarget(ball: .zero, weight: 0, side: side)
        let out = SIMD3<Float>(2.35, hipY + shoulderUp - 0.2, side.sign * 0.45)
        d.glove = ready + (out - ready) * k
        d.lean = 0.25 * k
        return d
    }

    /// A tag sweeping down (`k`, 0 ... 1, facing where the runner comes from): crouched, the glove down at the
    /// bag in front, the other hand over it.
    public static func tagging(_ k: Float, side: Side) -> Drive {
        let k = min(max(k, 0), 1)
        var d = Drive()
        d.gloveSide = side
        let ready = gloveTarget(ball: .zero, weight: 0, side: side)
        let down = SIMD3<Float>(1.55, ankleY + 0.35, side.sign * 0.25)
        d.glove = ready + (down - ready) * k
        let over = down + SIMD3<Float>(-0.15, 0.45, side.other.sign * 0.35)
        d.hand = rest(side.other) + (over - rest(side.other)) * k
        d.crouch = 0.85 * k
        d.lean = 0.55 * k
        return d
    }

    private static func rest(_ side: Side) -> SIMD3<Float> {
        SIMD3<Float>(0.15, hipY + shoulderUp - 1.95, side.sign * (shoulderHalf + 0.25))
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

    /// How far a laid-out fielder is lifted off the table at full length (figure units); the scene lifts it
    /// further if anything of it would still touch the table (`groundLift`).
    public static let layoutLift: Float = 0.4
    /// How far a piece that laid out leans over at full length (radians from upright): a long lunge out along the
    /// ground, never lying flat (it was 1.2, nearly flat, and read as a fielder knocked over).
    public static let layoutTilt: Float = 0.8
    /// How far a fielder diving for a ball just out of reach (`Baseball.drawsDive`) leans over at full stretch:
    /// the same lunge as a lay-out (it was 1.15, flat out on the table).
    public static let diveTilt: Float = 0.8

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
    public static var pitcherStep: Float { SpoonBallProportions.person(2.1) }
    /// Facing home (the world's +Z); the mitt on the right hand, so the throwing hand (the left) is on the +X side.
    public static let pitcherYaw: Float = -.pi / 2
    public static let pitcherGlove: Side = .right
    /// The pitcher's mitt hand for a pitch from the third-base side of the mound or not (`PublicView.pitcherThird`,
    /// a right-handed pitcher): the left hand there, the mirror of `pitcherGlove`.
    public static func pitcherGlove(third: Bool) -> Side { third ? pitcherGlove.other : pitcherGlove }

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
    /// across the body; the chest turns away and back through with it. The mitt stays ready in front, on `glove`'s
    /// hand (`pitcherGlove(third:)`: a pitcher throwing from the other side is the mirror, the wind-up and all).
    public static func pitching(ball: SIMD3<Float>?, time: Double, glove: Side = pitcherGlove) -> Drive {
        var d = Drive()
        d.gloveSide = glove
        let side = glove.other
        d.glove = gloveTarget(ball: .zero, weight: 0, side: glove)
        let windup = Float(Baseball.windup), t = Float(time), cockAt = Float(SpoonBallPitchPath.cockAt)
        let progress: Float
        if t < windup {
            let u = max(t, 0) / windup
            progress = u < cockAt ? 0.2 * u / cockAt : 0.2 + (throwRelease - 0.2) * (u - cockAt) / (1 - cockAt)
            d.hand = ball ?? throwHand(progress, side: side)
            d.touch.y = ball == nil ? 0 : 1
        } else {
            let age = t - windup
            progress = min(throwRelease + (1 - throwRelease) * age / throwSeconds, 1)
            var hand = throwHand(progress, side: side)
            if let ball, age < letGoSeconds {
                let u = age / letGoSeconds
                hand = ball + (hand - ball) * (u * u * (3 - 2 * u))
                d.touch.y = 1 - u * u * (3 - 2 * u)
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
