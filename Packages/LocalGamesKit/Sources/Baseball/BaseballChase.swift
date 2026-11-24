import Foundation
import GameCore
import RealtimeKit
import AppUI

// MARK: - Run to the ball (the fielder a player steers)

/// **Run to the ball**: on a fielding chance, one player on the fielding side (`FieldChance.by`, the half's
/// fielder `State.fieldBy`) can hold a thumb on the field and their fielder runs toward the spot under it; letting
/// go hands the fielder back to the usual run to the glove. The timing circle still decides the catch: inside the
/// band the lift (or a fresh tap) is the try, and the fielder has to be within `fielderReach` of the glove spot at
/// that moment. Steering marks (`ChaseMark`) go to the host, which keeps them in `State.route`; every phone and the
/// host walk the same marks through `steeredPosition`, a fixed-step and RNG-free run, so they all agree on where
/// the fielder was. With no marks the fielder runs exactly as it always did, so a play nobody steers settles as
/// before.
extension Baseball {
    // MARK: Release gate

    /// The one switch for shipping run-to-the-ball fielding in App Store builds. Off: an App Store build's host
    /// never hands out a fielder to steer (`State.fieldBy` stays nil) and its phones show no steering layer, so
    /// the game plays exactly as before. Xcode (DEBUG) and Labs (`KTG_LABS`, `scripts/testflight.sh --labs`)
    /// builds always have it. Turning it on for everyone is this one line.
    public static let chaseInAppStoreBuilds = true

    /// Whether a build steers fielders: every test build, and App Store builds once `chaseInAppStoreBuilds` is on.
    public static func chaseFieldingOn(testBuild: Bool) -> Bool { testBuild || chaseInAppStoreBuilds }

    /// Whether this build steers fielders (`AppModel.isTestBuild` is the build-time Labs flag).
    public static let chaseFielding: Bool = chaseFieldingOverride ?? chaseFieldingOn(testBuild: AppModel.isTestBuild)

    /// DEBUG builds only: `SPOONBALL_CHASE_FIELDING=0` (or `1`) in the environment switches the gate for a whole
    /// test run, so the suites can be run both ways (as `SPOONBALL_BASE_RUNNING` does for base running).
    static var chaseFieldingOverride: Bool? {
        #if DEBUG
        guard let flag = ProcessInfo.processInfo.environment["SPOONBALL_CHASE_FIELDING"] else { return nil }
        return flag != "0"
        #else
        return nil
        #endif
    }

    // MARK: Tuning

    /// A steered fielder runs this much faster than the auto-run to the same glove spot (never slower than this
    /// times `fielderSpeed`), so running to the shadow yourself is always at least as quick as letting go. On Pro
    /// only `Tuning.assist` of the extra (`hustle(for:)`).
    public static let chaseHustle = 1.25
    /// Inside this distance of the glove spot once the catch band is open, a steered fielder is drawn onto it by
    /// the moment the ball arrives. Scaled by `Tuning.assist` (`pull(for:)`).
    public static let chasePull = 6.0

    /// `chaseHustle` at the chance's level: the auto-run's pace plus `Tuning.assist` of the extra (exactly
    /// `chaseHustle` on Easy), so a steered run is never slower than letting go on any level.
    public static func hustle(for chance: FieldChance) -> Double { 1 + (chaseHustle - 1) * chance.tuning.assist }
    /// `chasePull` at the chance's level (exactly `chasePull` on Easy).
    public static func pull(for chance: FieldChance) -> Double { chasePull * chance.tuning.assist }
    /// The steering target is never more than this far from the fielder (a still thumb under a gliding camera must
    /// not send them chasing off across the field).
    public static let chaseLeash = 12.0
    /// At most this many marks are kept for one play (8 a second is plenty for the longest fly).
    public static let routeCap = 48
    /// The phone sends at most this many marks a second, and only for a target that moved `chaseSendDistance`
    /// (field units) or more, besides touch-down and lift.
    public static let chaseSendRate = 8.0
    public static let chaseSendDistance = 1.5
    /// The highest mark number the host takes (a phone counts from 1 each play, a few dozen at most), so a
    /// mark's number can always be counted on from.
    public static let maxChaseSeq = 100_000
    /// Furthest from home plate (field units, either axis) a steering target may be.
    public static let chaseFieldLimit = 140.0
    /// The fixed step `steeredPosition` runs at (host, phones and bots alike).
    public static let chaseStep = 1.0 / 30

