import Foundation
import GameCore
import RealtimeKit

// The phone side of a match (spec 8.4): the snapshot buffer that draws rivals about 100 ms behind (50 on the
// host's own phone), my own figure predicted with the host's `Movement.step` (`FighterPredictor`), peas flown
// forward to my present, ghost peas that leave my spoon the moment I flick, the hit flash, and the input sender. A
// solo game against the computer runs this same path through the in-process loopback, so it must be smooth there
// first.

/// Decides when to send controls: at once on a change, and at least every `heartbeat` seconds otherwise (the
/// host treats a second of silence as hands off). With a `throttle`, a plain stick or aim movement waits until that
/// long after the last send; a button, a flick, and the stick starting or stopping still go at once. Numbers every
/// send.
public struct DuelInputSender: Sendable {
    public static let heartbeat: Double = 0.1
    /// Smallest stick change (per axis) worth sending.
    public static let moveStep: Double = 0.015
    /// The least time between two sends for a plain stick or aim movement (0: none; the host's own phone uses one
    /// step, since its input lands in the next step anyway and every send makes the host send its views again).
    public var throttle: Double = 0
    public private(set) var lastSent: PerkDuel.DuelInput?
    public private(set) var lastTime: Double = -.infinity
    public private(set) var seq = 0

    public init() {}

    /// The action to send for `input` at `now`, or nil when nothing needs sending yet.
    public mutating func action(for input: PerkDuel.DuelInput, at now: Double) -> PerkDuel.Action? {
        let urgent: Bool, moved: Bool
        if let last = lastSent {
            // Starting to run and stopping always go at once, however small the push.
            let wasStill = last.mx == 0 && last.my == 0, isStill = input.mx == 0 && input.my == 0
            urgent = last.fire != input.fire || last.jumpHeld != input.jumpHeld || last.jumps != input.jumps
                || last.dodges != input.dodges || last.tap != input.tap || wasStill != isStill
                || last.aiming != input.aiming || last.shots != input.shots
            moved = abs(last.mx - input.mx) > Self.moveStep || abs(last.my - input.my) > Self.moveStep
                || abs(last.ax - input.ax) > 0.02 || abs(last.ay - input.ay) > 0.02
        } else {
            urgent = true
            moved = true
        }
        let since = now - lastTime
        guard urgent || (moved && since >= throttle) || since >= Self.heartbeat else { return nil }
        lastSent = input
        lastTime = now
        seq += 1
        return .input(input, seq: seq)
    }
}

/// A pea as it is drawn this frame.
public struct DrawnShot: Sendable {
    public var id: Int
    public var owner: Int
    public var kind: ShotKind
    public var pos: Vec2
    public var vel: Vec2
    public var radius: Double
    public var stuck: Bool
    /// A local pea shown at once on my own flick, before the host's pea arrives.
    public var ghost: Bool

    public init(id: Int, owner: Int, kind: ShotKind, pos: Vec2, vel: Vec2, radius: Double, stuck: Bool, ghost: Bool) {
        self.id = id; self.owner = owner; self.kind = kind; self.pos = pos; self.vel = vel
        self.radius = radius; self.stuck = stuck; self.ghost = ghost
    }
}

/// Everything one frame draws.
public struct DuelFrame: Sendable {
    /// Rivals interpolated; my fighter's x, y and facing replaced by the prediction. Ids and perk lists filled in.
    public var view: PerkDuel.PublicView
    /// The room, for the aim arc and for drawing moving terrain and splats (`world.patches`).
    public var world: World
    /// Peas flown forward to my present, ghosts included.
    public var shots: [DrawnShot]
    public var myBody: DuelBody?
    /// Points along my aim arc; nil when not aiming.
    public var aimArc: [Vec2]?

    public init(view: PerkDuel.PublicView, world: World, shots: [DrawnShot], myBody: DuelBody?, aimArc: [Vec2]?) {
        self.view = view; self.world = world; self.shots = shots; self.myBody = myBody; self.aimArc = aimArc
    }
}

/// Everything the duel screen keeps between frames on a phone. A plain class so the view can change it inside
/// `TimelineView` without SwiftUI updates.
///
/// What each phone draws (spec 8.4):
/// - Rivals about 100 ms behind (50 on the host's own phone; more on a link that delivers in bursts: the buffer's
///   adaptive delay), between two snapshots (`SnapshotBuffer`); a jump over 90 u is not blended.
/// - My figure predicted (`FighterPredictor`), so it answers the thumb at once.
/// - Peas in my present: each pea in the newest snapshot is flown on by `shotLead = min(0.30 s, time since it
///   arrived + rtt)`, the moment my own figure is drawn at, so what visibly reaches me is what the host judges.
///   When a snapshot disagrees, the difference blends out over 80 ms.
/// - My flicks at once: a ghost pea leaves my spoon on the flick and hands over to the host's pea when that shows
///   up (the error blends over 0.25 s); a ghost with no match after `rtt + 0.2 s` fades (a dud).
public final class DuelClient {
    /// How far behind "now" a phone draws its rivals, at least: 100 ms covers FaceTime jitter, and the buffer draws
    /// further behind (adaptive, up to 0.3 s) on a link that delivers in bursts.
    public static let networkDelay = 0.1
    /// On the host's own phone the snapshots come straight from its own steps (no network): one step plus a display
    /// frame of slack is enough, so rivals are drawn about 50 ms behind instead of 100, and up to 80 while steps come
    /// late (as in Table Kickabout, `FootballClient.hostDelay`).
    public static let hostDelay = PerkDuel.Tuning.dt + 0.017

