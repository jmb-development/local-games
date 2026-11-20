import Foundation
import GameCore
import RealtimeKit

// MARK: - Computer player (spec 9)
//
// One `PerkDuelBot` per bot seat. It sees only its own views, as a phone does, and sends the same `DuelInput` on
// every tick (the heartbeat that keeps its seat). Getting around uses the map's jump graph (`NavGraph`), aiming
// uses the closed-form arc solve checked by `Ballistics.trace`, and every skill dial is a smooth function of
// `BotSkill.level` (spec 9.4).
//
// Per tick: remember what it sees, pick a target, move (play the current edge's script, re-plan every 10 ticks),
// react (dodge, recover after a knock), aim and flick, then let the perk packages have a word.

public struct PerkDuelBot: GameBot {
    public typealias Game = PerkDuel
    typealias Tuning = PerkDuel.Tuning
    typealias View = PerkDuel.PublicView
    typealias DuelInput = PerkDuel.DuelInput
    typealias Perk = PerkDuel.Perk

    public let me: PlayerID
    public let skill: BotSkill
    private var rng: GameRNG
    private let dials: Dials

    // Wire
    private var seq = 0
    private var jumps = 0
    private var dodges = 0
    /// The aim vector sent (direction x power).
    private var aim = Vec2(1, 0)

    // Picks
    private var answered: [Perk] = []
    private var offerSeenAt: Double?
    private var pickDelay = 0.0

    // What it has seen
    private var mySeat: Int?
    private var perksBySeat: [[Perk]] = []
    private var patches: [PerkDuel.PatchView] = []
    /// Recent combat views, newest last (the bot reacts to an older one: its reaction time).
    private var seen: [View] = []
    private var statsPerks: [Perk]?
    private var stats = PerkDuel.Stats(perks: [])

    // Round memory
    private var round = -1
    private var route: [NavGraph.Step] = []
    private var edge: NavGraph.Edge?
    private var edgeStep = 0
    private var edgeBase = 0
    private var goal: Int?
    private var replanIn = 0
    private var approachTicks = 0
    private var wander = false
    private var targetSeat: Int?
    private var aimTimer = 0
    private var firing = false
    private var considered: Set<Int> = []
    private var lastPos: Vec2?
    private var stillTicks = 0
    private var blockedTicks = 0
    private var recovery: Bool?
    private var holdJump = 0
    private var dropTicks = 0

    public init(me: PlayerID, skill: BotSkill, seed: UInt64) {
        self.me = me
        self.skill = skill
        rng = GameRNG(seed: seed)
        dials = Dials(level: skill.level)
    }

    /// Warms the jump graphs off the main actor in the app, so the first round never waits for one.
    public mutating func prepare(local: inout PerkDuel.LocalState, wake: (@Sendable () -> Void)?) {
        guard wake != nil else { return }
        Task.detached(priority: .utility) {
            // The wider cuts after the two-player maps: a bot only plays them with three or more at the table.
            for wide in PerkDuel.Tuning.widerMapsForMore ? [false, true] : [false] {
                for id in MapID.allCases {
                    for mirror in [false, true] { _ = NavGraph.cached(id, mirror: mirror, wide: wide) }
                }
            }
        }
    }

    public mutating func act(_ context: BotContext<PerkDuel>) -> BotDecision<PerkDuel.Action> {
        let view = context.publicView
        guard view.phase != .finished else { return .wait }
        remember(view, players: context.players)
        seq += 1
        let input: DuelInput
        if view.phase == .combat, let seat = mySeat {
            input = fight(view, context.privateView, seat: seat)
        } else {
            input = waiting(view)
        }
        var actions: [PerkDuel.Action] = [.input(input, seq: seq)]
        if let perk = choosePick(context) { actions.append(.pick(perk)) }
        return BotDecision(actions: actions)
    }

    // MARK: Skill dials (spec 9.4), all linear in the level

