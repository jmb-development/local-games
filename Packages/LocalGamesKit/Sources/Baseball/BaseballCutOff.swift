import Foundation
import GameCore
import RealtimeKit

// MARK: - Cutting off a ground ball (a person's grounder, on the stick)

/// **Cutting off a grounder** (John, Nov 24: "if it's not in the air you don't have to go get the ball, which is
/// silly"). A ground ball hit to a person's fielders used to be fielded for them: the fielder ran to the glove spot by
/// themselves and the host caught it. Now, on a grounder the game sends a person's fielder for (`cutsOff`; through
/// to the outfield too, `groundHitChance`), the ball's path is drawn on the field, the fielder makes the first move
/// toward it by himself (`cutAutoPace`) and the stick takes over once pushed. One simple check:
/// get to the path before the ball goes by. The moment the ball is within `scoopReach` of the fielder (on the table,
/// low enough to field) it is scooped up, with no tap; if it gets past them by `FieldChance.cutUntil` it rolls on
/// through for a hit. Easy reaches further (`scoopReach`), so a near thing is still a scoop.
///
/// The run is `cutRun`, a fixed-step, RNG-free walk of the route's stick marks along the ball's own flight, the same
/// on the host and every phone; the host settles the chance where it finds the scoop (`cutSettle`: the glove spot
/// and moment become the scoop's) or, with none, as the ball goes through. Computers and a computer teammate field
/// as before (`autoCatch`, with their level's misplays), and a run with no marks at all (VoiceOver, a phone from
/// before this) is the fielder's own run, as before.
extension Baseball {
    // MARK: Tuning

    /// How long after the glove spot the game made the chance for (`FieldChance.time`) the path stays open: a
    /// fielder who comes across late still gets a ball they reach behind it.
    public static let cutLate = 0.45
    /// No scoop before this far into the play (the ball just off the spoon).
    public static let cutEarliest = 0.15
    /// How far from the ball the fielder's glove gets it (field units): a little past the ordinary reach on Pro,
    /// well past it on Easy, so a child who gets close is rewarded.
    public static func scoopReach(_ chance: FieldChance) -> Double {
        fielderReach * (stickHelps(chance) ? 1.8 : 1.3)
    }
    /// How fast a fielder cutting off a grounder runs at full stick (field units a second): one pace for the whole
    /// play, whatever the glove spot was, so the run never changes once the host has settled where the ball was
    /// scooped. Quicker than the ordinary run (an infielder's first step on a grounder is a burst).
    /// An outfielder (playing a ball that dropped in or rolled through, `groundHitChance`) gets only a little
    /// burst: a long run at 1.6 times cut off nearly every ball in the gap, and doubles all but went (bot games).
    public static func cutSpeed(_ chance: FieldChance) -> Double {
        if chance.fielder > 5 { return fielderSpeed * (stickHelps(chance) ? 1.2 : 1.1) }
        return fielderSpeed * (stickHelps(chance) ? 1.6 : 1.4)
    }
    /// **The first move is automatic** (John, Nov 24: "the ball comes out of hits pretty fast so reaction time can
    /// be kind of difficult"). From `cutAutoStart` after contact, until the stick is first pushed, the fielder
    /// heads for the point where he can meet the ball's path (`cutAutoGoal`, `cutMeeting` from where he stands) at
    /// `cutAutoPace` of his full run: enough to field a ball hit at him or a step off, not enough to get to one
    /// hit to either side, which takes the stick's full run. The stick takes over the moment it is pushed, from
    /// the run he already has (speeding up or turning over `stickRamp`, so no jerk). The opening let-go mark a
    /// phone sends as the stick layer comes up (`BaseballClient.stickOpened`) is not a push.
    public static let cutAutoStart = 0.12
    public static func cutAutoPace(_ chance: FieldChance) -> Double {
        // An outfielder's first move is his ordinary run, as the game ran him to a hit before.
        if chance.fielder > 5 { return fielderSpeed / cutSpeed(chance) }
        return stickHelps(chance) ? 0.3 : 0.25
    }

