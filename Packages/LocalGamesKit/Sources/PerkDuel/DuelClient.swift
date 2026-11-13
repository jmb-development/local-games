import Foundation
import GameCore
import RealtimeKit

/// Decides when to send controls: at once on a change, and at least every `heartbeat` seconds otherwise (the
/// host treats a second of silence as hands off). Numbers every send.
public struct DuelInputSender: Sendable {
    public static let heartbeat: Double = 0.1
    /// Smallest move-stick change (per axis) worth sending: small, because the response curve puts slow, precise
    /// walking in the first few hundredths.
    public static let moveStep: Double = 0.015
    public private(set) var lastSent: PerkDuel.DuelInput?
    public private(set) var lastTime: Double = -.infinity
    public private(set) var seq = 0

    public init() {}

    /// The action to send for `input` at `now`, or nil when nothing needs sending yet.
    public mutating func action(for input: PerkDuel.DuelInput, at now: Double) -> PerkDuel.Action? {
        let changed: Bool
        if let last = lastSent {
            // Starting to walk and stopping always go at once, however small the push.
            let wasStill = last.mx == 0 && last.my == 0, isStill = input.mx == 0 && input.my == 0
            changed = last.fire != input.fire || last.dodges != input.dodges || wasStill != isStill
                || abs(last.mx - input.mx) > Self.moveStep || abs(last.my - input.my) > Self.moveStep
                || abs(last.ax - input.ax) > 0.02 || abs(last.ay - input.ay) > 0.02
        } else {
            changed = true
        }
        guard changed || now - lastTime >= Self.heartbeat else { return nil }
        lastSent = input
        lastTime = now
        seq += 1
        return .input(input, seq: seq)
    }
}

/// Everything the duel screen keeps between frames on a phone: the snapshot buffer (other fighters and peas are
/// drawn ~100 ms in the past, smoothly), my own fighter predicted from my stick so movement feels instant, and the
/// input sender. A plain class so the view can mutate it inside `TimelineView` without SwiftUI updates.
public final class DuelClient {
    public let me: PlayerID
    public private(set) var buffer = SnapshotBuffer<PerkDuel.PublicView>(capacity: 32, delay: 0.1,
                                                                         tickInterval: PerkDuel.Tuning.dt)
    public private(set) var sender = DuelInputSender()
    /// Dodge presses so far (sent in every input; each increase rolls once).
    public private(set) var dodges = 0
    /// The stick, length 0...1.
    public var move: Vec2 = .zero
    /// Where I'm aiming (nil = leave the aim as it is).
    public var aim: Vec2?
    public var fire = false
    /// The aim thumb is down: the table draws an aim guide from my figure along `aim`.
    public var showsAimGuide = false
    private var predicted: Vec2?
    private var lastFrame: Double?
    /// Perk lists by seat from the last non-combat snapshot (combat snapshots leave them out).
    public private(set) var perkCache = PerkDuel.PerkCache()

    /// How far ahead of the newest snapshot my own fighter is drawn (about half a round trip plus the buffer).
    public static let lead: Double = 0.1
    /// How quickly the prediction leans toward the host's position (per second).
    public static let correction: Double = 5
    /// Further off than this, the prediction snaps to the host's position.
    public static let snapDistance: Double = 50

    /// `seatPlayers`: the match's players in seat order (to name fighters in a combat snapshot before any
    /// countdown snapshot has arrived).
    public init(me: PlayerID, seatPlayers: [PlayerID] = []) {
        self.me = me
        perkCache.seatPlayers = seatPlayers
    }

    public var latest: PerkDuel.PublicView? { buffer.latestSnapshot }

