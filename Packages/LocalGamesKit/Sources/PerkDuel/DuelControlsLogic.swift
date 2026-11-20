import Foundation
import GameCore
import AppUI
import RealtimeKit

// The thumb controls' arithmetic (spec 3.1 and 3.2): the floating move stick with jump on the up gesture, the
// floating aim stick with power from drag length, tap detection, aim assist and auto-flick. Plain Swift so every
// threshold is tested off the phone (`PerkDuelControlsTests`); `DuelControls.swift` only draws and forwards.

/// The floating thumb sticks' maths (move and aim). Wherever a thumb lands is that stick's centre. Points in
/// screen space (y down, the same way up as the world).
public enum DuelStick {
    /// Drag distance (points) for a full push.
    public static let travel = 56.0
    /// Pushes shorter than this share of `travel` count as no push.
    public static let deadZone = 0.1
    /// Share of the response that is linear; the rest is quadratic. Mostly linear, so a half push already runs at
    /// a useful pace (small hands rarely push to the rim).
    public static let linearShare = 0.6
    /// A push this share of `travel` long is already full strength.
    public static let fullAt = 0.85
    /// The move stick pushed up past `jumpOn` (as a share of travel) is a jump press; it re-arms above `jumpOff`,
    /// and the jump stays held (full height) while the stick is beyond `jumpOff`.
    public static let jumpOn = -0.5, jumpOff = -0.3
    /// The move stick pushed down past this is "down" (`my = 1`: drop through a plank, fast-fall).
    public static let downOn = 0.6
    /// Points the aim thumb must move before the drag aims; released sooner than `tapTime` without that is a tap.
    public static let aimThreshold = 14.0, tapTime = 0.18

    /// Strength (0...1) for a raw deflection `length` (0...1 of travel, longer is clamped).
    public static func response(_ length: Double) -> Double {
        guard length.isFinite, length > deadZone else { return 0 }
        let t = (min(length, fullAt) - deadZone) / (fullAt - deadZone)
        return linearShare * t + (1 - linearShare) * t * t
    }

    /// Run (-1...1) from the horizontal part of the push.
    public static func run(origin: Vec2, touch: Vec2) -> Double {
        guard origin.isFinite, touch.isFinite else { return 0 }
        let dx = (touch.x - origin.x) / travel
        return (dx < 0 ? -1 : 1) * response(abs(dx))
    }

    /// The vertical part of the push as a share of travel, -1 up ... 1 down.
    public static func vertical(origin: Vec2, touch: Vec2) -> Double {
        guard origin.isFinite, touch.isFinite else { return 0 }
        return min(max((touch.y - origin.y) / travel, -1), 1)
    }

    /// A press needs a push this much steeper than it is wide (within about 51 degrees of straight up, so 39 degrees
    /// or more above level), so running on a slightly raised thumb never jumps.
    public static let jumpSteepness = 0.8

    /// The vertical push the jump gesture reads: the real one once the jump is held, otherwise 0 unless the push
    /// is steep enough (`jumpSteepness`).
    public static func jumpPush(origin: Vec2, touch: Vec2, held: Bool) -> Double {
        let v = vertical(origin: origin, touch: touch)
        guard !held, v < 0 else { return v }
        let dx = abs(touch.x - origin.x) / travel
        return -v > jumpSteepness * dx ? v : 0
    }

    /// The jump gesture: `held` while the stick is beyond `jumpOff`, `pressed` on the step it first passes `jumpOn`
    /// after re-arming.
    public static func jumpState(wasHeld: Bool, vertical: Double) -> (held: Bool, pressed: Bool) {
        guard vertical.isFinite else { return (false, false) }
        if wasHeld { return (vertical < jumpOff, false) }
        let pressed = vertical < jumpOn
        return (pressed, pressed)
    }

    /// The stick as the input carries it: x = run (-1...1); y = 1 when pushed down past `downOn`, otherwise the
    /// vertical push through the same curve as running (negative up), which only the roll direction, a ceiling
    /// grip and the pop-up roll read.
    public static func move(origin: Vec2, touch: Vec2) -> Vec2 {
        guard origin.isFinite, touch.isFinite else { return .zero }
        let v = vertical(origin: origin, touch: touch)
        let y = v > downOn ? 1 : (v < 0 ? -1 : 1) * response(abs(v))
        return Vec2(run(origin: origin, touch: touch), y)
    }

    /// The aim vector (direction times power 0.55...1) for the aim thumb at `touch` on a stick centred at
    /// `origin`, or nil while it is within `aimThreshold` of the centre. Full power at `travel` points.
    public static func aim(origin: Vec2, touch: Vec2) -> Vec2? {
        guard origin.isFinite, touch.isFinite else { return nil }
        let d = touch - origin
        let length = d.length
        guard length >= aimThreshold else { return nil }
        return d / length * power(dragLength: length)
    }

    /// Flick power for a drag of `length` points: 0.55 at the threshold, 1 at full travel.
    public static func power(dragLength length: Double) -> Double {
        guard length.isFinite else { return PerkDuel.Tuning.minPower }
        let t = min(max((length - aimThreshold) / (travel - aimThreshold), 0), 1)
        return PerkDuel.Tuning.minPower + (1 - PerkDuel.Tuning.minPower) * t
    }

