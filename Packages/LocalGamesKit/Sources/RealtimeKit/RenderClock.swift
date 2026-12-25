/// The time to draw each frame at, paced by the display instead of by when the frame callback happened to run.
///
/// Reading the wall clock inside a per-frame callback picks up a millisecond or two of scheduling noise every
/// frame. With a chase camera that noise moves the whole world back and forth (a car at 240 units/s covers
/// 0.5 units per 2 ms), which reads as judder or "tearing", worse at 120 Hz where each frame is shorter.
/// This clock advances by the display's frame interval instead and only leans gently toward the wall clock, so
/// frame-to-frame steps are even while the long-run time still matches the wall clock exactly.
public struct RenderClock: Sendable {
    /// Fraction of the remaining wall-clock error removed each frame (small, so it never shows as a step).
    public static let correction: Double = 0.05
    /// Off by more than this (a hitch, the app was suspended), jump straight to the wall clock.
    public static let snapError: Double = 0.05

    public private(set) var time: Double?

    public init() {}

    /// The render time for a frame whose callback read `wall`, `frameDelta` seconds after the previous frame
    /// (the display's interval, e.g. RealityKit's `SceneEvents.Update.deltaTime`; `nil` when unknown). Never
    /// goes backwards.
    public mutating func time(wall: Double, frameDelta: Double?) -> Double {
        guard wall.isFinite else { return time ?? 0 }
        guard let last = time, let delta = frameDelta, delta > 0, delta < 0.25, delta.isFinite else {
            time = max(wall, time ?? wall)
            return time!
        }
        var next = last + delta
        let error = wall - next
        if abs(error) > Self.snapError {
            next = wall
        } else {
            next += error * Self.correction
        }
        next = max(next, last)
        time = next
        return next
    }

    public mutating func reset() { time = nil }
}
