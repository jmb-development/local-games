import Foundation
import GameCore
import RealtimeKit

// MARK: - Fielding on the stick

/// **Fielding on the stick** (test builds, `Baseball.chaseFielding`): on a chance that is mine to run, my left thumb
/// is a floating stick and my right has Catch and Dive. The stick runs the fielder the way it is pushed, as seen
/// through the camera (up is away from it, `stickToField`), as fast as it is pushed, speeding up and pulling up
/// smoothly (`stickRun`). Catch is timed: pressed while the ball arrives (the chance's window) with the fielder
/// there, it is caught. Dive flies the fielder out the way the stick points (or at the ball, with the stick let
/// go) and takes the ball if it was in time and it covers the ball (`diveCatches`).
///
/// The stick goes to the host as ordinary steering marks (`ChaseMark.stick`, at most `chaseSendRate` a second, and
/// only for a real change): the host keeps them in the route and every phone and the host walk the same marks
/// through `stickRun`, a fixed-step, RNG-free run, so they agree on where the fielder was. A phone draws its own
/// marks at once (a mark waiting for its send slot too) and blends any correction out (`ChaseBlend`).
///
/// Since the Nov 23 playtest ("just run underneath it"): until the stick is first pushed the fielder runs under
/// the ball by themselves, exactly as a computer's does (`autoRun`), on both levels, and a stick let go after a
/// push runs them back onto it at full speed (drawn onto it near the end, `chasePull`). A routine ball is caught
/// as it gets there with no press (`catchesItself`, `autoCatch`); the one press left is Dive, for a run that
/// comes up just short (`diveIsTheTry`). Easy still bends a pushed run a little toward the ball (`stickLean`)
/// and turns a Catch just out of reach into a dive. The stick layer opens the run with a let-go mark
/// (`BaseballClient.stickOpened`), so the stick has the fielder from the first moment; a play with no marks at all
/// (VoiceOver's plain Catch, a computer fielder) still runs by itself exactly as before, and so does a fielder
/// whose player left mid-run (`dropChaser` adds a mark with no stick: from there they run on by themselves).
extension Baseball {
    // MARK: Tuning

    /// Seconds from standing to full speed on a full stick.
    public static let stickRamp = 0.25
    /// Seconds from full speed to standing with the stick let go (Pro).
    public static let stickStop = 0.15
    /// Easy: the share of full speed the run bends toward the ball while the stick is pushed.
    public static let stickLean = 0.3
    /// With the stick let go the fielder runs on to the ball at up to this much speed per unit still to go (so
    /// they ease in rather than stop dead).
    public static let stickHomeIn = 3.0
    /// The longest a stick mark may be (it is sent on 2 places, so a full stick can come out a hair over 1).
    public static let stickLimit = 1.01
    /// A held stick is sent again only once it has changed this much (field directions, stick lengths).
    public static let stickSendChange = 0.15
    /// At most this many stick marks are kept for one play: `chaseSendRate` a second covers the longest ball.
    public static let stickRouteCap = 80
    /// The shortest a dive flies out (a dive the wrong way is still a dive).
    public static let diveLungeMin = 2.0

    /// Whether `route` is run on the stick (its marks carry `ChaseMark.stick`).
    public static func isStickRoute(_ route: [ChaseMark]) -> Bool { route.first?.sx != nil }
    /// Whether `route` steers to spots (the old hold-to-steer touch, and the computer fielders).
    public static func isTargetRoute(_ route: [ChaseMark]) -> Bool { route.first.map { $0.sx == nil } ?? false }

    /// Whether the chance's level helps on the stick (Easy; Pro is the stick and the timing alone).
    public static func stickHelps(_ chance: FieldChance) -> Bool { (chance.difficulty ?? .easy) == .easy }

    /// `v` as a stick mark carries it: no longer than 1, on 2 places.
    public static func stickRounded(_ v: Vec2) -> Vec2 {
        guard v.isFinite else { return .zero }
        let c = v.length > 1 ? v * (1 / v.length) : v
        return Vec2(round(c.x, 2), round(c.y, 2))
    }