    /// The stick's centre after the thumb moved to `touch` (it trails the thumb past full travel).
    public static func followedOrigin(origin: Vec2, touch: Vec2) -> Vec2 {
        let d = touch - origin
        let length = d.length
        guard length > travel, length.isFinite else { return origin }
        return touch - d / length * travel
    }

    /// A touch on the aim pad released after `duration` seconds is a tap when it never aimed and was quick.
    public static func isTap(duration: Double, dragged: Bool) -> Bool {
        !dragged && duration.isFinite && duration >= 0 && duration < tapTime
    }
}

/// Roll on the left thumb: tap the move side, then put the thumb straight back down. The second touch rolls the
/// way the stick then points (the way the figure faces when it is centred) and goes on running as a normal stick.
/// A tap is short and nearly still, so running, jumping and lifting to re-grip never roll.
public struct DuelMoveTaps: Equatable, Sendable {
    /// A touch that lifts within this long (seconds) and moved less than `tapMove` points is a tap.
    public static let tapTime = 0.22, tapMove = 14.0
    /// The second touch must land within this long of the tap's lift.
    public static let window = 0.3
    /// The roll waits this long (seconds) for the second touch to pick a direction; it goes as soon as the stick
    /// is pushed past `PerkDuel.Tuning.stickDirection`, or when the thumb lifts.
    public static let aimWait = 0.08

    /// Whether a pending roll should go now: the stick `move` picks a way, the wait is over, or the thumb is up.
    public static func rollGoes(move: Vec2, pendingSince: Double, now: Double, lifted: Bool) -> Bool {
        if lifted || !now.isFinite || !pendingSince.isFinite { return true }
        let push = PerkDuel.Tuning.stickDirection
        return abs(move.x) > push || abs(move.y) > push || now - pendingSince >= aimWait
    }

    /// When the last tap lifted.
    public var tapLiftedAt: Double?

    public init() {}

    /// A thumb landed at `now`: true when it is the second half of a double tap (a roll). Uses the tap up.
    public mutating func touchDown(at now: Double) -> Bool {
        defer { tapLiftedAt = nil }
        guard let lift = tapLiftedAt, now.isFinite else { return false }
        return now - lift >= 0 && now - lift <= Self.window
    }

    /// A thumb that came down at `downAt` and strayed at most `moved` points from where it landed lifted at `now`.
    public mutating func lift(at now: Double, downAt: Double, moved: Double, rolled: Bool) {
        let quick = now.isFinite && downAt.isFinite && now - downAt >= 0 && now - downAt < Self.tapTime
        // The touch that rolled never starts another double tap.
        tapLiftedAt = !rolled && quick && moved.isFinite && moved < Self.tapMove ? now : nil
    }
}

/// Quick flicks of the left thumb, from touch-down to lift (spec 3.1). Pure state: the view feeds it every position
/// of the move touch and reads the presses it reports, and the input loop asks whether the jump is held.
///
/// - An upward flick jumps at any angle up to `jumpTilt` from straight up: `jumpRise` points up within `window`. A
///   kid running right flicks up without first steering the thumb to a steep push. The steep push
///   (`DuelStick.jumpPush`) still jumps as well; both are one jump gesture and never press twice.
/// - A flicked jump stays held (full height, Napkin Glide, Sponge Soles) for `jumpHoldMin`, then for as long as the
///   thumb has not come back down `jumpRelease` points from the highest point it reached. Coming back down re-arms
///   the flick, so flick, ease down, flick is a jump and the air jump.
/// - A fast sideways flick dashes (a roll, `dash` gives the way): `dashDistance` points sideways within
///   `dashWindow`, mostly level. Only from a settled thumb: it rested within `settleRadius` for `settleTime` before
///   the flick began, so the slide that starts a run (touch down and go) never dashes. A flick that swings the
///   stick back through the centre against the way it was leaning is a turn, not a dash.
///
/// A raised thumb that is held still, or drifts, never jumps: only a quick rise counts.
public struct DuelMoveFlicks: Equatable, Sendable {
    /// How far back (seconds) a flick is measured.
    public static let window = 0.1
    /// Points the thumb must rise within `window` to jump. Rise counts from the low point if that was at most
    /// `jumpBelow` under the stick's centre (a running thumb sitting a little low), and from the centre if it was
    /// deeper, so coming back up from a push down never jumps.
    public static let jumpRise = 18.0
    public static let jumpBelow = 14.0
    /// A flick must end at least this far above the stick's centre.
    public static let jumpAbove = 8.0
    /// The most a jump flick may lean from straight up (radians, 50 degrees): a quick run start a little above
    /// level stays a run.
    public static let jumpTilt = 50.0 * .pi / 180
    /// A flicked jump is held at least this long (seconds). Longer than the rise takes to drop below
    /// `Tuning.jumpCutSpeed` (0.18 s), so a flick is always a full-height jump.
    public static let jumpHoldMin = 0.2
    /// Points the thumb comes back down from the top of a flick to let go of the jump and re-arm the flick.
    public static let jumpRelease = 8.0
    /// Points sideways, within `dashWindow` of leaving its rest, for a dash.
    public static let dashDistance = 26.0
    public static let dashWindow = 0.12
    /// The most a dash flick may rise or fall per point sideways (about 29 degrees).
    public static let dashSlant = 0.55
    /// The thumb must have rested this long (seconds) within `settleRadius` points before a dash flick.
    public static let settleTime = 0.15, settleRadius = 6.0
    /// A dash flick may start with the stick leaning against it by at most this share of `DuelStick.travel`
    /// (more than that is a run being turned round).
    public static let dashLean = 0.2
    /// A dash flick averages at least `dashSpeed` points a second from `dashStir` points past where the thumb sat
    /// behind it: a real flick, not the push that starts or speeds up a run, from a standing, walking or running
    /// thumb alike. A thumb speeds up then slows down: a run start that reaches the rim in 0.15 s averages about
    /// 510 to 540; a flick of 30 pt in 0.06 s or 40 pt in 0.1 s at least 565. The start is read between touch
    /// reports, so 60 and 120 Hz touches agree.
    public static let dashSpeed = 555.0
    public static let dashStir = 2.0
    /// The longest a moving thumb goes between touch reports (60 Hz). A still thumb sends nothing, so the report
    /// before a move can be much older than the move.
    static let sampleGap = 1.0 / 60