    /// Paint left where peas burst (phone-side only).
    public private(set) var stains = DuelStains()
    /// Local time each seat last lost health, for the hit flash.
    public private(set) var hurtAt: [Int: Double] = [:]
    /// Times my own figure has lost health this match (a haptic trigger).
    public private(set) var myHits = 0
    /// The view onto the table, eased frame to frame (see `DuelCamera`).
    public private(set) var camera: DuelCamera?
    /// The screen size (points) the camera last framed, for the minimap's view box.
    public private(set) var cameraScreen: Vec2?
    private var previousView: PerkDuel.PublicView?
    private var cameraRound = -1
    private var lastCameraTime: Double?
    /// The scene `frame(at:)` last returned (the minimap and the input loop read it instead of sampling again,
    /// so the prediction is stepped by the drawing clock only).
    public private(set) var lastDrawn: PerkDuel.PublicView?
    /// Each flying pea's velocity (table units per second) from its last two snapshots, keyed by `shotKey`: the
    /// table draws a short streak behind it.
    public private(set) var shotVelocity: [Int: Vec2] = [:]
    /// Local time the current round's countdown began (the figures drop onto the cloth), and that round.
    public private(set) var roundStartedAt: Double?
    private var startedRound = -1

    /// How long a figure flashes after a hit (seconds).
    public static let flashTime: Double = 0.18
    /// A health drop this big in one snapshot counts as a hit even with no pop beside the figure.
    static let bigDrop = 15
    /// How far from a figure's edge a damage pop can land and still be the blow that hurt it (splashes, mines).
    static let blowReach: Double = 60

    /// Pop kinds that mark something hurting a figure (not shields, walls, blinks, swaps and the like).
    static func isBlow(_ kind: Int) -> Bool {
        guard let popKind = PerkDuel.PopKind(rawValue: kind) else { return false }
        switch popKind {
        case .shield, .wall, .rewind, .yank, .blink, .swap, .drop, .parry: return false
        default: return true
        }
    }

    /// A new snapshot arrived at local time `time`.
    public func receive(_ view: PerkDuel.PublicView, at time: Double) {
        if let newest = buffer.latest, view.tick < newest.tick - 300 {
            buffer.removeAll()   // a new match restarted the step counter
            predicted = nil
            previousView = nil
            hurtAt = [:]
        }
        let resolved = perkCache.update(view)
        // A late copy has nothing new for the paint or the hit flash.
        if previousView.map({ view.tick > $0.tick }) ?? true {
            noteHits(resolved, at: time)
            stains.absorb(resolved, previous: previousView, at: time)
            trackShots(resolved, previous: previousView)
            noteRoundStart(resolved, at: time)
            previousView = resolved
        }
        buffer.insert(resolved, tick: view.tick, receivedAt: time)
    }

    /// The key `shotVelocity` uses for a pea (ids are per shooter).
    public static func shotKey(_ shot: PerkDuel.ShotView) -> Int { shot.id &* 16 &+ shot.owner }

    /// Fastest a pea's measured velocity may be before it counts as a jump (a respawn or a teleport), per second.
    static let maxShotSpeed: Double = 2400

    private func trackShots(_ view: PerkDuel.PublicView, previous: PerkDuel.PublicView?) {
        guard let previous, previous.round == view.round, view.tick > previous.tick, !view.shots.isEmpty else {
            if !shotVelocity.isEmpty { shotVelocity = [:] }
            return
        }
        let span = Double(view.tick - previous.tick) * PerkDuel.Tuning.dt
        var before: [Int: Vec2] = [:]
        before.reserveCapacity(previous.shots.count)
        for shot in previous.shots { before[Self.shotKey(shot)] = shot.position }
        var next: [Int: Vec2] = [:]
        next.reserveCapacity(view.shots.count)
        for shot in view.shots {
            let key = Self.shotKey(shot)
            guard let old = before[key] else { continue }
            let v = (shot.position - old) / span
            if v.isFinite && v.length <= Self.maxShotSpeed { next[key] = v }
        }
        shotVelocity = next
    }

    private func noteRoundStart(_ view: PerkDuel.PublicView, at time: Double) {
        guard view.phase == .countdown, view.round != startedRound else { return }
        startedRound = view.round
        let total = Double(PerkDuel.Tuning.countdownSteps) * PerkDuel.Tuning.dt
        roundStartedAt = time - min(max(total - view.phaseTime, 0), total)
    }