    /// The stick (`stick`: x to the right of the screen, y up it, at most 1 long) as a direction on the field
    /// through `shot`: up is away from the camera along the ground, right is the camera's right. With no shot yet,
    /// as from behind home plate (up is toward centre field).
    public static func stickToField(_ stick: Vec2, shot: SpoonBallFraming.Shot?) -> Vec2 {
        var forward = Vec2(0, 1)
        if let shot {
            let d = shot.look - shot.eye
            // World (x, z) to field (x, -z), as `BaseballClient.groundPoint` has it.
            let f = Vec2(Double(d.x), -Double(d.z))
            if f.length > 1e-6 { forward = f * (1 / f.length) }
        }
        let right = Vec2(forward.y, -forward.x)
        return stickRounded(right * stick.x + forward * stick.y)
    }

    /// The stick (screen: x right, y up) that `stickToField` turns into the field direction `field` through `shot`.
    public static func fieldToStick(_ field: Vec2, shot: SpoonBallFraming.Shot?) -> Vec2 {
        let right = stickToField(Vec2(1, 0), shot: shot), forward = stickToField(Vec2(0, 1), shot: shot)
        return Vec2(field.dot(right), field.dot(forward))
    }

    // MARK: The run

    /// The stick run at a moment: where the fielder is, how fast they are going (field units a second) and whether
    /// they have been drawn onto the ball (Easy, `chasePull`).
    public struct StickRun: Sendable, Hashable {
        public var position: Vec2
        public var velocity: Vec2
        public var pulled: Bool
    }

    /// A stick dive ends the run at its moment (`FieldChance.layout`): `time`, no later than that.
    static func stickDiveStop(route: [ChaseMark], chance: FieldChance, at time: Double) -> Double {
        guard chance.layoutToward != nil, let start = chance.layout, !isTargetRoute(route) else { return time }
        return min(time, start)
    }

    /// Walks a stick `route` (sorted by time, as the host keeps it) in fixed `chaseStep` steps up to `time` (never
    /// past the ball reaching the glove; the fielder stands there after). Until the stick is first pushed the run is
    /// the fielder's own (`autoRun`, a computer's run). Pushed, it sets the run they want, its way at its length
    /// times `chaseSpeed` (on Easy bent toward the ball by `stickLean`); let go after that, or with a mark with no
    /// stick (the player left, `dropChaser`), they run on to the ball by themselves at full speed. They get there smoothly: up to full speed over `stickRamp`, down from it over `stickStop`, never
    /// faster than `chaseSpeed`, always inside the outfield wall (sliding along it). On Easy (and running by
    /// themselves, at the level's `pull`), within reach of the pull once the catch band is open, they are drawn
    /// onto the ball by the time it arrives.
    public static func stickRun(route: [ChaseMark], fielder: Int, chance: FieldChance, at time: Double) -> StickRun {
        let end = min(max(time, 0), chance.time)
        let spot = insideWall(chance.point)
        let band = chaseBandOpens(chance)
        let speed = chaseSpeed(fielder: fielder, chance: chance)
        let speedUp = speed / stickRamp
        let slowDown = speed / stickStop
        let help = stickHelps(chance)
        var pos = fielderHomes[fielder]
        var velocity = Vec2.zero
        // nil: running on by themselves (the player left).
        var stick: Vec2? = .zero
        var pulled = false
        // Until the stick is first pushed the run is the fielder's own, exactly as a computer's fielder runs it
        // (`autoRun`): under the ball as it gets there.
        var pushed = false
        var t = 0.0
        var next = 0
        var step = 0
        while t < end - 1e-9 {
            while next < route.count, route[next].time <= t + 1e-9 {
                stick = route[next].stick
                if let s = stick, s.length > 1e-6 { pushed = true }
                next += 1
            }
            let after = min(Double(step + 1) * chaseStep, end)
            let h = after - t
            let from = pos
            if !pushed {
                pos = autoRun(fielder: fielder, chance: chance, at: after)
                if h > 1e-6 { velocity = (pos - from) * (1 / h) }
                t = after
                step += 1
                continue
            }
            // Let go (or the player left): on to the ball by themselves at full speed, drawn onto it, both levels.
            let letGo = stick.map { $0.length <= 1e-6 } ?? true
            let pullDistance = letGo ? chasePull : help ? chasePull : 0
            if !pulled, pullDistance > 0, t >= band - 1e-9, (spot - pos).length <= pullDistance { pulled = true }
            if pulled {
                let left = chance.time - t
                pos = left <= h + 1e-9 ? spot : pos + (spot - pos) * (h / left)
            } else {
                let want = letGo ? homeIn(at: pos, spot: spot, speed: speed)
                    : stickWant(stick ?? .zero, at: pos, spot: spot, speed: speed, help: help)
                let change = want - velocity
                let limit = (want.length >= velocity.length ? speedUp : slowDown) * h
                velocity = velocity + (change.length > limit ? change * (limit / change.length) : change)
                pos = pos + velocity * h
            }
            // Never faster than the fielder can run, and never into the wall (what either takes off the step comes
            // off the speed too).
            let proposed = pos
            let moved = pos - from
            let reach = speed * h
            if moved.length > reach { pos = from + moved * (reach / moved.length) }
            pos = insideWall(pos)
            if pulled || (pos - proposed).length > 1e-12, h > 1e-6 { velocity = (pos - from) * (1 / h) }
            t = after
            step += 1
        }
        return StickRun(position: pos, velocity: velocity, pulled: pulled)
    }