    /// The first moment (play clock) `chance`'s ball can be scooped: `cutEarliest`, or for a ball hit in the air
    /// (a liner or bloop that drops in) once it has first come down.
    public static func cutFrom(_ chance: FieldChance) -> Double {
        guard let launch = chance.flight, launch.launch > flightLaunch(airborneLaunch) else { return cutEarliest }
        return max(cutEarliest, ballFlight(launch).firstContact)
    }

    /// Where the automatic first move heads (`cutAutoPace`): the meeting point with the ball's path from the
    /// fielder's place, as of `cutAutoStart`. Read only from the flight, `cutUntil` and the level, so every phone
    /// and the host send him the same way. Nil: not a cut-off.
    public static func cutAutoGoal(_ chance: FieldChance) -> Vec2? {
        cutMeeting(chance, from: fielderHomes[chance.fielder], at: cutAutoStart)?.point
    }

    /// After the scoop the drawn fielder steps to the ball over this long (the rules' ball stays where it was
    /// scooped), stopping `scoopGap` short of its middle.
    public static let scoopStep = 0.2
    public static let scoopGap = 0.9

    /// Whether the host makes `chance` (on the play now in `state`) one a person cuts off: a fair ground ball with
    /// real flight on a live play, run by a person who is still here.
    static func cutsOff(_ state: State, _ chance: FieldChance) -> Bool {
        guard state.chaseOn, state.runOn, chance.flight != nil, chance.hang <= 0, chance.foul != true, !chance.dive,
              let by = chance.by, !state.bots.contains(by), !state.left.contains(by) else { return false }
        return true
    }

    /// A ball nobody can catch or throw the batter out on (a grounder through the infield or an infield single, a
    /// liner or bloop that drops in, a ball in the gap), hit to a side a person fields: once it is on the ground
    /// it is cut off like any grounder (John, Nov 24: the outfield still showed "Getting the ball", since only a
    /// ball with a play on it was ever a chance; the game ran the fielder to it). The game's own fielding of it
    /// (`auto`: the first to get to it, where and when) is the chance's spot and the fielded ending (a hit; the
    /// live play decides how far the runners get, so a quick scoop holds the batter to a single), and the cut-off
    /// settles it (`cutCatch`): scooped where he meets it, or rolled on past him (`cutRolledThrough`, extra bases).
    /// A ball in the air is never scooped before it comes down (`cutFrom`); catches are as ever. Nil for a home
    /// run, any other play, or a side computers field. Draws nothing from the RNG.
    static func groundHitChance(_ ball: BattedBall, auto: HitRecord, state: State)
        -> (chance: FieldChance, fielded: HitRecord, missed: HitRecord)? {
        guard ball.real, auto.realFlight == true, [.single, .double, .triple].contains(auto.kind),
              auto.fieldTime > 0 else { return nil }
        let launch = BallLaunch(speed: ball.speed, launch: ball.launch, spray: ball.spray)
        var chance = FieldChance(fielder: auto.fielder, x: auto.fieldX, y: auto.fieldY, time: auto.fieldTime,
                                 window: grounderWindow * state.difficulty.tuning.catchWindow, hang: 0, dive: false,
                                 flight: launch)
        chance.difficulty = state.difficulty
        chance.by = state.fieldBy
        guard cutsOff(state, chance) else { return nil }
        return (chance, auto, auto)
    }

    /// Whether `chance` is being cut off on the stick now: marked by the host (`FieldChance.cutUntil`) and the run
    /// opened on the stick (every phone opens it with a let-go as the stick comes up, `BaseballClient.stickOpened`;
    /// until a push that is the automatic first move, `cutAutoPace`). A route with no marks at all (VoiceOver, a
    /// phone from before this) is the fielder's own run to the ball, fielded for the player, as before.
    public static func isCut(_ chance: FieldChance, route: [ChaseMark]) -> Bool {
        chance.cutUntil != nil && chance.flight != nil && !route.isEmpty
    }

    /// Until when (play clock) steering marks count on `chance`: the end of the path on a cut-off, otherwise the
    /// ball reaching the glove.
    public static func steerUntil(_ chance: FieldChance) -> Double { chance.cutUntil ?? chance.time }