    struct Dials {
        let level: Double
        /// Ticks late the bot sees rivals and peas.
        var reaction: Int { Int((9 - 8 * level).rounded()) }
        /// Radians of random error on each aim.
        var wobble: Double { 0.35 - 0.32 * level }
        var lead: Double { level }
        /// Chance to try the high arc and bank shots.
        var highArc: Double { level }
        /// Chance to flick anyway with no clear arc (per aim decision).
        var spray: Double { 0.6 * (1 - level) }
        var dodge: Double { 0.65 * level }
        var recover: Double { 0.3 + 0.7 * level }
        /// Weight of the edge and hazard terms when choosing where to stand.
        var awareness: Double { level }
        /// Cost multiplier on air jumps and hops (the strongest uses all ten scripts freely).
        var advancedMoveCost: Double { 1 + 4 * (1 - level) * (1 - level) }
        /// Half-width of the random noise added to each card's value.
        var pickNoise: Double { 4 - 3.7 * level }
    }

    // MARK: Memory

    private mutating func remember(_ view: View, players: [PlayerInfo]) {
        if view.phase != .combat {
            if let seat = view.seat(of: me) { mySeat = seat }
            for (k, f) in view.fighters.enumerated() where k < view.seatList.count {
                let seat = view.seatList[k]
                if perksBySeat.count <= seat { perksBySeat += Array(repeating: [], count: seat + 1 - perksBySeat.count) }
                perksBySeat[seat] = f.perks
            }
        }
        if mySeat == nil { mySeat = players.firstIndex { $0.id == me } }
        if let list = view.patches { patches = list }
        if view.round != round || view.phase != .combat {
            if view.round != round { patches = view.patches ?? [] }
            round = view.round
            resetRound()
        }
    }

    private mutating func resetRound() {
        seen = []
        route = []
        edge = nil
        goal = nil
        replanIn = 0
        approachTicks = 0
        wander = false
        targetSeat = nil
        aimTimer = 0
        firing = false
        considered = []
        lastPos = nil
        stillTicks = 0
        blockedTicks = 0
        recovery = nil
        holdJump = 0
        dropTicks = 0
    }

    private func perks(seat: Int) -> [Perk] { perksBySeat.indices.contains(seat) ? perksBySeat[seat] : [] }

    private mutating func refreshStats(seat: Int) {
        let mine = perks(seat: seat)
        if statsPerks != mine {
            statsPerks = mine
            stats = PerkDuel.Stats(perks: mine)
        }
    }

    // MARK: Outside combat

    /// The heartbeat between rounds: no movement, counters kept, the aim toward the nearest rival.
    private mutating func waiting(_ view: View) -> DuelInput {
        var input = DuelInput(jumps: jumps, dodges: dodges)
        if view.phase == .countdown, let seat = mySeat, let mine = view.fighter(seat: seat) {
            let rivals = zip(view.fighters, view.seatList).filter { $0.1 != seat && $0.0.alive }.map(\.0)
            if let near = rivals.min(by: { $0.position.distance(to: mine.position) < $1.position.distance(to: mine.position) }) {
                let d = (near.position - mine.position).normalized
                if d != .zero { aim = Vec2(d.x, min(d.y, 0) - 0.6).normalized }
            }
            input.ax = aim.x
            input.ay = aim.y
        }
        return input
    }