    /// What one new thumb position pressed.
    public struct Presses: Equatable, Sendable {
        public var jump = false
        /// -1 left, 1 right.
        public var dash: Int?
        public init(jump: Bool = false, dash: Int? = nil) {
            self.jump = jump
            self.dash = dash
        }
    }

    struct Sample: Equatable, Sendable {
        var t: Double
        var p: Vec2
    }

    /// Recent positions, oldest first, for the jump flick.
    var samples: [Sample]
    /// Where the thumb rests, since when, and the stick's centre then.
    var restPoint: Vec2
    var restSince: Double
    var restOrigin: Vec2
    /// A move away from the rest spot under way: where it left from, when, whether the thumb had settled there,
    /// the stick's lean then, and whether it already dashed.
    var flight: Flight?

    struct Flight: Equatable, Sendable {
        var from: Vec2
        var at: Double
        var settled: Bool
        var origin: Vec2
        var dashed = false
    }
    /// The steep push is held (`DuelStick.jumpState`).
    public private(set) var steepHeld = false
    /// The last jump press (steep or flick): when, and whether it was a flick.
    var pressedAt: Double?
    var pressWasFlick = false
    /// Held until then by a flicked jump from an earlier touch (what was left of its `jumpHoldMin`). Only holds:
    /// it never blocks a new press, so flick, lift, flick is still a jump and the air jump.
    var heldUntil: Double?
    /// The highest point (smallest y) since the last press, and whether the thumb has come back down
    /// `jumpRelease` from it since (which re-arms the flick and lets go of a flicked jump).
    var top = 0.0
    var rearmed = true

    public init(downAt: Double, at point: Vec2) {
        samples = [Sample(t: downAt, p: point)]
        restPoint = point
        restSince = downAt
        restOrigin = point
    }

    /// A new touch that keeps what is left of the last touch's flicked jump (its minimum hold), so putting the
    /// thumb straight back down never cuts a flicked jump short.
    public init(downAt: Double, at point: Vec2, after previous: DuelMoveFlicks?) {
        self.init(downAt: downAt, at: point)
        guard let previous else { return }
        let flicked = previous.pressWasFlick ? previous.pressedAt.map { $0 + Self.jumpHoldMin } : nil
        heldUntil = [previous.heldUntil, flicked].compactMap { $0 }.max()
    }

    /// Whether a flicked jump is still held at `now`.
    public func flickHeld(at now: Double) -> Bool {
        if let heldUntil, now < heldUntil { return true }
        guard pressWasFlick, let at = pressedAt, now.isFinite else { return false }
        return now - at < Self.jumpHoldMin || !rearmed
    }

    /// Whether the jump gesture is held at `now` (steep push or flick).
    public func jumpHeld(at now: Double) -> Bool { steepHeld || flickHeld(at: now) }

    /// The thumb lifted: the steep push lets go, and a flicked jump is held only for what is left of `jumpHoldMin`.
    public mutating func lift() {
        steepHeld = false
        rearmed = true
    }

