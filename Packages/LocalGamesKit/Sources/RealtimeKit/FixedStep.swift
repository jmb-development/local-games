import Foundation

/// Turns variable frame/tick durations into a whole number of fixed-size simulation steps
/// ("fix your timestep"), so physics is deterministic and frame-rate independent.
///
///     // In a real-time reducer (State keeps `var stepper = FixedStep(rate: 60)`):
///     case let .tick(elapsed):
///         state.stepper.advance(by: elapsed) { _, dt in simulate(&state.world, dt) }
///
/// Leftover time stays in `accumulator`; `alpha` (0..<1) is how far the real clock is between the last two
/// simulated states, for render interpolation. At most `maxSteps` run per `advance`; any further backlog is
/// dropped (counted in `droppedTime`) so a long stall cannot trigger a "spiral of death".
///
/// Codable/Hashable so it can live inside a game's `State`.
public struct FixedStep: Hashable, Codable, Sendable {
    /// Seconds of simulated time per step.
    public let dt: Double
    /// Upper bound on steps run by a single `advance`.
    public let maxSteps: Int
    /// Unsimulated time carried to the next `advance`, in `[0, dt)`.
    public private(set) var accumulator: Double
    /// Total steps run since creation (or `reset`). Use it as the snapshot tick number.
    public private(set) var tick: Int
    /// Total time discarded because a single `advance` exceeded `maxSteps`.
    public private(set) var droppedTime: Double

    /// Result of one `advance(by:)`.
    public struct Advance: Hashable, Sendable {
        /// How many fixed steps the caller must run now.
        public var steps: Int
        /// Tick number of the first of those steps (they are `firstTick ..< firstTick + steps`).
        public var firstTick: Int
        /// Interpolation factor in `[0, 1)` between the previous and the latest simulated state.
        public var alpha: Double
        /// Time thrown away by this call because of the `maxSteps` cap (0 normally).
        public var droppedTime: Double
    }

    /// Creates an accumulator with step size `dt` seconds (must be > 0) and a per-advance cap (at least 1).
    public init(dt: Double, maxSteps: Int = 5) {
        precondition(dt > 0 && dt.isFinite, "FixedStep.dt must be a positive, finite number of seconds")
        self.dt = dt
        self.maxSteps = max(1, maxSteps)
        self.accumulator = 0
        self.tick = 0
        self.droppedTime = 0
    }

    /// Creates an accumulator that steps `rate` times per second (e.g. `60`).
    public init(rate: Double, maxSteps: Int = 5) {
        precondition(rate > 0 && rate.isFinite, "FixedStep.rate must be a positive, finite rate in Hz")
        self.init(dt: 1 / rate, maxSteps: maxSteps)
    }

    /// Interpolation factor in `[0, 1)`: `accumulator / dt`.
    public var alpha: Double {
        guard dt > 0 else { return 0 }
        return min(max(accumulator / dt, 0), 1)
    }

    /// Simulated time so far: `tick × dt`.
    public var simulatedTime: Double { Double(tick) * dt }

    /// Adds `elapsed` seconds (negative or non-finite values count as 0) and returns how many steps to run.
    /// Accumulated time within a billionth of a step of `dt` counts as a full step, so e.g. three ticks of
    /// `dt / 3` reliably produce exactly one step despite floating-point rounding.
    public mutating func advance(by elapsed: Double) -> Advance {
        let first = tick
        guard dt > 0 else { return Advance(steps: 0, firstTick: first, alpha: 0, droppedTime: 0) }
        if elapsed.isFinite, elapsed > 0 { accumulator += elapsed }
        let epsilon = dt * 1e-9
        var steps = 0
        while accumulator + epsilon >= dt && steps < maxSteps {
            accumulator -= dt
            steps += 1
        }
        var dropped = 0.0
        if accumulator + epsilon >= dt {
            // Over the cap: discard whole steps, keep the fractional remainder for a meaningful alpha.
            let whole = ((accumulator + epsilon) / dt).rounded(.down)
            dropped = whole * dt
            accumulator -= dropped
            droppedTime += dropped
        }
        if accumulator < 0 { accumulator = 0 }
        tick += steps
        return Advance(steps: steps, firstTick: first, alpha: alpha, droppedTime: dropped)
    }

    /// Adds `elapsed` and calls `step(tick, dt)` once per fixed step, in order. Returns `alpha`.
    /// The step count is committed before the first call, so if `step` throws the remaining steps are skipped.
    @discardableResult
    public mutating func advance(by elapsed: Double, _ step: (_ tick: Int, _ dt: Double) throws -> Void) rethrows -> Double {
        let result = advance(by: elapsed)
        let dt = self.dt
        for i in 0..<result.steps {
            try step(result.firstTick + i, dt)
        }
        return result.alpha
    }

    /// Clears the accumulator, tick counter and dropped-time total.
    public mutating func reset() {
        accumulator = 0
        tick = 0
        droppedTime = 0
    }
}