    /// A card from the offer after a short think: the best value with some noise (more noise when weaker).
    private mutating func choosePick(_ context: BotContext<PerkDuel>) -> Perk? {
        let view = context.publicView
        let offer = context.privateView.offer
        guard view.phase == .picking, !offer.isEmpty else {
            answered = []
            offerSeenAt = nil
            return nil
        }
        if offer == answered { return nil }
        if offerSeenAt == nil {
            offerSeenAt = context.now
            pickDelay = BotThinkTime.delay(1.2...3.5, using: &rng)
        }
        guard context.now - (offerSeenAt ?? context.now) >= pickDelay else { return nil }
        offerSeenAt = nil
        answered = offer
        let seat = mySeat ?? 0
        let owned = view.fighter(seat: seat)?.perks ?? perks(seat: seat)
        var ctx = PerkDuel.ValueContext()
        ctx.players = view.fighters.count
        ctx.winsToTake = view.winsToTake
        ctx.skill = skill.level
        var rivalPerks: [[Perk]] = []
        for (k, f) in view.fighters.enumerated() where k < view.seatList.count {
            if view.seatList[k] == seat {
                ctx.myWins = f.wins
            } else {
                ctx.bestRivalWins = max(ctx.bestRivalWins, f.wins)
                rivalPerks.append(f.perks)
            }
        }
        ctx.rivalPerks = rivalPerks
        var best: (Perk, Double)?
        for perk in offer.sorted() {
            let noise = Double.random(in: -1...1, using: &rng) * dials.pickNoise
            let v = PerkDuel.perkValue(perk, owned: owned, context: ctx) + noise
            if best == nil || v > best!.1 { best = (perk, v) }
        }
        return best?.0
    }

    // MARK: Combat

    private mutating func fight(_ view: View, _ mine: PerkDuel.PrivateView, seat: Int) -> DuelInput {
        var input = DuelInput(jumps: jumps, dodges: dodges)
        input.ax = aim.x
        input.ay = aim.y
        guard let meView = view.fighter(seat: seat), meView.alive else { return input }
        seen.append(view)
        if seen.count > 12 { seen.removeFirst(seen.count - 12) }
        let late = seen[max(0, seen.count - 1 - dials.reaction)]

        let body = mine.body ?? fallbackBody(meView)
        jumps = max(jumps, body.jumpsSeen)
        dodges = max(dodges, body.dodgesSeen)
        input.jumps = jumps
        input.dodges = dodges

        refreshStats(seat: seat)
        let graph = NavGraph.cached(view.map, mirror: view.mirror, wide: view.wide)
        let world = view.world(patches: patches)
        let target = chooseTarget(late, seat: seat, from: body.pos)
        let scene = PerkDuel.BotScene(view: view, me: meView, mySeat: seat, myBody: body, stats: stats,
                                      skill: skill.level, perksBySeat: perksBySeat, target: target, world: world,
                                      nav: graph)

        if graph.nodes.isEmpty {
            // No graph (an unknown map): keep moving toward the target and hop now and then.
            let dx = (target?.x ?? view.mapBuild.size.x / 2) - body.pos.x
            input.mx = min(max(dx / 60, -1), 1)
        } else {
            steer(&input, body: body, graph: graph, world: world, view: view, target: target, seat: seat,
                  meView: meView, scene: scene)
        }
        dodge(&input, body: body, late: late, seat: seat, view: view)
        shoot(&input, body: body, world: world, graph: graph, target: target, meView: meView)
        // Aiming in the air slows the fall (the air-aim hover), which the jump graph's scripts were not made with:
        // hold fire while one plays in the air, so the jump lands where the graph says.
        if edge != nil, !body.grounded { input.fire = false }

        if body.rollCharges > 0, !body.isRolling, body.grounded || !body.airRollUsed,
           PerkDuel.perkPackages.contains(where: { $0.botWantsRoll(scene) }) {
            press(roll: &input)
        }
        for p in PerkDuel.perkPackages { p.botOverrideInput(scene, &input) }
        jumps = max(jumps, input.jumps)
        dodges = max(dodges, input.dodges)
        return input
    }

    private func fallbackBody(_ f: PerkDuel.FighterView) -> DuelBody {
        var b = DuelBody(feet: f.feet)
        b.vel = f.velocity
        b.grounded = f.isGrounded
        b.facing = f.facing
        b.airJumpsLeft = 0
        b.rollCharges = f.dodgeWait == nil ? 1 : 0
        return b
    }