    /// A scoop: when (play clock, on the 0.01 s grid a chance keeps) and where the ball was (field units).
    public struct Scoop: Sendable, Hashable {
        public var time: Double
        public var point: Vec2
    }

    /// The cut-off run at a moment: where the fielder is, how fast they are going, and the scoop if it has come.
    public struct CutRun: Sendable, Hashable {
        public var position: Vec2
        public var velocity: Vec2
        public var scoop: Scoop?
    }

    /// Walks a cut-off `route` (sorted by time) in fixed `chaseStep` steps up to `time`: until the stick is first
    /// pushed the fielder makes the automatic first move (`cutAutoPace`, toward `cutAutoGoal`; a let-go before the
    /// first push changes nothing), then runs the way it points as fast as it is pushed (up to `cutSpeed`,
    /// speeding up over `stickRamp` and pulling up over `stickStop`), and stops when it is let go. A mark with no
    /// stick (the player left, `dropChaser`) sends them on to the glove spot the game made the chance for. After
    /// each step, the first moment the ball (on its own flight, low enough to field) is within `scoopReach` is the
    /// scoop; from then they hold still and step to the ball (`scoopStep`). Reads only the route, the fielder, the
    /// flight, `FieldChance.cutUntil` and the level, never the chance's glove spot or moment, so the run is the same
    /// before and after the host settles the chance.
    public static func cutRun(route: [ChaseMark], fielder: Int, chance: FieldChance, at time: Double) -> CutRun {
        let home = fielderHomes[fielder]
        guard let launch = chance.flight, let until = chance.cutUntil else {
            return CutRun(position: home, velocity: .zero, scoop: nil)
        }
        let flight = ballFlight(launch)
        let end = min(max(time, 0), until)
        let speed = cutSpeed(chance)
        let speedUp = speed / stickRamp
        let slowDown = speed / stickStop
        let reach = scoopReach(chance)
        let spot = insideWall(flight.point(at: max(0, until - cutLate)))
        var pos = home
        var velocity = Vec2.zero
        var stick: Vec2? = .zero
        // Until the first push: the automatic first move.
        var touched = false
        let autoGoal = cutAutoGoal(chance)
        let autoSpeed = speed * cutAutoPace(chance)
        var t = 0.0
        var next = 0
        var step = 0
        var scoop: Scoop?
        let from = cutFrom(chance)
        func scoops(at t: Double, from p: Vec2) -> Vec2? {
            guard t >= from - 1e-9 else { return nil }
            let q = flight.position(at: t)
            let ball = Vec2(q.x, q.y)
            guard q.z <= catchHeight, ball.length < fenceDistance, mayPlay(fielder, ball: ball),
                  (ball - p).length <= reach + 1e-9 else { return nil }
            return ball
        }
        while scoop == nil, t < end - 1e-9 {
            while next < route.count, route[next].time <= t + 1e-9 {
                stick = route[next].stick
                if stick.map({ $0.length > 1e-6 }) ?? true { touched = true }
                next += 1
            }
            let after = min(Double(step + 1) * chaseStep, end)
            let h = after - t
            let was = pos
            let want: Vec2
            if !touched {
                let go = t >= cutAutoStart - 1e-9 ? autoGoal.map { stickToward($0, from: pos) } ?? .zero : .zero
                want = go * autoSpeed
            } else if let s = stick {
                want = s.length > 1e-6 ? s * (speed / max(1, s.length)) : .zero
            } else {
                want = homeIn(at: pos, spot: spot, speed: speed)
            }
            let change = want - velocity
            let limit = (want.length >= velocity.length ? speedUp : slowDown) * h
            velocity = velocity + (change.length > limit ? change * (limit / change.length) : change)
            pos = insideWall(pos + velocity * h)
            let moved = pos - was
            if moved.length > speed * h { pos = was + moved * (speed * h / moved.length) }
            if h > 1e-6 { velocity = (pos - was) * (1 / h) }
            // Looked for on whole steps only (and at the path's end), so a phone drawing a moment between two
            // steps finds the very scoop the host walking the whole path does.
            let whole = abs(after - Double(step + 1) * chaseStep) < 1e-9 || abs(after - until) < 1e-9
            t = after
            step += 1
            if whole, let ball = scoops(at: t, from: pos) {
                scoop = Scoop(time: (t * 100 - gridSlack).rounded(.up) / 100, point: ball)
            }
        }
        guard let scoop else { return CutRun(position: pos, velocity: velocity, scoop: nil) }
        // Scooped: they stop, and step to the ball.
        let toBall = scoop.point - pos
        let gap = toBall.length
        let goal = gap > scoopGap ? pos + toBall * ((gap - scoopGap) / gap) : pos
        let u = Easing.easeOut(Easing.clamp01((time - scoop.time) / scoopStep))
        return CutRun(position: Vec2.lerp(pos, goal, u), velocity: .zero, scoop: scoop)
    }