    public let me: PlayerID
    /// True on the phone that runs the match.
    public let isHost: Bool
    private var cache: PerkDuel.PerkCache
    public private(set) var sender = DuelInputSender()
    private var buffer = SnapshotBuffer<PerkDuel.PublicView>(capacity: 32, delay: DuelClient.networkDelay, tickInterval: PerkDuel.Tuning.dt,
                                                             adaptive: .standard)
    private var newest: PerkDuel.PublicView?
    private var mine = PerkDuel.PrivateView()
    private var mySeat: Int?
    /// The last patch list a snapshot carried (most snapshots leave it out).
    private var patches: [PerkDuel.PatchView] = []
    /// The room as the newest snapshot shows it.
    private var room: World?
    private var predictor = FighterPredictor()
    private var params: (key: ParamsKey, value: MoveParams)?
    private var statsBySeat: [Int: (perks: [PerkDuel.Perk], stats: PerkDuel.Stats)] = [:]
    private var jumps = 0, dodges = 0, taps = 0
    private var lastFlash: [Int: Double] = [:]
    private var renderClock = RenderClock()

    // Peas.
    private var paths: [Int: PeaPath] = [:]
    private var pathOrder: [Int] = []
    /// Bounces each pea (by key) has been seen to spend.
    private var spent: [Int: Int] = [:]
    private var blends: [Int: Blend] = [:]
    /// Rival peas still catching up to my present, with the time each was first seen.
    private var emerging: [Int: Double] = [:]
    private var ghosts: [Ghost] = []
    private var matchedVolleys: Set<Int> = []
    private var nextGhost = 1

    // My flicks, as the host will make them.
    private var wasFiring = false
    private var fireDownAt = -Double.infinity
    private var lastFlickAt = -Double.infinity
    private var tapsNoted = 0, tapsFlicked = 0
    private var tapAt = -Double.infinity
    private var shotsNoted = 0, shotsFlicked = 0
    private var shotAt = -Double.infinity
    private var lastAim: Vec2?
    private var arc: (key: [Int], points: [Vec2]?)?

    /// How long a pea's disagreement with a new snapshot takes to blend out.
    public static let shotBlendTime = 0.08
    /// How long a ghost pea's hand-over to the host's pea takes to blend out.
    public static let handOverTime = 0.25
    /// A rival's new pea starts at their drawn spoon and reaches my present over this long.
    public static let rivalEmergeTime = 0.10
    /// A ghost with no matching pea this long after `rtt` is a dud and fades.
    public static let ghostGrace = 0.2
    /// How long a figure flashes after a hit.
    public static let flashTime = 0.18
    /// Steps of flight worked out per pea per snapshot (enough for the longest lead and a late snapshot).
    static let pathSteps = Int((FighterPredictor.maxLead / PerkDuel.Tuning.dt).rounded(.up)) + 2
    static let ghostSteps = Int(((FighterPredictor.maxLead + ghostGrace + 0.1) / PerkDuel.Tuning.dt).rounded(.up)) + 1
    /// The aim arc: 14 dots 0.05 s apart over the first 0.7 s of flight (spec 3.2).
    public static let arcDots = 14, arcSpacing = 0.05

    /// x = run (-1...1), y = down positive (-1...1), after `DuelStick`.
    public var stick: Vec2 = .zero
    public var jumpHeld = false
    /// Direction times power; nil keeps the last aim.
    public var aim: Vec2?
    /// Hold to fire (kept for tests and tools; the screen aims and releases).
    public var fire = false
    /// The aim thumb is down and aiming: the arc shows and the figure hovers, nothing flicks until release.
    public var aiming = false
    /// Release flicks made, and the aim of the newest one.
    public private(set) var shots = 0
    public private(set) var shotAim: Vec2 = .zero

    public init(me: PlayerID, seatPlayers: [PlayerID], isHost: Bool = false) {
        self.me = me
        self.isHost = isHost
        cache = PerkDuel.PerkCache(seatPlayers: seatPlayers)
        if isHost {
            buffer.delay = Self.hostDelay
            buffer.adaptive = .hostPhone
            sender.throttle = PerkDuel.Tuning.dt
        }
    }

    public func pressJump() { jumps += 1 }
    public func pressRoll() { dodges += 1 }
    public func pressTap() { taps += 1 }
    /// The aim thumb let go with `aim` (direction times power): one flick that way.
    public func release(aim: Vec2) {
        guard aim.isFinite, aim.lengthSquared > 1e-6 else { return }
        shotAim = aim
        shots += 1
    }

    public var latest: PerkDuel.PublicView? { newest }
    public var rtt: Double { predictor.rtt }
    /// Times my figure has been hit, and flicks I have made (for haptics; they only ever grow).
    public private(set) var myHits = 0
    public private(set) var myFlicks = 0
    /// Knock-offs seen so far this match (only grows) and the newest, for the notice line under the score capsule.
    public private(set) var knocks = 0
    public private(set) var lastKnock: DuelKnock?
    /// The camera the arena drew last, with the screen it drew for (the renderer writes it every frame). The HUD
    /// reads it on each snapshot to fade a resting stick hint with a figure under it.
    public var drawnCamera: (camera: DuelCamera, screen: Vec2, safe: ScreenInsets)?

    /// 1 right after `seat` was hit, fading to 0 over `flashTime`.
    public func flash(seat: Int, at time: Double) -> Double {
        guard let t = lastFlash[seat] else { return 0 }
        // Frames are drawn at `renderTime`, which can sit a hair before the moment the hit arrived.
        let age = time - t
        return age > -RenderClock.snapError && age < Self.flashTime ? 1 - max(age, 0) / Self.flashTime : 0
    }