    private mutating func press(jump input: inout DuelInput, hold: Int = 8) {
        jumps += 1
        input.jumps = jumps
        input.jumpHeld = true
        holdJump = hold
    }

    private mutating func press(roll input: inout DuelInput) {
        dodges += 1
        input.dodges = dodges
    }

    /// The nearest living rival, as seen `reaction` ticks ago; the current target is kept unless another is
    /// clearly nearer.
    private mutating func chooseTarget(_ view: View, seat: Int, from p: Vec2) -> PerkDuel.FighterView? {
        var best: (seat: Int, fighter: PerkDuel.FighterView, d: Double)?
        var current: (fighter: PerkDuel.FighterView, d: Double)?
        for (k, f) in view.fighters.enumerated() where k < view.seatList.count {
            let s = view.seatList[k]
            guard s != seat, f.alive else { continue }
            let d = f.position.distance(to: p)
            if s == targetSeat { current = (f, d) }
            if best == nil || d < best!.d { best = (s, f, d) }
        }
        guard let best else {
            targetSeat = nil
            return nil
        }
        if let current, current.d <= best.d / 0.7 { return current.fighter }
        targetSeat = best.seat
        return best.fighter
    }

    // MARK: Moving

    private mutating func steer(_ input: inout DuelInput, body: DuelBody, graph: NavGraph, world: World, view: View,
                                target: PerkDuel.FighterView?, seat: Int, meView: PerkDuel.FighterView,
                                scene: PerkDuel.BotScene) {
        let feet = body.feet()
        replanIn -= 1
        if holdJump > 0 {
            holdJump -= 1
            input.jumpHeld = true
        }
        if world.isHot(body.support, at: body.pos.x), replanIn > 2, dials.awareness > 0.3 { replanIn = 0 }

        // Knocked while playing an edge: drop it.
        if edge != nil, body.stun > 1e-6 {
            edge = nil
            route = []
            replanIn = 0
        }
        // Playing an edge's script.
        if let e = edge {
            if edgeStep < e.script.count {
                play(e.script[edgeStep], into: &input)
                edgeStep += 1
                watchProgress(&input, body: body)
                return
            }
            edge = nil
            if feet.distance(to: graph.nodes[e.to]) >= 20 {
                route = []
                replanIn = 0
            }
        }

        if !body.grounded {
            airborne(&input, body: body, graph: graph)
            return
        }
        recovery = nil

        if dropTicks > 0 {
            dropTicks -= 1
            input.my = 1
            input.mx = 0
            return
        }

        let here = graph.standing(at: feet) ?? 0
        if replanIn <= 0 || route.isEmpty {
            plan(graph: graph, here: here, world: world, view: view, target: target, meView: meView, scene: scene)
        }

        // Stick down to drop onto a target well below (spec 9.3).
        if let target, target.feet.y - feet.y > 80, abs(target.x - feet.x) < 120, onDroppablePlank(body, world),
           Double.random(in: 0..<1, using: &rng) < 0.1 + 0.4 * dials.awareness {
            dropTicks = 5
            route = []
            replanIn = 10
            input.my = 1
            return
        }

        guard let step = route.first else {
            // Nowhere to go: drift toward the target so the figure never stands still.
            let dx = (target?.x ?? feet.x) - feet.x
            input.mx = abs(dx) > 30 ? (dx > 0 ? 0.6 : -0.6) : 0
            watchProgress(&input, body: body)
            return
        }
        let start = graph.nodes[step.from]
        let dx = start.x - feet.x
        if abs(dx) <= 8, abs(start.y - feet.y) < 12 {
            approachTicks = 0
            route.removeFirst()
            edge = step.edge
            edgeBase = jumps
            edgeStep = 0
            play(step.edge.script[0], into: &input)
            edgeStep = 1
        } else {
            input.mx = dx > 0 ? max(0.35, min(1, dx / 24)) : min(-0.35, max(-1, dx / 24))
            approachTicks += 1
            if approachTicks > 24 {
                approachTicks = 0
                route = []
                replanIn = 0
                if abs(start.y - feet.y) >= 12 { press(jump: &input) }
            }
        }
        watchProgress(&input, body: body)
    }