    /// Seconds since `round`'s countdown began at local time `time`, while its drop onto the cloth plays; nil
    /// otherwise (a phone that joined mid-round sees no drop).
    public func dropElapsed(round: Int, at time: Double) -> Double? {
        guard round == startedRound, let start = roundStartedAt else { return nil }
        let elapsed = time - start
        return DuelMotion.isDropping(elapsed: elapsed) ? elapsed : nil
    }

    /// Flash strength 0...1 for the figure in `seat` at local time `time`.
    public func flash(seat: Int, at time: Double) -> Double {
        guard let t = hurtAt[seat] else { return 0 }
        let age = time - t
        return age >= 0 && age < Self.flashTime ? 1 - age / Self.flashTime : 0
    }

    private func noteHits(_ view: PerkDuel.PublicView, at time: Double) {
        guard let previous = previousView, previous.round == view.round, view.phase == .combat else { return }
        let before = Dictionary(zip(previous.seatList, previous.fighters), uniquingKeysWith: { a, _ in a })
        // Only a blow counts (a pea, splash, mine...): a new damage pop by the figure, or a big drop at once. The
        // circle, wilting and burning tick health down every snapshot and must not flash or buzz each time.
        let blows = view.pops.filter { !previous.pops.contains($0) && Self.isBlow($0.kind) }
        for (f, seat) in zip(view.fighters, view.seatList) {
            guard let old = before[seat], f.hp < old.hp, old.alive else { continue }
            let reach = f.radius + Self.blowReach
            let struck = old.hp - f.hp >= Self.bigDrop
                || blows.contains { $0.position.distanceSquared(to: f.position) <= reach * reach }
            guard struck else { continue }
            hurtAt[seat] = time
            if f.id == me { myHits += 1 }
        }
    }

    /// The camera for a frame at local time `time` on a `screen`-sized view: it follows my figure (leading
    /// toward my aim while I aim, else toward my walk); once I'm out, it drifts to the nearest figure still
    /// standing. A new round cuts straight to my start spot.
    public func cameraFrame(_ view: PerkDuel.PublicView, screen: Vec2, at time: Double) -> DuelCamera {
        let dt = lastCameraTime.map { min(max(time - $0, 0), 0.25) } ?? 0
        lastCameraTime = time
        if view.round != cameraRound {
            camera = nil
            cameraRound = view.round
        }
        let arena = Vec2(view.arena.width, view.arena.height)
        let mine = view.fighter(me)
        let focus: Vec2
        var lookMove = Vec2.zero
        var lookAim: Vec2?
        if let mine, mine.alive {
            focus = mine.position
            lookMove = move
            if showsAimGuide { lookAim = Vec2(angle: mine.aim) }
        } else {
            let from = camera?.center ?? mine?.position ?? view.arena.center
            focus = view.fighters.filter(\.alive).min {
                $0.position.distanceSquared(to: from) < $1.position.distanceSquared(to: from)
            }?.position ?? from
        }
        let next = DuelCamera.next(from: camera?.center, focus: focus, move: lookMove, aim: lookAim, screen: screen,
                                   arena: arena, dt: dt)
        camera = next
        cameraScreen = screen
        return next
    }

    public func pressDodge() { dodges += 1 }

    /// `view` with ids and perk lists filled in from the cache (for views that didn't come through `receive`).
    public func resolved(_ view: PerkDuel.PublicView) -> PerkDuel.PublicView { perkCache.resolve(view) }

    /// Older name for `resolved`.
    public func withCachedPerks(_ view: PerkDuel.PublicView) -> PerkDuel.PublicView { resolved(view) }

    /// The controls to send now, or nil. Call on every control change and from a ~30 Hz loop.
    public func action(at time: Double) -> PerkDuel.Action? {
        sender.action(for: PerkDuel.DuelInput(move: move.clamped(length: 1), aim: aim ?? .zero, fire: fire,
                                              dodges: dodges), at: time)
    }

