import Foundation
import RealtimeKit

/// The minigames' floating thumb stick maths, plain Swift so it is tested off the phone. Wherever the thumb lands
/// is the stick's centre; dragging away from it pushes, and past full travel the centre trails the thumb so
/// reversing responds at once. The same feel as Bumper Pan's `Joystick` and Splat Pack's `DuelStick`: a small
/// dead zone, then a curve that is gentle near the centre (slow, precise steps) and reaches full speed only near
/// the rim. Applied on the phone, so the host's `Mover` and the `.stick` action are unchanged. Points in screen
/// space (y down), the arenas' orientation too.
public enum PartyStick {
    /// Drag distance (points) for a full push.
    public static let travel: Double = 64
    /// Pushes shorter than this share of `travel` count as no push.
    public static let deadZone: Double = 0.1
    /// Share of the response that is linear; the rest is quadratic.
    public static let linearShare: Double = 0.3

    /// Strength (0…1) for a raw deflection `length` (0…1 of travel, longer is clamped).
    public static func response(_ length: Double) -> Double {
        guard length.isFinite, length > deadZone else { return 0 }
        let t = (min(length, 1) - deadZone) / (1 - deadZone)
        return linearShare * t + (1 - linearShare) * t * t
    }

    /// The stick (length 0…1) for a thumb at `touch` on a stick centred at `origin`.
    public static func vector(origin: Vec2, touch: Vec2, travel: Double = travel) -> Vec2 {
        guard origin.isFinite, touch.isFinite, travel > 0 else { return .zero }
        let d = (touch - origin) / travel
        let len = d.length
        let strength = response(len)
        guard strength > 0 else { return .zero }
        return d / len * strength
    }

    /// The stick's centre after the thumb moved to `touch` (trails the thumb past full travel).
    public static func followedOrigin(origin: Vec2, touch: Vec2, travel: Double = travel) -> Vec2 {
        let d = touch - origin
        let len = d.length
        guard len > travel, len.isFinite else { return origin }
        return touch - d / len * travel
    }

    // MARK: Sending

    /// Smallest change (per axis) worth sending. Small, because the curve makes slow movement a matter of a few
    /// hundredths: at 20% of travel the stick is only about 0.04 long. The sender's rate limit keeps the network
    /// calm however finely the thumb moves.
    public static let sendStep: Double = 0.015

    /// True when the stick at `x, y` must go out at once, whatever the rate limit: starting to move from rest, or
    /// coming back to rest.
    public static func startsOrStops(x: Double, y: Double, lastX: Double, lastY: Double) -> Bool {
        (x == 0 && y == 0) != (lastX == 0 && lastY == 0)
    }

    /// True when the stick at `x, y` differs enough from the last one sent (`lastX, lastY`) to send.
    public static func needsSend(x: Double, y: Double, lastX: Double, lastY: Double) -> Bool {
        startsOrStops(x: x, y: y, lastX: lastX, lastY: lastY)
            || abs(x - lastX) > sendStep || abs(y - lastY) > sendStep
    }
}
