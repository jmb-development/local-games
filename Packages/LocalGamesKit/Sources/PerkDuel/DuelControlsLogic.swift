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
    /// The move stick pushed down past this is "down" (`my = 1`: drop through a plank, fast-fall).
    public static let downOn = 0.6
    /// Points the aim thumb must move before the drag aims; released sooner than `tapTime` without that is a tap.
    public static let aimThreshold = 14.0, tapTime = 0.18
    /// An aimed thumb brought back this close to the stick's centre cancels: letting go there flicks nothing.
    public static let cancelRadius = 14.0
    /// A thumb that landed on Jump or Roll aims only once it has slid this far from where it landed (about the
    /// button's rim), so a thumb rolling a little while it holds Jump never starts flicking.
    public static let buttonArm = 28.0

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

/// One thumb on the aim pad, from touch-down to lift. Pure state; the view feeds it the thumb's positions and the
/// input loop reads it.
///
/// Aim and release: dragging aims (the arc shows) and letting go flicks once along the aim (`releaseAim`). Dragging
/// back into the centre (`isCancelling`) and letting go there flicks nothing. A quick tap without a drag is one
/// auto-aimed flick (`isTap`).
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
    /// Where the thumb landed, and how far from there it must slide before it aims (0: the aim threshold alone).
    public var start: Vec2
    public var arming: Double

    public init(downAt: Double, at point: Vec2, arming: Double = 0) {
        self.downAt = downAt
        origin = point
        location = point
        start = point
        self.arming = arming
    }

    /// The thumb moved to `point`.
    public mutating func move(to point: Vec2) {
        guard point.isFinite else { return }
        origin = DuelStick.followedOrigin(origin: origin, touch: point)
        location = point
        if !dragged && point.distance(to: start) < arming { return }
        if let a = DuelStick.aim(origin: origin, touch: point) {
            aimed = a
            dragged = true
        }
    }

    /// Whether the figure should be flicking now (the old hold-to-fire model; kept for tools and tests).
    public func fires(at now: Double) -> Bool { dragged || now - downAt >= DuelStick.tapTime }

    /// The thumb has aimed and is now back in the centre: letting go here cancels the flick.
    public var isCancelling: Bool {
        dragged && location.distance(to: origin) < DuelStick.cancelRadius
    }

    /// Aiming now: dragged and not in the cancel zone. Draws the arc and the arrow.
    public var isAiming: Bool { dragged && !isCancelling && aimed != nil }

    /// The aim (direction times power) to flick when this thumb lets go, or nil (never aimed, or cancelled).
    public var releaseAim: Vec2? { isAiming ? aimed : nil }

    /// Whether lifting the thumb at `now` makes this touch a tap.
    public func isTap(liftedAt now: Double) -> Bool { DuelStick.isTap(duration: now - downAt, dragged: dragged) }

    /// The touch that aims when more than one is down (the aim pad, and a thumb sliding on from Jump or Roll): the
    /// newest one that has aimed, else the newest. So pressing Jump with the aiming thumb and sliding on takes
    /// over the aim at once, and a press that has not slid yet never stops another thumb's aim.
    public static func leading(_ touches: [DuelAimTouch?]) -> DuelAimTouch? {
        let down = touches.compactMap { $0 }
        let newest = { (all: [DuelAimTouch]) in all.max { $0.downAt < $1.downAt } }
        return newest(down.filter(\.dragged)) ?? newest(down)
    }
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
/// Jump x 479 to 547, y 289 to 357, level with it on its inner side; Roll x 517 to 573, y 226 to 282, above Jump
/// and in toward the corner; score x 213.5 to 453.5, y 6 to 42; notice x 173.5 to 493.5, y 48 to 72; toggles x 571
/// to 659, y 4 to 48; chrome x 0 to 92, y 0 to 48. Jump's right edge is 46 pt left of the aim hint, and a full
/// 140 pt ring opened on the aim hint (radius 70) stops 2 pt short of Jump (centres 106 pt apart, 70 + 34 = 104)
/// and 3.2 pt short of Roll (centres 101.2 pt apart, 70 + 28 = 98). Jump and Roll are 14 pt apart edge to edge,
/// so a thumb aimed at one never lands on the other (both act the moment it lands).
///
/// On 852 x 393 with 59 pt side insets and a 21 pt home indicator inset: the safe rect is x 59 to 793, y 0 to 372.
/// Move hint (143, 312), aim hint (745, 320), Jump x 605 to 673, y 286 to 354, Roll x 643 to 699, y 223 to 279,
/// score x 306 to 546, notice x 266 to 586.
public struct DuelControlsLayout: Hashable, Sendable {
    /// Height of the top band (below the safe top) that no thumb zone reaches.
    public static let topBand = 52.0
    /// Share of the safe width the move zone takes.
    public static let moveShare = 0.45
    /// Jump is the biggest button (the one pressed most), Roll smaller. Both are drag-through: a thumb
    /// that lands on one presses it and then aims as it slides, as in most phone shooters.
    public static let rollSize = 56.0, jumpSize = 68.0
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
        // expected. Jump and Roll arc round it toward the middle: Jump, the big one, level with it on its inner
        // side, Roll above Jump and in toward the corner. Both lie just outside the full ring a thumb opens on
        // the hint, clear of each other, and inside the camera's trailing thumb corner (Roll's top is 149 pt above
        // the safe bottom, Jump's inner edge 188 pt in from the safe trailing edge).
        aimRest = Vec2(thumbRight - 48, thumbBottom - 52)
        func disc(_ c: Vec2, _ d: Double) -> AABB { AABB(min: c - Vec2(d / 2, d / 2), max: c + Vec2(d / 2, d / 2)) }
        jump = disc(Vec2(thumbRight - 154, thumbBottom - 52), Self.jumpSize)
        roll = disc(Vec2(thumbRight - 122, thumbBottom - 121), Self.rollSize)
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