    /// The run the stick asks for (field units a second): its way at its length times `speed`. On Easy bent toward
    /// `spot` by `stickLean` of full speed (less close in), and let go, a full-speed run on to `spot`
    /// easing in (`stickHomeIn`), on both levels.
    static func stickWant(_ stick: Vec2, at pos: Vec2, spot: Vec2, speed: Double, help: Bool) -> Vec2 {
        let push = min(stick.length, 1)
        let toSpot = spot - pos
        let gap = toSpot.length
        guard push > 1e-6 else { return homeIn(at: pos, spot: spot, speed: speed) }
        var want = stick * (speed / max(1, stick.length))
        if help, gap > 1e-6 { want = want + toSpot * (speed * stickLean * push * min(1, gap / 2) / gap) }
        let most = speed * push
        return want.length > most ? want * (most / want.length) : want
    }

    /// A run on to `spot` at up to `speed`, easing in over the last stretch (`stickHomeIn`).
    static func homeIn(at pos: Vec2, spot: Vec2, speed: Double) -> Vec2 {
        let toSpot = spot - pos
        let gap = toSpot.length
        guard gap > 1e-6 else { return .zero }
        return toSpot * (min(speed, gap * stickHomeIn) / gap)
    }

    // MARK: Diving

    /// How far a dive at play-clock `start` flies out along `toward` (unit length): to the point on its line
    /// nearest the ball, at least `diveLungeMin` and at most `diveRange`, from where the run had got to then.
    public static func diveLunge(route: [ChaseMark], chance: FieldChance, at start: Double, toward: Vec2) -> Double {
        var plain = chance
        plain.layout = nil
        plain.layoutX = nil
        plain.layoutY = nil
        let from = steeredPosition(route: route, fielder: chance.fielder, chance: plain, at: min(start, chance.time))
        let ball = nearerSpot(chance, to: from)
        return min(max((ball - from).dot(toward), diveLungeMin), diveRange)
    }

    /// The ball's spot for a fielder at `p`: the glove spot, or for a ball coming down at the wall the spot just
    /// inside it, whichever is nearer (as `chaseGap` judges).
    static func nearerSpot(_ chance: FieldChance, to p: Vec2) -> Vec2 {
        let inside = insideWall(chance.point)
        return (p - chance.point).length <= (p - inside).length ? chance.point : inside
    }

    /// Whether a dive at play-clock `time` covers the ball: from where the run had got to (no later than the ball
    /// arriving) it flies out along `toward` (`diveLunge`) and ends with the ball within `fielderReach`.
    public static func diveReaches(at time: Double, toward: Vec2, chance: FieldChance, route: [ChaseMark]) -> Bool {
        var plain = chance
        plain.layout = nil
        plain.layoutX = nil
        plain.layoutY = nil
        let from = steeredPosition(route: route, fielder: chance.fielder, chance: plain, at: min(time, chance.time))
        let lunge = diveLunge(route: route, chance: plain, at: time, toward: toward)
        return (nearerSpot(chance, to: from) - (from + toward * lunge)).length <= fielderReach + 1e-6
    }