    /// `view` with ids and perk lists filled in from what earlier snapshots carried.
    public func resolved(_ view: PerkDuel.PublicView) -> PerkDuel.PublicView { cache.resolve(view) }

    // MARK: Snapshots

    public func receive(_ view: PerkDuel.PublicView, mine: PerkDuel.PrivateView, at time: Double) {
        guard time.isFinite else { return }
        if let n = newest, view.tick < n.tick - 300 { restart() }   // a new match restarted the step counter
        let filled = cache.update(view)
        if let n = newest, filled.tick <= n.tick {
            // A late copy changes nothing; the same tick again (a pick changed) only refreshes what is shown.
            guard filled.tick == n.tick else { return }
            newest = filled
            self.mine = mine
            if let list = filled.patches { patches = list }
            room = filled.world(patches: patches)
            return
        }
        let previous = newest
        let newRound = previous.map { $0.round != filled.round || $0.map != filled.map || $0.mirror != filled.mirror
                                       || $0.wide != filled.wide } ?? true
        if newRound {
            buffer.removeAll()
            clearPeas()
            patches = filled.patches ?? []
        } else if let list = filled.patches {
            patches = list
        }
        if !newRound, let previous {
            noteHits(filled, previous: previous, at: time)
            noteKnocks(filled, previous: previous)
        }
        buffer.insert(filled, tick: filled.tick, receivedAt: time)
        newest = filled
        self.mine = mine
        mySeat = filled.seat(of: me)
        let world = filled.world(patches: patches)
        room = world
        refreshStats(filled)

        // My figure.
        let late = lateness(at: time)
        if let body = mine.body, let seat = mySeat, let f = filled.fighter(seat: seat), f.alive,
           filled.phase == .combat || filled.phase == .countdown {
            predictor.reconcile(body: body, ack: mine.ack, params: moveParams(filled, seat: seat, flags: f.flags ?? 0),
                                world: world, at: time, late: late)
        } else {
            predictor.acknowledge(mine.ack, at: time)
            predictor.reset()
        }

        updatePeas(filled, previousTick: previous?.tick, world: world, at: time)
    }

    /// Clears everything a new match makes stale.
    private func restart() {
        buffer.removeAll()
        newest = nil
        predictor.reset()
        clearPeas()
        lastFlash = [:]
        statsBySeat = [:]
        params = nil
    }

    private func clearPeas() {
        paths = [:]
        pathOrder = []
        spent = [:]
        blends = [:]
        emerging = [:]
        ghosts = []
        matchedVolleys = []
    }

    /// How much later than a steady link would have brought it the newest snapshot arrived, as of `time`
    /// (seconds since the buffer's smoothed arrival time for it).
    private func lateness(at time: Double) -> Double {
        guard let entry = buffer.latest else { return 0 }
        let t = time - buffer.playbackTime(of: entry)
        return t.isFinite ? max(t, 0) : 0
    }

    /// How far on from the newest snapshot peas are drawn at `time` (spec 8.4).
    private func shotLead(at time: Double) -> Double {
        min(max(lateness(at: time) + predictor.rtt, 0), FighterPredictor.maxLead)
    }

    // MARK: Inputs

    private var currentInput: PerkDuel.DuelInput {
        PerkDuel.DuelInput(mx: stick.x, my: stick.y, jumpHeld: jumpHeld, jumps: jumps, dodges: dodges,
                           aim: aim ?? .zero, fire: fire, tap: taps, aiming: aiming, shots: shots, shotAim: shotAim)
    }

    public func action(at time: Double) -> PerkDuel.Action? {
        updateFlicks(at: time)
        let input = currentInput
        let action = sender.action(for: input, at: time)
        if case let .input(sent, seq)? = action { predictor.record(sent, seq: seq, at: time) }
        return action
    }

    // MARK: Drawing

    /// The time to draw a display refresh at: `displayTime` is the display's own frame timestamp (the timeline's
    /// date, in seconds), `wall` the clock read while drawing. Pass it to `frame(at:)` and use it for everything that
    /// moves, so motion advances by the display's frame interval however late the drawing ran (`RenderClock`).
    public func renderTime(wall: Double, displayTime: Double) -> Double {
        renderClock.time(wall: wall, displayTime: displayTime)
    }

