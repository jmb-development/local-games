import Foundation
import RealtimeKit

/// The batter's aim stick: a floating stick under the left thumb that moves the spoon ring (`BaseballClient.batAim`)
/// over the zone in the batting shot. It appears where the thumb lands on the left half; pushing it moves the ring
/// that way, as fast as it is pushed. Only the input is new: the ring, its range (`Baseball.batLimit`) and the swing
/// the host judges are as they were, so nothing on the wire changes.
///
/// **Velocity, not position.** The stick's push sets how fast the ring moves, not where it is:
/// - The ring stays where it was left. The rules keep the aim from pitch to pitch, and a thumb that lifts (or
///   lands again somewhere else) leaves the ring still. A position stick would snap the ring back to the middle
///   whenever the thumb landed or let go.
/// - A floating stick has no fixed middle, so a position stick would have to start each touch from the old aim,
///   wasting half its throw when the ring is near an edge. A speed stick always has the whole range either way.
/// - Small pushes nudge finely (`curve`) and a full push crosses the whole range in about 0.8 real seconds:
///   quick enough to line the spoon or the target up while the pitcher winds up and still follow a pitch that
///   drifts a little, and still slow enough that a full push stops where the thumb lets go (it stops in `stop`).
/// - **Real seconds.** The stick is the thumb's, not the game's: it runs on real time whatever the game's pace
///   (`Baseball.pace`, `realSeconds`), as the swing's hold and the time left do. On the match clock it ran at
///   0.75 speed, and a full push took 1.5 s to cross (the playtest: "moving the bat around feels slow").
/// - It is how a broadcast-style batting cursor plays, and how the fielding stick runs a fielder (as fast as it is
///   pushed), so both thumbs learn one feel. The stick itself (its dead zone, the push from the thumb, the knob)
///   is the fielding stick's maths (`SpoonBallStick`), at the size of the aim spot it rests in.
///
/// The ring eases up to speed and stops almost at once when the stick is let go, so it never jerks or drifts on.
/// Pure (no SwiftUI): the view only measures the thumb and draws.
public enum SpoonBallAimStick {
    /// Points from the stick's middle to full push. Its at-rest drawing fills the aim spot in the HUD
    /// (`SpoonBallLayout.aimPad`, `SpoonBallLayout.padSide` across), so the layout's checks still hold for it.
    public static let radius = Double(SpoonBallLayout.padSide) / 2
    /// The knob's size across (points), as the fielding stick's.
    public static let knobSize: CGFloat = 46
    /// The middle share of the stick that does nothing (a resting thumb never creeps the ring): the fielding
    /// stick's (`SpoonBallStick.deadZone`).
    public static var deadZone: Double { SpoonBallStick.deadZone }
    /// Zone units a (real) second at full push: the whole range (2 x `Baseball.batLimit`, 3.2) in 0.8 s. It was
    /// 3.4 (0.94 s), and 2.9 before that (1.1 s, and 1.5 s seen through the game's pace); John still found lining
    /// up "a tad slow" on both the spoon and the pitch target.
    public static let topSpeed = 4.0
    /// How a push becomes speed: speed = push ^ curve, so a half push is about two fifths of the speed (was 1.6,
    /// a third: mid pushes crawled). A tenth of a push still moves only about a fifth of a zone unit a second.
    public static let curve = 1.3
    /// Real seconds for the ring to catch up with a new push (to about two thirds of the way; was 0.06).
    public static let ramp = 0.04
    /// Seconds for the ring to stop once the stick is let go (or pulled back to the middle).
    public static let stop = 0.03
    /// The longest step taken at once (a stalled frame never throws the ring across the zone).
    public static let longestStep = 0.05

    /// The stick for a thumb that landed at `origin` and is now at `point` (screen points, y down): x right, y up,
    /// at most 1 long, nothing inside `deadZone` and the rest stretched to fill 0...1. The fielding stick's maths
    /// (`SpoonBallStick.vector`) at this stick's `radius`.
    public static func vector(from origin: Vec2, to point: Vec2) -> Vec2 {
        SpoonBallStick.vector(from: origin, to: point, radius: radius)
    }

    /// Where the knob is drawn for a thumb at `point` (never further than `radius` from `origin`):
    /// `SpoonBallStick.knob` at this stick's `radius`.
    public static func knob(from origin: Vec2, to point: Vec2) -> Vec2 {
        SpoonBallStick.knob(from: origin, to: point, radius: radius)
    }

    /// Real seconds for `seconds` of the match clock under the host's `view` (`Baseball.clockRate`): the clock
    /// runs at the game's pace, the thumb doesn't.
    public static func realSeconds(_ seconds: Double, view: Baseball.PublicView?) -> Double {
        seconds / Baseball.clockRate(view)
    }

    /// The ring's speed (zone units a second, +y up) for `stick`.
    public static func speed(for stick: Vec2) -> Vec2 {
        let length = stick.length
        guard stick.isFinite, length > 0 else { return .zero }
        let push = min(length, 1)
        return stick * (topSpeed * pow(push, curve) / length)
    }

    /// One step of `dt` seconds: the ring's speed eases toward the stick's (`ramp`, or `stop` when let go) and the
    /// ring moves on, kept inside the aim range (`limit` either way); at an edge it stops there rather than
    /// pressing on.
    public static func step(aim: Vec2, velocity: Vec2, stick: Vec2, dt: Double,
                            limit: Double = Baseball.batLimit) -> (aim: Vec2, velocity: Vec2) {
        guard dt > 0, dt.isFinite, aim.isFinite, velocity.isFinite else { return (aim, velocity.isFinite ? velocity : .zero) }
        let target = speed(for: stick)
        let letGo = target == .zero
        // The speed eases over the whole time gone by (a late step still finds the ring stopped); the ring moves
        // at most one short step's worth.
        var v = velocity + (target - velocity) * (1 - exp(-dt / (letGo ? stop : ramp)))
        if letGo, v.length < 0.01 { v = .zero }
        var a = aim + v * min(dt, longestStep)
        if a.x > limit { a.x = limit; v.x = min(v.x, 0) }
        if a.x < -limit { a.x = -limit; v.x = max(v.x, 0) }
        if a.y > limit { a.y = limit; v.y = min(v.y, 0) }
        if a.y < -limit { a.y = -limit; v.y = max(v.y, 0) }
        return (a, v)
    }

    /// The push the first-pitch teaching ghost shows on the resting stick at `t` seconds into it: the way its
    /// fingertip is moving the ring (`SpoonBallAimDemo.ghostAim`), as far as a thumb would push to move it that
    /// fast. Zero outside the ghost's slide or while it pauses.
    public static func ghostPush(at t: Double) -> Vec2 {
        let h = 0.02
        guard let before = SpoonBallAimDemo.ghostAim(at: max(0, t - h)),
              let after = SpoonBallAimDemo.ghostAim(at: min(t + h, SpoonBallAimDemo.ghostAimSeconds - 1e-6)),
              SpoonBallAimDemo.ghostAim(at: t) != nil else { return .zero }
        let velocity = (after - before) / (2 * h)
        let speed = velocity.length
        guard speed > 1e-6 else { return .zero }
        let push = pow(min(speed / topSpeed, 1), 1 / curve)
        return velocity * (push / speed)
    }
}
