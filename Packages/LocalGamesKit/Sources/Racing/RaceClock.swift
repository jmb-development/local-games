import Foundation

/// A smooth race clock for drawing things that run on the host's steps (stove burners and other timed hazards).
///
/// Snapshots carry the host's race time, but they arrive in bursts and the drawn world sits a little behind it.
/// This clock follows the newest snapshot's time and runs on by the display's own frame time in between, easing
/// back toward the host's when it drifts, so a flame lights when the host says it does and its flicker is smooth.
public struct RaceSmoothClock: Sendable {
    /// Seconds into the race to draw at.
    public private(set) var time: Double = 0

    public init() {}

    /// How far the clock may drift from the host's before it jumps straight there (a new race, a stall).
    public static let snapAfter = 0.5

    /// Moves the clock on by `dt` seconds of display time, given the newest snapshot's race time; returns the time
    /// to draw at. Stays at 0 until the race is running.
    @discardableResult
    public mutating func advance(snapshot: Double, racing: Bool, dt: Double) -> Double {
        guard racing, snapshot.isFinite, snapshot > 0 else {
            time = 0
            return time
        }
        let step = dt.isFinite ? min(max(dt, 0), 0.1) : 0
        if abs(snapshot - time) > Self.snapAfter {
            time = snapshot
        } else {
            time += step
            time += (snapshot - time) * min(1, step * 3)
        }
        return time
    }
}