    /// The scene to draw at local time `time`: interpolated snapshot with my fighter predicted and my aim
    /// shown as I hold it.
    public func frame(at time: Double) -> PerkDuel.PublicView? {
        guard let latest = buffer.latestSnapshot else { return nil }
        var view = buffer.sample(renderTime: time, interpolate: PerkDuel.interpolate) ?? latest
        view.phase = latest.phase
        let dt = min(max(time - (lastFrame ?? time), 0), 0.1)
        lastFrame = time
        guard let idx = view.fighters.firstIndex(where: { $0.id == me }), let mine = latest.fighter(me) else {
            predicted = nil
            lastDrawn = view
            return view
        }
        if mine.alive && latest.phase == .combat && view.round == latest.round {
            let stats = PerkDuel.Stats(perks: mine.build)
            let target = mine.position + mine.velocity * Self.lead
            var p = predicted ?? mine.position
            if mine.isDodging || p.distance(to: target) > Self.snapDistance {
                p = target
            } else {
                let speed = stats.speed * (mine.isSlowed ? PerkDuel.Tuning.slowFactor : 1)
                p += move.clamped(length: 1) * (speed * dt)
                p += (target - p) * min(1, Self.correction * dt)
            }
            latest.arena.resolve(&p, radius: stats.radius, obstacles: latest.blockers)
            predicted = p
            view.fighters[idx].x = p.x
            view.fighters[idx].y = p.y
        } else {
            predicted = nil
            if view.round == latest.round {
                view.fighters[idx].x = mine.x
                view.fighters[idx].y = mine.y
            }
        }
        if let aim, aim.lengthSquared > 1e-6, mine.alive { view.fighters[idx].aim = aim.angle }
        lastDrawn = view
        return view
    }

    /// Where my figure was last drawn (nil before the first frame or when I have none).
    public var drawnPosition: Vec2? { lastDrawn?.fighter(me)?.position }
}

extension PerkDuel {
    /// Who sits where and what they hold, remembered from snapshots that carry it (everything but combat), so
    /// combat snapshots can leave out player ids and perk lists (neither changes mid-round). A combat snapshot
    /// decoded on a phone has empty ids until `resolve` fills them from the cache, or from `seatPlayers` (the
    /// match's players in seat order) for a phone that joined mid-round.
    public struct PerkCache: Sendable, Equatable {
        public private(set) var bySeat: [[Perk]] = []
        public private(set) var idsBySeat: [PlayerID?] = []
        /// The match's players in seat order (fallback for ids).
        public var seatPlayers: [PlayerID] = []

        public init(seatPlayers: [PlayerID] = []) { self.seatPlayers = seatPlayers }

        /// Remembers `view`'s ids and lists when it carries them, else fills them in. Returns the filled view.
        public mutating func update(_ view: PublicView) -> PublicView {
            guard view.phase == .combat else {
                for (f, seat) in zip(view.fighters, view.seatList) where seat >= 0 && seat < 16 {
                    while bySeat.count <= seat { bySeat.append([]); idsBySeat.append(nil) }
                    bySeat[seat] = f.perks
                    if !f.id.rawValue.isEmpty { idsBySeat[seat] = f.id }
                }
                return view
            }
            return resolve(view)
        }

        /// `view` with missing ids and (in combat) perk lists filled in from the cache.
        public func resolve(_ view: PublicView) -> PublicView {
            var out = view
            for (k, seat) in view.seatList.enumerated() where k < out.fighters.count {
                if out.fighters[k].id.rawValue.isEmpty {
                    if idsBySeat.indices.contains(seat), let id = idsBySeat[seat] {
                        out.fighters[k].id = id
                    } else if seatPlayers.indices.contains(seat) {
                        out.fighters[k].id = seatPlayers[seat]
                    }
                }
                if view.phase == .combat && bySeat.indices.contains(seat) { out.fighters[k].perks = bySeat[seat] }
            }
            return out
        }

        /// Older name for `resolve`.
        public func fill(_ view: PublicView) -> PublicView { resolve(view) }

        public func perks(seat: Int) -> [Perk] { bySeat.indices.contains(seat) ? bySeat[seat] : [] }
    }