    public func frame(at time: Double) -> DuelFrame? {
        guard let latest = newest, let world = room else { return nil }
        updateFlicks(at: time)
        var view = latest

        // Rivals: about 100 ms behind (50 on the host's phone), between two snapshots.
        if let pair = buffer.samplePair(renderTime: time) {
            let a = pair.from.snapshot, b = pair.to.snapshot
            for k in view.fighters.indices where k < view.seatList.count {
                let seat = view.seatList[k]
                guard seat != mySeat, let fb = b.fighter(seat: seat) else { continue }
                var f = fb
                if pair.from.tick != pair.to.tick, let fa = a.fighter(seat: seat), fa.position.distance(to: fb.position) < 90 {
                    let t = pair.t
                    f.x = Easing.lerp(fa.x, fb.x, t)
                    f.y = Easing.lerp(fa.y, fb.y, t)
                    f.vx = Easing.lerp(fa.vx, fb.vx, t)
                    f.vy = Easing.lerp(fa.vy, fb.vy, t)
                    f.aim = AngleMath.lerpAngle(fa.aim, fb.aim, t)
                }
                // Where it is drawn and how it moves come from the past; what the HUD shows is the newest.
                view.fighters[k].x = f.x
                view.fighters[k].y = f.y
                view.fighters[k].vx = f.vx
                view.fighters[k].vy = f.vy
                view.fighters[k].aim = f.aim
                view.fighters[k].flags = f.flags
            }
        }

        // My figure: predicted.
        var myBody = mine.body
        if let seat = mySeat, let k = view.seatList.firstIndex(of: seat), k < view.fighters.count {
            if predictor.isActive, view.fighters[k].alive {
                let body = predictor.advance(to: time, input: currentInput,
                                             params: moveParams(latest, seat: seat, flags: view.fighters[k].flags ?? 0),
                                             world: world)
                myBody = body
                view.fighters[k].x = body.pos.x
                view.fighters[k].y = body.pos.y
                view.fighters[k].vx = body.vel.x
                view.fighters[k].vy = body.vel.y
                view.fighters[k].flags = Self.flags(view.fighters[k].flags ?? 0, from: body)
            }
            if let aim, aim.lengthSquared > 1e-6 {
                view.fighters[k].aim = aim.angle
            } else if !fire && !aiming {
                // The host turns a resting spoon with the figure; do it now rather than a round trip later.
                view.fighters[k].aim = PerkDuel.restingAim(Vec2(angle: view.fighters[k].aim), facing: myBody?.facing ?? view.fighters[k].facing).angle
            }
            view.fighters[k].ammo = max(0, view.fighters[k].ammo - pendingVolleys)
        }

        let shots = drawnShots(view, at: time)
        return DuelFrame(view: view, world: world, shots: shots, myBody: myBody, aimArc: aimArc(view, world: world))
    }

    /// `flags` with the movement bits (grounded, facing, rolling, hanging, on a wall) taken from `body`.
    static func flags(_ flags: Int, from body: DuelBody) -> Int {
        typealias F = PerkDuel.FighterFlag
        var out = flags & ~(F.grounded | F.facingLeft | F.rolling | F.hanging | F.onWall)
        if body.grounded { out |= F.grounded }
        if body.facing < 0 { out |= F.facingLeft }
        if body.isRolling { out |= F.rolling }
        if body.hanging { out |= F.hanging }
        if body.onWall != 0 { out |= F.onWall }
        return out
    }

    // MARK: Numbers

    private struct ParamsKey: Equatable {
        var perks: [PerkDuel.Perk]
        var flags: Int
        var seat: Int
        var combat: Bool
    }

    /// The movement numbers to predict `seat` with (cached: they change only with perks and statuses).
    private func moveParams(_ view: PerkDuel.PublicView, seat: Int, flags: Int) -> MoveParams {
        let perks = view.fighter(seat: seat)?.perks ?? cache.perks(seat: seat)
        let key = ParamsKey(perks: perks, flags: flags & (PerkDuel.FighterFlag.slowed | PerkDuel.FighterFlag.frozen),
                            seat: seat, combat: view.phase == .combat)
        if let params, params.key == key { return params.value }
        let value = PerkDuel.clientMoveParams(perks: perks, flags: key.flags, seat: seat, phase: view.phase)
        params = (key, value)
        return value
    }

    private func refreshStats(_ view: PerkDuel.PublicView) {
        for (f, seat) in zip(view.fighters, view.seatList) where statsBySeat[seat]?.perks != f.perks {
            statsBySeat[seat] = (f.perks, PerkDuel.Stats(perks: f.perks))
        }
    }

    private func stats(seat: Int) -> PerkDuel.Stats {
        if let s = statsBySeat[seat] { return s.stats }
        let perks = cache.perks(seat: seat)
        let s = PerkDuel.Stats(perks: perks)
        statsBySeat[seat] = (perks, s)
        return s
    }

    // MARK: Hit flash

    /// A figure flashes on a blow: its health dropped and a new hit, burst or stomp landed by it, or it lost a lot
    /// at once. A burn ticking health down does not flash.
    private func noteHits(_ view: PerkDuel.PublicView, previous: PerkDuel.PublicView, at time: Double) {
        guard view.phase == .combat else { return }
        let blows = view.pops.filter { pop in
            (pop.kind == .hit || pop.kind == .burst || pop.kind == .stomp) && !previous.pops.contains(pop)
        }
        for (f, seat) in zip(view.fighters, view.seatList) {
            guard let old = previous.fighter(seat: seat), old.alive, f.hp < old.hp else { continue }
            let struck = old.hp - f.hp >= 15 || blows.contains { pop in
                let reach = (pop.kind == .burst ? Double(pop.data ?? 0) : 0) + 30
                return pop.position.distance(to: f.position) <= reach
            }
            guard struck else { continue }
            lastFlash[seat] = time
            if seat == mySeat { myHits += 1 }
        }
    }

    /// A fall credited to a rival (`PopView.by`) that the previous snapshot did not carry yet. A pop lives for
    /// nine steps and is the same in each, so a dropped snapshot still lets the next one count it, once.
    private func noteKnocks(_ view: PerkDuel.PublicView, previous: PerkDuel.PublicView) {
        for pop in view.pops where pop.kind == .fall && pop.by != nil && !previous.pops.contains(pop) {
            guard let by = pop.by, let seat = pop.data else { continue }
            knocks += 1
            lastKnock = DuelKnock(by: by, seat: seat)
        }
    }

    // MARK: Peas

    /// One pea's flight from the newest snapshot: its place at each whole step from then on, and where it splats
    /// if it does within the window.
    private struct PeaPath {
        var id: Int
        var owner: Int
        var kind: ShotKind
        var radius: Double
        var stuck: Bool
        var points: [Vec2]
        var vels: [Vec2]
        /// The step at which it stops (a splat), if within the window.
        var endStep: Int?
        /// The step at which it first spent a bounce, if within the window.
        var bounceStep: Int?
    }