    /// The thumb is at `point` at `now`, on a stick centred at `origin`. `otherHeld` is true while another jump
    /// input (the Jump button) is held, so the two together are one jump. Returns what this pressed.
    public mutating func move(to point: Vec2, origin: Vec2, at now: Double, otherHeld: Bool = false) -> Presses {
        guard point.isFinite, origin.isFinite, now.isFinite else { return Presses() }
        var out = Presses()
        // Keep `window` of positions, and the last one before it: a still thumb sends nothing, so that one is
        // where the thumb sat when the window opened.
        samples.append(Sample(t: now, p: point))
        if let old = samples.lastIndex(where: { now - $0.t > Self.window + 1e-9 }), old > 0 {
            samples.removeFirst(old)
        }

        // Coming back down from the top since the last press re-arms the flick.
        if !rearmed {
            top = min(top, point.y)
            if point.y > top + Self.jumpRelease {
                rearmed = true
                samples = [Sample(t: now, p: point)]
            }
        }
        // No second press of either kind within `jumpHoldMin` of the last: one fast push up is one jump, whether
        // the flick or the steep push saw it first.
        let blocked = pressedAt.map { now - $0 < Self.jumpHoldMin } ?? false
        func press(flick: Bool) {
            out.jump = true
            pressedAt = now
            pressWasFlick = flick
            top = point.y
            rearmed = false
            samples = [Sample(t: now, p: point)]
        }

        // The steep push (held while pushed up past `jumpOff`, as before).
        let latched = steepHeld || otherHeld
        let steep = DuelStick.jumpState(wasHeld: latched, vertical: DuelStick.jumpPush(origin: origin, touch: point, held: latched))
        steepHeld = steep.held
        if steep.pressed {
            if !blocked, !flickHeld(at: now) { press(flick: false) }
        } else if !otherHeld, rearmed, !blocked, let low = samples.max(by: { $0.p.y < $1.p.y }) {
            // The flick: a quick rise, not leaning too far.
            // Rise counts from the low point when the thumb started near the centre, else from the centre.
            let from = low.p.y - origin.y <= Self.jumpBelow ? low.p.y : origin.y
            let rise = from - point.y, side = abs(point.x - low.p.x)
            if rise >= Self.jumpRise, point.y - origin.y <= -Self.jumpAbove, side <= tan(Self.jumpTilt) * rise {
                press(flick: true)
            }
        }

        // The dash: a quick sideways move away from a spot the thumb had settled on. A flight from before the
        // thumb settled is over (a still thumb sends nothing, so it is only seen now).
        if let f = flight, now - f.at > Self.dashWindow { flight = nil }
        if point.distance(to: restPoint) > Self.settleRadius {
            if flight == nil {
                flight = Flight(from: restPoint, at: now, settled: now - restSince >= Self.settleTime, origin: restOrigin)
            }
            restPoint = point
            restSince = now
            restOrigin = origin
        }
        if var f = flight {
            // Sideways distance from where the thumb really sat behind the flick (the rest spot or past it).
            let behind = samples.dropLast().map(\.p.x)
            let right = point.x - min(f.from.x, behind.min() ?? f.from.x)
            let left = point.x - max(f.from.x, behind.max() ?? f.from.x)
            let dx = right >= Self.dashDistance ? right : left <= -Self.dashDistance ? left : point.x - f.from.x
            let dy = point.y - f.from.y
            if now - f.at > Self.dashWindow {
                flight = nil
            } else if f.settled, !f.dashed, !out.jump, abs(dx) >= Self.dashDistance, abs(dy) <= Self.dashSlant * abs(dx) {
                let way = dx > 0 ? 1 : -1
                let lean = (f.from.x - f.origin.x) * Double(way)
                let quick = (flickSpeed(way: way) ?? 0) >= Self.dashSpeed
                if lean >= -Self.dashLean * DuelStick.travel, quick {
                    out.dash = way
                }
                f.dashed = true
                flight = f
            }
        }
        return out
    }

    /// The thumb's average speed (points a second) the `way` it is going, from `dashStir` points past the
    /// rearmost spot it sat on in the samples kept (where it rested, however it drifted on that rest) to where it
    /// is now. Where it crossed `dashStir` is read between reports. Nil when it has not moved on past that.
    func flickSpeed(way: Int) -> Double? {
        let w = Double(way)
        let q = samples.map { (t: $0.t, d: $0.p.x * w) }
        guard q.count >= 2, let base = q.dropLast().map(\.d).min(), let now = q.last else { return nil }
        let start = base + Self.dashStir
        guard now.d > start, let i = q.dropLast().lastIndex(where: { $0.d <= start }) else { return nil }
        let a = q[i], b = q[i + 1]
        let ta = max(a.t, b.t - Self.sampleGap)
        let left = b.d > a.d ? ta + (b.t - ta) * (start - a.d) / (b.d - a.d) : b.t
        let took = now.t - left
        return took > 1e-6 ? (now.d - start) / took : .infinity
    }
}

/// One thumb on the aim pad, from touch-down to lift. Pure state; the view feeds it the thumb's positions and the
/// input loop reads it.
///
/// Holding flicks, but only once the touch has shown it is not a tap: it has aimed (dragged past the threshold),
/// or it has been down for `tapTime`. Otherwise a quick tap would also send a hold flick in the old aim direction
/// before its auto-aimed flick.
public struct DuelAimTouch: Equatable, Sendable {
    /// When the thumb went down (seconds, the view's clock).
    public var downAt: Double
    /// The stick's centre (it trails the thumb past full travel).
    public var origin: Vec2
    /// Where the thumb is now.
    public var location: Vec2
    /// The last aim this touch made: kept while the thumb eases back inside the threshold, so the aim never snaps.
    public var aimed: Vec2?
    /// True once this touch has passed the aim threshold.
    public var dragged = false

