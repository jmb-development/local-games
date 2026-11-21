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

    /// Where the pitcher lets go (`releaseWorld`), in zone units at depth 0: beside the pitcher on the first-base
    /// side, at shoulder height, above the top of the zone's middle.
    public static var releasePoint: Vec2 {
        let s = Double(SpoonBallFraming.zoneScale)
        return Vec2(releaseWorld.x / s, (releaseWorld.y - Double(SpoonBallFraming.zoneY)) / s)
    }

    /// The pitch's flight (`PitchFlight`) in zone units: from the hand to the plate (depth 1, exactly the record's
    /// `x`, `y`) and on a little past it (0.3 of the flight's time). Depth is the flight's own, so it eases into the
    /// plate (`PitchFlight.progress`): 0.55 halfway in time. The timing ring (`ringClosure`) still closes evenly in
    /// time.
    public static func pitchPoint(_ pitch: PitchRecord, at time: Double) -> PitchPoint {
        let u = (time - windup) / pitch.flight
        guard u > 0 else {
            return PitchPoint(x: releasePoint.x, y: releasePoint.y, depth: 0, released: false)
        }
        // Timed from the plate on the pitch clock, so it is exactly on the record's spot at `plateTime`.
        let toPlate = u >= 1.3 ? 0.3 * pitch.flight : time - pitch.plateTime
        let d = PitchFlight(pitch).offset(fromPlate: toPlate)
        let s = Double(SpoonBallFraming.zoneScale)
        // The plate is at z = 0 and the hand at `releaseWorld.z`, so depth is 1 less the share of that still to go.
        return PitchPoint(x: pitch.x + d.x / s, y: pitch.y + d.y / s, depth: 1 + d.z / -releaseWorld.z,
                          released: true)
    }

    /// How far the timing ring has closed on the plate, `time` seconds after the pitch view arrived: 0 at the
    /// release, 1 the moment the ball crosses the plate (when to swing), past 1 after. Linear in time, so the ring
    /// closes at a steady speed for each pitch (faster pitches close faster).
    public static func ringClosure(_ pitch: PitchRecord, at time: Double) -> Double {
        (time - windup) / pitch.flight
    }

    /// The ball on its way to a fielding chance's glove spot, `time` seconds after the play began: an arc for a
    /// ball in the air (landing in the glove, about 1.2 up, at `chance.time`), a roll that slows for a grounder.
    /// With real flight (`chance.flight`), the ball flies its own flight (`flightToGlove`).
    public static func ballToGlove(_ chance: FieldChance, at time: Double) -> (position: Vec2, height: Double) {
        if let launch = chance.flight { return flightToGlove(chance, ballFlight(launch), at: time) }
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
        // Real flight: held at the height the glove met it (where the flight was at the moment), so nothing jumps.
        let met = chance.flight.map { ballFlight($0).height(at: chance.time) }
        guard chance.hang > 0 else { return met ?? grounderHeight(1) }
        return (met ?? gloveHeight) + 0.2 * abs(sin(max(0, after) * 9))
    }

    /// Seconds after the play began before its call shows on the phones: once the ball lands, is caught or
    /// fielded, or a throw reaches its base; just after the ball reaches the glove spot for a fielding chance
    /// settled either way, a foul pop-up nobody caught (`PublicView.foul`) included, so a try that missed early
    /// doesn't call the ball foul while it is still on its way up; never while a chance is open.
    public static func callRevealTime(_ view: PublicView) -> Double {
        guard let hit = view.hit else {
            if let foul = view.foul { return foul.time + 0.2 }
            return view.chance == nil ? 0.2 : .infinity
        }
        if let plan = throwTimeline(hit) { return plan.arrive }
        if let chance = hit.chance { return chance.time + 0.2 }
        return hit.kind.isHit ? max(0.5, min(hit.hang, hit.fieldTime)) : max(0.5, hit.hang > 0 ? hit.hang : hit.fieldTime)
    }

    /// Height of a fielder's glove (field units) where a fielding chance meets the ball.
    public static let gloveHeight = 1.2

    /// The ball during a play, `time` seconds after the play's view arrived: field position and height. A play
    /// that came from a fielding chance follows `ballToGlove` up to the glove, so it matches what every phone drew
    /// while the chance was open.
    public static func ballInPlay(_ hit: HitRecord, at time: Double) -> (position: Vec2, height: Double) {
        if let chance = hit.chance, time <= chance.time { return ballToGlove(chance, at: time) }
        if let plan = throwTimeline(hit), let chance = hit.chance, let choice = hit.choice {
            return thrownBall(plan, chance: chance, choice: choice, at: time)
        }
        if let launch = hit.flightLaunch { return flightInPlay(hit, ballFlight(launch), at: time) }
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
        if ball.real {
            let q = ballFlight(BallLaunch(speed: ball.speed, launch: ball.launch, spray: ball.spray)).position(at: t)
            return (Vec2(q.x, q.y), q.z)
        }
        let a = ball.launch * .pi / 180
        let along = ball.speed * cos(a) * t
        let height = max(0, 1 + ball.speed * sin(a) * t - gravity * t * t / 2)
        return (polar(along, ball.spray), height)
    }

    /// Fielder `index` during a play. `chance` is a fielding chance still waiting for its tap (or nil; a settled
    /// `hit` carries its own), and `choice` a throw choice still waiting for its pick (a settled `hit` carries
    /// that too). The chance's fielder runs to the glove spot, arriving with the ball, and after a fumble chases
    /// the ball down; whoever picks up a clean hit runs to it; while a throw is picked a fielder goes to cover
    /// each base that is a target (`coverer`) and stays there; otherwise the first baseman covers the bag on a
    /// grounder. Everyone else stands at home. `held`: how far this phone had drawn the open choice when the
    /// settled play arrived (`BaseballClient.heldUntil`); the covering fielders never go back from there.
    /// `route`: how the chance's fielder was steered (`steeredPosition`; nil: the settled `hit`'s own, or none),
    /// so a steered fielder runs where the player sent them and chases a drop from where they ended up.
    ///
    /// On a live play (base running, `covers` from `RunPlay.covers`) the bases are covered from contact instead:
    /// each covering fielder runs from their spot to their bag at fielder speed and stands on it
    /// (`LiveCovers.position`), the same on every phone and on the host's clock for the outs (`LiveCovers.onBag`).
    public static func fielderPosition(_ index: Int, hit: HitRecord?, chance pending: FieldChance? = nil,
                                       choice pendingChoice: ThrowChoice? = nil, held: Double = 0,
                                       route: [ChaseMark]? = nil, covers: LiveCovers? = nil,
                                       at time: Double) -> Vec2 {
        // Never into the outfield wall: a ball taken or stopped at the wall is played from just inside it.
        insideWall(fielderRun(index, hit: hit, chance: pending, choice: pendingChoice, held: held, route: route,
                              covers: covers, at: time))
    }

    private static func fielderRun(_ index: Int, hit: HitRecord?, chance pending: FieldChance?,
                                   choice pendingChoice: ThrowChoice?, held: Double, route: [ChaseMark]?,
                                   covers: LiveCovers?, at time: Double) -> Vec2 {
        let home = fielderHomes[index]
        if let chance = pending ?? hit?.chance, index == chance.fielder {
            let path = route ?? hit?.route ?? []
            // A lay-out (`layoutSlide`) carries the fielder out along the ground toward the ball.
            let toGlove = steeredPosition(route: path, fielder: index, chance: chance, at: time)
                + layoutSlide(route: path, chance: chance, at: time)
            guard let hit, time > chance.time, hit.fielder == index, hit.fielded == false else { return toGlove }
            // After a missed dive or lay-out they are up (`diveUpAt`) before chasing the ball down: never slid
            // along the ground lying down.
            let up = diveUpAt(chance, pickup: hit.fieldTime) - chance.time
            let u = (time - chance.time - up) / max(0.3, hit.fieldTime - chance.time - up)
            let from = steeredPosition(route: path, fielder: index, chance: chance, at: chance.time)
                + layoutSlide(route: path, chance: chance, at: chance.time)
            return Vec2.lerp(from, Vec2(hit.fieldX, hit.fieldY), Easing.easeInOut(Easing.clamp01(u)))
        }
        if covers == nil, let choice = pendingChoice ?? hit?.choice, let chance = pending ?? hit?.chance,
           let base = choice.targets.first(where: { coverer(of: $0, fielder: chance.fielder) == index }) {
            let u = Easing.clamp01((max(time, held) - choice.opens) / coverSeconds)
            return Vec2.lerp(home, coverSpot(base), Easing.easeInOut(u))
        }
        let pickup = hit.map { index == $0.fielder } ?? false
        if let covers, !pickup, let spot = covers.position(index, at: time) { return spot }
        guard let hit else { return home }
        // Everyone else stood still while a fielding chance was open (nobody knew how it would end), so on a play
        // that came from one they start moving from the moment the ball reached the glove.
        let start = hit.chance?.time ?? 0
        let since = time - start
        if index == hit.fielder {
            let target = Vec2(hit.fieldX, hit.fieldY)
            let arrive = max(0.3, (hit.kind == .homeRun ? hit.hang : hit.fieldTime) - start)
            // On a live play a fielder sent for a loose ball leaves their bag from where the cover run had them.
            let from = covers.flatMap { liveCoverPosition(index, ball: $0.ball, at: start) } ?? home
            return Vec2.lerp(from, target, Easing.easeInOut(Easing.clamp01(since / arrive)))
        }
        // Covering first on a grounder (a play with a throw choice has its own cover, above).
        if covers == nil, index == 2, hit.choice == nil, hit.kind == .groundOut || hit.kind == .doublePlay {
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
    /// Returns the base-path parameter and whether they are still on the field (an out fades away). `held`: on a
    /// throw play, how far this phone had drawn the open choice when the settled play arrived
    /// (`BaseballClient.heldUntil`); the runners hold there rather than go back.
    /// Any other play is run at the rules' own pace (`settledRun`), not fitted to the play's length: the batter is
    /// on first at `runnerToFirst` and on each base after `baseRunSeconds` later, as `flightBases` counts them.
    public static func runner(start: Int, end: Int, hit: HitRecord, held: Double = 0,
                              at time: Double) -> (s: Double, out: Bool) {
        if let plan = throwTimeline(hit) {
            return thrownRunner(start: start, end: end, hit: hit, plan: plan, held: held, at: time)
        }
        if hit.kind == .homeRun, end == 4 { return (homeRunTrot(start: start, hit: hit, at: time), false) }
        let run = settledRun(start: start, end: end, hit: hit)
        let s = run.at(time)
        guard end == 0 else { return (s, false) }
        return (s, time >= settledOutAt(run, hit: hit))
    }

    /// When a runner who is out on a settled play (`runner`, `end` 0) is put out: as the old play had it
    /// (`baseDuration - 0.8`, the ball beating them there), or once they have stopped if that is later; but always
    /// `outBeat` before the play ends, so every out is seen made, never a runner who just isn't there at the next
    /// pitch. One still on the way then (the out runner's run isn't in the play's length) is put out on the way.
    static func settledOutAt(_ run: SettledRun, hit: HitRecord) -> Double {
        min(max(run.knots.last?.t ?? 0, hit.baseDuration - outBeat), hit.duration - outBeat)
    }

    /// Seconds before a settled play ends that its outs are made, at the latest.
    public static let outBeat = 0.8

    /// A runner's path on a settled play (no throw picked, not a home run's trot), as knots (play-clock second,
    /// bases) joined by straight runs at a runner's pace.
    public struct SettledRun: Sendable, Hashable {
        public var knots: [(t: Double, s: Double)]

        public static func == (a: SettledRun, b: SettledRun) -> Bool {
            a.knots.count == b.knots.count && zip(a.knots, b.knots).allSatisfy { $0.t == $1.t && $0.s == $1.s }
        }
        public func hash(into hasher: inout Hasher) {
            for k in knots {
                hasher.combine(k.t)
                hasher.combine(k.s)
            }
        }

        /// Where on the base path at play-clock `time`.
        public func at(_ time: Double) -> Double {
            guard let first = knots.first else { return 0 }
            if time <= first.t { return first.s }
            for k in 1..<knots.count where time <= knots[k].t {
                let a = knots[k - 1], b = knots[k]
                return b.t > a.t ? a.s + (b.s - a.s) * (time - a.t) / (b.t - a.t) : b.s
            }
            return knots[knots.count - 1].s
        }

        /// When the path first reaches `s` (nil: it never does).
        public func reaches(_ s: Double) -> Double? {
            guard let first = knots.first else { return nil }
            if abs(first.s - s) < 1e-9 { return first.t }
            for k in 1..<max(knots.count, 1) {
                let a = knots[k - 1], b = knots[k]
                if (a.s - s) * (b.s - s) <= 0, abs(b.s - a.s) > 1e-12 {
                    return a.t + (b.t - a.t) * (s - a.s) / (b.s - a.s)
                }
            }
            return nil
        }
    }

    /// Where the batter is `time` seconds into a play by the rules' clock: off at `trotStart`, on first at
    /// `runnerToFirst` (the force races, `forceMargin`), then a base every `baseRunSeconds` (`flightBases`).
    public static func batterRun(at time: Double) -> Double {
        guard time > trotStart else { return 0 }
        if time <= runnerToFirst { return (time - trotStart) / (runnerToFirst - trotStart) }
        return 1 + (time - runnerToFirst) / baseRunSeconds
    }

    /// When the rules have the batter on `base` (the clock `flightBases` decides extra bases by).
    public static func batterReaches(_ base: Int) -> Double {
        runnerToFirst + Double(base - 1) * baseRunSeconds
    }

    /// A runner's path on a settled play (`runner`): from where they were when the play was settled (the ball at
    /// the glove on a fielding chance, `pendingRunner`; contact otherwise), the batter on the rules' clock
    /// (`batterRun`), a runner on base breaking to reach the next base when the forced runners do
    /// (`runnerToFirst`, as the force races count them, never faster than a sprint) and on at `runnerSpeed`; anyone
    /// who has to go back (a runner held by a catch, a batter who rounded first) goes back at `runnerSpeed`. An out
    /// runs most of the way to the next base (or stops where the catch found them).
    public static func settledRun(start: Int, end: Int, hit: HitRecord) -> SettledRun {
        let d = hit.chance?.time ?? 0
        let s0 = pendingRunner(start: start, at: d)
        let goal = end == 0 ? max(s0, Double(start) + 0.8) : Double(end)
        var knots: [(t: Double, s: Double)] = [(d, s0)]
        if goal < s0 - 1e-9 {
            knots.append((d + (s0 - goal) / runnerSpeed, goal))
            return SettledRun(knots: knots)
        }
        guard goal > s0 + 1e-9 else { return SettledRun(knots: knots) }
        if start == 0 {
            // The rules' clock, from where the batter got to (exactly it unless they waited off it on a long fly).
            var t = d, s = s0
            if s < 1 {
                let next = min(goal, 1.0)
                t = max(t, trotStart) + (next - s) * (runnerToFirst - trotStart)
                s = next
                knots.append((t, s))
            }
            if goal > s + 1e-9 { knots.append((t + (goal - s) * baseRunSeconds, goal)) }
            return SettledRun(knots: knots)
        }
        let next = Double(start + 1)
        let breakSpeed = min(runnerSpeed, max(0, next - s0) / max(0.5, runnerToFirst - d))
        var t = d, s = s0
        if breakSpeed > 1e-9, s < next {
            let leg = min(goal, next)
            t += (leg - s) / breakSpeed
            s = leg
            knots.append((t, s))
        }
        if goal > s + 1e-9 { knots.append((t + (goal - s) / runnerSpeed, goal)) }
        return SettledRun(knots: knots)
    }

    /// The last moment anyone is still running on a settled play (`settledRun`), nil for a throw play or a home
    /// run (timed their own way).
    static func settledRunEnd(_ hit: HitRecord) -> Double? {
        guard hit.kind != .homeRun, throwTimeline(hit) == nil else { return nil }
        var last: Double?
        for start in 0..<4 where hit.runners.indices.contains(start) && hit.runners[start] > 0 {
            let run = settledRun(start: start, end: hit.runners[start], hit: hit)
            last = max(last ?? 0, run.knots.last?.t ?? 0)
        }
        return last
    }

    /// A runner while a fielding chance is still open. The batter runs it out from the swing on the rules' clock
    /// (`batterRun`), rounding first (`pendingBatterTop`) on a ball still in the air; while a throw is being picked
    /// (`holdFrom`, the choice opening) they stand where they had got to, as the race clock stands still. Runners
    /// on base break for the next base cautiously. `runner` takes over from the same spot.
    public static func pendingRunner(start: Int, at time: Double, holdFrom: Double? = nil) -> Double {
        if start == 0 { return min(batterRun(at: min(time, holdFrom ?? time)), pendingBatterTop) }
        return Double(start) + max(leadOff(base: start), min(0.45, max(0, time) * 0.22))
    }

    /// How far past first the batter rounds the bag while a ball is still in the air.
    public static let pendingBatterTop = 1.35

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

// MARK: - The home run trot

/// On a home run nobody is in a hurry: every runner jogs the bases (first, second, third, home) at one steady
/// pace, so the gaps between them never close and they cross the plate in order, the runner from third first and
/// the batter last. The trot fits the play the host times (`HitRecord.duration`): the batter sets off when the
/// swing is over (`trotStart`), touches home `trotSettle` before the play ends and stands on the plate for that
/// beat. A home run's play lasts as long as the batter's trot takes at `trotJog` (`homeRunLength`), so the next
/// pitch waits for it: the play used to last only as long as the ball (at most 5 s), which asked for a trot of
/// over a base a second, faster than the scene's runners are ever drawn (`Follower.runner`'s top, 1.35 x
/// `runnerSpeed`); the drawn batter fell behind and was still rounding third when the next pitch came. Runners already on base set off at once from their lead-off. Pure and deterministic, on
/// the same play clock as the rest of the play, so every phone draws the same trot.
extension Baseball {
    /// Play-clock seconds when the batter sets off: the swing has finished (the scene stops drawing the batter in
    /// the box at the same moment).
    public static let trotStart = 0.35
    /// The beat the batter stands on the plate before the play ends. It also covers a call that delivers the next
    /// view a little sooner after the play than it delivered the play itself.
    public static let trotSettle = 0.45
    /// Seconds a runner takes to get up to pace from standing.
    public static let trotRamp = 0.4
    /// A home run's jog (bases a second): 1.3 times a runner's full stride (`runnerSpeed`), 0.62, so a base in
    /// 1.6 s (2.1 s seen at `pace`): the pace the playtest liked, which is what the scene drew (its runners' top,
    /// `Follower.runner`, is 1.35 times the stride), now just under that top, so the drawn trot keeps up with the
    /// rules' one all the way home.
    public static var trotJog: Double { 1.3 * runnerSpeed }
    /// How long a home run's play lasts (play-clock seconds): the batter's trot at `trotJog` (from `trotStart`, up
    /// to pace over `trotRamp`) and the beat on the plate (`trotSettle`): 7.45 (9.9 s seen).
    public static var homeRunLength: Double { trotStart + 4 / trotJog + trotRamp / 2 + trotSettle }

    /// Seconds from the batter setting off to touching home: the rest of the play.
    public static func trotSeconds(_ hit: HitRecord) -> Double {
        max(1, hit.duration - trotStart - trotSettle)
    }

    /// The trot's pace in bases per second, the same for every runner: just quick enough for the batter's four
    /// bases to fit the play (about 1.0 to 1.2 for the home runs the rules make, whose plays last 4.3 to 5 s).
    public static func trotPace(_ hit: HitRecord) -> Double {
        4 / (trotSeconds(hit) - trotRamp / 2)
    }

    /// When runner `start` (0 = the batter) sets off: runners on base at once, the batter at `trotStart`.
    public static func trotDelay(start: Int) -> Double {
        start == 0 ? trotStart : 0
    }

    /// Bases covered `t` seconds after setting off at `pace`: an even speed-up over `trotRamp`, then a steady jog.
    static func trotDistance(_ t: Double, pace: Double) -> Double {
        guard t > 0 else { return 0 }
        if t < trotRamp { return pace * t * t / (2 * trotRamp) }
        return pace * (t - trotRamp / 2)
    }

    /// A runner on a home run, `time` seconds into the play: where on the base path (`basePath`) they are, from
    /// their lead-off (home for the batter) to home again (4), where they stop.
    public static func homeRunTrot(start: Int, hit: HitRecord, at time: Double) -> Double {
        let from = Double(start) + leadOff(base: start)
        return min(4, from + trotDistance(time - trotDelay(start: start), pace: trotPace(hit)))
    }

    /// Play-clock seconds when runner `start` touches home on a home run (the batter: `duration - trotSettle`).
    public static func trotHome(start: Int, hit: HitRecord) -> Double {
        let pace = trotPace(hit)
        let left = 4 - (Double(start) + leadOff(base: start))
        let ramp = pace * trotRamp / 2
        let t = left <= ramp ? (2 * trotRamp * left / pace).squareRoot() : left / pace + trotRamp / 2
        return trotDelay(start: start) + t
    }

    /// How high a jogging runner bobs (field units) on a home run: a small hop with every stride while they are
    /// on their way, nothing standing still (before setting off and once home).
    public static func trotBob(start: Int, hit: HitRecord, at time: Double) -> Double {
        let t = time - trotDelay(start: start)
        guard t > 0, time < trotHome(start: start, hit: hit) else { return 0 }
        let strides = 2.6
        return 0.3 * min(1, t / trotRamp) * abs(sin(.pi * strides * t))
    }

    /// Whether a runner who has crossed the plate stays on it: the batter of a home run waits there for the end
    /// of the play (everyone else steps off the field as they score).
    public static func staysOnPlate(start: Int, hit: HitRecord) -> Bool {
        hit.kind == .homeRun && start == 0
    }
}

// MARK: - The throw

extension Baseball {
    /// A throw's timeline on the play clock: it leaves the fielder at `from` at `start` and reaches base `base`
    /// at `arrive`; a double play goes on from second (`relayStart`) to first (`relayArrive`).
    public struct ThrowTimeline: Sendable, Hashable {
        public var from: Vec2
        public var base: Int
        public var start: Double
        public var arrive: Double
        public var relayStart: Double?
        public var relayArrive: Double?
        /// The base the ball goes on to (first on the old play's double play; any base on a live play).
        public var relayBase: Int = 1
        /// Where a wide throw lands instead of the bag (`HitRecord.wide`); nil for a throw into the glove there.
        public var miss: Vec2? = nil

        /// Where the throw comes down: the bag, or beside it for a wide one.
        public var target: Vec2 { miss ?? Baseball.basePosition(base) }

        /// When the ball reaches its last base.
        public var end: Double { relayArrive ?? arrive }
    }

    /// The pivot at second before the relay to first on a double play.
    public static let relayPivot = 0.3
    /// Seconds a fielder takes to get to the bag they cover, from when the throw choice opens.
    public static let coverSeconds = 0.7
    /// The shortest time from the throw to the runners being on their bases, and the beat after everything has
    /// arrived before the next pitch (so the call reads).
    public static let throwRunMinimum = 0.5
    public static let throwSettle = 1.2

    /// Seconds the ball is drawn in the air from `from` to `base` (the races in `forceMargin` and `tagUpMargin`
    /// count the same distance; the drawn flight is never shorter than 0.3 s, so a short toss still reads).
    public static func throwFlight(from: Vec2, to base: Int) -> Double {
        max(0.3, (basePosition(base) - from).length / throwSpeed)
    }

    /// The throw on a play that waited on a throw choice, or nil for any other play.
    public static func throwTimeline(_ hit: HitRecord) -> ThrowTimeline? {
        guard let base = hit.throwTo, let start = hit.throwAt, let chance = hit.chance else { return nil }
        let arrive = start + throwFlight(from: chance.point, to: base)
        var plan = ThrowTimeline(from: chance.point, base: base, start: start, arrive: arrive)
        if hit.wide == true { plan.miss = wideThrowMiss(from: chance.point, to: base) }
        if let relayBase = hit.relayBase, hit.relayTo != nil {
            // A live play's throw on, from the bag the ball went to, when the host made it.
            let start = hit.relayAt ?? arrive + relayPivot
            plan.relayBase = relayBase
            plan.relayStart = start
            plan.relayArrive = start + throwFlight(from: basePosition(base), to: relayBase)
        } else if hit.relayBase != nil {
            if chance.flight != nil {
                // Real flight: the double-play rule's relay (`relayArrival`, as `turnMargin`), held at second for
                // the turn, so the ball reaches first just as the batter is out there.
                let across = throwFlight(from: basePosition(2), to: 1)
                plan.relayArrive = relayArrival(from: chance.point, thrown: start, realFlight: true)
                plan.relayStart = max(arrive, plan.relayArrive! - across)
            } else {
                let relay = arrive + relayPivot
                plan.relayStart = relay
                plan.relayArrive = relay + throwFlight(from: basePosition(2), to: 1)
            }
        }
        return plan
    }

    /// When a double play's relay reaches first (play clock): the ball thrown at `thrown` from `from` to second,
    /// turned there and thrown across. With real flight it is the double-play rule's relay (`turnMargin`: the feed,
    /// `doublePlayTurn`, the throw across), so the drawn relay reaches first exactly when `turnsTwo` says; with the
    /// rules table, the quick pivot (`relayPivot`).
    static func relayArrival(from: Vec2, thrown: Double, realFlight: Bool) -> Double {
        if realFlight {
            return thrown + (basePosition(2) - from).length / throwSpeed + doublePlayTurn
                + (basePosition(1) - basePosition(2)).length / throwSpeed
        }
        return thrown + throwFlight(from: from, to: 2) + relayPivot + throwFlight(from: basePosition(2), to: 1)
    }

    /// Where a wide throw to `base` from `from` comes down: past the bag and off to one side of it (the same on
    /// every phone), clear of the fielder covering it, so the miss is plain to see.
    public static func wideThrowMiss(from: Vec2, to base: Int) -> Vec2 {
        let bag = basePosition(base)
        let along = (bag - from).length > 0.01 ? (bag - from).normalized : Vec2(0, 1)
        let side = Vec2(-along.y, along.x)
        return bag + along * wideThrowPast + side * wideThrowAside
    }

    /// How far past the bag and how far to its side a wide throw lands (metres).
    public static let wideThrowPast = 3.0
    public static let wideThrowAside = 3.5
    /// A wide throw's drop to the grass once it is down (seconds), and the height it rests at there.
    public static let wideThrowDrop = 0.35
    public static let wideThrowRest = 0.12

    /// The ball's height at a fielding chance's glove spot while its throw is being picked: as it waited at the
    /// glove (`waitingAtGlove`) until the pick opened, then lifted into the throwing hand (`throwHeight`) over
    /// `pickupSeconds`. Every phone draws this from the throw choice, and the settled play draws the same up to
    /// the throw, so nothing jumps.
    public static func ballAwaitingThrow(_ chance: FieldChance, choice: ThrowChoice, at time: Double) -> Double {
        let waiting = waitingAtGlove(chance, after: time - chance.time)
        let k = Easing.easeOut(Easing.clamp01((time - choice.opens) / pickupSeconds))
        return waiting + (throwHeight - waiting) * k
    }

    /// The ball's height after a fielding chance's glove spot, before the play is settled: waiting there for the
    /// call, or held for the throw once a throw choice is open.
    public static func ballAfterGlove(_ chance: FieldChance, choice: ThrowChoice?, at time: Double) -> Double {
        guard let choice else { return waitingAtGlove(chance, after: time - chance.time) }
        return ballAwaitingThrow(chance, choice: choice, at: time)
    }

    /// The ball on a play with a throw (after the glove): held at the glove spot until the throw, then on an arc
    /// into the glove at the base, and on a double play a moment there before the relay to first; then held at
    /// the bag.
    static func thrownBall(_ plan: ThrowTimeline, chance: FieldChance, choice: ThrowChoice, at time: Double)
        -> (position: Vec2, height: Double) {
        if time <= plan.start { return (chance.point, ballAwaitingThrow(chance, choice: choice, at: time)) }
        let target = plan.target
        if time <= plan.arrive {
            let lift = ballAwaitingThrow(chance, choice: choice, at: plan.start)
            return arc(from: plan.from, lift, to: target, flight: plan.arrive - plan.start, elapsed: time - plan.start)
        }
        if let relay = plan.relayStart, let relayArrive = plan.relayArrive, time > relay {
            let first = basePosition(plan.relayBase)
            if time <= relayArrive {
                return arc(from: target, gloveHeight, to: first, flight: relayArrive - relay, elapsed: time - relay)
            }
            return (first, gloveHeight)
        }
        if plan.miss != nil {
            // Wide: nobody's glove there, so it drops to the grass beside the bag and stays.
            let k = Easing.easeIn(Easing.clamp01((time - plan.arrive) / wideThrowDrop))
            return (target, gloveHeight + (wideThrowRest - gloveHeight) * k)
        }
        return (target, gloveHeight)
    }

    /// A throw `elapsed` seconds into a `flight`-second arc from `from` (at height `h0`) into a glove at `to`: it
    /// loops higher the longer it is in the air.
    static func arc(from: Vec2, _ h0: Double, to: Vec2, flight: Double, elapsed: Double)
        -> (position: Vec2, height: Double) {
        let u = Easing.clamp01(elapsed / max(flight, 0.01))
        let loop = 1 + 1.5 * flight
        return (Vec2.lerp(from, to, u), h0 + (gloveHeight - h0) * u + loop * 4 * u * (1 - u))
    }

    /// Who takes the throw at `base`: the first baseman at first, the short-stop at second, the third baseman at
    /// third and the catcher at home; the second baseman covers first or second when the first baseman or the
    /// short-stop has the ball, and the short-stop covers third when the third baseman does.
    public static func coverer(of base: Int, fielder: Int) -> Int {
        switch base {
        case 1: return fielder == 2 ? 3 : 2
        case 2: return fielder == 4 ? 3 : 4
        case 3: return fielder == 5 ? 4 : 5
        default: return 1
        }
    }

    /// Where the fielder covering `base` stands to take the throw: on the bag, a foot on its infield side
    /// (`coverOffset` from its middle, inside the plate's `SpoonBallPieces.baseRadius` of 1.2), clear of a runner
    /// standing on its middle.
    public static func coverSpot(_ base: Int) -> Vec2 {
        switch base {
        case 1: return basePosition(1) + Vec2(-coverOffset, 0)
        case 2: return basePosition(2) + Vec2(0, -coverOffset)
        case 3: return basePosition(3) + Vec2(coverOffset, 0)
        default: return Vec2(0, -coverOffset)
        }
    }

    /// How far from a bag's middle its cover stands (field units).
    public static let coverOffset = 1.0

    // MARK: Covering the bases on a live play

    /// Who covers `base` on a live play (base running) while fielder `ball` plays the ball (the fielding chance's
    /// fielder, or whoever picks a clean hit up): the first baseman at first, the pitcher when the first baseman
    /// has the ball; the short-stop at second, the second baseman when the short-stop or the third baseman has it
    /// (the short-stop goes to third then); the third baseman at third; the catcher at home, the pitcher when the
    /// catcher has it. Never one fielder at two bags, never the fielder with the ball.
    public static func liveCoverer(of base: Int, ball: Int) -> Int {
        switch base {
        case 1: return ball == 2 ? 0 : 2
        case 2: return ball == 4 || ball == 5 ? 3 : 4
        case 3: return ball == 5 ? 4 : 5
        default: return ball == 1 ? 0 : 1
        }
    }

    /// Seconds after contact a covering fielder sets off for their bag: none, an infielder breaks for the bag on
    /// the crack of the spoon (with 0.3 the short-stop reached second 0.45 s after a quick feed from the second
    /// baseman, and real flight's double plays a chance fell from 0.74 to none at skill 1).
    public static let coverReaction = 0.0
    /// Seconds a covering fielder takes to get up to full speed (`fielderSpeed`), and to slow onto the bag.
    public static let coverRamp = 0.2

    /// The fielder playing the ball on a live play (whose teammates cover the bases): the fielding chance's, or
    /// the clean hit's.
    public static func ballFielder(hit: HitRecord?, chance: FieldChance?) -> Int? {
        (chance ?? hit?.chance)?.fielder ?? hit?.fielder
    }

    /// The play-clock second the fielder covering `base` (`liveCoverer`) is on the bag: from their spot at
    /// contact, after `coverReaction`, at `fielderSpeed` (with `coverRamp` to speed up and slow down). A throw there
    /// is caught, and the out made, no sooner: computers and the host's own throws wait for the cover
    /// (`resolveLiveThrow`), and the throw pad only lights a base where the out still happens with the wait
    /// (`liveThrowTargets`).
    public static func liveCoverAt(_ base: Int, ball: Int) -> Double {
        let i = liveCoverer(of: base, ball: ball)
        let d = (coverSpot(base) - fielderHomes[i]).length
        return coverReaction + coverRunSeconds(d)
    }

    /// Seconds to run `d` field units the way a cover does: up to `fielderSpeed` over `coverRamp`, and down again
    /// onto the bag (a short run that never gets to full speed takes the ramps' shape alone).
    static func coverRunSeconds(_ d: Double) -> Double {
        let ramp = fielderSpeed * coverRamp
        return d >= ramp ? d / fielderSpeed + coverRamp : 2 * (d * coverRamp / fielderSpeed).squareRoot()
    }

    /// How far along a cover's run of `d` field units they are `t` seconds after setting off (`coverRunSeconds`):
    /// speeding up evenly over `coverRamp`, on at `fielderSpeed`, and slowing evenly onto the bag. Continuous, with
    /// no jump in speed bigger than the ramp allows, so the figure (and its follower) never snaps.
    static func coverRunDistance(_ d: Double, after t: Double) -> Double {
        let total = coverRunSeconds(d)
        guard t > 0 else { return 0 }
        guard t < total else { return d }
        let v = fielderSpeed
        if d >= v * coverRamp {
            let a = coverRamp
            if t <= a { return v * t * t / (2 * a) }
            if t <= total - a { return v * (t - a / 2) }
            let left = total - t
            return d - v * left * left / (2 * a)
        }
        // Too short to get to full speed: an even speed-up to half way and an even slow-down.
        let half = total / 2
        let accel = d / (half * half)
        if t <= half { return accel * t * t / 2 }
        let left = total - t
        return d - accel * left * left / 2
    }

    /// Where fielder `index` is at play-clock `time` on a live play when they cover a bag while `ball` plays the
    /// ball (nil: they cover none): from their spot toward the bag (`coverSpot`), on it from `liveCoverAt` for the
    /// rest of the play.
    public static func liveCoverPosition(_ index: Int, ball: Int, at time: Double) -> Vec2? {
        guard index != ball, let base = (1...4).first(where: { liveCoverer(of: $0, ball: ball) == index }) else {
            return nil
        }
        let from = fielderHomes[index], to = coverSpot(base)
        let d = (to - from).length
        guard d > 1e-9 else { return to }
        return from + (to - from) * (coverRunDistance(d, after: time - coverReaction) / d)
    }

    /// When and where a runner's part in a throw play ends: the spot on the base path they run to, when they get
    /// there, and whether they are out then. Everyone holds where they were while the throw was picked
    /// (`pendingRunner`), then breaks with the throw: a safe runner touches their base just before the ball
    /// arrives (the one racing it there always does); a runner the throw (or the relay) beats is three quarters of
    /// the way there when it does, and is out; a batter out on the catch is out at once. `held`: as in `runner`.
    public static func throwRunnerEnd(start: Int, end: Int, plan: ThrowTimeline, held: Double = 0,
                                      holdFrom: Double? = nil) -> (spot: Double, at: Double, out: Bool) {
        let from = pendingRunner(start: start, at: max(plan.start, held), holdFrom: holdFrom)
        if end != 0 {
            let racing = start == plan.base - 1
            return (Double(end), max(plan.start + (racing ? 0.15 : throwRunMinimum), plan.arrive - 0.1), false)
        }
        let spot = from + (Double(start) + 1 - from) * 0.75
        if start == plan.base - 1 { return (spot, plan.arrive, true) }
        if start == 0, let relay = plan.relayArrive { return (spot, relay, true) }
        return (from, plan.start + 0.3, true)
    }

    /// A runner on a play with a throw (`runner` for those plays).
    /// On a phone where the settled play arrived late (`held` after the throw), the runners stand where they had
    /// got to while the pick was open until the held-back throw leaves, then break from there.
    static func thrownRunner(start: Int, end: Int, hit: HitRecord, plan: ThrowTimeline, held: Double = 0,
                             at time: Double) -> (s: Double, out: Bool) {
        let opens = hit.choice?.opens
        guard time > plan.start else { return (pendingRunner(start: start, at: max(time, held), holdFrom: opens), false) }
        let from = pendingRunner(start: start, at: max(plan.start, held), holdFrom: opens)
        let (spot, at, out) = throwRunnerEnd(start: start, end: end, plan: plan, held: held, holdFrom: opens)
        let u = Easing.clamp01((time - plan.start) / max(0.05, at - plan.start))
        return (from + (spot - from) * Easing.easeInOut(u), out && time >= at)
    }
}