    private mutating func play(_ s: DuelInput, into input: inout DuelInput) {
        input.mx = s.mx
        input.my = s.my
        input.jumpHeld = s.jumpHeld || holdJump > 0
        if s.jumps > 0 {
            input.jumps = max(input.jumps, edgeBase + s.jumps)
            jumps = max(jumps, input.jumps)
        }
    }

    /// Never stand still, never stay stuck: jump something blocking the way, and wander off after a still spell.
    private mutating func watchProgress(_ input: inout DuelInput, body: DuelBody) {
        if body.grounded, abs(input.mx) > 0.5, abs(body.vel.x) < 15, !body.isRolling {
            blockedTicks += 1
            if blockedTicks >= 6 {
                blockedTicks = 0
                press(jump: &input)
            }
        } else {
            blockedTicks = 0
        }
        if let last = lastPos, last.distance(to: body.pos) < 0.6 {
            stillTicks += 1
        } else {
            stillTicks = 0
        }
        lastPos = body.pos
        if stillTicks >= 12 {
            stillTicks = 0
            wander = true
            edge = nil
            route = []
            replanIn = 0
            if Double.random(in: 0..<1, using: &rng) < 0.5 { press(jump: &input) }
            input.mx = Double.random(in: 0..<1, using: &rng) < 0.5 ? -1 : 1
        }
    }

    private func onDroppablePlank(_ body: DuelBody, _ world: World) -> Bool {
        switch body.support {
        case let .plank(i)?: return world.map.planks.indices.contains(i) && world.map.planks[i].canDrop
        case let .dynamic(i)?:
            return world.map.dynamic.indices.contains(i) && world.map.dynamic[i].role == .crumblyPlank && world.map.dynamic[i].canDrop
        default: return false
        }
    }

    /// In the air and not playing a script: steer for a place to land; knocked off with nothing below, use the
    /// air jump (and then an air roll) to get back (spec 9.3).
    private mutating func airborne(_ input: inout DuelInput, body: DuelBody, graph: NavGraph) {
        let feet = body.feet()
        let below = graph.nodes.contains { abs($0.x - feet.x) < 26 && $0.y >= feet.y - 2 }
        var best: (Int, Double)?
        for (k, n) in graph.nodes.enumerated() where n.y > feet.y - 100 {
            let score = abs(n.x - feet.x) + 0.5 * max(0, feet.y - n.y) + (n.y > feet.y + 150 ? 60 : 0)
            if best == nil || score < best!.1 { best = (k, score) }
        }
        let dx = best.map { graph.nodes[$0.0].x - feet.x } ?? 0
        input.mx = min(max(dx / 30, -1), 1)
        guard !below else { return }
        if recovery == nil { recovery = Double.random(in: 0..<1, using: &rng) < dials.recover }
        guard recovery == true else { return }
        if body.airJumpsLeft > 0, body.vel.y > 0 {
            // Falling with nothing below: spend the air jump while drifting toward the nearest place to land.
            press(jump: &input, hold: 10)
        } else if body.airJumpsLeft == 0, !body.airRollUsed, body.rollCharges > 0, body.vel.y > 0, abs(dx) > 30 {
            input.mx = dx > 0 ? 1 : -1
            input.my = -1
            press(roll: &input)
        }
    }

    // MARK: Planning (spec 9.1, 9.3)