    public init(downAt: Double, at point: Vec2) {
        self.downAt = downAt
        origin = point
        location = point
    }

    /// The thumb moved to `point`.
    public mutating func move(to point: Vec2) {
        guard point.isFinite else { return }
        origin = DuelStick.followedOrigin(origin: origin, touch: point)
        location = point
        if let a = DuelStick.aim(origin: origin, touch: point) {
            aimed = a
            dragged = true
        }
    }

    /// Whether the figure should be flicking now.
    public func fires(at now: Double) -> Bool { dragged || now - downAt >= DuelStick.tapTime }

    /// Whether lifting the thumb at `now` makes this touch a tap.
    public func isTap(liftedAt now: Double) -> Bool { DuelStick.isTap(duration: now - downAt, dragged: dragged) }
}

/// Aim help on the phone (spec 3.2): the gentle nudge on a dragged aim, and the auto-flick check. Both look for a
/// solved arc (`Ballistics.solve`) that really reaches a rival through the room (`Ballistics.trace`), the same way
/// the host aims a tap flick.
public enum DuelAimAssist {
    /// A dragged aim this close (radians, 6 degrees) to a solved arc toward a rival is nudged toward it.
    public static let cone = 6.0 * .pi / 180
    /// The most of the gap the nudge closes (when nearly on target; less toward the cone's edge).
    public static let strength = 0.5
    /// Pepper Sneeze's cloud radius (spec 5.3): inside a rival's cloud there is no aim help.
    public static let pepperCloudRadius = 64.0

    /// The pea speed and gravity a fighter with `stats` flicks at `power`, as the host makes it.
    public static func flight(_ stats: PerkDuel.Stats, power: Double) -> (speed: Double, gravity: Double) {
        let speed = min(PerkDuel.Tuning.shotSpeed * stats.shotSpeedMul * min(max(power, 0.05), 2), PerkDuel.Tuning.maxShotSpeed)
        return (speed, PerkDuel.Tuning.shotGravity * stats.shotGravityMul)
    }

    /// The solved launch angles (low first) at `speed` from a fighter at `pos` that fly through the room and reach
    /// the rival at `target` (`seat` is only a label for the trace).
    public static func clearArcs(from pos: Vec2, to target: Vec2, seat: Int, speed: Double, gravity: Double,
                                 radius: Double, world: World) -> [Double] {
        guard pos.isFinite, target.isFinite,
              let arcs = Ballistics.solve(from: pos + PerkDuel.Tuning.muzzleOffset, to: target, speed: speed, gravity: gravity)
        else { return [] }
        var out: [Double] = []
        for angle in [arcs.low, arcs.high] where !out.contains(where: { abs($0 - angle) < 1e-9 }) {
            if reaches(angle, from: pos, to: target, seat: seat, speed: speed, gravity: gravity, radius: radius, world: world) {
                out.append(angle)
            }
        }
        return out
    }

    static func reaches(_ angle: Double, from pos: Vec2, to target: Vec2, seat: Int, speed: Double, gravity: Double,
                        radius: Double, world: World) -> Bool {
        let dir = Vec2(angle: angle)
        let trace = Ballistics.trace(from: Ballistics.muzzle(pos: pos, aim: dir), velocity: dir * speed, gravity: gravity,
                                     radius: radius, world: world, bounces: 0, restitution: 0,
                                     maxTime: PerkDuel.Tuning.shotLife,
                                     targets: [(seat: seat, center: target, radius: PerkDuel.Tuning.hurtRadius)])
        return trace.hitsSeat == seat
    }

    /// `aim` (direction times power) nudged toward the nearest solved arc to a rival when one lies within `cone`
    /// of it. The power is kept; the direction moves at most `strength` of the gap, fading to nothing at the cone's
    /// edge so sweeping the thumb across a rival never jumps. Unchanged when nothing qualifies.
    public static func assisted(_ aim: Vec2, from pos: Vec2, rivals: [(seat: Int, pos: Vec2)], stats: PerkDuel.Stats,
                                world: World) -> Vec2 {
        let power = aim.length
        guard aim.isFinite, power > 1e-9, pos.isFinite else { return aim }
        let heading = aim.angle
        let (speed, gravity) = flight(stats, power: power)
        var best: Double?
        for rival in rivals where rival.pos.isFinite && rival.pos.distance(to: pos) > 1 {
            guard let arcs = Ballistics.solve(from: pos + PerkDuel.Tuning.muzzleOffset, to: rival.pos, speed: speed,
                                              gravity: gravity) else { continue }
            for angle in [arcs.low, arcs.high] {
                let gap = AngleMath.shortestDifference(from: heading, to: angle)
                guard abs(gap) <= cone, abs(gap) < abs(best ?? .infinity),
                      reaches(angle, from: pos, to: rival.pos, seat: rival.seat, speed: speed, gravity: gravity,
                              radius: stats.shotRadius, world: world) else { continue }
                best = gap
            }
        }
        guard let gap = best else { return aim }
        let edge = gap / cone
        return Vec2(angle: heading + gap * strength * (1 - edge * edge)) * power
    }