    /// The rival auto-aim locks onto: the nearest one standing that `me` can see (or the nearest at all when
    /// none is in sight). Nil inside a rival's Pepper Sneeze cloud: the sneeze spoils the snap, so a tap flicks
    /// the way the spoon already points and auto-flick waits until you step out.
    public static func autoAimTarget(_ view: PublicView, me: PlayerID, from position: Vec2? = nil) -> FighterView? {
        guard let mine = view.fighter(me) else { return nil }
        let pos = position ?? mine.position
        if inRivalPepperCloud(view, me: me, at: pos) { return nil }
        let obstacles = view.blockers
        let rivals = view.fighters.filter { $0.id != me && $0.alive && !$0.isHidden }
        let visible = rivals.filter { Arena.clearLine(pos, $0.position, inflate: 2, obstacles: obstacles) }
        let pool = visible.isEmpty ? rivals : visible
        return pool.min { $0.position.distanceSquared(to: pos) < $1.position.distanceSquared(to: pos) }
    }

    /// True when `me`, standing at `position`, is inside a rival's pepper cloud.
    static func inRivalPepperCloud(_ view: PublicView, me: PlayerID, at position: Vec2) -> Bool {
        let mySeat = view.seat(of: me)
        return view.objects.contains {
            $0.objectKind == .pepperCloud && $0.seat != mySeat && position.distance(to: $0.position) <= RarePerks.cloudRadius
        }
    }

    /// True when auto-flick should fire: a rival is in plain sight and in range.
    public static func autoFlickReady(_ view: PublicView, me: PlayerID, from position: Vec2? = nil) -> Bool {
        guard let mine = view.fighter(me), let target = autoAimTarget(view, me: me, from: position) else { return false }
        let pos = position ?? mine.position
        let stats = Stats(perks: mine.build)
        guard Arena.clearLine(pos, target.position, inflate: 2, obstacles: view.blockers) else { return false }
        return target.position.distance(to: pos) < stats.shotSpeed * stats.shotLife * 0.9
    }

    /// Short text for the banner over the table.
    public static func statusText(_ view: PublicView, me: PlayerID, names: (PlayerID) -> String) -> String {
        switch view.phase {
        case .countdown:
            return "Round \(view.round): \(Arena.theme(layout: view.layout).name)"
        case .combat:
            if let mine = view.fighter(me), !mine.alive { return "You're out. Watch the others finish." }
            if view.roundTime >= Tuning.zoneEnd { return "Everyone is wilting" }
            if view.zone != nil { return "Stay inside the circle" }
            return "Round \(view.round)"
        case .roundOver:
            guard let w = view.roundWinner else { return "A tie. Nobody wins this round." }
            return w == me ? "You win the round!" : "\(names(w)) wins the round!"
        case .picking:
            if let mine = view.fighter(me) {
                if mine.isChoosing { return "Pick a perk!" }
                if mine.hasPicked { return "Waiting for the others to pick…" }
            }
            return "The others are picking perks…"
        case .matchOver, .finished:
            guard let w = view.matchWinner else { return "Match over" }
            return w == me ? "You take the table!" : "\(names(w)) takes the table!"
        }
    }
}

/// The floating thumb sticks' maths (move and aim), plain Swift so it is tested off the phone. Wherever a thumb
/// lands is that stick's centre; dragging away from it pushes, and past full travel the centre trails the thumb
/// so reversing responds at once. The same feel as Bumper Pan's `Joystick` and the Placemat Party minigames'
/// `PartyStick`: a small dead zone, then a curve that is gentle near the centre (slow, precise steps) and
/// reaches full speed only near the rim. Points in screen space (y down), the table's orientation too.
public enum DuelStick {
    /// Drag distance (points) for a full push.
    public static let travel: Double = 64
    /// Pushes shorter than this share of `travel` count as no push.
    public static let deadZone: Double = 0.1
    /// Share of the response that is linear; the rest is quadratic.
    public static let linearShare: Double = 0.3
    /// Points the aim thumb must move from where it landed before the drag aims (shorter is a tap: auto-aim).
    public static let aimThreshold: Double = 14