    /// The scoop `route` makes on `chance` (nil: the ball goes by): the whole path walked.
    public static func cutScoop(route: [ChaseMark], chance: FieldChance) -> Scoop? {
        guard isCut(chance, route: route), let until = chance.cutUntil else { return nil }
        return cutRun(route: route, fielder: chance.fielder, chance: chance, at: until).scoop
    }

    /// `chance` as it ends on this route: the glove spot and moment the scoop's (`cutScoop`), or, with none, where
    /// the ball is as the path closes (`FieldChance.cutUntil`). The host settles the chance with it; every phone
    /// draws the ball to it before the host's word arrives (`openChanceBall`), so the ball stops in the glove the
    /// moment it is scooped. Unchanged for any other chance.
    public static func cutSettle(_ chance: FieldChance, route: [ChaseMark]) -> FieldChance {
        guard isCut(chance, route: route), let until = chance.cutUntil, let launch = chance.flight else {
            return chance
        }
        var settled = chance
        if let scoop = cutScoop(route: route, chance: chance) {
            settled.time = scoop.time
            settled.x = round(scoop.point.x, 1)
            settled.y = round(scoop.point.y, 1)
        } else {
            let p = ballFlight(launch).point(at: until)
            settled.time = round(until, 2)
            settled.x = round(p.x, 1)
            settled.y = round(p.y, 1)
        }
        return settled
    }

    /// Where a fielder at `at` (play clock `time`) can first meet the ball's path: the first point on it he can
    /// reach before the ball, with half his scoop's reach to spare (the path's end if none), and the way the ball
    /// runs there (unit length). How the bot and the DEBUG demo steer a cut-off, as a person would aim.
    public static func cutMeeting(_ chance: FieldChance, from at: Vec2, at time: Double) -> (point: Vec2, along: Vec2)? {
        guard let launch = chance.flight, let until = chance.cutUntil else { return nil }
        let flight = ballFlight(launch)
        let speed = cutSpeed(chance)
        var s = max(time, cutFrom(chance))
        while s <= until {
            let p = flight.point(at: s)
            if (p - at).length - scoopReach(chance) * 0.5 <= speed * (s - time) {
                let ahead = flight.point(at: s + 0.05) - p
                return (p, ahead.length > 1e-6 ? ahead * (1 / ahead.length) : Vec2(0, 1))
            }
            s += 0.05
        }
        let end = flight.point(at: until), ahead = flight.point(at: until + 0.05) - end
        return (end, ahead.length > 1e-6 ? ahead * (1 / ahead.length) : Vec2(0, 1))
    }

    /// The stick (field directions) that runs a fielder at `at` to `goal`: full until close, easing off, let go
    /// on the spot.
    public static func stickToward(_ goal: Vec2, from at: Vec2) -> Vec2 {
        let d = goal - at
        guard d.length > 0.4 else { return .zero }
        return stickRounded(d * (min(1, d.length / 2) / d.length))
    }