    /// The seat of the nearest rival a full-power flick can reach by a clear arc, or nil.
    public static func autoFlickTarget(from pos: Vec2, rivals: [(seat: Int, pos: Vec2)], stats: PerkDuel.Stats,
                                       world: World) -> Int? {
        let (speed, gravity) = flight(stats, power: 1)
        let sorted = rivals.filter { $0.pos.isFinite }.sorted { $0.pos.distance(to: pos) < $1.pos.distance(to: pos) }
        for rival in sorted where !clearArcs(from: pos, to: rival.pos, seat: rival.seat, speed: speed, gravity: gravity,
                                             radius: stats.shotRadius, world: world).isEmpty {
            return rival.seat
        }
        return nil
    }

    /// True when `pos` is inside a pepper cloud that is not `mySeat`'s own.
    public static func inRivalPepper(_ objects: [PerkDuel.ObjectView], mySeat: Int?, at pos: Vec2) -> Bool {
        objects.contains { $0.kind == .pepperCloud && $0.owner != mySeat && $0.position.distance(to: pos) <= pepperCloudRadius }
    }
}

extension PerkDuel {
    /// The aim of a figure whose aim thumb is off: the last aim, mirrored when it points the other way from the
    /// way the figure faces, so the spoon (and a hands-off flick) follows the run. Straight up or down is kept.
    public static func restingAim(_ aim: Vec2, facing: Int) -> Vec2 {
        guard aim.isFinite, facing != 0, aim.x * Double(facing) < -1e-6 else { return aim }
        return Vec2(-aim.x, aim.y)
    }

    /// Rivals standing in `view` (seat and position), for the aim helpers.
    static func aimRivals(_ view: PublicView, mySeat: Int?) -> [(seat: Int, pos: Vec2)] {
        zip(view.fighters, view.seatList).compactMap { f, seat in
            f.alive && seat != mySeat ? (seat, f.position) : nil
        }
    }

    /// The aim help for my dragged `aim` as I stand at `pos` (spec 3.2). `view` should have perk lists filled in
    /// (`DuelClient.resolved`).
    public static func assistedAim(_ aim: Vec2, _ view: PublicView, me: PlayerID, from pos: Vec2, world: World) -> Vec2 {
        guard let mine = view.fighter(me) else { return aim }
        let seat = view.seat(of: me)
        if DuelAimAssist.inRivalPepper(view.objects, mySeat: seat, at: pos) { return aim }
        return DuelAimAssist.assisted(aim, from: pos, rivals: aimRivals(view, mySeat: seat), stats: Stats(perks: mine.perks),
                                      world: world)
    }

    /// Whether auto-flick should tap now: a rival is reachable from `pos` and I have a pea. Waits inside a rival's
    /// pepper cloud.
    public static func autoFlickReady(_ view: PublicView, me: PlayerID, from pos: Vec2, world: World) -> Bool {
        guard let mine = view.fighter(me), mine.alive, mine.ammo > 0 else { return false }
        let seat = view.seat(of: me)
        if DuelAimAssist.inRivalPepper(view.objects, mySeat: seat, at: pos) { return false }
        return DuelAimAssist.autoFlickTarget(from: pos, rivals: aimRivals(view, mySeat: seat), stats: Stats(perks: mine.perks),
                                             world: world) != nil
    }
}

/// Where every control and HUD group sits (spec 3.4 and 3.5), in full-screen points (y down, origin at the screen's
/// top-leading corner, safe insets included). All positions are measured from the safe edges, so a phone with
/// side insets gets the same numbers moved in by them. The thumb zones reach the screen's edges: a thumb may land
/// in an inset.
///
/// At rest the sticks are only small faint hints (`hintSize`) low in the corners; the full ring is drawn where a
/// thumb lands. Every resting control sits inside the camera's thumb corners (`DuelCamera.keepOuts`: 150 x 130
/// bottom-leading, 190 x 150 bottom-trailing), so no figure is framed under them, and nothing rests over the middle.
///
/// On 667 x 375 with no insets: move zone x 0 to 300, aim zone x 300 to 667, both from y 52; move hint centred
/// (84, 315), box 58...110 x 289...341; aim hint centred (619, 323), box 593...645 x 297...349, in the corner;
/// Roll x 477 to 545, y 289 to 357, level with it on its inner side; Jump x 517 to 573, y 225 to 281, up and
/// inward; score x 213.5 to 453.5, y 6 to 42; notice x 173.5 to 493.5, y 48 to 72; toggles x 571 to 659, y 4 to 48;
/// chrome x 0 to 92, y 0 to 48. Roll's right edge is 48 pt left of the aim hint, and a full 140 pt ring opened on
/// the aim hint (radius 70) stops 4 pt short of Roll (centres 108 pt apart, 70 + 34 = 104) and of Jump (centres
/// 101.9 pt apart, 70 + 28 = 98).
///
/// On 852 x 393 with 59 pt side insets and a 21 pt home indicator inset: the safe rect is x 59 to 793, y 0 to 372.
/// Move hint (143, 312), aim hint (745, 320), Roll x 603 to 671, y 286 to 354, Jump x 643 to 699, y 222 to 278,
/// score x 306 to 546, notice x 266 to 586.
public struct DuelControlsLayout: Hashable, Sendable {
    /// Height of the top band (below the safe top) that no thumb zone reaches.
    public static let topBand = 52.0
    /// Share of the safe width the move zone takes.
    public static let moveShare = 0.45
    public static let rollSize = 68.0, jumpSize = 56.0
    /// The resting hint of each floating stick.
    public static let hintSize = 52.0
    public static let scoreSize = Vec2(240, 36)
    /// The most the one-line notice under the score capsule takes.
    public static let noticeSize = Vec2(320, 24)