    /// The height of a first-time hint, which takes the notice line's place on two lines: down from the top of
    /// `notice`, up from the bottom of `noticeLow`.
    static let hintHeight: Double = 56

    /// Which HUD pieces have a figure under them, from the figures' on-screen boxes (`figureBoxes`). `hintUp`: a
    /// first-time hint is in the notice line's place.
    public func cover(_ figures: [AABB], hintUp: Bool = false) -> DuelHUDCover {
        var notice = notice, noticeLow = noticeLow
        if hintUp {
            notice.max.y = notice.min.y + Self.hintHeight
            noticeLow.min.y = noticeLow.max.y - Self.hintHeight
        }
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

    /// Every resting thumb control: both hints, Roll and Jump, and the peas gauge over the aim hint. All lie inside
    /// `DuelCamera.keepOuts`.
    public var restingControls: [AABB] {
        [moveHint, aimHint, roll, jump, ammoBox]
    }

    /// Where each of `count` pea pips sits (`DuelAmmoGauge`): an arc round the aim hint's upper-left side (toward
    /// Roll, away from the screen edge), `DuelAmmoGauge.radius` from its centre, `DuelAmmoGauge.spacing` degrees
    /// apart and centred on `DuelAmmoGauge.facing`, first pip lowest on the left. On 667 x 375 five pips run from
    /// (581, 311) round to (625, 283); a full eight stop 19 pt short of the screen edge.
    public func ammoPips(_ count: Int) -> [Vec2] {
        let n = min(max(count, 0), DuelAmmoGauge.maxPips)
        guard n > 0 else { return [] }
        let step = DuelAmmoGauge.spacing * .pi / 180
        let first = DuelAmmoGauge.facing * .pi / 180 - step * Double(n - 1) / 2
        return (0..<n).map { k in
            let a = first + step * Double(k)
            return aimRest + Vec2(cos(a), sin(a)) * DuelAmmoGauge.radius
        }
    }

    /// The box any gauge takes (one to `DuelAmmoGauge.maxPips` pips), pips' edges included.
    public var ammoBox: AABB {
        let pips = (1...DuelAmmoGauge.maxPips).flatMap(ammoPips), r = DuelAmmoGauge.pip / 2
        let lo = pips.reduce(Vec2(.infinity, .infinity)) { Vec2(min($0.x, $1.x), min($0.y, $1.y)) }
        let hi = pips.reduce(Vec2(-.infinity, -.infinity)) { Vec2(max($0.x, $1.x), max($0.y, $1.y)) }
        return AABB(min: lo - Vec2(r, r), max: hi + Vec2(r, r))
    }
}

/// My peas, shown by the right thumb (spec 3.4): a short arc of round pips round the resting aim hint, so they read
/// as a count and never as the health bar (a long bar in my colour under the feet). Pips are butter yellow; spent
/// ones go hollow, and while reloading they refill left to right from what is left. Above `maxPips` the arc shows `maxPips` pips as a
/// share, with the number beside them. Only whole pips change, so the HUD re-renders a few times a second at most.
public struct DuelAmmoGauge: Hashable, Sendable {
    /// Distance of each pip's centre from the aim hint's centre (the hint's own radius is 26).
    public static let radius = 40.0
    /// One pip's diameter, and the angle between neighbours (8 pips span 140 degrees).
    public static let pip = 9.0, spacing = 20.0
    /// The arc's middle, in degrees on screen (0 to the right, -90 straight up): up and a little toward the middle.
    public static let facing = -122.0
    public static let maxPips = 8

    /// Pips drawn.
    public var pips: Int
    /// Pips shown full.
    public var filled: Int
    public var reloading: Bool
    /// The bowl's size when it is bigger than `maxPips` (drawn as a number), else nil.
    public var number: Int?

    public init(ammo: Int, magazine: Int, reload: Double?) {
        let size = max(magazine, 0)
        pips = min(size, Self.maxPips)
        reloading = reload != nil
        // A reload tops up what is left (a part-full bowl reloads by itself after a pause, and its peas can still
        // be flicked): the peas left, plus the share of the rest the reload has brought back.
        let left = Double(min(max(ammo, 0), size))
        let have = left + (reload.map { min(max($0, 0), 1) } ?? 0) * (Double(size) - left)
        let shown = size > 0 ? Int((have * Double(pips) / Double(size) + 1e-9).rounded(.down)) : 0
        filled = left > 0 ? max(1, shown) : shown
        number = size > Self.maxPips ? Int(have.rounded(.down)) : nil
    }

    /// What VoiceOver says for it, with the aim pad.
    public var spoken: String {
        let count = number ?? filled
        return reloading ? "\(count) peas, reloading" : (count == 1 ? "1 pea" : "\(count) peas")
    }

    /// A gauge with these whole pips (tests and previews).
    static func make(pips: Int, filled: Int, reloading: Bool, number: Int? = nil) -> DuelAmmoGauge {
        var g = DuelAmmoGauge(ammo: 0, magazine: 0, reload: nil)
        g.pips = pips
        g.filled = filled
        g.reloading = reloading
        g.number = number
        return g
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
