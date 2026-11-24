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
    public static var releasePoint: Vec2 { releasePoint(third: false) }

    /// `releasePoint` from either side of the mound (`PitchRecord.third`).
    public static func releasePoint(third: Bool) -> Vec2 {
        let s = Double(SpoonBallFraming.zoneScale), r = releaseWorld(third: third)
        return Vec2(r.x / s, (r.y - Double(SpoonBallFraming.zoneY)) / s)
    }

    /// The pitch's flight (`PitchFlight`) in zone units: from the hand to the plate (depth 1, exactly the record's
    /// `x`, `y`) and on a little past it (0.3 of the flight's time). Depth is the flight's own, so it eases into the
    /// plate (`PitchFlight.progress`): 0.55 halfway in time. The timing ring (`ringClosure`) still closes evenly in
    /// time.
    public static func pitchPoint(_ pitch: PitchRecord, at time: Double) -> PitchPoint {
        let u = (time - windup) / pitch.flight
        guard u > 0 else {
            let r = releasePoint(third: pitch.fromThird)
            return PitchPoint(x: r.x, y: r.y, depth: 0, released: false)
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
    /// A live play's pick-up of a loose ball (`FieldChance.isPickup`) has no way to the glove of its own: the ball
    /// lies at the spot on the table (where the loose ball's roll left it, `ballInPlay`), whatever the time, so a
    /// phone drawing a moment behind never snaps it back onto the batted ball's flight.
    public static func ballToGlove(_ chance: FieldChance, at time: Double) -> (position: Vec2, height: Double) {
        if chance.isPickup { return (chance.point, rollHeight) }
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

    /// A fielder who missed a ball a teammate then picks up backs the play up this far at most (field units),
    /// slowing to a stop over `backUpSeconds` (`fielderPosition`).
    public static let backUpReach = 5.0
    public static let backUpSeconds = 1.2

    /// A ball rolling along the table sits this high (its radius, roughly).
    public static let rollHeight = 0.2
    /// Seconds a live play's loose ball takes to settle onto the table where it is picked up (`ballInPlay`).
    static let looseRestSeconds = 0.2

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
        // A loose ball picked up: off the table, where its roll left it (`ballInPlay`).
        if chance.isPickup { return rollHeight }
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
        if let plan = throwTimeline(hit) { return plan.caught }
        if let chance = hit.chance { return chance.time + 0.2 }
        return hit.kind.isHit ? max(0.5, min(hit.hang, hit.fieldTime)) : max(0.5, hit.hang > 0 ? hit.hang : hit.fieldTime)
    }

    /// Height of a fielder's glove (field units) where a fielding chance meets the ball.
    public static let gloveHeight = 1.2

    /// The ball during a play, `time` seconds after the play's view arrived: field position and height. A play
    /// that came from a fielding chance follows `ballToGlove` up to the glove, so it matches what every phone drew
    /// while the chance was open.
    /// `covers`: a live play's (`RunPlay.covers`), so a throw that met its cover on the way is drawn into their glove.
    public static func ballInPlay(_ hit: HitRecord, covers: LiveCovers? = nil,
                                  at time: Double) -> (position: Vec2, height: Double) {
        if let chance = hit.chance, time <= chance.time { return ballToGlove(chance, at: time) }
        if let plan = throwTimeline(hit), let chance = hit.chance, let choice = hit.choice {
            return thrownBall(plan, chance: chance, choice: choice, covers: covers, at: time)
        }
        // A live play's ball with no throw (yet): where the fielder has it, and a loose one comes to rest on the
        // table where it is picked up, for as long as it lies there (the old play's scoop and throw in, drawn from
        // `fieldTime` on, sent it off toward second while the live play still had it on the grass, and it snapped
        // back at the pick-up).
        if covers != nil, hit.throwTo == nil, hit.kind != .homeRun, time > hit.fieldTime,
           !(hit.fielded == true && (hit.chance?.hang ?? 0) > 0) {
            let spot = Vec2(hit.fieldX, hit.fieldY)
            if hit.fielded == true, let chance = hit.chance { return (chance.point, throwHeight) }
            let from = ballInPlay(hit, at: hit.fieldTime).height
            let k = Easing.easeOut(Easing.clamp01((time - hit.fieldTime) / looseRestSeconds))
            return (spot, from + (rollHeight - from) * k)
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
            if let hit, time > chance.time, hit.fielded == false, hit.fielder != index, covers != nil {
                // A teammate gets the ball they missed: they back the play up a few steps after it and slow to a
                // stop (never turn and run home mid-play), and jog back once the play is over.
                let from = steeredPosition(route: path, fielder: index, chance: chance, at: chance.time)
                    + layoutSlide(route: path, chance: chance, at: chance.time)
                let up = diveUpAt(chance, pickup: hit.fieldTime)
                let toward = Vec2(hit.fieldX, hit.fieldY) - from
                let reach = min(toward.length * 0.4, backUpReach)
                func smooth(_ t: Double) -> Double {
                    let c = Easing.clamp01((t - up) / backUpSeconds)
                    return c * c * (3 - 2 * c)
                }
                var at = toward.length > 1e-9 ? from + toward * (reach * smooth(time) / toward.length) : from
                if let done = covers?.done, time > done {
                    let stop = toward.length > 1e-9 ? from + toward * (reach * smooth(done) / toward.length) : from
                    let back = (home - stop).length
                    let jog = coverRunDistance(back, after: time - done, speed: fielderSpeed * coverJog)
                    at = back > 1e-9 ? stop + (home - stop) * (jog / back) : home
                }
                return at
            }
            if let hit, hit.carried == true, let plan = throwTimeline(hit), time > plan.start {
                // Running the ball onto the bag themselves (`HitRecord.carried`).
                return carriedSpot(plan, from: chance.point, at: time)
            }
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

    /// How far (in bases along the path) a runner on `base` is off the bag toward the next one as the ball meets
    /// the spoon: the lead they stood at (`standingLead`, a couple of steps) and the shuffle out with the pitch
    /// (`pitchLead`). It was a quarter of the way at first and third, standing that far off before the pitch (6.75
    /// field units, three figures' heights: John, Nov 23, "weirdly large").
    public static func leadOff(base: Int) -> Double {
        switch base {
        case 1, 3: return 0.2
        case 2: return 0.1
        default: return 0
        }
    }

    /// How far off the bag a runner stands before the pitch (bases): a couple of toy steps (2.4 field units at first
    /// and second, a figure being about 2.4 tall; it was 6.75 at first, John, Nov 23: "weirdly large"). The first
    /// baseman holds the runner on at the bag (`fielderBeforePlay`), so the runner stands beside him rather than in
    /// front. Any less at second and a late stealer's lean-out to `stealLead` outruns a full stride. At third 4.3
    /// (it was 6.75), the shortest that keeps the runner in the pitcher's shot and above its pad
    /// (`testThePitchersViewShowsTheOtherPiecesAsAccepted`). With the pitch they shuffle out to `leadOff`
    /// (`pitchLead`); a stealer leans out a little further, to `stealLead`.
    public static func standingLead(base: Int) -> Double {
        switch base {
        case 1: return 0.09
        case 2: return 0.09
        case 3: return 0.16
        default: return 0
        }
    }

    /// Whether the first baseman holds a runner on before the pitch: someone on first with second open behind them
    /// (the way real baseball does it, so the runner can't take a big lead).
    public static func holdsRunnerOn(bases: Int) -> Bool { bases & 0b001 != 0 && bases & 0b010 == 0 }

    /// Where the first baseman stands holding a runner on: on the bag's home and foul-line corner, facing the
    /// pitcher (inside the bag's 1.2 radius), clear of the runner leading off toward second.
    public static let holdSpot = basePosition(1) + Vec2(0.75, -0.55)

    /// Fielder `index`'s spot before a ball is in play (the aim and the pitch): their own spot, except the first
    /// baseman holding a runner on (`holdsRunnerOn`), who is at the bag (`holdSpot`) until the pitch is on its way and
    /// steps off to their spot by the time it reaches the plate (pitch clock `pitchTime`, the plate at `plateTime`; nil
    /// before the pitch). The scene runs them there (`followedFielder`).
    public static func fielderBeforePlay(_ index: Int, bases: Int, pitchTime: Double?, plateTime: Double?) -> Vec2 {
        guard index == 2, holdsRunnerOn(bases: bases) else { return fielderHomes[index] }
        guard let t = pitchTime, let plate = plateTime, plate > windup else { return holdSpot }
        let u = Easing.clamp01((t - windup) / (plate - windup))
        return Vec2.lerp(holdSpot, fielderHomes[2], u * u * (3 - 2 * u))
    }

    /// Where a runner on `base` stands off it at pitch-clock `time` on `pitch` (nil: before the pitch, standing):
    /// at `standingLead` through the wind-up, shuffling out to `leadOff` while the ball is on its way (the
    /// secondary lead), so they are at the lead the play starts from as it meets the spoon.
    public static func pitchLead(base: Int, pitchTime time: Double?, plateTime: Double?) -> Double {
        let standing = standingLead(base: base)
        guard let time, let plateTime, plateTime > windup else { return standing }
        let u = Easing.clamp01((time - windup) / (plateTime - windup))
        return standing + (leadOff(base: base) - standing) * u * u * (3 - 2 * u)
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
    /// A home run's jog (bases a second): 1.7 times a runner's full stride (`runnerSpeed`), 0.81, so a base in
    /// 1.24 s (1.65 s seen at `pace`). It was 1.3 times (2.1 s a base seen), and the play ran about ten seconds
    /// after the runs went on the board (John's playtest). Just under the top the scene draws a trot at
    /// (`Follower.trot`), so the drawn trot keeps up with the rules' one all the way home.
    public static var trotJog: Double { 1.7 * runnerSpeed }
    /// How long a home run's play lasts (play-clock seconds): the batter's trot at `trotJog` (from `trotStart`, up
    /// to pace over `trotRamp` and easing to a stop on the plate over another), and the beat on the plate
    /// (`trotSettle`): 6.14 (8.2 s seen; it was 7.65, 10.2 s seen).
    public static var homeRunLength: Double { trotStart + 4 / trotJog + trotRamp + trotSettle }

    /// Seconds from the batter setting off to touching home: the rest of the play.
    public static func trotSeconds(_ hit: HitRecord) -> Double {
        max(1, hit.duration - trotStart - trotSettle)
    }

    /// The trot's pace in bases per second, the same for every runner: just quick enough for the batter's four
    /// bases to fit the play (about 1.0 to 1.2 for the home runs the rules make, whose plays last 4.3 to 5 s).
    public static func trotPace(_ hit: HitRecord) -> Double {
        4 / max(trotSeconds(hit) - trotRamp, 0.5)
    }

    /// When runner `start` (0 = the batter) sets off: runners on base at once, the batter at `trotStart`.
    public static func trotDelay(start: Int) -> Double {
        start == 0 ? trotStart : 0
    }

    /// Bases covered `t` seconds after setting off at `pace` on a trot of `length` bases: an even speed-up over
    /// `trotRamp`, a steady jog, and an even slow-down onto the plate over another `trotRamp` (a short trot that
    /// never gets up to pace speeds up and slows down at the same rate). It used to stop dead on the plate at the
    /// jog, which the scene's runners (`Follower.runner`, which can't stop that quickly) ran past and walked back
    /// from: the home run's batter stood just past the plate as the play ended.
    static func trotDistance(_ t: Double, pace: Double, length: Double) -> Double {
        guard t > 0, length > 0, pace > 0 else { return 0 }
        let a = pace / trotRamp
        let total = trotTime(length, pace: pace)
        guard t < total else { return length }
        let cruise = length >= pace * trotRamp
        let up = cruise ? trotRamp : total / 2
        if t < up { return a * t * t / 2 }
        if t > total - up { return length - a * (total - t) * (total - t) / 2 }
        return pace * (t - trotRamp / 2)
    }

    /// Seconds a trot of `length` bases takes at `pace` (`trotDistance`).
    static func trotTime(_ length: Double, pace: Double) -> Double {
        guard length > 0, pace > 0 else { return 0 }
        if length >= pace * trotRamp { return length / pace + trotRamp }
        return 2 * (length * trotRamp / pace).squareRoot()
    }

    /// A runner on a home run, `time` seconds into the play: where on the base path (`basePath`) they are, from
    /// their lead-off (home for the batter) to home again (4), where they stop.
    public static func homeRunTrot(start: Int, hit: HitRecord, at time: Double) -> Double {
        let from = Double(start) + leadOff(base: start)
        return min(4, from + trotDistance(time - trotDelay(start: start), pace: trotPace(hit), length: 4 - from))
    }

    /// Play-clock seconds when runner `start` touches home on a home run (the batter: `duration - trotSettle`).
    public static func trotHome(start: Int, hit: HitRecord) -> Double {
        trotDelay(start: start) + trotTime(4 - (Double(start) + leadOff(base: start)), pace: trotPace(hit))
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
    /// A throw's timeline on the play clock: it leaves the fielder at `from` at `start` and lands in the glove of
    /// the fielder covering base `base` at `arrive`, who is on the bag with it at `caught` (the moment the call is
    /// made: later than `arrive` only on a live play's throw that met its cover on the way, `HitRecord.throwHeld`);
    /// it goes on from there (`relayStart`) to `relayBase` (`relayArrive`, on the bag `relayCaught`).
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
        /// When the cover is on the bag with the throw (the call), and with the throw on.
        public var caught: Double
        public var relayCaught: Double?
        /// The fielder ran the ball onto the bag themselves (`HitRecord.carried`): no throw.
        public var carried = false
        /// The throws after the throw on (`HitRecord.onward`), each from the bag the one before went to.
        public var onward: [Leg] = []

        /// One throw of the play: from `from` (the bag `fromBase`; nil the fielder's own spot, the first throw) to
        /// the cover at `base`, leaving at `start`, landing at `arrive`, on the bag with it at `caught`; `miss` where
        /// a wild one comes down instead.
        public struct Leg: Sendable, Hashable {
            public var from: Vec2
            public var fromBase: Int?
            public var base: Int
            public var start: Double
            public var arrive: Double
            public var caught: Double
            public var miss: Vec2?
            public var metOnTheWay: Bool { caught > arrive + 1e-9 }
        }

        /// Every throw of the play in order: the first, the throw on and the ones after (`onward`).
        public var legs: [Leg] {
            var all = [Leg(from: from, fromBase: nil, base: base, start: start, arrive: arrive, caught: caught,
                           miss: miss)]
            if let relayStart, let relayArrive {
                all.append(Leg(from: Baseball.basePosition(base), fromBase: base, base: relayBase, start: relayStart,
                               arrive: relayArrive, caught: relayCaught ?? relayArrive, miss: nil))
            }
            return all + onward
        }

        public init(from: Vec2, base: Int, start: Double, arrive: Double, caught: Double? = nil) {
            self.from = from
            self.base = base
            self.start = start
            self.arrive = arrive
            self.caught = max(arrive, caught ?? arrive)
        }

        /// Where the throw comes down: the bag, or beside it for a wide one. (A live play's throw is drawn into the
        /// cover's glove, `coverSpot`, a step off the middle: `thrownBall`.)
        public var target: Vec2 { miss ?? Baseball.basePosition(base) }

        /// When the ball is on its last base.
        public var end: Double { onward.last?.caught ?? relayCaught ?? relayArrive ?? caught }
        /// Whether the cover took the throw on the way to the bag (and carries it on).
        public var metOnTheWay: Bool { caught > arrive + 1e-9 }
        public var relayMetOnTheWay: Bool {
            guard let relayCaught, let relayArrive else { return false }
            return relayCaught > relayArrive + 1e-9
        }
    }

    /// Where a fielder running the ball onto the bag themselves (`ThrowTimeline.carried`) is at `time`: from where
    /// they had it (`from`) to the bag's cover spot, easing in and out, from the plan's start to its arrival.
    static func carriedSpot(_ plan: ThrowTimeline, from: Vec2, at time: Double) -> Vec2 {
        let u = Easing.clamp01((time - plan.start) / max(plan.arrive - plan.start, 0.01))
        return Vec2.lerp(from, coverSpot(plan.base), u * u * (3 - 2 * u))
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
        // A live play's throw is never held for its cover: lobbed a little softer (`HitRecord.throwFlight`), and
        // taken by the cover on their way to the bag when it still gets there first (`throwHeld`).
        let arrive = start + (hit.throwFlight ?? throwFlight(from: chance.point, to: base))
        var plan = ThrowTimeline(from: chance.point, base: base, start: start, arrive: arrive, caught: hit.throwHeld)
        plan.carried = hit.carried == true
        if hit.wide == true, !plan.carried { plan.miss = wideThrowMiss(from: chance.point, to: base) }
        if let relayBase = hit.relayBase, hit.relayTo != nil {
            // A live play's throw on, from the bag the ball went to, when the host made it.
            let start = hit.relayAt ?? plan.caught + relayPivot
            plan.relayBase = relayBase
            plan.relayStart = start
            let relayArrive = start + (hit.relayFlight ?? throwFlight(from: basePosition(base), to: relayBase))
            plan.relayArrive = relayArrive
            plan.relayCaught = max(relayArrive, hit.relayHeld ?? relayArrive)
            // And on: each further throw from the bag the one before went to.
            var fromBase = relayBase
            for more in hit.onward ?? [] where (1...4).contains(more.to) {
                let from = basePosition(fromBase)
                let arrive = more.at + more.flight
                plan.onward.append(ThrowTimeline.Leg(
                    from: from, fromBase: fromBase, base: more.to, start: more.at, arrive: arrive,
                    caught: max(arrive, more.held ?? arrive),
                    miss: more.wide == true ? wideThrowMiss(from: from, to: more.to) : nil))
                fromBase = more.to
            }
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
    /// into the glove of the fielder covering the base (`coverSpot`, a step off the bag's middle), and on a double
    /// play a moment there before the relay; then held at the bag. On a live play (`covers`) a throw that met its
    /// cover on their way (`ThrowTimeline.metOnTheWay`) ends in their glove where they were then, and rides in it
    /// onto the bag.
    static func thrownBall(_ plan: ThrowTimeline, chance: FieldChance, choice: ThrowChoice, covers: LiveCovers? = nil,
                           at time: Double) -> (position: Vec2, height: Double) {
        // Glove to hand: lifted into the throwing hand as the pick opens, or over the transfer before a throw that
        // leaves sooner (a live play's throw goes at the release, often before the pick would have opened).
        func inHand(_ t: Double) -> Double {
            let waiting = waitingAtGlove(chance, after: t - chance.time)
            let awaiting = ballAwaitingThrow(chance, choice: choice, at: t)
            guard covers != nil else { return awaiting }
            let k = Easing.easeOut(Easing.clamp01((t - (plan.start - pickupSeconds)) / pickupSeconds))
            return max(awaiting, waiting + (throwHeight - waiting) * k)
        }
        // In the hand through the thrower's step toward the throw (`throwPose`, live plays), and away from where it
        // took them.
        func stepped(_ t: Double) -> Vec2 {
            guard let pose = throwPose(chance.fielder, hit: nil, plan: plan, chance: chance, covers: covers, at: t)
            else { return chance.point }
            return chance.point + pose.toward * (throwStep(fielder: chance.fielder) * pose.step)
        }
        if time <= plan.start { return (stepped(time), inHand(time)) }
        // A live play's throw ends in the glove of the fielder covering the bag, reached out toward the throw a
        // step off the bag's middle (`catchSpot`); the old play's on the bag.
        let legs = plan.legs
        var spots: [Vec2] = []
        for (k, leg) in legs.enumerated() {
            let origin = k == 0 ? stepped(plan.start) : spots[k - 1]
            if k == 0, plan.carried {
                spots.append(coverSpot(leg.base))
                continue
            }
            spots.append(leg.miss ?? (covers != nil ? catchSpot(leg.base, from: origin)
                                                    : basePosition(leg.base)))
        }
        if plan.carried, time <= plan.arrive {
            // No throw: the fielder runs it onto the bag in the glove (`HitRecord.carried`).
            return (carriedSpot(plan, from: chance.point, at: time), inHand(plan.start))
        }
        // The latest throw that has left by now.
        let k = legs.lastIndex { time > $0.start } ?? 0
        let leg = legs[k]
        let target = spots[k]
        let origin = k == 0 ? stepped(plan.start) : spots[k - 1]
        if time <= leg.arrive {
            let lift = k == 0 ? inHand(plan.start) : gloveHeight
            let glove = leg.miss == nil && leg.metOnTheWay
                ? catchGlove(leg.base, covers: covers, from: origin, at: leg.arrive) : target
            return arc(from: origin, lift, to: glove, flight: leg.arrive - leg.start, elapsed: time - leg.start)
        }
        if leg.miss == nil, time < leg.caught {
            return (catchGlove(leg.base, covers: covers, from: origin, at: time), gloveHeight)
        }
        if leg.miss != nil {
            // Wide: nobody's glove there, so it drops to the grass beside the bag and stays.
            let k = Easing.easeIn(Easing.clamp01((time - leg.arrive) / wideThrowDrop))
            return (target, gloveHeight + (wideThrowRest - gloveHeight) * k)
        }
        return (target, gloveHeight)
    }

    /// How far in front of the fielder covering a bag their glove takes a throw (field units, toward the thrower):
    /// the mitt reached out, as the figure stretches for it (`bagWork`), so the throw ends in the glove, not on the
    /// bag (John, Nov 23: "the ball flies to the base marker itself").
    public static let gloveReach = 0.8

    /// Where a throw from `from` to the fielder covering `base` is caught (`thrownBall`): their glove, reached
    /// `gloveReach` out toward the throw from where they stand on the bag (`coverSpot`).
    public static func catchSpot(_ base: Int, from: Vec2) -> Vec2 {
        reached(coverSpot(base), toward: from)
    }

    /// `body` with the glove reached `gloveReach` toward `from`.
    static func reached(_ body: Vec2, toward from: Vec2) -> Vec2 {
        let d = from - body
        return d.length > 1e-6 ? body + d.normalized * gloveReach : body
    }

    /// The glove of the fielder covering `base` at `time` on a live play, reached toward a throw from `from`: on
    /// their run to the bag (a throw that leads them), then on it.
    static func catchGlove(_ base: Int, covers: LiveCovers?, from: Vec2, at time: Double) -> Vec2 {
        reached(coverGlove(base, covers: covers, at: time), toward: from)
    }

    /// Whose glove the ball is in, or going into, on a live play's throw at `time` (the fielder by index), and how
    /// fully (0 ... 1): over the last part of each throw's flight it eases into the receiver's glove, stays there
    /// while they have it (the tag and all), and leaves it over the first moment of the next throw. The scene pulls
    /// the drawn ball onto that figure's real mitt by this much (`BaseballWorld3D`), so wherever the figure's arm is
    /// (a stretch, a tag, a cover still running), the ball is in the glove. Nil: in nobody's glove (in the hand,
    /// loose, wild, or an old play).
    public static func throwGlove(_ hit: HitRecord?, covers: LiveCovers?, at time: Double) -> (fielder: Int, weight: Double)? {
        guard let hit, let covers, let plan = throwTimeline(hit), let chance = hit.chance else { return nil }
        let legs = plan.legs
        guard let k = legs.lastIndex(where: { time > $0.start }) else { return nil }
        if plan.carried && k == 0 { return nil }
        let leg = legs[k]
        func receiver(_ base: Int) -> Int? { covers.cover(base)?.fielder }
        // Into the glove over the last `gloveIn` of the flight.
        if time <= leg.arrive {
            if k > 0, time < leg.start + gloveOut, legs[k - 1].miss == nil, !(k == 1 && plan.carried),
               let from = receiver(legs[k - 1].base) {
                return (from, 1 - Easing.easeOut(Easing.clamp01((time - leg.start) / gloveOut)))
            }
            if k == 1, plan.carried, time < leg.start + gloveOut { return (chance.fielder, 1) }
            guard leg.miss == nil, let to = receiver(leg.base) else { return nil }
            let flight = max(leg.arrive - leg.start, 0.05)
            let u = Easing.clamp01((time - (leg.arrive - gloveIn * flight)) / (gloveIn * flight))
            return u > 0 ? (to, Easing.easeIn(u)) : nil
        }
        guard leg.miss == nil, let to = receiver(leg.base) else { return nil }
        return (to, 1)
    }

    /// The share of a throw's flight over which the drawn ball eases into the catching glove, and the seconds over
    /// which it leaves the glove on the next throw (`throwGlove`).
    public static let gloveIn = 0.35
    public static let gloveOut = 0.15

    /// A fielder making a throw on a play (`hit`), at `time`: how far through the throw they are drawn
    /// (`progress`, 0 ... 1 as `SpoonBallFigure.throwHand` has it: the ball leaves the hand at
    /// `throwReleaseShare`), the way they throw (`toward`, field direction, unit) and how far into the step
    /// (`step`, 0 ... 1 ... 0, the stride toward the throw: an outfielder's crow hop). The glove-to-release time
    /// (`liveRelease`, a relay's `relayTurn`) is drawn as the transfer and wind-up, so the moment a throw takes
    /// reads as a throw being made, not a held ball; then the follow-through. Nil: not throwing now.
    public static func throwPose(_ index: Int, hit: HitRecord?, covers: LiveCovers? = nil, at time: Double)
        -> (progress: Double, toward: Vec2, step: Double)? {
        guard let hit, let plan = throwTimeline(hit), let chance = hit.chance else { return nil }
        return throwPose(index, hit: hit, plan: plan, chance: chance, covers: covers, at: time)
    }

    static func throwPose(_ index: Int, hit: HitRecord?, plan: ThrowTimeline, chance: FieldChance,
                          covers: LiveCovers?, at time: Double) -> (progress: Double, toward: Vec2, step: Double)? {
        var legs: [(fielder: Int, glove: Double, start: Double, from: Vec2, to: Vec2, windup: Double)] = []
        if !plan.carried {
            legs.append((chance.fielder, chance.time, plan.start, chance.point, coverSpot(plan.base),
                         releaseSeconds(fielder: chance.fielder, realFlight: chance.flight != nil)))
        }
        let all = plan.legs
        for k in all.indices.dropFirst() {
            let before = all[k - 1], leg = all[k]
            // Carried onto the bag, the fielder who ran it there throws it on; otherwise whoever covers the bag the
            // ball went to.
            let thrower = k == 1 && plan.carried ? chance.fielder
                : covers?.cover(before.base)?.fielder ?? coverer(of: before.base, fielder: chance.fielder)
            legs.append((thrower, before.caught, leg.start, coverSpot(before.base), coverSpot(leg.base),
                         relayTurn(realFlight: chance.flight != nil)))
        }
        for leg in legs where leg.fielder == index {
            let windup = max(0.05, min(leg.windup, leg.start - leg.glove))
            let begins = leg.start - windup
            let after = time - leg.start
            guard time >= begins, after < throwFollowSeconds else { continue }
            let share = throwReleaseShare
            let progress = after < 0 ? share * (time - begins) / windup
                : share + (1 - share) * after / throwFollowSeconds
            let d = leg.to - leg.from
            let toward = d.length > 1e-9 ? d * (1 / d.length) : Vec2(0, 1)
            let whole = Easing.clamp01((time - begins) / (windup + throwFollowSeconds))
            // The step is the first throw's (the ball in hand goes with it, `thrownBall`); a relay pivots on the bag.
            return (progress, toward, covers != nil && leg.start == plan.start ? sin(.pi * whole) : 0)
        }
        return nil
    }

    /// Where in a fielder's throw the ball leaves the hand (`SpoonBallFigure.throwRelease`), and the seconds of
    /// follow-through after it (`SpoonBallFigure.throwSeconds`).
    public static let throwReleaseShare = 0.42
    public static let throwFollowSeconds = 0.5

    /// How far a fielder steps toward their throw at the top of it (field units): an outfielder's crow hop is
    /// longer (`throwPose`).
    public static func throwStep(fielder: Int) -> Double { fielder >= 6 ? 1.4 : 0.6 }

    /// Where the glove of the fielder covering `base` is at `time` on a live play (`LiveCovers.position`): on
    /// their run to the bag, then on it (`coverSpot`). Without covers (or nobody covering) the bag's cover spot.
    static func coverGlove(_ base: Int, covers: LiveCovers?, at time: Double) -> Vec2 {
        guard let covers, let who = covers.cover(base)?.fielder,
              let spot = covers.position(who, at: time) else { return coverSpot(base) }
        return spot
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
    /// A covering fielder jogs back to their spot once the play is over at this share of `fielderSpeed`
    /// (`LiveCovers.position`).
    public static let coverJog = 0.55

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
    static func coverRunSeconds(_ d: Double, speed: Double = fielderSpeed) -> Double {
        let ramp = speed * coverRamp
        return d >= ramp ? d / speed + coverRamp : 2 * (d * coverRamp / speed).squareRoot()
    }

    /// How far along a cover's run of `d` field units they are `t` seconds after setting off (`coverRunSeconds`):
    /// speeding up evenly over `coverRamp`, on at `fielderSpeed`, and slowing evenly onto the bag. Continuous, with
    /// no jump in speed bigger than the ramp allows, so the figure (and its follower) never snaps.
    static func coverRunDistance(_ d: Double, after t: Double, speed: Double = fielderSpeed) -> Double {
        let total = coverRunSeconds(d, speed: speed)
        guard t > 0 else { return 0 }
        guard t < total else { return d }
        let v = speed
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
