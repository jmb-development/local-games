import Foundation
import GameCore
import RealtimeKit

/// Pure, deterministic animation helpers: every phone draws the same pitch flight and the same play from the
/// records the host sent, timed from when that view arrived on the phone. Kept platform-free so they are tested.
extension Baseball {
    /// The pitch at `time` seconds after its view arrived: `x`, `y` in zone units (like `PitchRecord.x/y`) and
    /// `depth` from 0 (the pitcher's hand) to 1 (the plate); beyond 1 it carries on past the plate.
    public struct PitchPoint: Sendable, Hashable {
        public var x: Double
        public var y: Double
        public var depth: Double
        /// False during the wind-up (the ball is still in the pitcher's hand).
        public var released: Bool
    }

    /// Where the pitcher lets go, in zone units at depth 0.
    public static let releasePoint = Vec2(0.35, 2.4)

    public static func pitchPoint(_ pitch: PitchRecord, at time: Double) -> PitchPoint {
        let u = (time - windup) / pitch.flight
        guard u > 0 else {
            return PitchPoint(x: releasePoint.x, y: releasePoint.y, depth: 0, released: false)
        }
        let clamped = min(u, 1.3)
        let line = Vec2.lerp(releasePoint, Vec2(pitch.x, pitch.y), clamped)
        let bulge = 4 * clamped * (1 - clamped)
        var x = line.x, y = line.y
        switch pitch.kind {
        case .sizzler:
            break
        case .swirl:
            // Sweeps out wide on the side away from its spot, then curls back onto it.
            let side: Double = pitch.x >= 0 ? -1 : 1
            x += side * 1.25 * pitch.breakScale * bulge
        case .simmer:
            // Floats up, then drops onto its spot late.
            y += 0.9 * pitch.breakScale * bulge
        }
        return PitchPoint(x: x, y: y, depth: clamped, released: true)
    }

    /// The ball during a play, `time` seconds after the play's view arrived: field position and height.
    public static func ballInPlay(_ hit: HitRecord, at time: Double) -> (position: Vec2, height: Double) {
        let dir = polar(1, hit.spray)
        let field = Vec2(hit.fieldX, hit.fieldY)
        let caught = !hit.kind.isHit && hit.hang > 0
        let start = 1.0   // spoon height at contact (field units)
        if hit.hang > 0 && time <= hit.hang {
            let u = time / hit.hang
            let landing = caught ? field : dir * hit.distance
            let peak = gravity * hit.hang * hit.hang / 8
            let height = start * (1 - u) + 4 * peak * u * (1 - u)
            return (Vec2.lerp(.zero, landing, u), height)
        }
        if caught {
            // In the glove, then tossed back in to the pitcher.
            let toss = min(max((time - hit.hang - 0.4) / 0.8, 0), 1)
            return (Vec2.lerp(field, fielderHomes[0], toss), 2 + 3 * 4 * toss * (1 - toss))
        }
        if hit.kind == .homeRun {
            // Over the fence and away.
            let u = max(0, time - hit.hang)
            return (dir * (hit.distance + 14 * u), max(0, 2 - 2 * u))
        }
        // Rolling (after a bounce, or a grounder from the start) to where the fielder picks it up.
        let rollStart = hit.hang > 0 ? dir * hit.distance : .zero
        let rollFrom = hit.hang
        if time <= hit.fieldTime {
            let u = (time - rollFrom) / max(0.01, hit.fieldTime - rollFrom)
            let eased = Easing.easeOut(min(max(u, 0), 1))
            let bounce = hit.hang > 0 ? 1.5 * abs(sin(min(u, 1) * .pi * 2)) * (1 - u) : 0.2
            return (Vec2.lerp(rollStart, field, eased), bounce)
        }
        // Thrown: to first on a ground out / double play, otherwise back to second.
        let target = hit.kind == .groundOut || hit.kind == .doublePlay ? basePosition(1) : basePosition(2)
        let throwTime = max(0.3, (target - field).length / throwSpeed)
        let u = min(max((time - hit.fieldTime - 0.25) / throwTime, 0), 1)
        return (Vec2.lerp(field, target, u), 1.5 + 3 * 4 * u * (1 - u))
    }

    /// Fielder `index` during a play (`hit` nil: standing at home position).
    public static func fielderPosition(_ index: Int, hit: HitRecord?, at time: Double) -> Vec2 {
        let home = fielderHomes[index]
        guard let hit, index == hit.fielder else {
            // Covering first on a grounder.
            if let hit, index == 2, hit.fielder != 2, hit.kind == .groundOut || hit.kind == .doublePlay {
                let u = min(max(time / 1.2, 0), 1)
                return Vec2.lerp(home, basePosition(1) + Vec2(-1.5, 0), Easing.easeOut(u))
            }
            return home
        }
        let target = Vec2(hit.fieldX, hit.fieldY)
        let arrive = max(0.3, hit.kind == .homeRun ? hit.hang : hit.fieldTime)
        let u = min(max(time / arrive, 0), 1)
        return Vec2.lerp(home, target, Easing.easeInOut(u))
    }

    /// A point on the base path, `s` bases from home (0 = home, 1 = first, ... 4 = home again).
    public static func basePath(_ s: Double) -> Vec2 {
        let clamped = min(max(s, 0), 4)
        let i = min(Int(clamped), 3)
        return Vec2.lerp(basePosition(i), basePosition((i + 1) % 4), clamped - Double(i))
    }

    /// A runner during a play: starts on `start` (0 = batter at home) and ends on `end` (`HitRecord.runners`).
    /// Returns the base-path parameter and whether they are still on the field (an out fades away).
    public static func runner(start: Int, end: Int, hit: HitRecord, at time: Double) -> (s: Double, out: Bool) {
        let run = hit.duration - 0.8
        let u = min(max(time / max(0.5, run), 0), 1)
        if end == 0 {
            // Out: runs most of the way to the next base, then is tagged.
            return (Double(start) + 0.8 * Easing.easeOut(u), u >= 1)
        }
        return (Double(start) + Double(end - start) * Easing.easeInOut(u), false)
    }
}