    public var screen: Vec2
    public var safe: ScreenInsets
    public var moveZone: AABB
    public var aimZone: AABB
    /// Where the small move and aim hints rest before a thumb lands.
    public var moveRest: Vec2
    public var aimRest: Vec2
    public var roll: AABB
    public var jump: AABB
    /// The largest box the score capsule may take (it hugs its content inside, centred).
    public var score: AABB
    /// The one short line under the score capsule (the kettle, being knocked out). Momentary, below the top band.
    public var notice: AABB
    /// Top-trailing slot where two switches used to sit. Nothing is drawn there now; the camera still keeps clear.
    public var toggles: AABB
    public var chrome: AABB

    public init(screen: Vec2, safe: ScreenInsets) {
        self.screen = screen
        self.safe = safe
        let left = safe.leading, right = screen.x - safe.trailing
        let top = safe.top, bottom = screen.y - safe.bottom
        let split = left + Self.moveShare * max(right - left, 0)
        let zoneTop = top + Self.topBand
        moveZone = AABB(min: Vec2(0, zoneTop), max: Vec2(split, screen.y))
        aimZone = AABB(min: Vec2(split, zoneTop), max: Vec2(screen.x, screen.y))
        // On an iPad held by its sides the thumbs rest a little in from the side edges and up from the bottom, so
        // the resting hints, Roll and Jump move in and up by `ThumbReach` (zero on a phone; the camera's thumb
        // corners grow by the same, `DuelCamera.keepOuts`). The thumb zones still run to the edges, and every
        // control keeps its size in points.
        let reachSide = ThumbReach.sideInset(width: screen.x, height: screen.y)
        let thumbLeft = left + reachSide, thumbRight = right - reachSide
        let thumbBottom = bottom - ThumbReach.bottomInset(width: screen.x, height: screen.y)
        moveRest = Vec2(thumbLeft + 84, thumbBottom - 60)
        // The aim stick rests in the bottom-trailing corner, where the right thumb sits and a shoot control is
        // expected. Roll and Jump fan out from it toward the middle: Roll level with it on its inner side, Jump up
        // and inward, both just outside the full ring a thumb opens on the hint.
        aimRest = Vec2(thumbRight - 48, thumbBottom - 52)
        func disc(_ c: Vec2, _ d: Double) -> AABB { AABB(min: c - Vec2(d / 2, d / 2), max: c + Vec2(d / 2, d / 2)) }
        roll = disc(Vec2(thumbRight - 156, thumbBottom - 52), Self.rollSize)
        // Its top is 150 pt above the safe bottom, the top of the camera's trailing thumb corner.
        jump = disc(Vec2(thumbRight - 122, thumbBottom - 122), Self.jumpSize)
        let mid = (left + right) / 2
        score = AABB(min: Vec2(mid - Self.scoreSize.x / 2, top + 6), max: Vec2(mid + Self.scoreSize.x / 2, top + 6 + Self.scoreSize.y))
        notice = AABB(min: Vec2(mid - Self.noticeSize.x / 2, score.max.y + 6),
                      max: Vec2(mid + Self.noticeSize.x / 2, score.max.y + 6 + Self.noticeSize.y))
        toggles = AABB(min: Vec2(right - 8 - 2 * 44, top + 4), max: Vec2(right - 8, top + 48))
        chrome = AABB(min: Vec2(left, top), max: Vec2(left + 92, top + 48))
    }

    /// The HUD that stays on screen, all inside the top band: chrome, score capsule, toggles. For the camera.
    public var topHUD: [AABB] { [chrome, score, toggles] }

    /// The notice line's other place, used while a figure is in `notice`: centred low between the thumb corners,
    /// 6 pt above the safe bottom (under both resting hints, which end 34 pt above it). On 667 x 375: y 345 to
    /// 369; on 852 x 393: y 342 to 366 (the aim hint ends at 338).
    public var noticeLow: AABB {
        let mid = (notice.min.x + notice.max.x) / 2, bottom = screen.y - safe.bottom
        return AABB(min: Vec2(mid - Self.noticeSize.x / 2, bottom - 6 - Self.noticeSize.y),
                    max: Vec2(mid + Self.noticeSize.x / 2, bottom - 6))
    }

    /// The two resting stick hints.
    public var moveHint: AABB { Self.disc(moveRest, Self.hintSize) }
    public var aimHint: AABB { Self.disc(aimRest, Self.hintSize) }

