import Foundation
import GameCore
import RealtimeKit

/// Scripted hands for the batter: the first-pitch teaching ghost (a fingertip that pushes the resting aim stick
/// as it slides the ring, `SpoonBallAimStick.ghostPush`, then a tap on the Swing disc), and a four-step loop for
/// screenshot sessions (`-LGDebugSpoonBallDemo`, DEBUG builds only) that aims, picks a swing and taps through the
/// same client calls the stick and the buttons make. Pure and platform-free, so it is unit-tested.
public enum SpoonBallAimDemo {
    // MARK: The teaching ghost

    /// How long the ghost fingertip slides over the pad, and how long the ghost press on the Swing disc lasts
    /// straight after it.
    public static let ghostAimSeconds: Double = 1.6
    public static let ghostHoldSeconds: Double = 0.8
    public static var ghostSeconds: Double { ghostAimSeconds + ghostHoldSeconds }
    /// How long the aim takes to ease back to the middle when the pitch is thrown before the ghost has finished.
    public static let ghostEaseSeconds: Double = 0.15

    /// The ghost's stops (zone units) and when it reaches each: the middle, upper right, lower left, the middle.
    static let ghostStops: [(time: Double, spot: Vec2)] = [
        (0, .zero), (0.5, Vec2(0.75, 0.6)), (1.1, Vec2(-0.7, -0.55)), (ghostAimSeconds, .zero),
    ]

    /// The teaching ghost's path (zone units) at `t` seconds, nil once it has ended (1.6 s) or before it starts.
    public static func ghostAim(at t: Double) -> Vec2? {
        guard t >= 0, t < ghostAimSeconds else { return nil }
        for k in 1..<ghostStops.count where t <= ghostStops[k].time {
            let a = ghostStops[k - 1], b = ghostStops[k]
            return Vec2.lerp(a.spot, b.spot, smooth((t - a.time) / (b.time - a.time)))
        }
        return .zero
    }

    /// The ghost press on the Swing disc: how far it is drawn pressed in (0 ... 0.6 and back) at `t` seconds after
    /// the ghost began, nil outside the press.
    public static func ghostHold(at t: Double) -> Double? {
        let u = (t - ghostAimSeconds) / ghostHoldSeconds
        guard u >= 0, u < 1 else { return nil }
        return 0.6 * sin(u * .pi)
    }

    // MARK: The scripted at-bats

    /// One scripted pitch: where the ring is put while the pitcher aims, which swing is picked (`kind`), when the
    /// thumb taps Swing against the ball crossing the plate (seconds, + late; a bunt taps nothing, it goes by
    /// itself), and how much of the way the ring then follows the pitch to where it crosses (1: fully, 0: not at
    /// all).
    public struct Step: Sendable, Hashable {
        public var spot: Vec2
        public var kind: Baseball.SwingKind
        public var tapOffset: Double
        public var track: Double

        public init(spot: Vec2, kind: Baseball.SwingKind, tapOffset: Double, track: Double) {
            self.spot = spot
            self.kind = kind
            self.tapOffset = tapOffset
            self.track = track
        }
    }

    /// A clean Swing; an early Power swing; a bunt on the ball; a Swing left off-centre (a miss).
    public static let steps: [Step] = [
        Step(spot: Vec2(0.55, 0.45), kind: .swing, tapOffset: 0, track: 1),
        Step(spot: Vec2(-0.60, -0.30), kind: .power, tapOffset: -0.02, track: 1),
        Step(spot: Vec2(0.30, -0.65), kind: .bunt, tapOffset: 0, track: 1),
        Step(spot: Vec2(-0.45, 0.60), kind: .swing, tapOffset: 0.05, track: 0),
    ]

    /// The scripted at-bat for pitch number `n` (cycles through `steps`).
    public static func step(forPitch n: Int) -> Step {
        steps[((n % steps.count) + steps.count) % steps.count]
    }

    /// What the batter's hands should be doing now.
    public struct Pose: Sendable, Hashable {
        /// Where the ring is.
        public var aim: Vec2
        /// The left thumb is on the pad.
        public var touching: Bool
        /// The swing picked now (nil: leave the pick as it is).
        public var choose: Baseball.SwingKind?
        /// The right thumb taps Swing now.
        public var tap: Bool
    }

    /// When, in the aim phase, the ring starts and stops gliding to the step's spot, and when the swing is picked.
    public static let aimGlide: ClosedRange<Double> = 0.5...1.5
    public static let chooseFrom: Double = 1.8
    /// The part of the flight over which the ring follows the pitch.
    public static let trackDepth: ClosedRange<Double> = 0.55...0.92

    /// Where the ring ends up for `step` against a pitch crossing at `crossing`: `track` of the way from the
    /// step's spot. A step that does not follow at all is there to show a miss, so it stands on whichever of its
    /// spot and the mirror of it is further from the ball (always outside the bowl).
    public static func finalAim(step: Step, crossing: Vec2) -> Vec2 {
        if step.track <= 0 {
            let mirror = Vec2(-step.spot.x, -step.spot.y)
            return (crossing - step.spot).length >= (crossing - mirror).length ? step.spot : mirror
        }
        return Vec2.lerp(step.spot, crossing, min(step.track, 1))
    }

    /// The hands for `step`: `last` is where the ring was when this phase began, `phaseTime` the seconds since
    /// the aim phase began, `pitchTime` the seconds since the pitch view arrived.
    public static func pose(step: Step, from last: Vec2, phase: Baseball.Phase, phaseTime: Double,
                            pitch: Baseball.PitchRecord?, pitchTime: Double) -> Pose {
        switch phase {
        case .aim:
            let u = (phaseTime - aimGlide.lowerBound) / (aimGlide.upperBound - aimGlide.lowerBound)
            let gliding = u > 0 && u < 1
            let aim = glide(last, step.spot, u)
            return Pose(aim: aim, touching: gliding, choose: phaseTime >= chooseFrom ? step.kind : nil, tap: false)
        case .pitch:
            guard let pitch else { return Pose(aim: last, touching: false, choose: step.kind, tap: false) }
            // Finish getting to the spot during the wind-up if the pitch came early, then follow the ball in.
            let settle = pitchTime / Baseball.windup
            let start = glide(last, step.spot, settle)
            let depth = Baseball.ringClosure(pitch, at: pitchTime)
            let t = (depth - trackDepth.lowerBound) / (trackDepth.upperBound - trackDepth.lowerBound)
            let target = finalAim(step: step, crossing: Vec2(pitch.x, pitch.y))
            let aim = glide(start, target, t)
            let tap = step.kind != .bunt && pitchTime >= pitch.plateTime + step.tapOffset
            return Pose(aim: aim, touching: (settle < 1 && last != step.spot) || (t > 0 && t < 1), choose: step.kind,
                        tap: tap)
        case .play, .switchSides, .over:
            return Pose(aim: last, touching: false, choose: nil, tap: false)
        }
    }

    /// From `a` to `b` as `u` goes 0 ... 1, eased at both ends, and exactly `a` and `b` outside.
    static func glide(_ a: Vec2, _ b: Vec2, _ u: Double) -> Vec2 {
        u <= 0 ? a : u >= 1 ? b : Vec2.lerp(a, b, smooth(u))
    }

    static func smooth(_ u: Double) -> Double {
        let c = min(max(u, 0), 1)
        return c * c * (3 - 2 * c)
    }
}
