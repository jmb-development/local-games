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

    /// Where the pitcher lets go, in zone units at depth 0: just above the top of the zone, a touch to the side.
    public static let releasePoint = Vec2(0.3, 1.1)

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

    /// How far the timing ring has closed on the plate, `time` seconds after the pitch view arrived: 0 at the
    /// release, 1 the moment the ball crosses the plate (when to swing), past 1 after. Linear in time, so the ring
    /// closes at a steady speed for each pitch (faster pitches close faster).
    public static func ringClosure(_ pitch: PitchRecord, at time: Double) -> Double {
        (time - windup) / pitch.flight
    }

    /// The ball on its way to a fielding chance's glove spot, `time` seconds after the play began: an arc for a
    /// ball in the air (landing in the glove, about 1.2 up, at `chance.time`), a roll that slows for a grounder.
    public static func ballToGlove(_ chance: FieldChance, at time: Double) -> (position: Vec2, height: Double) {
        let u = Easing.clamp01(time / max(chance.time, 0.01))
        if chance.hang > 0 {
            let peak = gravity * chance.hang * chance.hang / 8
            return (Vec2.lerp(.zero, chance.point, u), 1.0 * (1 - u) + gloveHeight * u + 4 * peak * u * (1 - u))
        }
        return (Vec2.lerp(.zero, chance.point, Easing.easeOut(u)), grounderHeight(u))
    }

    /// Height of a grounder `u` (0 off the spoon ... 1 at the glove) of the way along: it skips a few times, each
    /// hop lower than the last, and is rolling flat (at `rollHeight`) by the time it reaches the glove.
    public static func grounderHeight(_ u: Double) -> Double {
        let v = Easing.clamp01(u)
        let fade = (1 - v) * (1 - v)
        return rollHeight + 1.6 * abs(sin(v * .pi * 3)) * fade
    }

    /// A ball rolling along the table sits this high (its radius, roughly).
    public static let rollHeight = 0.2

    /// Seconds a fielder takes to scoop a ball up into the throwing hand before the throw.
    public static let pickupSeconds = 0.25
    /// Height of the throwing hand (where a picked-up ball sits before the throw).
    public static let throwHeight = 1.5
    /// Seconds a fumbled ball takes to fall from the glove to the table.
    public static let dropSeconds = 0.22

    /// The ball's height at a fielding chance's glove spot `after` seconds past the moment, while the host's call
    /// is still on its way: a ball in the air juggles in the glove; a grounder stays at the glove on the table,
    /// where it arrived (no hop up into the air).
    public static func waitingAtGlove(_ chance: FieldChance, after: Double) -> Double {
        guard chance.hang > 0 else { return grounderHeight(1) }
        return gloveHeight + 0.2 * abs(sin(max(0, after) * 9))
    }

    /// Height of a fielder's glove (field units) where a fielding chance meets the ball.
    public static let gloveHeight = 1.2

    /// The ball during a play, `time` seconds after the play's view arrived: field position and height. A play
    /// that came from a fielding chance follows `ballToGlove` up to the glove, so it matches what every phone drew
    /// while the chance was open.
    public static func ballInPlay(_ hit: HitRecord, at time: Double) -> (position: Vec2, height: Double) {
        if let chance = hit.chance, time <= chance.time { return ballToGlove(chance, at: time) }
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
            // In the glove (where the chance's arc ended, or wherever a ball nobody tapped for came down), then
            // tossed back in to the pitcher, rising from the glove into an arc.
            let held = hit.chance == nil ? 0 : gloveHeight
            let toss = Easing.clamp01((time - hit.hang - 0.35) / 0.7)
            return (Vec2.lerp(field, fielderHomes[0], toss), held + (2 - held) * toss + 3 * 4 * toss * (1 - toss))
        }
        if hit.kind == .homeRun {
            // Down on the cloth beyond the wall, bouncing on away (from where the arc came down, no jump).
            let u = max(0, time - hit.hang)
            return (dir * (hit.distance + 14 * u), 1.2 * abs(sin(u * .pi * 1.6)) * max(0, 1 - u / 1.25))
        }
        // Rolling to where the fielder picks it up: after a bounce, on from a glove that missed it, or from the
        // spoon for a grounder.
        let rollStart: Vec2, rollFrom: Double
        if hit.hang > 0 {
            rollStart = dir * hit.distance
            rollFrom = hit.hang
        } else if let chance = hit.chance {
            rollStart = chance.point
            rollFrom = chance.time
        } else {
            rollStart = .zero
            rollFrom = 0
        }
        if time <= hit.fieldTime {
            let u = Easing.clamp01((time - rollFrom) / max(0.01, hit.fieldTime - rollFrom))
            var bounce = hit.hang > 0 ? 1.5 * abs(sin(u * .pi * 2)) * (1 - u) : rollHeight
            if let chance = hit.chance, hit.fielded == false, chance.hang > 0 {
                // Off the glove: it falls from the glove to the table, then rolls on (no snap down).
                let fall = Easing.clamp01((time - chance.time) / dropSeconds)
                bounce = max(rollHeight, bounce, gloveHeight * (1 - fall * fall))
            }
            // Slowing steadily (it starts at twice its average speed, so the rules time rolls to match).
            let eased = 1 - (1 - u) * (1 - u)
            return (Vec2.lerp(rollStart, field, eased), bounce)
        }
        // Scooped up into the throwing hand (rising from where it was picked up, so it doesn't pop up), then
        // thrown: to first on a ground out / double play, otherwise back to second.
        let target = hit.kind == .groundOut || hit.kind == .doublePlay ? basePosition(1) : basePosition(2)
        let held = time - hit.fieldTime
        if held < pickupSeconds {
            let from = pickupHeight(hit)
            let k = Easing.easeOut(Easing.clamp01(held / pickupSeconds))
            return (field, from + (throwHeight - from) * k)
        }
        let throwTime = max(0.3, (target - field).length / throwSpeed)
        let u = Easing.clamp01((held - pickupSeconds) / throwTime)
        return (Vec2.lerp(field, target, u), throwHeight + 3 * 4 * u * (1 - u))
    }

    /// How high the ball is where the fielder picks it up: the end of the roll (a ball that bounced has settled
    /// on the table; a grounder, or a ball off a glove, rolls at `rollHeight`).
    static func pickupHeight(_ hit: HitRecord) -> Double {
        hit.hang > 0 && hit.fielded != false ? 0 : rollHeight
    }

    /// The batter's own phone, between the swing and the host's play arriving: the ball leaves the spoon along
    /// the preview's line (`ballPreview`, without the host's small random spread), so contact never freezes.
    public static func previewFlight(_ ball: BattedBall, at time: Double) -> (position: Vec2, height: Double) {
        let t = max(0, time)
        let a = ball.launch * .pi / 180
        let along = ball.speed * cos(a) * t
        let height = max(0, 1 + ball.speed * sin(a) * t - gravity * t * t / 2)
        return (polar(along, ball.spray), height)
    }

    /// Fielder `index` during a play. `chance` is a fielding chance still waiting for its tap (or nil; a settled
    /// `hit` carries its own). The chance's fielder runs to the glove spot, arriving with the ball, and after a
    /// fumble chases the ball down; whoever picks up a clean hit runs to it; the first baseman covers the bag on
    /// a grounder. Everyone else stands at home.
    public static func fielderPosition(_ index: Int, hit: HitRecord?, chance pending: FieldChance? = nil,
                                       at time: Double) -> Vec2 {
        let home = fielderHomes[index]
        if let chance = pending ?? hit?.chance, index == chance.fielder {
            let arrive = max(0.3, chance.time - 0.08)
            let toGlove = Vec2.lerp(home, chance.point, Easing.easeInOut(Easing.clamp01(time / arrive)))
            guard let hit, time > chance.time, hit.fielder == index, hit.fielded == false else { return toGlove }
            let u = (time - chance.time) / max(0.3, hit.fieldTime - chance.time)
            return Vec2.lerp(chance.point, Vec2(hit.fieldX, hit.fieldY), Easing.easeInOut(Easing.clamp01(u)))
        }
        guard let hit else { return home }
        // Everyone else stood still while a fielding chance was open (nobody knew how it would end), so on a play
        // that came from one they start moving from the moment the ball reached the glove.
        let start = hit.chance?.time ?? 0
        let since = time - start
        if index == hit.fielder {
            let target = Vec2(hit.fieldX, hit.fieldY)
            let arrive = max(0.3, (hit.kind == .homeRun ? hit.hang : hit.fieldTime) - start)
            return Vec2.lerp(home, target, Easing.easeInOut(Easing.clamp01(since / arrive)))
        }
        // Covering first on a grounder.
        if index == 2, hit.kind == .groundOut || hit.kind == .doublePlay {
            let u = Easing.clamp01(since / 1.2)
            return Vec2.lerp(home, basePosition(1) + Vec2(-1.5, 0), Easing.easeOut(u))
        }
        return home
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
        let u = Easing.clamp01(time / max(0.5, run))
        // From where they stood: a runner on base was leading off the bag.
        let from = Double(start) + leadOff(base: start)
        if end == 0 {
            // Out: runs most of the way to the next base, then is tagged.
            return (from + (Double(start) + 0.8 - from) * Easing.easeOut(u), u >= 1)
        }
        return (from + (Double(end) - from) * Easing.easeInOut(u), false)
    }

    /// A runner while a fielding chance is still open: everyone breaks for the next base, cautiously, until the
    /// play is settled (`runner` takes over from about the same spot).
    public static func pendingRunner(start: Int, at time: Double) -> Double {
        Double(start) + max(leadOff(base: start), min(0.45, max(0, time) * 0.22))
    }

    /// How far (in bases along the path) a runner waiting on `base` stands off the bag toward the next one: far
    /// enough that, seen from behind home in every shot, they stand beside the fielder there rather than in front
    /// of them (first and third: a quarter of the way, clear of the corner infielder; second: an eighth, between
    /// the short-stop and the second baseman).
    public static func leadOff(base: Int) -> Double {
        switch base {
        case 1, 3: return 0.25
        case 2: return 0.12
        default: return 0
        }
    }
}