    static func disc(_ c: Vec2, _ d: Double) -> AABB { AABB(min: c - Vec2(d / 2, d / 2), max: c + Vec2(d / 2, d / 2)) }

    /// Which HUD pieces have a figure under them, from the figures' on-screen boxes (`figureBoxes`).
    public func cover(_ figures: [AABB]) -> DuelHUDCover {
        func hit(_ box: AABB) -> Bool {
            figures.contains { f in f.min.x < box.max.x && f.max.x > box.min.x && f.min.y < box.max.y && f.max.y > box.min.y }
        }
        return DuelHUDCover(moveHint: hit(moveHint), aimHint: hit(aimHint), notice: hit(notice), noticeLow: hit(noticeLow))
    }

    /// Each standing figure's box on screen (the camera's `halfBox` round its centre), with `camera` as drawn.
    public static func figureBoxes(_ positions: [Vec2], camera: DuelCamera, screen: Vec2, safe: ScreenInsets) -> [AABB] {
        let half = DuelCamera.halfBox(scale: camera.scale)
        return positions.filter(\.isFinite).map { p in
            let c = camera.toScreen(p, screen: screen, safe: safe)
            return AABB(min: c - half, max: c + half)
        }
    }

    /// Every resting thumb control: both hints, Roll and Jump. All lie inside `DuelCamera.keepOuts`.
    public var restingControls: [AABB] {
        [moveHint, aimHint, roll, jump]
    }
}

/// What has a figure under it this snapshot (`DuelControlsLayout.cover`).
public struct DuelHUDCover: Hashable, Sendable {
    public var moveHint = false
    public var aimHint = false
    /// The notice line's place under the score capsule, and its low place between the thumbs.
    public var notice = false
    public var noticeLow = false

    public init(moveHint: Bool = false, aimHint: Bool = false, notice: Bool = false, noticeLow: Bool = false) {
        self.moveHint = moveHint
        self.aimHint = aimHint
        self.notice = notice
        self.noticeLow = noticeLow
    }

    /// The notice goes low only while a figure is in its top place and none is in the low one.
    public var noticeGoesLow: Bool { notice && !noticeLow }
}

/// One knock-off: `by` (a seat) knocked `seat` off the counter. Said in the notice line, one at a time.
public struct DuelKnock: Hashable, Sendable {
    public var by: Int
    public var seat: Int

    public init(by: Int, seat: Int) {
        self.by = by
        self.seat = seat
    }

    /// "Ava knocked Sam off the counter", with "You" and "you" for me. `name` gives a seat's display name.
    public func text(mySeat: Int?, name: (Int) -> String?) -> String {
        let who = by == mySeat ? "You" : (name(by) ?? "Someone")
        let whom = seat == mySeat ? "you" : (name(seat) ?? "someone")
        return "\(who) knocked \(whom) off the counter"
    }
}

/// The score capsule's widths (spec 3.5: at most 240 pt), so the clock inset is never squeezed to "...". Points.
///
/// A player chip is the 24 pt avatar, 4 pt and the pips (two players: side by side; three or four: pips under the
/// avatar). The clock inset is a fixed 52 pt: 8 pt padding, a 12 pt symbol, 2 pt, a 22 pt box that holds two
/// monospaced 15 pt heavy digits (about 9.4 pt each), 8 pt padding. Gaps 8 pt, ends 10 pt.
/// Two players at 5 wins: 2 x (24 + 4 + 5 x 7 + 4 x 3) + 8 + 8 + 52 + 20 = 238. Four at 4 wins: 4 x 30 + 24 + 8 +
/// 52 + 20 = 224.
public enum DuelScoreMetrics {
    public static let maxWidth = 240.0
    public static let avatar = 24.0, gap = 8.0, end = 10.0, chipGap = 4.0
    public static let clockDigitsWidth = 22.0, clockSymbol = 12.0, clockPadding = 8.0
    public static var clockWidth: Double { clockPadding * 2 + clockSymbol + 2 + clockDigitsWidth }

    public static func compact(players: Int) -> Bool { players > 2 }
    public static func pipSize(players: Int, winsToTake: Int) -> Double { compact(players: players) || winsToTake > 5 ? 6 : 7 }
    public static func pipSpacing(players: Int) -> Double { compact(players: players) ? 2 : 3 }

    public static func pipsWidth(players: Int, winsToTake: Int) -> Double {
        let n = Double(max(winsToTake, 1))
        return n * pipSize(players: players, winsToTake: winsToTake) + (n - 1) * pipSpacing(players: players)
    }

    public static func chipWidth(players: Int, winsToTake: Int) -> Double {
        let pips = pipsWidth(players: players, winsToTake: winsToTake)
        return compact(players: players) ? max(avatar, pips) : avatar + chipGap + pips
    }

    /// The capsule's natural width with `players` chips and, if `clock`, the clock inset.
    public static func width(players: Int, winsToTake: Int, clock: Bool) -> Double {
        let n = Double(max(players, 1))
        var w = n * chipWidth(players: players, winsToTake: winsToTake) + (n - 1) * gap + 2 * end
        if clock { w += gap + clockWidth }
        return w
    }
}