    /// Strength (0…1) for a raw deflection `length` (0…1 of travel, longer is clamped).
    public static func response(_ length: Double) -> Double {
        guard length.isFinite, length > deadZone else { return 0 }
        let t = (min(length, 1) - deadZone) / (1 - deadZone)
        return linearShare * t + (1 - linearShare) * t * t
    }

    /// The move stick (length 0…1) for a thumb at `touch` on a stick centred at `origin`.
    public static func vector(origin: Vec2, touch: Vec2, travel: Double = travel) -> Vec2 {
        guard origin.isFinite, touch.isFinite, travel > 0 else { return .zero }
        let d = (touch - origin) / travel
        let len = d.length
        let strength = response(len)
        guard strength > 0 else { return .zero }
        return d / len * strength
    }

    /// The stick's centre after the thumb moved to `touch` (trails the thumb past full travel).
    public static func followedOrigin(origin: Vec2, touch: Vec2, travel: Double = travel) -> Vec2 {
        let d = touch - origin
        let len = d.length
        guard len > travel, len.isFinite else { return origin }
        return touch - d / len * travel
    }

    /// The aim (a unit vector) for the aim thumb at `touch` on a stick centred at `origin`, or nil while it is
    /// within `aimThreshold` of the centre. No angle snapping: the input sender already skips changes under ~1°.
    public static func aim(origin: Vec2, touch: Vec2) -> Vec2? {
        guard origin.isFinite, touch.isFinite else { return nil }
        let d = touch - origin
        guard d.length >= aimThreshold else { return nil }
        return d.normalized
    }

    /// The aim to hold for one touch: a fresh drag direction when there is one, else the last one this touch made
    /// (a thumb easing back toward the centre keeps its aim instead of snapping to the nearest rival), else nil
    /// (a tap: auto-aim).
    public static func heldAim(origin: Vec2, touch: Vec2, previous: Vec2?) -> Vec2? {
        aim(origin: origin, touch: touch) ?? previous
    }
}

extension PerkDuel {
    /// Gentle aim assist: half-angle a hand-aimed flick bends toward a rival (radians, about 8°).
    public static let aimAssistCone: Double = 0.14
    /// How much of the gap to that rival the assist closes at most (0…1, when nearly on target; less toward the
    /// cone's edge). Never all of it, so it doesn't fight the thumb.
    public static let aimAssistStrength: Double = 0.5

    /// `aim` (a unit vector the player is steering) nudged toward the rival closest to that line when one stands
    /// in plain sight, in range and within `aimAssistCone`. Unchanged otherwise, and inside a rival's Pepper
    /// Sneeze cloud (the sneeze spoils aim help, as it does the tap-aim snap).
    public static func assistedAim(_ aim: Vec2, _ view: PublicView, me: PlayerID, from position: Vec2? = nil) -> Vec2 {
        guard aim.isFinite, aim.lengthSquared > 1e-9, let mine = view.fighter(me) else { return aim }
        let pos = position ?? mine.position
        if inRivalPepperCloud(view, me: me, at: pos) { return aim }
        let stats = Stats(perks: mine.build)
        let range = stats.shotSpeed * stats.shotLife
        let heading = aim.angle
        var best: (gap: Double, target: Vec2)?
        for rival in view.fighters where rival.id != me && rival.alive && !rival.isHidden {
            let to = rival.position - pos
            let dist = to.length
            guard dist > 1, dist <= range else { continue }
            let gap = AngleMath.shortestDifference(from: heading, to: to.angle)
            guard abs(gap) <= aimAssistCone, abs(gap) < abs(best?.gap ?? .infinity),
                  Arena.clearLine(pos, rival.position, inflate: 2, obstacles: view.blockers) else { continue }
            best = (gap, rival.position)
        }
        guard let best else { return aim }
        // The pull fades out toward the cone's edge, so sweeping the thumb across a rival never jumps.
        let edge = best.gap / aimAssistCone
        return Vec2(angle: heading + best.gap * aimAssistStrength * (1 - edge * edge))
    }
}