    private mutating func plan(graph: NavGraph, here: Int, world: World, view: View, target: PerkDuel.FighterView?,
                               meView: PerkDuel.FighterView, scene: PerkDuel.BotScene) {
        replanIn = 10
        let costMul = dials.advancedMoveCost
        let tree = graph.search(from: here) { e in e.duration * (e.move.isPlain ? 1 : costMul) }
        let reached = graph.nodes.indices.filter { tree.cost[$0].isFinite }.sorted { tree.cost[$0] < tree.cost[$1] }
        let candidates = Array(reached.prefix(16))
        guard !candidates.isEmpty else {
            route = []
            return
        }
        var chosen: Int
        if wander {
            wander = false
            let others = candidates.filter { $0 != here }
            chosen = others.isEmpty ? here : others[Int.random(in: 0..<min(others.count, 6), using: &rng)]
        } else {
            let needFood = Double(meView.hp) < 0.6 * Double(meView.maxHP) || meView.ammo == 0
            let kettle = view.kettleBoiling
            var arcChecks = 0
            var best: (Int, Double)?
            for n in candidates {
                let node = graph.nodes[n]
                var s = 0.0
                if let target {
                    var clear = false
                    if arcChecks < 8 {
                        arcChecks += 1
                        clear = clearArc(from: node - Vec2(0, Tuning.bodyHalf.y), to: target.position, world: world,
                                         seat: targetSeat ?? -1)
                        if clear { s += 3 }
                    }
                    s += min(2, max(0, (target.feet.y - node.y) / 60))
                    // Out of easy range costs; a strong bot also keeps to the range where its lead is good.
                    let d = node.distance(to: target.feet)
                    s -= max(0, d - 340) / 120
                    s -= dials.level * max(0, abs(d - 200) - 60) / 150
                    if graph.dropDistance[n] < 50 {
                        var w = 2 * dials.awareness * (clear ? 1 : 0.5)
                        if kettle { w *= 2 }
                        s -= w
                    }
                }
                if badPatch(at: node, surface: graph.surfaces[n], seat: scene.mySeat) { s -= 2 * dials.awareness }
                if hazardSoon(at: node, surface: graph.surfaces[n], world: world, roundSteps: view.roundSteps) {
                    s -= 4 * dials.awareness
                }
                if needFood, view.crumbs.contains(where: { $0.distance(to: node) < 60 }) { s += 2 }
                for p in PerkDuel.perkPackages { s += p.botGoalTerm(scene, node: node) }
                s -= tree.cost[n]
                if n == here { s -= 1 }
                if n == goal { s += 0.5 }
                s += Double.random(in: -0.3...0.3, using: &rng)
                if best == nil || s > best!.1 { best = (n, s) }
            }
            chosen = best?.0 ?? here
        }
        goal = chosen
        route = graph.steps(tree, to: chosen) ?? []
    }

    private func badPatch(at node: Vec2, surface: SurfaceRef?, seat: Int) -> Bool {
        guard let surface else { return false }
        return patches.contains { p in
            p.owner != seat && p.surface == surface && !p.traits.isDisjoint(with: [.hot, .sticky, .butter])
                && abs(p.patch.x - node.x) < Tuning.patchHalfWidth + 10
        }
    }

    /// A hot ring under the node or a steam column over it, now or within 2 s.
    private func hazardSoon(at node: Vec2, surface: SurfaceRef?, world: World, roundSteps: Int) -> Bool {
        let centre = node - Vec2(0, Tuning.bodyHalf.y)
        for h in world.map.hazards {
            let inside: Bool
            if h.kind == .steamVent {
                inside = h.contains(centre) || h.contains(node - Vec2(0, 2))
            } else {
                inside = node.x >= h.x0 - 10 && node.x <= h.x1 + 10 && (surface.map { h.surfaces.contains($0) } ?? false)
            }
            guard inside else { continue }
            for k in stride(from: 0, through: 60, by: 10) where h.state(roundSteps: roundSteps + k) != .off { return true }
        }
        return false
    }

    // MARK: Shooting (spec 9.2)

    private var shotSpeed: Double { min(Tuning.shotSpeed * stats.shotSpeedMul, Tuning.maxShotSpeed) }
    private var shotGravity: Double { Tuning.shotGravity * stats.shotGravityMul }

