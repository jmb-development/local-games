import Foundation
import RealtimeKit

/// One car's physics step, shared by the host (authoritative, inside `reduce`) and the client (prediction of the
/// local car), so both run exactly the same rules. Car–car collisions are host-only (see `RaceSimulation`).
public enum RacePhysics {
    /// Arcade tuning: 0 → 240 in ~1.4 s, ~170°/s at full lock, gentle enough for young drivers.
    public static let params = CarParams(maxSpeed: 240, acceleration: 170, brake: 480, turnRate: 3.0, drag: 90,
                                         maxReverseSpeed: 80, fullTurnSpeed: 60)
    /// Collision radius of a car.
    public static let carRadius: Double = 11
    /// Off the road, speed is capped at this fraction of `params.maxSpeed`.
    public static let offTrackSpeedFactor: Double = 0.4
    /// Extra deceleration (units/s²) while off the road and above the cap.
    public static let offTrackDrag: Double = 420
    /// Width of the grass strip beyond the road edge; an invisible wall stops cars beyond it.
    public static let grassWidth: Double = 70

    /// Result of `step`.
    public struct Output: Hashable, Sendable {
        /// The car after the step.
        public var car: CarState
        /// Nearest centreline segment (pass it back as the next step's hint).
        public var segment: Int
        /// True when the car's centre is off the road.
        public var offTrack: Bool
    }

    /// How many segments either side of the hint the projection searches (≈ 300+ units of road).
    public static func window(for track: Track) -> Int {
        max(4, track.centerline.segmentCount / 12)
    }

    /// Advances one car by `dt` seconds: `CarModel` driving, then the off-road speed cap and the outer wall.
    /// `segment` is last step's nearest segment (use `nil` for a fresh full search).
    public static func step(_ car: CarState, input: CarInput, track: Track, segment: Int?, dt: Double) -> Output {
        var next = CarModel.step(car, input: input, params: params, dt: dt)
        if !next.position.isFinite || !next.speed.isFinite || !next.heading.isFinite {
            // Never let a bad number escape into a snapshot: put the car back on the road, stopped.
            let proj = track.closestPoint(to: car.position.isFinite ? car.position : .zero)
            let pose = track.pose(atDistance: proj.distanceAlong)
            return Output(car: CarState(position: pose.position, heading: pose.heading, speed: 0),
                          segment: proj.segmentIndex, offTrack: false)
        }
        let proj = project(next.position, track: track, segment: segment)
        let offTrack = proj.distance > track.halfWidth
        if offTrack {
            let cap = params.maxSpeed * offTrackSpeedFactor
            if next.speed > cap {
                next.speed = max(cap, next.speed - offTrackDrag * dt)
            } else if next.speed < -cap {
                next.speed = min(-cap, next.speed + offTrackDrag * dt)
            }
        }
        // Invisible wall at the far edge of the grass: push back and lose speed in proportion to how head-on it was.
        let limit = track.halfWidth + grassWidth - carRadius
        if proj.distance > limit {
            let normal = (proj.point - next.position).normalized
            next.position += normal * (proj.distance - limit)
            let headOn = abs(next.forward.dot(normal))
            next.speed *= 1 - 0.6 * headOn
        }
        return Output(car: next, segment: proj.segmentIndex, offTrack: offTrack)
    }

    /// Nearest centreline point, searching near `segment` when given (so close-together sections never swap).
    public static func project(_ p: Vec2, track: Track, segment: Int?) -> PathProjection {
        if let segment { return track.closestPoint(to: p, nearSegment: segment, window: window(for: track)) }
        return track.closestPoint(to: p)
    }
}