    /// An offset drawn on top of a pea that a critically damped spring takes out (gone in about `2.5 *
    /// smoothTime`). A new disagreement adds to it and keeps its rate, so stacked corrections stay smooth.
    private struct Blend {
        var offset: Vec2
        var velocity: Vec2 = .zero
        var smoothTime: Double
        var time: Double

        /// For a blend that should be gone in about `duration` seconds.
        init(offset: Vec2, velocity: Vec2 = .zero, over duration: Double, at time: Double) {
            self.offset = offset
            self.velocity = velocity
            smoothTime = duration / 2.5
            self.time = time
        }

        mutating func advance(to t: Double) {
            guard t > time else { return }
            offset = SmoothFollow.smoothDamp(current: offset, target: .zero, velocity: &velocity, smoothTime: smoothTime,
                                             dt: t - time)
            time = t
        }

        var isDone: Bool { offset.length < 0.05 && velocity.length < 0.5 }
    }

    /// A pea shown at once on my own flick.
    private struct Ghost {
        var id: Int
        var volley: Int
        var born: Double
        var kind: ShotKind
        var radius: Double
        var points: [Vec2]
        var vels: [Vec2]
        var endStep: Int?
    }

    static func key(id: Int, owner: Int) -> Int { id &* 8 &+ (owner & 7) }

    private func updatePeas(_ view: PerkDuel.PublicView, previousTick: Int?, world: World, at time: Double) {
        let elapsed = previousTick.map { max(0, view.tick - $0) } ?? 0
        let oldPaths = paths
        let oldLead = shotLeadForOld(at: time)
        let lead = shotLead(at: time)
        var next: [Int: PeaPath] = [:]
        var order: [Int] = []
        next.reserveCapacity(view.shots.count)
        for s in view.shots {
            let key = Self.key(id: s.id, owner: s.owner)
            if let old = oldPaths[key], let b = old.bounceStep, b < elapsed { spent[key, default: 0] += 1 }
            let stats = stats(seat: s.owner)
            next[key] = makePath(s, gravity: PerkDuel.Tuning.shotGravity * stats.shotGravityMul,
                                 bounces: max(0, stats.bounces - spent[key, default: 0]),
                                 restitution: stats.restitution, world: world)
            order.append(key)
        }
        for key in spent.keys where next[key] == nil { spent[key] = nil }

        for key in order {
            guard let path = next[key] else { continue }
            let now = Self.position(path, lead: self.lead(for: key, lead, at: time))
            if let old = oldPaths[key] {
                let wasLead = self.lead(for: key, oldLead, at: time)
                let isLead = self.lead(for: key, lead, at: time)
                // The same pea: blend from where it was drawn to where the new snapshot puts it, keeping the drawn
                // speed continuous too.
                var blend = blends[key] ?? Blend(offset: .zero, over: Self.shotBlendTime, at: time)
                blend.advance(to: time)
                let gap = Self.position(old, lead: wasLead) + blend.offset - now
                guard gap.isFinite, gap.length < 40 else {
                    blends[key] = nil
                    continue
                }
                if blend.isDone { blend = Blend(offset: .zero, over: Self.shotBlendTime, at: time) }
                blend.offset = gap
                var kick = Self.rawVelocity(old, lead: wasLead) - Self.rawVelocity(path, lead: isLead)
                if kick.length > 200 || !kick.isFinite { kick = .zero }
                blend.velocity += kick
                blends[key] = blend
            } else if path.owner == mySeat {
                handOver(key, path, drawnAt: now, lead: lead, at: time)
            } else if !path.stuck, previousTick != nil, let owner = view.fighter(seat: path.owner),
                      Ballistics.muzzle(pos: owner.position, aim: path.vels[0]).distance(to: path.points[0]) < 60 {
                emerging[key] = time   // just flicked (not a far pea newly among the nearest 24)
            }
        }
        paths = next
        pathOrder = order
        for key in blends.keys where paths[key] == nil || blends[key]!.isDone { blends[key] = nil }
        for (key, start) in emerging where paths[key] == nil || time - start >= Self.rivalEmergeTime { emerging[key] = nil }
        oldLeadBase = (time, lead)
    }

    /// The lead the previous set of paths was being drawn at, at `time` (before this snapshot replaced them).
    private var oldLeadBase: (time: Double, lead: Double)?
    private func shotLeadForOld(at time: Double) -> Double {
        guard let base = oldLeadBase else { return shotLead(at: time) }
        return min(max(base.lead + (time - base.time), 0), FighterPredictor.maxLead)
    }

    /// Flies a pea on from its snapshot through the room for `pathSteps` steps: gravity, free reflections off
    /// steel and springy terrain, `bounces` ordinary bounces, then it stops where it splats.
    private func makePath(_ s: PerkDuel.ShotView, gravity: Double, bounces: Int, restitution: Double, world: World) -> PeaPath {
        var path = PeaPath(id: s.id, owner: s.owner, kind: s.kind, radius: s.radius, stuck: s.stuck,
                           points: [s.position], vels: [s.velocity], endStep: nil, bounceStep: nil)
        guard !s.stuck, s.position.isFinite, s.velocity.isFinite else { return path }
        var pos = s.position, vel = s.velocity
        var left = bounces
        path.points.reserveCapacity(Self.pathSteps + 1)
        for step in 1...Self.pathSteps {
            var splat = false
            Ballistics.fly(&pos, &vel, gravity: gravity, radius: s.radius, world: world, dt: PerkDuel.Tuning.dt) { _, v, contact in
                if let free = Ballistics.freeRestitution(contact.classes) {
                    v = Ballistics.reflect(v, normal: contact.normal, restitution: free, tangentKeep: 1)
                    return true
                }
                if left > 0 {
                    left -= 1
                    if path.bounceStep == nil { path.bounceStep = step }
                    v = Ballistics.reflect(v, normal: contact.normal, restitution: restitution,
                                           tangentKeep: PerkDuel.Tuning.bounceTangentKeep)
                    return true
                }
                splat = true
                return false
            }
            path.points.append(pos)
            path.vels.append(vel)
            if splat {
                path.endStep = step
                break
            }
        }
        return path
    }