    /// How far inside the outfield wall's inner face (`fenceDistance`) a fielder's middle always stays. A rule,
    /// fixed here (it was the salt shaker's footprint, 3.4512..., plus 0.4 of air), never worked out from how the
    /// pieces are drawn: the art (`SpoonBallPieces.footprint`, sized by `SpoonBallProportions`) has to fit inside
    /// it, with 0.4 to spare, so neither a piece nor its ring ever touches the chocolate (`BaseballProportionsTests`).
    public static let wallClearance: Double = 3.8512395858764648
    /// The furthest a fielder stands from home plate (`insideWall`).
    public static var fielderLimit: Double { fenceDistance - wallClearance }

    /// `p` kept inside the wall: a point further out than `fielderLimit` comes straight in to it. Applied after
    /// every step of a run, it lets a fielder pushed at the wall slide along it (only the outward part of a step
    /// is taken away), never stick or shake.
    public static func insideWall(_ p: Vec2) -> Vec2 {
        let r = p.length
        return r > fielderLimit ? p * (fielderLimit / r) : p
    }

    /// When the catch band opens: from here on a touch is a try for the ball, and steering is locked. The early-tap
    /// grace before the window is the chance's level's (`Tuning.earlyTapGrace`; `earlyTapGrace` on Easy), the
    /// same one `isTooEarlyToField` uses, so a try in the band is never dropped as too early.
    public static func chaseBandOpens(_ chance: FieldChance) -> Double {
        chance.time - chance.window - chance.tuning.earlyTapGrace
    }

    /// When the catch window itself opens for this run (`catchWindow`): the grace after the band.
    public static func chaseWindowOpens(_ chance: FieldChance, route: [ChaseMark]) -> Double {
        chance.time - catchWindow(chance, route: route)
    }

    /// How far inside the window a try held from the grace before it is made (`heldTryTime`).
    public static let heldTryInset = 0.01

    /// When a try made in the grace before the window (a lift or a touch a beat early) is made: `heldTryInset`
    /// inside the window, on a whole millisecond (a `CatchAttempt`'s own rounding leaves it there), so it is
    /// always in time, on the phone and the host alike, never on the window's very edge.
    public static func heldTryTime(_ chance: FieldChance, route: [ChaseMark]) -> Double {
        round(chaseWindowOpens(chance, route: route) + heldTryInset, 3)
    }

    /// When the auto-run reaches the glove spot (a beat before the ball, as fielders always have).
    public static func autoArrival(_ chance: FieldChance) -> Double { max(0.3, chance.time - 0.08) }

    /// How fast a steered fielder runs on this chance: `chaseHustle` times the auto-run's pace to the glove.
    public static func chaseSpeed(fielder: Int, chance: FieldChance) -> Double {
        let auto = (fielderHomes[fielder] - chance.point).length / autoArrival(chance)
        return hustle(for: chance) * max(fielderSpeed, auto)
    }

    /// One steering message: from play-clock second `time` the fielder runs toward (`x`, `y`) (field units), or
    /// with no target, the thumb lifted and the fielder runs to the glove by itself again. `seq` counts up through
    /// the play, so a mark that arrives after a newer one is ignored.
    /// A mark from the stick (`stick`, `BaseballStick.swift`) carries the stick instead of a target: from `time`
    /// the fielder runs that way, as fast as the stick is pushed (a stick of length 0: let go). One play is run
    /// one way or the other, never both (`validateChase`).
    public struct ChaseMark: Codable, Sendable, Hashable {
        public var pitch: Int
        public var seq: Int
        public var time: Double
        public var x: Double?
        public var y: Double?
        /// The stick in field directions (`Baseball.stickToField`), at most 1 long, on 2 places; nil on a mark
        /// that steers to a spot (and left out of the message).
        public var sx: Double?
        public var sy: Double?
        enum CodingKeys: String, CodingKey { case pitch = "n", seq = "s", time = "t", x, y, sx, sy }

        public init(pitch: Int, seq: Int, time: Double, target: Vec2? = nil, stick: Vec2? = nil) {
            self.pitch = pitch
            self.seq = seq
            self.time = Baseball.round(time, 3)
            self.x = target.map { Baseball.round($0.x, 1) }
            self.y = target.map { Baseball.round($0.y, 1) }
            let stick = stick.map { Baseball.stickRounded($0) }
            self.sx = stick?.x
            self.sy = stick?.y
        }

        /// Where the thumb is, or nil for a lift.
        public var target: Vec2? {
            guard let x, let y else { return nil }
            return Vec2(x, y)
        }

        /// The stick this mark sets (nil: not a stick mark).
        public var stick: Vec2? {
            guard let sx, let sy else { return nil }
            return Vec2(sx, sy)
        }
    }