    /// A pea flicked from a body centred at `pos` reaches `to` without hitting terrain first (low arc, then the
    /// high arc for a strong bot).
    private mutating func clearArc(from pos: Vec2, to: Vec2, world: World, seat: Int) -> Bool {
        guard let arcs = PerkDuelBot.arcs(pos: pos, to: to, speed: shotSpeed, gravity: shotGravity) else { return false }
        if reaches(pos: pos, angle: arcs.low, power: 1, to: to, world: world, bounces: 0) { return true }
        return dials.level > 0.5 && reaches(pos: pos, angle: arcs.high, power: 1, to: to, world: world, bounces: 0)
    }

    /// Launch angles (low, high) from a body centred at `pos` through `to`. The pea leaves from the muzzle,
    /// which moves with the aim, so each angle is solved once more from the muzzle it gives.
    static func arcs(pos: Vec2, to: Vec2, speed: Double, gravity: Double) -> (low: Double, high: Double)? {
        guard let first = Ballistics.solve(from: pos + Tuning.muzzleOffset, to: to, speed: speed, gravity: gravity) else {
            return nil
        }
        func refined(_ angle: Double, high: Bool) -> Double {
            let muzzle = Ballistics.muzzle(pos: pos, aim: Vec2(angle: angle))
            guard let again = Ballistics.solve(from: muzzle, to: to, speed: speed, gravity: gravity) else { return angle }
            return high ? again.high : again.low
        }
        return (refined(first.low, high: false), refined(first.high, high: true))
    }

    private func reaches(pos: Vec2, angle: Double, power: Double, to: Vec2, world: World, bounces: Int) -> Bool {
        let dir = Vec2(angle: angle)
        let trace = Ballistics.trace(from: Ballistics.muzzle(pos: pos, aim: dir), velocity: dir * (shotSpeed * power),
                                     gravity: shotGravity, radius: stats.shotRadius, world: world, bounces: bounces,
                                     restitution: stats.restitution, maxTime: 1.8,
                                     targets: [(seat: 0, center: to, radius: Tuning.hurtRadius + 2)])
        return trace.hitsSeat == 0
    }

    private mutating func shoot(_ input: inout DuelInput, body: DuelBody, world: World, graph: NavGraph,
                                target: PerkDuel.FighterView?, meView: PerkDuel.FighterView) {
        aimTimer -= 1
        if aimTimer <= 0 {
            aimTimer = 3
            firing = false
            if let target, !(target.isUntouchable && dials.level > 0.5), let choice = aimAt(target, body: body, world: world, graph: graph) {
                let wobble = Double.random(in: -1...1, using: &rng) * dials.wobble
                aim = Vec2(angle: choice.angle + wobble) * choice.power
                firing = choice.clear || Double.random(in: 0..<1, using: &rng) < dials.spray
            }
        }
        input.ax = aim.x
        input.ay = aim.y
        input.fire = firing && meView.ammo > 0
    }