    /// Where a pea's path puts it `lead` seconds after its snapshot.
    private static func position(_ path: PeaPath, lead: Double) -> Vec2 {
        position(points: path.points, vels: path.vels, endStep: path.endStep, age: lead)
    }

    private static func position(points: [Vec2], vels: [Vec2], endStep: Int?, age: Double) -> Vec2 {
        guard points.count > 1 else { return points.first ?? .zero }
        let x = max(age, 0) / PerkDuel.Tuning.dt
        let k = Int(x)
        if let end = endStep, k >= end { return points[min(end, points.count - 1)] }
        guard k + 1 < points.count else { return points[points.count - 1] }
        let u = x - Double(k)
        let a = points[k], b = points[k + 1], va = vels[k], vb = vels[k + 1]
        // Between two steps of free flight the curve through both ends is exact; across a bounce, a line.
        if (vb - va).length < 60, (b - a).length < 60 {
            let dt = PerkDuel.Tuning.dt
            let u2 = u * u, u3 = u2 * u
            let p = a * (2 * u3 - 3 * u2 + 1) + va * (dt * (u3 - 2 * u2 + u)) + b * (-2 * u3 + 3 * u2) + vb * (dt * (u3 - u2))
            if p.isFinite { return p }
        }
        return a.lerp(to: b, u)
    }

    /// How fast a pea's path moves at `lead` (from two points 4 ms apart).
    private static func rawVelocity(_ path: PeaPath, lead: Double) -> Vec2 {
        let h = 0.004
        guard lead > h else { return path.vels.first ?? .zero }
        return (position(path, lead: lead) - position(path, lead: lead - h)) * (1 / h)
    }

    private static func velocity(vels: [Vec2], endStep: Int?, age: Double) -> Vec2 {
        guard !vels.isEmpty else { return .zero }
        let k = Int(max(age, 0) / PerkDuel.Tuning.dt)
        if let end = endStep, k >= end { return .zero }
        return vels[min(k, vels.count - 1)]
    }

    /// My new pea from the host: the oldest-fitting ghost hands over to it.
    private func handOver(_ key: Int, _ path: PeaPath, drawnAt now: Vec2, lead: Double, at time: Double) {
        var best: (index: Int, gap: Vec2)?
        for (g, ghost) in ghosts.enumerated() where ghost.born <= time + 1e-9 {
            let at = Self.position(points: ghost.points, vels: ghost.vels, endStep: ghost.endStep, age: time - ghost.born)
            let gap = at - now
            guard gap.isFinite, gap.length < 90 else { continue }
            if best == nil || gap.length < best!.gap.length { best = (g, gap) }
        }
        guard let best else { return }
        let ghost = ghosts[best.index]
        matchedVolleys.insert(ghost.volley)
        ghosts.remove(at: best.index)
        let age = time - ghost.born, h = 0.004
        var kick = (Self.position(points: ghost.points, vels: ghost.vels, endStep: ghost.endStep, age: age)
            - Self.position(points: ghost.points, vels: ghost.vels, endStep: ghost.endStep, age: age - h)) * (1 / h)
            - Self.rawVelocity(path, lead: lead)
        if !kick.isFinite || kick.length > 200 { kick = .zero }
        blends[key] = Blend(offset: best.gap, velocity: kick, over: Self.handOverTime, at: time)
    }

    /// How far on a pea is drawn at `time` when the lead for everything else is `lead`: a rival's new pea starts at
    /// its newest snapshot position (by the rival's spoon) and catches up to my present along its own path over
    /// `rivalEmergeTime`, instead of appearing a whole lead ahead of the figure that flicked it.
    private func lead(for key: Int, _ lead: Double, at time: Double) -> Double {
        guard let start = emerging[key] else { return lead }
        let s = min(max((time - start) / Self.rivalEmergeTime, 0), 1)
        return lead * s * s * (3 - 2 * s)
    }

    private func drawnShots(_ view: PerkDuel.PublicView, at time: Double) -> [DrawnShot] {
        var out: [DrawnShot] = []
        out.reserveCapacity(pathOrder.count + ghosts.count)
        let lead = shotLead(at: time)
        let latest = newest
        for key in pathOrder {
            guard let path = paths[key] else { continue }
            let ahead = self.lead(for: key, lead, at: time)
            var pos = Self.position(path, lead: ahead)
            if var blend = blends[key] {
                blend.advance(to: time)
                blends[key] = blend
                pos += blend.offset
            }
            if path.stuck, let latest {
                // A stuck pea rides its carrier: move it with the figure as that figure is drawn.
                for (k, f) in latest.fighters.enumerated() where k < view.fighters.count
                    && f.position.distance(to: path.points[0]) <= 24 {
                    pos += view.fighters[k].position - f.position
                    break
                }
            }
            out.append(DrawnShot(id: path.id, owner: path.owner, kind: path.kind, pos: pos,
                                 vel: path.stuck ? .zero : Self.velocity(vels: path.vels, endStep: path.endStep, age: ahead),
                                 radius: path.radius, stuck: path.stuck, ghost: false))
        }
        let life = predictor.rtt + Self.ghostGrace
        ghosts.removeAll { time - $0.born > life }
        if let seat = mySeat {
            for ghost in ghosts where ghost.born <= time + 1e-9 {
                let age = time - ghost.born
                if let end = ghost.endStep, age / PerkDuel.Tuning.dt >= Double(end) + 1 { continue }   // splatted
                let fade = min(max((life - age) / 0.1, 0), 1)
                out.append(DrawnShot(id: ghost.id, owner: seat, kind: ghost.kind,
                                     pos: Self.position(points: ghost.points, vels: ghost.vels, endStep: ghost.endStep, age: age),
                                     vel: Self.velocity(vels: ghost.vels, endStep: ghost.endStep, age: age),
                                     radius: ghost.radius * fade, stuck: false, ghost: true))
            }
        }
        return out
    }