    /// The steered fielder's run, walked from the start of the play: where they are at the end, and how things
    /// stood the moment the catch band opened (`bandSteering`: a thumb was down; `bandGap`: distance to the glove).
    public struct ChaseTrace: Sendable, Hashable {
        public var position: Vec2
        public var steering: Bool
        public var pulled: Bool
        public var bandSteering: Bool?
        public var bandGap: Double?
    }

    /// The auto-run from home to the glove spot: today's fielder motion, unchanged.
    static func autoRun(fielder: Int, chance: FieldChance, at time: Double) -> Vec2 {
        Vec2.lerp(fielderHomes[fielder], chance.point,
                  Easing.easeInOut(Easing.clamp01(time / autoArrival(chance))))
    }

    /// Walks `route` (sorted by time, as the host keeps it) in fixed `chaseStep` steps up to `time` (never past the
    /// ball reaching the glove; the fielder stands there after). Before the first mark, and with no marks at all,
    /// the fielder auto-runs exactly as before. A mark with a target sends them hustling toward it (at
    /// `chaseSpeed`, the target kept within `chaseLeash` of where they were); a lift sends them on to the glove by
    /// themselves from wherever they are, easing in to arrive when the auto-run would. Once the band is open, a
    /// steered fielder within `chasePull` of the glove is drawn toward it to arrive as the ball does. Once a
    /// player has steered, no step is ever faster than `chaseSpeed` (the lift's run back and the pull included),
    /// so a fielder run off the wrong way may not get back in time, and then the ball isn't caught. A steered
    /// fielder (and their target) is always kept inside the outfield wall (`insideWall`), sliding along it.
    public static func chaseTrace(route: [ChaseMark], fielder: Int, chance: FieldChance, at time: Double) -> ChaseTrace {
        let glove = chance.point
        guard !route.isEmpty else {
            let p = autoRun(fielder: fielder, chance: chance, at: time)
            return ChaseTrace(position: p, steering: false, pulled: false, bandSteering: time >= chaseBandOpens(chance) ? false : nil,
                              bandGap: nil)
        }
        let end = min(max(time, 0), chance.time)
        let band = chaseBandOpens(chance)
        let arrive = autoArrival(chance)
        let speed = chaseSpeed(fielder: fielder, chance: chance)
        let pullDistance = pull(for: chance)
        var pos = fielderHomes[fielder]
        var target: Vec2?
        var steering = false
        var resumed: (from: Vec2, at: Double)?
        var pulled = false
        var trace = ChaseTrace(position: pos, steering: false, pulled: false, bandSteering: nil, bandGap: nil)
        var t = 0.0
        var next = 0
        var step = 0
        while t < end - 1e-9 {
            while next < route.count, route[next].time <= t + 1e-9 {
                let mark = route[next]
                next += 1
                if let goal = mark.target {
                    let d = goal - pos
                    target = insideWall(d.length > chaseLeash ? pos + d * (chaseLeash / d.length) : goal)
                    steering = true
                } else if steering {
                    steering = false
                    target = nil
                    resumed = (pos, t)
                }
            }
            if trace.bandSteering == nil, t >= band - 1e-9 {
                trace.bandSteering = steering
                trace.bandGap = (glove - pos).length
            }
            let after = min(Double(step + 1) * chaseStep, end)
            let h = after - t
            let from = pos
            if steering {
                // Drawn onto the glove spot, or for a ball coming down at the wall the spot just inside it.
                let spot = insideWall(glove)
                if !pulled, t >= band - 1e-9, (spot - pos).length <= pullDistance { pulled = true }
                if pulled {
                    let left = chance.time - t
                    pos = left <= h + 1e-9 ? spot : pos + (spot - pos) * (h / left)
                } else if let target {
                    let d = target - pos
                    let reach = speed * h
                    pos = d.length <= reach ? target : pos + d * (reach / d.length)
                }
            } else if let resumed {
                let u = (after - resumed.at) / max(arrive - resumed.at, chaseStep)
                pos = Vec2.lerp(resumed.from, glove, Easing.easeOut(Easing.clamp01(u)))
            } else {
                pos = autoRun(fielder: fielder, chance: chance, at: after)
            }
            if steering || resumed != nil {
                // Never faster than the fielder can run: the whole step, whatever moved them.
                let moved = pos - from
                let reach = speed * h
                if moved.length > reach { pos = from + moved * (reach / moved.length) }
                pos = insideWall(pos)
            }
            t = after
            step += 1
        }
        if trace.bandSteering == nil, t >= band - 1e-9 {
            trace.bandSteering = steering
            trace.bandGap = (glove - pos).length
        }
        trace.position = pos
        trace.steering = steering
        trace.pulled = pulled
        return trace
    }