    /// When a dive is in time, as seconds either side of the ball arriving: on Pro the same as Catch (the chance's
    /// window), on Easy from the catch band opening (a beat before the window); until the window's end, or on a
    /// quick ball as long after contact as a Catch (`catchLate`).
    public static func diveWindow(_ chance: FieldChance) -> (early: Double, late: Double) {
        let early = stickHelps(chance) ? max(chance.window, chance.time - chaseBandOpens(chance)) : chance.window
        return (early, catchLate(chance, window: chance.window))
    }

    /// Whether a dive at play-clock `time` along `toward` takes the ball: in time (`diveWindow`) and covering the
    /// ball (`diveReaches`).
    public static func diveCatches(at time: Double, toward: Vec2, chance: FieldChance, route: [ChaseMark]) -> Bool {
        let window = diveWindow(chance)
        guard time >= chance.time - window.early - 1e-9, time <= chance.time + window.late + 1e-9 else { return false }
        return diveReaches(at: time, toward: toward, chance: chance, route: route)
    }

    // MARK: How a try went

    /// How a try went, for the call slot and the haptics: caught cleanly or juggled (in the outer part of the
    /// window, still caught), bobbled (the fielder there, a little off the window: the ball drops), early or late,
    /// or in time but out of reach.
    public enum CatchFeel: String, Sendable, Hashable {
        case clean, juggled, bobbled, early, late, outOfReach
    }

    /// The share of the window either side of the ball that is a clean catch; further out it is juggled.
    public static let cleanShare = 0.5
    /// How far outside the window (in windows) a try with the fielder there is a bobble rather than early or late.
    public static let bobbleShare = 1.6

    /// How a try at play-clock `time` went (`made`: it took the ball; `reached`: the fielder was there; `window`:
    /// the window it was judged against, and `early` how far before the ball it opened, if not `window`, as a
    /// dive's on Easy, `diveWindow`; it closes `catchLate` after the ball). In time but not there is out of reach,
    /// whichever button it was.
    public static func catchFeel(made: Bool, reached: Bool, time: Double, chance: FieldChance,
                                 window: Double, early: Double? = nil) -> CatchFeel {
        let off = time - chance.time
        let late = catchLate(chance, window: window)
        if made { return abs(off) <= window * cleanShare + 1e-9 ? .clean : .juggled }
        let opens = early ?? window
        if off >= -opens - 1e-9, off <= late + 1e-9 { return .outOfReach }
        if reached, off < 0 ? -off <= window * bobbleShare + 1e-9 : off - late <= window * (bobbleShare - 1) + 1e-9 {
            return .bobbled
        }
        return off < 0 ? .early : .late
    }
}

// MARK: - The stick under the thumb

/// The left thumb's floating stick: it appears where the thumb lands, and how far the thumb has slid from there
/// (up to `radius` points) is how hard it is pushed.
public enum SpoonBallStick {
    /// Points from the stick's middle to full.
    public static let radius = 56.0
    /// The middle share of the stick that is let go (a resting thumb never creeps).
    public static let deadZone = 0.12

    /// The stick for a thumb that landed at `origin` and is now at `point` (screen points, y down): x right, y up,
    /// at most 1 long, nothing inside `deadZone` and the rest stretched to fill 0...1.
    public static func vector(from origin: Vec2, to point: Vec2, radius: Double = radius) -> Vec2 {
        guard radius > 0 else { return .zero }
        let raw = Vec2((point.x - origin.x) / radius, (origin.y - point.y) / radius)
        guard raw.isFinite else { return .zero }
        let length = raw.length
        guard length > deadZone else { return .zero }
        let push = min(1, (length - deadZone) / (1 - deadZone))
        return raw * (push / length)
    }

