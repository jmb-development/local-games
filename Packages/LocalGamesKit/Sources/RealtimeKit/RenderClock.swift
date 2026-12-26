/// The time to draw each frame at, paced by the display instead of by when the frame callback happened to run.
///
/// Reading the wall clock inside a per-frame callback picks up a millisecond or two of scheduling noise every
/// frame. With a chase camera that noise moves the whole world back and forth (a car at 240 units/s covers
/// 0.5 units per 2 ms), which reads as judder or "tearing", worse at 120 Hz where each frame is shorter.
/// This clock advances by the display's frame interval instead and only leans gently toward the wall clock, so
/// frame-to-frame steps are even while the long-run time still matches the wall clock exactly.
///
/// `wall` may be a match's game time (`SystemClock(timeline:)`), which stands still while the match is paused: the
/// drawn time then stands still too, and runs on from there. While it runs it must run at rate 1: against a
/// slowed timeline (`MatchTimeline.rate`, as Spoon Ball's) each display interval would be too long a step, and the
/// drawn time would run ahead, then stall or jump. To draw by one, scale `frameDelta` by its rate first. Only for
/// drawing: input times and judging read the real clock.
public struct RenderClock: Sendable {
    /// Fraction of the remaining wall-clock error removed each frame (small, so it never shows as a step).
    public static let correction: Double = 0.05
    /// Off by more than this (a hitch, the app was suspended), jump straight to the wall clock.
    public static let snapError: Double = 0.05

    public private(set) var time: Double?
    private var lastWall: Double?
    private var lastDisplay: Double?

    public init() {}

    /// The render time for a frame whose callback read `wall`, `frameDelta` seconds after the previous frame
    /// (the display's interval, e.g. RealityKit's `SceneEvents.Update.deltaTime`; `nil` when unknown). Never
    /// goes backwards.
    public mutating func time(wall: Double, frameDelta: Double?) -> Double {
        guard wall.isFinite else { return time ?? 0 }
        // A running clock never reads the same twice, so this one has stopped (the match is paused): stay put.
        if wall == lastWall, let time { return time }
        lastWall = wall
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

    /// The same from the display's own monotonic frame timestamp (a `TimelineView` date in seconds, or RealityKit's
    /// summed `deltaTime`): its steps are the frame intervals. The same frame drawn again gets the same time.
    public mutating func time(wall: Double, displayTime: Double) -> Double {
        let delta = lastDisplay.map { displayTime - $0 }
        lastDisplay = displayTime
        if delta == 0, let time, abs(wall - time) <= Self.snapError { return time }
        return time(wall: wall, frameDelta: delta)
    }

    public mutating func reset() { self = RenderClock() }
}
