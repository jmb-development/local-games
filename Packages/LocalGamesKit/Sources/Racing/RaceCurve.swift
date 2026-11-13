import Foundation
import RealtimeKit

/// Smooth in-between positions for a kart known only at simulation steps (30 a second) and drawn at the display
/// rate (60 or 120 a second).
///
/// Joining step positions with straight lines, or coasting on from the last step and then jumping onto the next
/// one, changes the kart's velocity abruptly at every step: about 16 units/s sideways at racing speed in a bend,
/// 30 times a second. The chase camera is pinned to my kart, so the whole world shook with it (the judder the owner
/// called "screen tearing"). A cubic Hermite segment between two steps, with each step's tangent taken from the
/// step that led into it, passes through every step exactly and keeps the velocity continuous across them.
public enum RaceCurve {
    /// Hermite point between `p0` and `p1` at `u` (0…1). `m0` and `m1` are the tangents in units per segment
    /// (velocity × the segment's duration).
    public static func hermite(_ p0: Vec2, _ m0: Vec2, _ p1: Vec2, _ m1: Vec2, _ u: Double) -> Vec2 {
        let u2 = u * u, u3 = u2 * u
        let h00 = 2 * u3 - 3 * u2 + 1
        let h10 = u3 - 2 * u2 + u
        let h01 = -2 * u3 + 3 * u2
        let h11 = u3 - u2
        return p0 * h00 + m0 * h10 + p1 * h01 + m1 * h11
    }

    /// True when tangents `m0` and `m1` agree well enough with the chord `p1 - p0` for the cubic to stay between
    /// the two points (no loop or overshoot). A wall hit, a respawn or a knock fails it, and is drawn straight.
    public static func tangentsFit(_ p0: Vec2, _ m0: Vec2, _ p1: Vec2, _ m1: Vec2) -> Bool {
        let chord = p1 - p0
        let length = chord.length
        guard length.isFinite, m0.isFinite, m1.isFinite else { return false }
        // Standing (nearly) still: nothing to curve.
        guard length > 0.05 else { return false }
        let slack = max(2.0, length * 0.6)
        return (m0 - chord).length <= slack && (m1 - chord).length <= slack
    }

    /// The point at `u` between `p0` and `p1`: the Hermite curve when the tangents fit, a straight line otherwise.
    public static func point(_ p0: Vec2, _ m0: Vec2, _ p1: Vec2, _ m1: Vec2, _ u: Double) -> Vec2 {
        let u = min(max(u, 0), 1)
        guard tangentsFit(p0, m0, p1, m1) else { return p0.lerp(to: p1, u) }
        return hermite(p0, m0, p1, m1, u)
    }

    /// The tangent at a step for a kart that arrived there along `chord` (the move of the step into it) while
    /// turning by `turn` radians and changing speed by the factor `speedRatio` over that step. A smooth path
    /// through evenly timed steps leaves a point midway between the chords either side of it; the next chord isn't
    /// known yet, so it is predicted from this one (same turn, same change of speed). Exact for a steady turn, so
    /// the drawn path's curvature stays even instead of rippling at every step.
    public static func nodeTangent(chord: Vec2, turn: Double, speedRatio: Double = 1) -> Vec2 {
        let turn = min(max(turn.isFinite ? turn : 0, -0.3), 0.3)
        let ratio = min(max(speedRatio.isFinite ? speedRatio : 1, 0.8), 1.25)
        return (chord + chord.rotated(by: turn) * ratio) * 0.5
    }

    /// The tangent (units per `span` seconds) of a kart that has just stepped to heading `heading` at `speed`,
    /// with knockback `push` (units/s): every kart step moves along its new heading at its new speed, so this is
    /// the motion of the step that led into it.
    public static func tangent(heading: Double, speed: Double, push: Vec2 = .zero, span: Double) -> Vec2 {
        (Vec2(angle: heading) * speed + push) * span
    }
}