    /// Where the knob is drawn for a thumb at `point` (never further than `radius` from `origin`).
    public static func knob(from origin: Vec2, to point: Vec2, radius: Double = radius) -> Vec2 {
        let d = point - origin
        return d.length > radius ? origin + d * (radius / d.length) : point
    }
}

// MARK: - The timing cue and the misplay hook

extension Baseball {
    /// Seconds before the ball arrives that the Catch button's timing cue starts closing.
    public static let catchCueLead = 1.2

    /// The Catch button's timing cue (on both levels; Easy's window is wider, so its lit stretch is longer):
    /// `closing` runs from 1 down to 0 over `catchCueLead` as the ball comes in (the ring shrinks onto the button),
    /// `live` while a press now would be in time, and `window` the window's share of the lead (how thick the
    /// target band round the button is drawn).
    public struct CatchCue: Sendable, Hashable {
        public var closing: Double
        public var live: Bool
        public var window: Double
    }

    /// The timing cue at play-clock `time` for the run `route`.
    public static func catchCue(at time: Double, chance: FieldChance, route: [ChaseMark]) -> CatchCue {
        let window = catchWindow(chance, route: route)
        return CatchCue(closing: Easing.clamp01((chance.time - time) / catchCueLead),
                        live: time - chance.time >= -window - 1e-9 && time - chance.time <= catchLate(chance, window: window) + 1e-9,
                        window: min(1, window / catchCueLead))
    }

    /// A ball the glove got to but didn't hold: a Catch with the fielder there a little off the window, or a dive
    /// that covered the ball out of time. Who touched it (`fielder`), when the ball met the glove (play clock),
    /// where (field units) and how firm the touch was (`touch`, 0 a brush to 1 all but held), and where the
    /// fielder's glove was then (`glove`, the run's spot as the ball arrived; nil: not known): off to one side of
    /// the ball, the ball strikes the glove's other edge and glances that way (`misplayFlight`). Only what
    /// happened: where the ball goes from there is the misplayed ball's own flight, worked out elsewhere.
    public struct Misplay: Sendable, Hashable {
        public var fielder: Int
        public var time: Double
        public var spot: Vec2
        public var touch: Double
        public var glove: Vec2? = nil
    }

    /// The misplay (if any) of `attempt` on `chance` run along `route`: nil for a catch, for a try with the fielder
    /// nowhere near the ball, and for one so far off the window (`bobbleShare`) that the glove never got there.
    /// Pure, so the host and every phone can call it with the same try and route (the host has both in hand where
    /// it settles a try, `reduce`'s `.field`).
    public static func misplay(_ attempt: CatchAttempt, chance: FieldChance, route: [ChaseMark]) -> Misplay? {
        let window: Double
        let early: Double
        let reached: Bool
        if let toward = attempt.diveToward, !isTargetRoute(route) {
            if diveCatches(at: attempt.time, toward: toward, chance: chance, route: route) { return nil }
            reached = diveReaches(at: attempt.time, toward: toward, chance: chance, route: route)
            early = diveWindow(chance).early
            window = chance.window
        } else {
            if catches(at: attempt.time, chance: chance, route: route) { return nil }
            reached = chaseReaches(route: route, chance: chance) || laysOut(route: route, chance: chance)
            window = catchWindow(chance, route: route)
            early = window
        }
        guard reached else { return nil }
        let off = attempt.time - chance.time
        let outside = off < 0 ? max(0, -off - early) : max(0, off - catchLate(chance, window: window))
        let touch = 1 - outside / max(window * (bobbleShare - 1), 1e-6)
        guard touch > 1e-9 else { return nil }
        var plain = chance
        plain.layout = nil
        plain.layoutX = nil
        plain.layoutY = nil
        let at = steeredPosition(route: route, fielder: chance.fielder, chance: plain, at: chance.time)
        // The glove in whole hundredths, as the host marks it on the chance, so every phone's ball is the host's.
        return Misplay(fielder: chance.fielder, time: chance.time, spot: nearerSpot(chance, to: at),
                       touch: round(min(1, touch), 3), glove: Vec2(round(at.x, 2), round(at.y, 2)))
    }
}