    /// Where the chance's fielder is `time` seconds into the play, run along `route` (`chaseTrace`, or on the
    /// stick `stickRun`). Pure and the same on every phone and the host for the same marks; an empty route is the
    /// old auto-run. A stick dive (`FieldChance.layoutToward`) ends the run at its moment (the dive itself is
    /// `layoutSlide`).
    public static func steeredPosition(route: [ChaseMark], fielder: Int, chance: FieldChance, at time: Double) -> Vec2 {
        if isCut(chance, route: route) { return cutRun(route: route, fielder: fielder, chance: chance, at: time).position }
        let time = stickDiveStop(route: route, chance: chance, at: time)
        if isStickRoute(route) { return stickRun(route: route, fielder: fielder, chance: chance, at: time).position }
        return chaseTrace(route: route, fielder: fielder, chance: chance, at: time).position
    }

    /// Whether the fielder is within reach of the glove spot as the ball gets there (or, for a ball coming down
    /// at the wall, of the spot on their side of it where they stand to take it).
    public static func chaseReaches(route: [ChaseMark], chance: FieldChance) -> Bool {
        chaseGap(route: route, chance: chance) <= fielderReach + 1e-6
    }

    /// How far the fielder is from the ball as it gets there (from the glove spot, or for a ball coming down at
    /// the wall the spot on their side of it, whichever is nearer).
    public static func chaseGap(route: [ChaseMark], chance: FieldChance) -> Double {
        let at = steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: chance.time)
        return min((at - chance.point).length, (at - insideWall(chance.point)).length)
    }

    /// Whether the fielder on `chance` is drawn diving (`FieldChance.dive`, the old dive, not a lay-out): only
    /// when the run comes up short of the ball (`chaseReaches`). A fielder steered right to it takes it on their
    /// feet: John's third baseman dived for a liner hit straight at him (an unsteered run, an empty route, is the
    /// dive the chance was made for). Every phone agrees: the route is the host's (`HitRecord.route`).
    public static func drawsDive(_ chance: FieldChance, route: [ChaseMark]) -> Bool {
        guard chance.dive, chance.layout == nil else { return false }
        return route.isEmpty || !chaseReaches(route: route, chance: chance)
    }

    // MARK: Laying out

    /// The timing circle for a lay-out (`laysOut`): tighter than any chance's own. Scaled by `Tuning.catchWindow`
    /// like every other window (`catchWindow`).
    public static let layoutWindow = 0.15
    /// Seconds from the ball reaching a fielder who laid out for it until they are up and can throw
    /// (`throwOpens`).
    public static let diveGetUp = 0.75
    /// Seconds a lay-out takes to stretch full length (the body flies out, `layoutPose`).
    public static let layoutStretch = 0.22
    /// Seconds a fielder on the ground takes to get back up (the end of `diveGetUp`, or quicker after a miss).
    public static let getUpSeconds = 0.45
    /// Seconds from being up after a dive to the ball leaving the hand (set the feet and throw): a throw after a
    /// dive is never drawn from the ground (`liveRelease`).
    public static let diveThrowBeat = 0.2

    /// The play-clock second a fielder who dived or laid out for `chance` (`FieldChance.dive`, `layout`) is back on
    /// their feet: `diveGetUp` after the ball when they have it (no throw before then, `throwOpens`,
    /// `liveRelease`); after a miss (`pickup`: when the ball they then chase is picked up) sooner, half way to it at
    /// most, so they scramble up and run rather than slide along lying down. The ball's moment for anyone else.
    public static func diveUpAt(_ chance: FieldChance, pickup: Double? = nil) -> Double {
        guard chance.dive || chance.layout != nil else { return chance.time }
        guard let pickup else { return chance.time + diveGetUp }
        return chance.time + min(0.6, max(0.25, (pickup - chance.time) / 2))
    }

    /// How far down a fielder who dived (the old tap dive, `FieldChance.dive`, no lay-out) is drawn at play-clock
    /// `time` (0 upright ... 1 stretched out): over the 0.3 s up to the ball, held there, and back up over
    /// `getUpSeconds` by `upAt` (`diveUpAt`). It used to stay down for the rest of the play, so the throw was made
    /// lying on the grass.
    public static func diveDown(_ chance: FieldChance, upAt: Double, at time: Double) -> Double {
        guard chance.dive, chance.layout == nil else { return 0 }
        let d = time - chance.time
        guard d > -0.3, time < upAt else { return 0 }
        let down = min(1, (d + 0.3) / 0.25)
        let rise = min(getUpSeconds, max(0.05, upAt - chance.time))
        guard time > upAt - rise else { return down }
        return down * (1 - Easing.easeInOut(Easing.clamp01((time - (upAt - rise)) / rise)))
    }

    /// Whether a try on this run is a lay-out: the player steered (an empty route never is, so with steering off
    /// nothing changes), and the fielder ends up just out of reach of the ball, within `fielderReach` plus
    /// `diveRange`. Their try is then a dive, with `layoutWindow` for its timing; made, it takes the ball, missed,
    /// the ball goes on past for the hit. Once the band is open the route is fixed, so this is settled by then and
    /// every phone and the host agree on it.
    public static func laysOut(route: [ChaseMark], chance: FieldChance) -> Bool {
        // On the stick a dive is the player's own (`diveCatches`): the Catch never lays out by itself.
        guard !route.isEmpty, !isStickRoute(route) else { return false }
        let gap = chaseGap(route: route, chance: chance)
        return gap > fielderReach + 1e-6 && gap <= fielderReach + diveRange + 1e-6
    }

    /// The moment a try at play-clock `time` lays out (`laysOut`), as the host records it in `FieldChance.layout`:
    /// never before the band opened, never after the ball got there.
    public static func layoutMoment(_ time: Double, chance: FieldChance) -> Double {
        round(min(max(time, chaseBandOpens(chance), 0), chance.time), 3)
    }

    /// The lay-out drawn on the steered run: from `chance.layout`, the fielder flies out along the line to the
    /// ball, covering the gap left over their reach (`chaseGap` less `fielderReach`, at most `diveRange`) over
    /// `layoutStretch`, and lies there. Zero before the lay-out, and with none.
    public static func layoutSlide(route: [ChaseMark], chance: FieldChance, at time: Double) -> Vec2 {
        if let toward = chance.layoutToward, !isTargetRoute(route) {
            // A stick dive: out along the way it dived (`diveLunge`).
            guard let start = chance.layout, time > start else { return .zero }
            let lunge = diveLunge(route: route, chance: chance, at: start, toward: toward)
            return toward * (lunge * Easing.easeOut(Easing.clamp01((time - start) / layoutStretch)))
        }
        guard let start = chance.layout, time > start, !route.isEmpty else { return .zero }
        let at = steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: chance.time)
        let ball = (at - chance.point).length <= (at - insideWall(chance.point)).length ? chance.point
            : insideWall(chance.point)
        let d = ball - at
        let gap = d.length
        guard gap > 1e-9 else { return .zero }
        let reach = min(max(0, gap - fielderReach), diveRange)
        return d * (reach / gap * Easing.easeOut(Easing.clamp01((time - start) / layoutStretch)))
    }

    /// The lay-out pose at play-clock `time` (nil: not laid out): how far down (0 upright, 1 full length
    /// `layoutStretch` after the try, held past the ball, then up again by `diveGetUp` after it) and the way they dived (field units,
    /// unit length), for the 3D view to tilt the piece.
    /// `pickup`: after a miss, when the ball they chase is picked up (`diveUpAt`: up sooner, before they run).
    public static func layoutPose(route: [ChaseMark], chance: FieldChance, pickup: Double? = nil, at time: Double)
        -> (down: Double, toward: Vec2)? {
        let stickDive = chance.layoutToward.flatMap { isTargetRoute(route) ? nil : $0 }
        guard let start = chance.layout, time >= start, !route.isEmpty || stickDive != nil else { return nil }
        let at = steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: chance.time)
        var toward = stickDive ?? chance.point - at
        if toward.length < 1e-6 { toward = chance.point }
        guard toward.length > 1e-9 else { return nil }
        let up = diveUpAt(chance, pickup: pickup)
        let rise = min(getUpSeconds, max(0.05, up - chance.time))
        let rising = up - rise
        let down: Double
        if time < rising {
            down = Easing.easeOut(Easing.clamp01((time - start) / layoutStretch))
        } else if time < up {
            // Up from however far down they got (a short lay-out never snaps to full length to rise).
            let low = Easing.easeOut(Easing.clamp01((rising - start) / layoutStretch))
            down = low * (1 - Easing.easeInOut((time - rising) / rise))
        } else {
            return nil
        }
        return (down, toward * (1 / toward.length))
    }

    /// A dive the player ran down themselves: steering when the band opened, already within `chasePull` of the
    /// spot. It is no longer a dive, so it gets a normal fly ball's window.
    public static func hustledDive(route: [ChaseMark], chance: FieldChance) -> Bool {
        guard chance.dive, !route.isEmpty, !isStickRoute(route) else { return false }
        let trace = chaseTrace(route: route, fielder: chance.fielder, chance: chance, at: chance.time)
        return trace.bandSteering == true && (trace.bandGap ?? .infinity) <= pull(for: chance)
    }

    /// The catch window for this chance after this run (`hustledDive` widens a dive's to a fly ball's; a lay-out,
    /// `laysOut`, tightens it to `layoutWindow`), both at the chance's level (`Tuning.catchWindow`), like the
    /// chance's own window.
    public static func catchWindow(_ chance: FieldChance, route: [ChaseMark]) -> Double {
        let scale = chance.tuning.catchWindow
        if hustledDive(route: route, chance: chance) { return max(chance.window, flyWindow * scale) }
        if laysOut(route: route, chance: chance) { return min(chance.window, layoutWindow * scale) }
        return chance.window
    }

    /// **Time to read the ball.** The catch window never closes sooner than this after contact (game seconds, at
    /// the chance's level: `Tuning.catchWindow` of it, so 1.2 on Easy, 1.6 s seen at `pace` 0.75, and 0.96 on Pro,
    /// 1.3 s seen). Most chances come quicker than a child can react: a liner is in the glove 0.4 s (seen) after
    /// contact and a grounder 0.9 s (`airReady`, `fieldReady`), and the window closed 0.3 s after that, before a
    /// six-year-old had found the Catch button. Now the ball reaches the glove when it always did, and on a quick
    /// chance it waits there, the Catch ring lit, until this long after contact: a try then still takes it
    /// (`catchLate`). Only the late edge moves: a try too early is still too early, and a fly ball (in the glove
    /// later than this anyway) is timed as before. The catch counts from the moment the ball got there
    /// (`resolveLiveCatch`), but the throw can't go before the try, so a slow try costs the throw time, as it
    /// should. Computers react at once and time their tries on the ball, as they always did (`BaseballBot`).
    public static let catchReadSeconds = 1.2

    /// The window's late edge for a try timed against `window` (seconds after the ball reaches the glove): the
    /// window, or for a quick chance as far as `catchReadSeconds` after contact.
    public static func catchLate(_ chance: FieldChance, window: Double) -> Double {
        max(window, catchReadSeconds * chance.tuning.catchWindow - chance.time)
    }

    /// The late edge of this run's catch window (`catchWindow`, `catchLate`).
    public static func catchLate(_ chance: FieldChance, route: [ChaseMark]) -> Double {
        catchLate(chance, window: catchWindow(chance, route: route))
    }

    /// Whether a try at play-clock `time` is in this run's window: from `catchWindow` before the ball reaches the
    /// glove until `catchLate` after.
    public static func inCatchWindow(_ time: Double, chance: FieldChance, route: [ChaseMark]) -> Bool {
        let window = catchWindow(chance, route: route)
        let off = time - chance.time
        return -off <= window && off <= catchLate(chance, window: window)
    }

    /// Whether a try at play-clock `time` takes the ball: in the window (`inCatchWindow`), and the fielder there
    /// (or near enough to lay out for it, `laysOut`).
    public static func catches(at time: Double, chance: FieldChance, route: [ChaseMark]) -> Bool {
        guard inCatchWindow(time, chance: chance, route: route) else { return false }
        return chaseReaches(route: route, chance: chance) || laysOut(route: route, chance: chance)
    }

    // MARK: Running under it (the Nov 23 playtest)

    /// **Routine balls catch themselves.** John and a friend found the Catch timing confusing ("it might be better
    /// if we make it just run underneath it"). Now the fielder runs to where the ball comes down by themselves (the
    /// stick still steers, `stickRun`), and a ball they are under when it gets there is caught by the host without
    /// a press (`autoCatch`), for a person and a computer alike: the same rule, the same misplay roll
    /// (`routineMisplays`), so the two field a routine ball equally well. The one press left is Dive, for a ball
    /// just out of reach (`diveIsTheTry`).

    /// Whether the run was ever steered: a mark to a spot, or the stick pushed off its middle. A run nobody steered
    /// (no marks, or only let-go marks) is the fielder's own.
    public static func runSteered(_ route: [ChaseMark]) -> Bool {
        route.contains { $0.target != nil || ($0.stick.map { $0.length > 1e-6 } ?? false) }
    }

    /// Whether the ball is caught without a press as it gets to the glove: the fielder is there (`chaseReaches`)
    /// and it is not a ball they could only get by diving (`FieldChance.dive`, unless a steered run got them under
    /// it), nor one already laid out for.
    public static func catchesItself(_ chance: FieldChance, route: [ChaseMark]) -> Bool {
        // A grounder cut off on the stick is scooped where the fielder meets its path (`cutCatch`).
        guard chance.layout == nil, !isCut(chance, route: route) else { return false }
        if chance.dive, !runSteered(route) { return false }
        return chaseReaches(route: route, chance: chance)
    }

    /// Whether a Dive is the one thing that can get this ball: not one that catches itself, and either a dive
    /// chance nobody steered or a run coming up just short (past the glove's reach, within a dive).
    public static func diveIsTheTry(_ chance: FieldChance, route: [ChaseMark]) -> Bool {
        guard chance.layout == nil, !isCut(chance, route: route), !catchesItself(chance, route: route) else {
            return false
        }
        if chance.dive, !runSteered(route) { return true }
        let gap = chaseGap(route: route, chance: chance)
        return gap > fielderReach + 1e-6 && gap <= fielderReach + diveRange + 1e-6
    }

    /// The share of routine chances a fielder misplays at each level (a ball on the ground, a ball in the air):
    /// a bobble or a ball through the legs (`misplayFlight`, the tap model's touch), so not every ball is an out.
    /// About what the computers' tap timing gave before (`catchSpread` against the windows), the same for people.
    /// A computer's fielders (`computerLevel`, its level) by that level instead: the youngest 8 in 100 on the
    /// ground and 5 in the air, the best 2 and 1 (John, Nov 24: easier computers make more mistakes, harder ones
    /// are steadier; a routine fly is still caught nearly every time at the bottom).
    public static func routineMisplayShare(_ chance: FieldChance, computerLevel: Double? = nil) -> Double {
        let level = chance.difficulty ?? .easy
        let ground = chance.hang <= 0
        if let computerLevel {
            let l = min(max(computerLevel, 0), 1)
            return ground ? 0.08 - 0.06 * l : 0.05 - 0.04 * l
        }
        switch level {
        case .easy: return ground ? 0.07 : 0.04
        case .pro: return ground ? 0.11 : 0.07
        }
    }

    /// Whether the routine `chance` on pitch `pitch` is misplayed (`routineMisplayShare`): a hash of the chance's
    /// own numbers, so it draws nothing from the RNG and the host's answer never depends on who is fielding.
    public static func routineMisplays(_ chance: FieldChance, pitch: Int, computerLevel: Double? = nil) -> Bool {
        let t: Int = Int((chance.time * 100).rounded()) &* 6_700_417
        let x: Int = Int((chance.x * 10).rounded()) &* 2_147_483_647
        let y: Int = Int((chance.y * 10).rounded()) &* 524_287
        var h = UInt64(bitPattern: Int64(t &+ x &+ y &+ pitch &* 8191 &+ chance.fielder &* 131))
        h = (h ^ (h >> 30)) &* 0xbf58476d1ce4e5b9
        h = (h ^ (h >> 27)) &* 0x94d049bb133111eb
        h ^= h >> 31
        return Double(h % 10_000) / 10_000 < routineMisplayShare(chance, computerLevel: computerLevel)
    }

    /// How long after the ball gets to the glove the host settles a routine chance (`autoCatch`): a tenth of a
    /// second in the glove, too short to see (the catch counts from the ball's arrival, `resolveLiveCatch`), which
    /// leaves an older phone's Catch tap in time to be taken as it always was.
    public static let autoCatchBeat = 0.1

    /// The host settles a routine chance as the ball gets to the glove (`catchesItself`): caught, or misplayed
    /// (`routineMisplays`). The catcher of record is the chance's runner, or the fielding side's pitcher (who a
    /// computer side taps for). Nil: nothing to settle now.
    static func autoCatch(_ state: inout State, at elapsed: Double) -> [GameEffect]? {
        // Not yet settled: both endings still waiting (a live catch keeps the chance but drops the missed ending;
        // a foul pop-up has no missed ending, and a live catch of one marks its catcher).
        guard state.phase == .play, state.throwChoice == nil, let chance = state.chance, state.ifFielded != nil,
              state.ifMissed != nil || (chance.foul == true && state.runCatcher == nil),
              elapsed >= chance.time + autoCatchBeat - 1e-9, catchesItself(chance, route: state.route) else { return nil }
        guard let player = chance.by ?? state.pitcher else { return nil }
        let misplays = routineMisplays(chance, pitch: state.pitchNumber, computerLevel: computerLevel(state, player))
        return resolveCatch(&state, fielded: !misplays, by: player)
    }

    // MARK: Who fields

    /// The player who runs the fielder for the half: in two-a-side the one who isn't pitching, unless that's a
    /// computer and the pitcher isn't (a child never just watches a computer field for them); on a side of one,
    /// the pitcher (`fielder(side:pitcher:bots:)`, the rule `whoDefends` uses too). Nil when steering is off in
    /// this build or nobody is left on the side.
    static func chooseFieldBy(_ state: State) -> PlayerID? {
        guard state.chaseOn, state.teams.indices.contains(1 - state.half) else { return nil }
        return fielder(side: present(state.teams[1 - state.half], state), pitcher: state.pitcher, bots: state.bots)
    }

    /// A steering mark must come from the player running this chance's fielder, for the live chance, at a moment
    /// that is possible (the same rules as a catch tap), with a target on the table.
    static func validateChase(_ state: State, _ mark: ChaseMark, from player: PlayerID) throws -> FieldChance {
        guard state.phase == .play, let chance = state.chance, state.throwChoice == nil,
              mark.pitch == state.pitchNumber else {
            throw GameError("That play is already over")
        }
        guard let by = chance.by, by == player else { throw GameError("You're not running this one") }
        let elapsed = phaseElapsed(state)
        guard mark.time.isFinite, mark.time >= 0, mark.time <= elapsed + timingTolerance else {
            throw GameError("That run didn't line up with the ball")
        }
        guard elapsed - mark.time <= maxSwingLag else { throw GameError("That run arrived too late") }
        guard (mark.x == nil) == (mark.y == nil), (1...maxChaseSeq).contains(mark.seq) else {
            throw GameError("That run didn't make sense")
        }
        if mark.sx != nil || mark.sy != nil {
            // A stick mark: the stick alone, no longer than full.
            guard let sx = mark.sx, let sy = mark.sy, mark.x == nil, sx.isFinite, sy.isFinite,
                  sx * sx + sy * sy <= stickLimit * stickLimit else {
                throw GameError("That run didn't make sense")
            }
        }
        // One play is run one way: on the stick, or to a spot.
        if let first = state.route.first, (first.sx != nil) != (mark.sx != nil) {
            throw GameError("That run didn't make sense")
        }
        if let x = mark.x, let y = mark.y {
            guard x.isFinite, y.isFinite, abs(x) <= chaseFieldLimit, abs(y) <= chaseFieldLimit else {
                throw GameError("That run is off the table")
            }
        }
        return chance
    }

    /// Keeps a valid mark: in order (an older `seq` is dropped), its moment never before the last mark's nor
    /// after what the host has simulated, and only while the band is still closed (after that steering is locked
    /// and a mark changes nothing).
    /// On the stick (`ChaseMark.stick`) the run stays open until the ball arrives (the Catch and Dive are their own
    /// buttons), and a play keeps up to `stickRouteCap` marks.
    static func applyChase(_ state: inout State, _ mark: ChaseMark, chance: FieldChance) -> [GameEffect] {
        if let last = state.route.last, mark.seq <= last.seq { return [] }
        let stick = mark.sx != nil
        guard state.route.count < (stick ? stickRouteCap : routeCap) else { return [] }
        let time = min(max(mark.time, state.route.last?.time ?? 0), phaseElapsed(state))
        guard time < (stick ? steerUntil(chance) : chaseBandOpens(chance)) else { return [] }
        var kept = mark
        kept.time = round(time, 3)
        state.route.append(kept)
        return []
    }

    /// The chance's runner left: nobody steers it now (`by` cleared, so anyone on the side may tap as before), and
    /// a fielder they were steering runs on to the glove by itself from where they had got to.
    static func dropChaser(_ state: inout State) {
        guard var chance = state.chance, chance.by != nil else { return }
        chance.by = nil
        state.chance = chance
        let time = phaseElapsed(state)
        if let last = state.route.last, last.target != nil, time < chaseBandOpens(chance) {
            // `validateChase` keeps every kept seq at most `maxChaseSeq`, so this can't overflow.
            state.route.append(ChaseMark(pitch: state.pitchNumber, seq: min(last.seq, maxChaseSeq) + 1,
                                         time: max(time, last.time)))
        } else if let last = state.route.last, last.stick != nil, time < steerUntil(chance) {
            // On the stick: a mark with no stick, so from here they run on to the ball by themselves at full speed
            // on either level (`stickRun`), as a fielder nobody steers always has. It may take the place the stick
            // cap kept for nothing else: the player is gone, so no other mark comes.
            state.route.append(ChaseMark(pitch: state.pitchNumber, seq: min(last.seq, maxChaseSeq) + 1,
                                         time: max(time, last.time)))
        }
    }
}
