import Foundation
import RealtimeKit

/// The aim sticks: a floating stick under the left thumb. It appears where the thumb lands on the left half.
///
/// **The batter's stick is a position stick** (`spot`, `follow`): where the thumb is on the stick is where the spoon
/// is on the zone. The stick's middle is the zone's middle and a full push its edge and a little more
/// (`spotReach`), so the spoon never leaves the zone and a small correction is a small move. It eases there lightly
/// (`followSeconds`) so it never jitters. Let go, the spoon stays put until the next pitch, which starts it in the
/// middle again (`BaseballClient`); from the swing to the next pitch it is frozen where it swung. (It was a speed
/// stick, below: John's playtest video showed the spoon overshooting small corrections, wandering off the zone and
/// over the pitcher, and starting the next pitch on the plate where the last swing left it; and lining up felt "a
/// tad slow".)
///
/// **The pitcher's target stays a speed stick** (`step`): the target has to reach well past the zone (a pitch
/// wasted off the plate) and keeps its spot from pitch to pitch as the pitcher works a corner, which a position
/// stick, snapping back to the middle on each touch, would undo.
///
/// The speed stick: the push sets how fast the target moves, not where it is:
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

    // MARK: The batter's position stick

    /// How far from the zone's middle (zone units; the zone's edge is 1) a full push puts the spoon: the edge
    /// and a little more, so a ball just off the corner can still be reached.
    public static let spotReach = 1.15
    /// Real seconds for the spoon to get about two thirds of the way to where the stick points: light enough to
    /// feel direct, enough to smooth a jittery thumb.
    public static let followSeconds = 0.045

    /// Where the spoon goes for `stick` (zone units, +y up): straight out from the middle, `spotReach` at full push.
    public static func spot(for stick: Vec2) -> Vec2 {
        guard stick.isFinite else { return .zero }
        return stick.clamped(length: 1) * spotReach
    }

    /// The spoon eased `dt` real seconds from `aim` toward `target`.
    public static func follow(aim: Vec2, toward target: Vec2, dt: Double) -> Vec2 {
        guard dt > 0, dt.isFinite, aim.isFinite else { return aim.isFinite ? aim : target }
        let u = 1 - exp(-min(dt, longestStep * 4) / followSeconds)
        let next = aim + (target - aim) * u
        return (next - target).length < 1e-4 ? target : next
    }

    // MARK: The pitcher's speed stick

    /// The ring's speed (zone units a second, +y up) for `stick`.
    public static func speed(for stick: Vec2) -> Vec2 {
        let length = stick.length
        guard stick.isFinite, length > 0 else { return .zero }
        let push = min(length, 1)
        return stick * (topSpeed * pow(push, curve) / length)
    }

    /// The step the speed stick's feel was tuned at: the view's loop, every 20 ms.
    static let tunedStep = 0.02

    /// One step of `dt` seconds: the ring's speed eases toward the stick's (`ramp`, or `stop` when let go) and the
    /// ring moves on, kept inside the aim range (`limit` either way); at an edge it stops there rather than
    /// pressing on. However the time is cut into steps (`longestStep` at most each), the ring ends up in the same
    /// place: where steps of `tunedStep` put it, so the feel is the same at any frame rate.
    public static func step(aim: Vec2, velocity: Vec2, stick: Vec2, dt: Double,
                            limit: Double = Baseball.batLimit) -> (aim: Vec2, velocity: Vec2) {
        guard dt > 0, dt.isFinite, aim.isFinite, velocity.isFinite else { return (aim, velocity.isFinite ? velocity : .zero) }
        let target = speed(for: stick)
        let letGo = target == .zero
        // The speed eases over the whole time gone by (a late step still finds the ring stopped); the ring moves
        // at most one short step's worth.
        let ease = letGo ? stop : ramp
        let left = exp(-dt / ease)
        var v = target + (velocity - target) * left
        // What the speed still to be lost (or gained) moves the ring by, over the step: its sum over steps of
        // `tunedStep`, whatever this step is.
        let tuned = exp(-tunedStep / ease)
        let carry = tunedStep * tuned / (1 - tuned)
        let moved = dt <= longestStep ? target * dt + (velocity - target) * (carry * (1 - left)) : v * longestStep
        if letGo, v.length < 0.01 { v = .zero }
        var a = aim + moved
        if a.x > limit { a.x = limit; v.x = min(v.x, 0) }
        if a.x < -limit { a.x = -limit; v.x = max(v.x, 0) }
        if a.y > limit { a.y = limit; v.y = min(v.y, 0) }
        if a.y < -limit { a.y = -limit; v.y = max(v.y, 0) }
        return (a, v)
    }

    /// The push the first-pitch teaching ghost shows on the resting stick at `t` seconds into it: where its
    /// fingertip has the spoon (`SpoonBallAimDemo.ghostAim`), as the position stick maps it (`spot`). Zero outside
    /// the ghost's slide.
    public static func ghostPush(at t: Double) -> Vec2 {
        guard let aim = SpoonBallAimDemo.ghostAim(at: t) else { return .zero }
        return (aim * (1 / spotReach)).clamped(length: 1)
    }
}