    /// The arc to flick: led by the target's velocity, checked against the room. Candidates in order (spec 9.2):
    /// low arc at full power, high arc at full power, low arc at 0.75 power, then a bank off the floor under the
    /// target when the build bounces. `clear` is false for the fallback (the low arc or straight at them).
    private mutating func aimAt(_ target: PerkDuel.FighterView, body: DuelBody, world: World,
                                graph: NavGraph) -> (angle: Double, power: Double, clear: Bool)? {
        let from = body.pos + Tuning.muzzleOffset
        var at = target.position
        var vel = target.velocity
        if target.isGrounded { vel.y = 0 }
        let speed = shotSpeed, gravity = shotGravity
        if dials.lead > 0, let first = Ballistics.solve(from: from, to: at, speed: speed, gravity: gravity) {
            let c = abs(cos(first.low))
            let flight = c > 0.05 ? abs(at.x - from.x) / (speed * c) : 0.3
            // Lead by the flight time plus the age of what the bot saw (and the step before the pea leaves).
            let t = (min(flight, 1.2) + Double(dials.reaction + 1) * Tuning.dt) * dials.lead
            at.x += vel.x * t
            if !target.isGrounded {
                // In the air the target falls; it stops on whatever is under it.
                at.y += vel.y * t + 0.5 * Tuning.gravity * t * t
                let ground = graph.nodes.filter { abs($0.x - at.x) < 30 && $0.y >= target.feet.y - 2 }.map(\.y).min()
                at.y = min(at.y, (ground ?? .infinity) - Tuning.bodyHalf.y)
            }
        }
        let useHigh = Double.random(in: 0..<1, using: &rng) < dials.highArc
        let full = PerkDuelBot.arcs(pos: body.pos, to: at, speed: speed, gravity: gravity)
        var tries: [(Double, Double)] = []
        if let full {
            tries.append((full.low, 1))
            if useHigh { tries.append((full.high, 1)) }
        }
        if let soft = PerkDuelBot.arcs(pos: body.pos, to: at, speed: speed * 0.75, gravity: gravity) { tries.append((soft.low, 0.75)) }
        for (angle, power) in tries.prefix(3) where reaches(pos: body.pos, angle: angle, power: power, to: at, world: world, bounces: 0) {
            return (angle, power, true)
        }
        if useHigh, stats.bounces > 0 {
            // A bank off the floor just short of the target.
            let side: Double = at.x >= from.x ? 1 : -1
            let floor = Vec2(at.x - side * 34, target.feet.y)
            if let bank = PerkDuelBot.arcs(pos: body.pos, to: floor, speed: speed, gravity: gravity),
               reaches(pos: body.pos, angle: bank.low, power: 1, to: at, world: world, bounces: 1) {
                return (bank.low, 1, true)
            }
        }
        if let full { return (full.low, 1, false) }
        let d = at - from
        return d == .zero ? nil : (Vec2(d.x, d.y - abs(d.x) * 0.6).angle, 1, false)
    }

    // MARK: Dodging (spec 9.3)

    /// Rolls or jumps (50/50) when a rival pea's path passes close in the next 0.25 s. Each pea is judged once.
    private mutating func dodge(_ input: inout DuelInput, body: DuelBody, late: View, seat: Int, view: View) {
        if considered.count > 96 { considered = Set(view.shots.map(\.id)) }
        guard dials.dodge > 0 else { return }
        let behind = Double(dials.reaction) * Tuning.dt
        for s in late.shots where s.owner != seat && !s.stuck && !considered.contains(s.id) {
            var p = s.position, v = s.velocity
            var close = false
            let parts = 10
            let h = (behind + 0.25) / Double(parts)
            for k in 1...parts {
                Ballistics.step(&p, &v, gravity: Tuning.shotGravity, dt: h)
                let t = Double(k) * h - behind
                guard t >= 0 else { continue }
                if p.distance(to: body.pos + body.vel * t) < 14 + s.radius {
                    close = true
                    break
                }
            }
            guard close else { continue }
            considered.insert(s.id)
            guard Double.random(in: 0..<1, using: &rng) < dials.dodge else { continue }
            let canRoll = body.rollCharges > 0 && !body.isRolling && (body.grounded || !body.airRollUsed)
            let canJump = body.grounded || body.airJumpsLeft > 0
            if canRoll && (Double.random(in: 0..<1, using: &rng) < 0.5 || !canJump) {
                let centre = view.mapBuild.size.x / 2
                input.mx = body.pos.x < centre ? 1 : -1
                input.my = 0
                press(roll: &input)
            } else if canJump {
                press(jump: &input)
            } else {
                continue
            }
            edge = nil
            route = []
            replanIn = 0
            return
        }
    }
}

extension PerkDuel: BotPlayable {
    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64) -> PerkDuelBot {
        PerkDuelBot(me: me, skill: skill, seed: seed)
    }

    public static var botSupport: BotSupport { BotSupport(opponents: 1...3, defaultOpponents: 1) }
}