    // MARK: My flicks

    /// Flicks I have made that the host's peas have not shown up for yet.
    private var pendingVolleys: Int {
        var volleys = Set<Int>()
        for g in ghosts where !matchedVolleys.contains(g.volley) { volleys.insert(g.volley) }
        return volleys.count
    }

    /// Makes the ghost peas for the flicks the host will make from my controls: while the aim thumb is down, the
    /// first 0.10 s after touch-down and then at my fire interval; one per tap, auto-aimed; never with an empty
    /// bowl or frozen.
    private func updateFlicks(at time: Double) {
        guard time.isFinite else { return }
        if let aim, aim.lengthSquared > 1e-6 { lastAim = aim }
        if fire && !wasFiring { fireDownAt = time }
        wasFiring = fire
        if taps > tapsNoted {
            tapsNoted = taps
            tapAt = time
        }
        if tapsFlicked > taps { tapsFlicked = taps }
        let tapPending = taps > tapsFlicked
        if shots > shotsNoted {
            shotsNoted = shots
            shotAt = time
        }
        if shotsFlicked > shots { shotsFlicked = shots }
        let shotPending = shots > shotsFlicked
        guard fire || tapPending || shotPending else { return }
        guard let latest = newest, latest.phase == .combat, let seat = mySeat, let f = latest.fighter(seat: seat), f.alive,
              let world = room else {
            tapsFlicked = taps   // as on the host: a tap or release outside the fight is not saved up
            shotsFlicked = shots
            return
        }
        guard !f.isFrozen else { return }   // the host keeps a tap until the ice is gone
        let stats = stats(seat: seat)
        let interval = max(stats.fireInterval, PerkDuel.Tuning.minFireInterval)
        var tapping = tapPending
        var releasing = shotPending
        for _ in 0..<3 {
            var at = lastFlickAt + interval
            if tapping {
                at = max(at, tapAt)
            } else if releasing {
                at = max(at, shotAt)
            } else if fire {
                at = max(at, fireDownAt + PerkDuel.Tuning.firstFlickDelay)
            } else {
                break
            }
            guard at <= time + 1e-9 else { break }
            if f.ammo - pendingVolleys <= 0 {
                if tapping { tapsFlicked = taps }   // a tap or release on an empty bowl is spent
                if releasing { shotsFlicked = shots }
                break
            }
            let born = max(at, time - PerkDuel.Tuning.dt)
            let from = predictor.drawn(at: time)?.pos ?? f.position
            var dir: Vec2
            var power: Double
            if tapping, let auto = autoAim(from: from, seat: seat, stats: stats, view: latest, world: world) {
                dir = auto
                power = 1
            } else if !tapping && releasing {
                dir = shotAim.normalized
                power = min(max(shotAim.length, PerkDuel.Tuning.minPower), 1)
            } else {
                let a = lastAim ?? Vec2(angle: f.aim)
                dir = a.normalized
                power = min(max(a.length, PerkDuel.Tuning.minPower), 1)
            }
            if dir == .zero || !dir.isFinite { dir = Vec2(Double(f.facing), 0) }
            spawnGhosts(from: from, dir: dir, power: power, stats: stats, world: world, born: born)
            lastFlickAt = at
            myFlicks += 1
            if tapping {
                tapsFlicked = taps
                tapping = false
            } else if releasing {
                shotsFlicked = shots
                releasing = false
            }
        }
    }

    private func spawnGhosts(from body: Vec2, dir: Vec2, power: Double, stats: PerkDuel.Stats, world: World, born: Double) {
        let speed = min(PerkDuel.Tuning.shotSpeed * stats.shotSpeedMul * min(max(power, 0.05), 2), PerkDuel.Tuning.maxShotSpeed)
        let gravity = PerkDuel.Tuning.shotGravity * stats.shotGravityMul
        let pellets = max(1, stats.pellets)
        let volley = nextGhost
        for k in 0..<pellets {
            let spread = (Double(k) - Double(pellets - 1) / 2) * PerkDuel.Tuning.pelletSpread
            let d = dir.rotated(by: spread)
            var pos = Ballistics.muzzle(pos: body, aim: d)
            var vel = d * speed
            var points = [pos], vels = [vel]
            var end: Int?
            var left = stats.bounces
            for step in 1...Self.ghostSteps {
                var splat = false
                Ballistics.fly(&pos, &vel, gravity: gravity, radius: stats.shotRadius, world: world, dt: PerkDuel.Tuning.dt) { _, v, contact in
                    if let free = Ballistics.freeRestitution(contact.classes) {
                        v = Ballistics.reflect(v, normal: contact.normal, restitution: free, tangentKeep: 1)
                        return true
                    }
                    if left > 0 {
                        left -= 1
                        v = Ballistics.reflect(v, normal: contact.normal, restitution: stats.restitution,
                                               tangentKeep: PerkDuel.Tuning.bounceTangentKeep)
                        return true
                    }
                    splat = true
                    return false
                }
                points.append(pos)
                vels.append(vel)
                if splat {
                    end = step
                    break
                }
            }
            ghosts.append(Ghost(id: -nextGhost, volley: volley, born: born, kind: pellets > 1 ? .pellet : .plain,
                                radius: stats.shotRadius, points: points, vels: vels, endStep: end))
            nextGhost += 1
        }
        if ghosts.count > 24 { ghosts.removeFirst(ghosts.count - 24) }
    }