    /// The ball's path for the cut-off cue: `count` points on the table from where the ball is at play-clock
    /// `time` to where it will be as the path closes (or the scoop), evenly in time. Empty when there is nothing
    /// to draw.
    public static func cutPath(_ chance: FieldChance, route: [ChaseMark], at time: Double, count: Int) -> [Vec2] {
        guard count > 1, let launch = chance.flight, let until = chance.cutUntil else { return [] }
        let end = cutScoop(route: route, chance: chance)?.time ?? until
        guard time < end else { return [] }
        let flight = ballFlight(launch)
        // From where it comes down, for a ball still in the air (`cutFrom`).
        let start = max(time, 0, cutFrom(chance) > cutEarliest ? cutFrom(chance) : 0)
        guard start < end else { return [] }
        return (0..<count).map { k in
            let t = start + (end - start) * Double(k) / Double(count - 1)
            return insideWall(flight.point(at: t))
        }
    }

    /// The host settles a cut-off once its moment is past (with `autoCatchBeat` for the last marks to come in):
    /// fielded where the scoop was, or rolled through for a hit (`cutRolledThrough`). Nil: not a cut-off, or not yet.
    static func cutCatch(_ state: inout State, at elapsed: Double) -> [GameEffect]? {
        guard state.phase == .play, state.throwChoice == nil, let chance = state.chance, let until = chance.cutUntil,
              state.ifFielded != nil, state.ifMissed != nil, isCut(chance, route: state.route) else { return nil }
        let scoop = cutScoop(route: state.route, chance: chance)
        guard elapsed >= (scoop?.time ?? until) + autoCatchBeat - 1e-9 else { return nil }
        let settled = cutSettle(chance, route: state.route)
        state.chance = settled
        if scoop != nil {
            state.ifFielded?.fielder = settled.fielder
            state.ifFielded?.fieldX = settled.x
            state.ifFielded?.fieldY = settled.y
            state.ifFielded?.fieldTime = settled.time
            // No tap made it, so the scoop's own tap goes to the one who cut it off (the rest of the side get theirs
            // from the catch, `catchHaptic`).
            let mine: [GameEffect] = chance.by.map { [.haptic(.medium, players: [$0])] } ?? []
            return mine + resolveCatch(&state, fielded: true, by: chance.by)
        }
        if let missed = state.ifMissed {
            let at = cutRun(route: state.route, fielder: chance.fielder, chance: chance, at: until).position
            let bases = (1...3).reduce(0) { missed.runners[$1] >= 0 ? $0 | 1 << ($1 - 1) : $0 }
            state.ifMissed = cutRolledThrough(settled, fielderAt: at, from: missed, bases: bases, rng: &state.rng)
        }
        return resolveCatch(&state, fielded: false, by: chance.by)
    }

    /// The record of a grounder that rolled past the fielder cutting it off (`settled`: its moment the path's end):
    /// the ball goes on along its own flight and the first to get to it fields it for a hit, the fielder who
    /// missed it from where they got to (after `missRecover`), the others from where they stood.
    static func cutRolledThrough(_ settled: FieldChance, fielderAt: Vec2, from base: HitRecord, bases: Int,
                                 rng: inout GameRNG) -> HitRecord {
        guard let launch = settled.flight else { return base }
        let flight = ballFlight(launch)
        let starts = fielderHomes.enumerated().map {
            $0.offset == settled.fielder
                ? FieldStart(fielder: $0.offset, from: fielderAt, at: settled.time + missRecover)
                : FieldStart(fielder: $0.offset, from: $0.element, at: fieldReaction)
        }
        let pick = firstReach(flight, starts: starts, from: settled.time + 0.01, until: .infinity, ground: true,
                              stillAfter: true)
            ?? Reach(fielder: 7, time: max(settled.time + 1, round(flight.end.time, 2)), point: flight.end.ground,
                     height: 0)
        let kind = hitKind(bases: flightBases(fieldTime: pick.time, at: pick.point))
        var r = base
        r.kind = kind
        r.fielder = pick.fielder
        r.fieldX = round(pick.point.x, 1)
        r.fieldY = round(pick.point.y, 1)
        r.fieldTime = round(pick.time, 2)
        settle(&r, runners: advance(kind, onFirst: bases & 1 != 0, rng: &rng), bases: bases)
        return r
    }
}