    /// Where the host aims a tap flick (as `PerkDuel.autoAim`): at the nearest rival in sight, by the low arc if it
    /// is clear, else the high arc, else straight at them.
    private func autoAim(from me: Vec2, seat: Int, stats: PerkDuel.Stats, view: PerkDuel.PublicView, world: World) -> Vec2? {
        let from = me + PerkDuel.Tuning.muzzleOffset
        var target: (seat: Int, pos: Vec2, score: Double)?
        for (f, s) in zip(view.fighters, view.seatList) where s != seat && f.alive {
            let score = f.position.distance(to: me) + (world.clearSegment(from, f.position, radius: 0) ? 0 : 10_000)
            if target == nil || score < target!.score { target = (s, f.position, score) }
        }
        guard let target else { return nil }
        let speed = min(PerkDuel.Tuning.shotSpeed * stats.shotSpeedMul, PerkDuel.Tuning.maxShotSpeed)
        let gravity = PerkDuel.Tuning.shotGravity * stats.shotGravityMul
        let straight = (target.pos - from).normalized
        guard let arcs = Ballistics.solve(from: from, to: target.pos, speed: speed, gravity: gravity) else {
            return straight == .zero ? nil : straight
        }
        for angle in [arcs.low, arcs.high] {
            let dir = Vec2(angle: angle)
            let trace = Ballistics.trace(from: Ballistics.muzzle(pos: me, aim: dir), velocity: dir * speed, gravity: gravity,
                                         radius: stats.shotRadius, world: world, bounces: 0, restitution: stats.restitution,
                                         maxTime: PerkDuel.Tuning.shotLife,
                                         targets: [(seat: target.seat, center: target.pos, radius: PerkDuel.Tuning.hurtRadius)])
            if trace.hitsSeat == target.seat { return dir }
        }
        return straight == .zero ? Vec2(angle: arcs.low) : straight
    }

    // MARK: Aim arc

    /// My arc preview while the aim thumb is down (spec 3.2): from the predicted muzzle along the real path,
    /// 0.05 s apart for the first 0.7 s, stopping at the first thing hit and running on through the first bounce
    /// when the pea has one. None inside a rival's pepper cloud.
    private func aimArc(_ view: PerkDuel.PublicView, world: World) -> [Vec2]? {
        guard fire || aiming, view.phase == .combat || view.phase == .countdown, let seat = mySeat,
              let f = view.fighter(seat: seat), f.alive, let a = aim ?? lastAim, a.lengthSquared > 1e-6 else { return nil }
        let pos = f.position
        if view.objects.contains(where: { $0.kind == .pepperCloud && $0.owner != seat && $0.position.distance(to: pos) <= 64 }) {
            return nil
        }
        let dir = a.normalized
        let power = min(max(a.length, PerkDuel.Tuning.minPower), 1)
        let from = Ballistics.muzzle(pos: pos, aim: dir)
        let key = [Int((from.x * 2).rounded()), Int((from.y * 2).rounded()), Int((dir.angle * 1000).rounded()),
                   Int((power * 100).rounded()), view.tick / 6, seat]
        if let arc, arc.key == key { return arc.points }
        let stats = stats(seat: seat)
        let speed = min(PerkDuel.Tuning.shotSpeed * stats.shotSpeedMul * power, PerkDuel.Tuning.maxShotSpeed)
        let trace = Ballistics.trace(from: from, velocity: dir * speed, gravity: PerkDuel.Tuning.shotGravity * stats.shotGravityMul,
                                     radius: stats.shotRadius, world: world, bounces: min(stats.bounces, 1),
                                     restitution: stats.restitution, maxTime: Double(Self.arcDots) * Self.arcSpacing,
                                     sample: Self.arcSpacing)
        let points = Array(trace.points.prefix(Self.arcDots + 1))
        arc = (key, points)
        return points
    }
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

        public func perks(seat: Int) -> [Perk] { bySeat.indices.contains(seat) ? bySeat[seat] : [] }
    }

    /// Short text for the status line.
    public static func statusText(_ view: PublicView, me: PlayerID, names: (PlayerID) -> String) -> String {
        switch view.phase {
        case .countdown:
            return "Round \(view.round): \(view.mapName)"
        case .combat:
            if let mine = view.fighter(me), !mine.alive { return "You're out. Watch the others finish." }
            if view.kettleBoiling { return "The kettle is boiling" }
            return "Round \(view.round)"
        case .roundOver:
            guard let w = view.roundWinner else { return "A tie. Nobody wins this round." }
            return w == me ? "You win the round" : "\(names(w)) wins the round"
        case .picking:
            if let mine = view.fighter(me) {
                if mine.isChoosing { return view.round == 0 ? "Pick a perk to start with" : "Pick a perk" }
                if mine.hasPicked { return "Waiting for the others to pick" }
            }
            return "The others are picking perks"
        case .matchOver, .finished:
            guard let w = view.matchWinner else { return "Match over" }
            return w == me ? "You take the match" : "\(names(w)) takes the match"
        }
    }
}
