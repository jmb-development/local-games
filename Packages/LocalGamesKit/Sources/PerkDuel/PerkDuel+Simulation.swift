import Foundation
import GameCore
import RealtimeKit

// MARK: - Fixed-step simulation

extension PerkDuel {
    static let dt = Tuning.dt

    /// Sets the table for the next round: the next table (the first one is a seeded roll; then breakfast,
    /// picnic and party take turns) in one of its arrangements, everyone healed at a start spot, bowls full.
    static func startRound(_ state: inout State) {
        let previousTheme = Arena.theme(layout: state.layout).rawValue
        state.round += 1
        let firstTheme = state.round == 1 ? state.rng.int(in: 0...(TableTheme.allCases.count - 1)) : previousTheme + 1
        let arrangement = state.rng.int(in: 0...(Arena.arrangements - 1))
        state.layout = Arena.layout(round: 1, firstTheme: firstTheme, arrangement: arrangement)
        state.mirror = state.rng.int(in: 0...1) == 1
        state.shots = []
        state.spawned = []
        state.slicks = []
        state.pops = []
        state.objects = []
        state.roundSteps = 0
        state.lastRoundWinner = nil
        var present = state.fighters.indices.filter { state.fighters[$0].isPresent }
        if state.round % 2 == 0 { present.reverse() }   // swap corners every round
        let arena = state.arena
        for (k, i) in present.enumerated() {
            state.fighters[i].borrowed = nil   // Copycat Cook borrows again in `onRoundStart`
            let stats = state.fighters[i].stats
            var f = state.fighters[i]
            f.pos = arena.spawns[k % arena.spawns.count]
            arena.resolve(&f.pos, radius: stats.radius, obstacles: state.obstacles)
            f.vel = .zero
            f.aim = (arena.center - f.pos).angle
            f.hp = stats.maxHP
            f.ammo = stats.magazine
            f.reload = 0
            f.cooldown = 0
            f.sinceShot = 0
            f.dodgeTime = 0
            f.dodgeCooldown = 0
            f.rollCharges = stats.rollCharges
            f.rollPeas = []
            f.untouchable = 0
            f.status = StatusBlock()
            f.shield = stats.shields
            f.slowTime = 0
            f.sinceHurt = 99
            f.lastHitBy = nil
            f.lastHitAt = 0
            f.alive = true
            f.offer = []
            f.picksLeft = 0
            f.redeeming = false
            f.lastPick = nil
            f.slickClock = 0
            state.fighters[i] = f
        }
        for p in perkPackages { p.onRoundStart(&state) }
        state.phase = .countdown
        state.phaseSteps = Tuning.countdownSteps
    }

    /// One 1/30 s step.
    static func step(_ state: inout State, effects: inout [GameEffect]) {
        for i in state.fighters.indices {
            state.fighters[i].inputAge += 1
            if state.fighters[i].inputAge > Tuning.inputTimeoutSteps {
                // Hands off: stop and hold fire, but keep the aim and the dodge counter.
                let d = state.fighters[i].input.dodges
                let aim = state.fighters[i].input.aim
                state.fighters[i].input = DuelInput(aim: aim, dodges: d)
            }
        }
        for i in state.pops.indices { state.pops[i].steps -= 1 }
        state.pops.removeAll { $0.steps <= 0 }

        switch state.phase {
        case .countdown:
            for i in state.fighters.indices where state.fighters[i].alive {
                let aim = state.fighters[i].input.aim
                if aim.lengthSquared > 1e-6 { state.fighters[i].aim = aim.angle }
                // Presses during the countdown don't bank a roll for later.
                state.fighters[i].dodgesSeen = state.fighters[i].input.dodges
            }
            state.phaseSteps -= 1
            if state.phaseSteps <= 0 {
                state.phase = .combat
                state.phaseSteps = 0
                effects.append(.haptic(.medium, players: []))
            }
        case .combat:
            state.roundSteps += 1
            combatStep(&state, effects: &effects)
            checkRoundEnd(&state, effects: &effects)
        case .roundOver:
            state.phaseSteps -= 1
            if state.phaseSteps <= 0 { afterRound(&state, effects: &effects) }
        case .picking:
            state.phaseSteps -= 1
            if state.phaseSteps <= 0 {
                autoPick(&state, effects: &effects)
                startRound(&state)
            }
        case .matchOver:
            state.phaseSteps -= 1
            if state.phaseSteps <= 0 { state.phase = .finished }
        case .finished:
            break
        }
    }

    // MARK: Round flow

    /// Ends the round once at most one fighter is standing (or time runs out). A toasting fighter (Back for
    /// Seconds) is still `alive`, so it counts as standing.
    static func checkRoundEnd(_ state: inout State, effects: inout [GameEffect]) {
        guard state.phase == .combat else { return }
        let standing = state.fighters.filter { $0.isPresent && $0.alive }
        var winner: PlayerID?
        if standing.count <= 1 {
            winner = standing.first?.id
        } else if state.roundTime >= Tuning.roundCap {
            let best = standing.map(\.hp).max() ?? 0
            let top = standing.filter { $0.hp == best }
            winner = top.count == 1 ? top[0].id : nil
        } else {
            return
        }
        state.lastRoundWinner = winner
        state.shots = []
        state.spawned = []
        if let winner, let i = state.index(of: winner) {
            state.fighters[i].wins += 1
            effects.append(.announce("\(name(winner, in: state)) wins round \(state.round)!"))
            effects.append(.haptic(.success, players: [winner]))
        } else {
            effects.append(.announce("Round \(state.round) is a tie"))
        }
        state.phase = .roundOver
        state.phaseSteps = Tuning.roundOverSteps
    }

    /// After the round banner: the match ends, or the losers pick perks.
    static func afterRound(_ state: inout State, effects: inout [GameEffect]) {
        if let champ = state.fighters.first(where: { $0.isPresent && $0.wins >= state.winsToTake }) {
            state.matchWinner = champ.id
            state.phase = .matchOver
            state.phaseSteps = Tuning.matchOverSteps
            effects.append(.haptic(.success, players: [champ.id]))
            return
        }
        if makeOffers(&state) {
            state.phase = .picking
            state.phaseSteps = Tuning.pickSteps
        } else {
            startRound(&state)
        }
    }

    // MARK: Combat

    static func combatStep(_ state: inout State, effects: inout [GameEffect]) {
        let statsList = state.fighters.map(\.stats)

        // Timers, statuses, rolls, movement, firing.
        for i in state.fighters.indices where state.fighters[i].alive && state.fighters[i].isPresent {
            fighterStep(&state, i, statsList[i], effects: &effects)
        }
        flushSpawned(&state)
        let blockers = state.blockers

        // Fighters push each other apart.
        for a in state.fighters.indices where state.fighters[a].alive && state.fighters[a].isPresent {
            for b in state.fighters.indices where b > a && state.fighters[b].alive && state.fighters[b].isPresent {
                var pa = state.fighters[a].pos, pb = state.fighters[b].pos
                if Collision.resolveCircles(&pa, radiusA: statsList[a].radius, &pb, radiusB: statsList[b].radius) != nil {
                    state.arena.resolve(&pa, radius: statsList[a].radius, obstacles: blockers)
                    state.arena.resolve(&pb, radius: statsList[b].radius, obstacles: blockers)
                    state.fighters[a].pos = pa
                    state.fighters[b].pos = pb
                }
            }
        }

        moveShots(&state, stats: statsList, obstacles: blockers)
        tickObjects(&state)
        for p in perkPackages { p.onTick(&state, statsList, &effects) }
        flushSpawned(&state)

        // Safe zone and wilting.
        let t = state.roundTime
        let arena = state.arena
        let zone = arena.zoneRadius(atRoundTime: t)
        for i in state.fighters.indices where state.fighters[i].alive && state.fighters[i].isPresent {
            var dps = 0.0
            if state.fighters[i].pos.distance(to: arena.center) > zone {
                dps += perkPackages.reduce(Tuning.zoneDPS) { $0 * $1.zoneFactor(state, i) }
            }
            if t >= Tuning.zoneEnd { dps += Tuning.spoilDPS + Tuning.spoilRamp * (t - Tuning.zoneEnd) }
            if dps > 0 {
                state.fighters[i].hp -= dps * dt
                state.fighters[i].sinceHurt = 0
            }
        }

        // Knockouts, credited to whoever hurt the fighter last (if recently).
        for i in state.fighters.indices where state.fighters[i].alive && state.fighters[i].hp <= 0 {
            var kept = false
            for p in perkPackages where p.preventKnockout(&state, i, &effects) {
                kept = true
                break
            }
            if kept && state.fighters[i].hp > 0 { continue }
            state.fighters[i].alive = false
            state.fighters[i].hp = 0
            addPop(&state, at: state.fighters[i].pos, .knockout)
            effects.append(.haptic(.heavy, players: [state.fighters[i].id]))
            let victim = state.fighters[i]
            var credited: Int?
            if let seat = victim.lastHitBy, seat != victim.seat,
               state.roundSteps - victim.lastHitAt <= Tuning.knockCreditSteps,
               let k = state.fighters.firstIndex(where: { $0.seat == seat }) {
                state.fighters[k].knockouts += 1
                credited = k
                effects.append(.announce("\(name(state.fighters[k].id, in: state)) splatted \(name(victim.id, in: state))!"))
            } else {
                effects.append(.announce("\(name(victim.id, in: state)) wilted!"))
            }
            for p in perkPackages { p.onKnockout(&state, i, credited: credited, &effects) }
        }
        flushSpawned(&state)

        for i in state.slicks.indices { state.slicks[i].life -= dt }
        state.slicks.removeAll { $0.life <= 0 }
        if state.slicks.count > Tuning.maxSlicks { state.slicks.removeFirst(state.slicks.count - Tuning.maxSlicks) }
    }

    /// One living fighter's step: timers and statuses, package tick, roll, movement, aim and flick.
    static func fighterStep(_ state: inout State, _ i: Int, _ stats: Stats, effects: inout [GameEffect]) {
        var f = state.fighters[i]
        f.cooldown = max(0, f.cooldown - dt)
        f.slowTime = max(0, f.slowTime - dt)
        f.untouchable = max(0, f.untouchable - dt)
        f.sinceHurt += dt
        f.sinceShot += dt
        // Roll charges recharge one at a time.
        if f.rollCharges < stats.rollCharges {
            f.dodgeCooldown = max(0, f.dodgeCooldown - dt)
            if f.dodgeCooldown <= 0 {
                f.rollCharges += 1
                if f.rollCharges < stats.rollCharges { f.dodgeCooldown = stats.dodgeCooldown }
            }
        } else {
            f.dodgeCooldown = 0
        }
        if f.reload > 0 {
            f.reload -= dt
            if f.reload <= 0 {
                f.reload = 0
                f.ammo = stats.magazine
            }
        } else if stats.idleReload && f.ammo < stats.magazine && !f.input.fire && f.sinceShot >= Tuning.idleReloadDelay {
            f.reload = stats.reloadTime
        }
        // Burn ticks (credited to the burner), then the other timers.
        let burning = f.status.burning
        let burnDamage = burning ? f.status.burnDPS * min(dt, f.status.burnTime) : 0
        let burnOwner = f.status.burnOwner
        f.status.tick(dt)
        if stats.regen > 0 && f.sinceHurt >= Tuning.regenDelay && !burning {
            f.hp = min(stats.maxHP, f.hp + stats.regen * stats.healingMul * dt)
        }
        state.fighters[i] = f
        if burnDamage > 0 {
            hurt(&state, i, Hit(source: .burn, shooter: burnOwner, amount: burnDamage))
        }
        for p in perkPackages { p.onFighterTick(&state, i, stats, &effects) }
        f = state.fighters[i]
        guard f.alive else { return }

        // Dodge roll.
        var rollStarted = false
        if f.input.dodges != f.dodgesSeen {
            f.dodgesSeen = f.input.dodges
            if stats.canRoll && f.rollCharges > 0 && f.dodgeTime <= 0 {
                if f.rollCharges >= stats.rollCharges { f.dodgeCooldown = stats.dodgeCooldown }
                f.rollCharges -= 1
                let move = f.input.move
                f.dodgeDir = move.lengthSquared > 0.01 ? move.normalized : Vec2(angle: f.aim)
                f.dodgeTime = stats.dodgeTime + Double(stats.butter) * Tuning.butterDodgeBonus
                f.slickClock = Tuning.slickEverySteps
                f.rollPeas = []
                f.status.burnTime = 0
                f.status.burnDPS = 0
                f.status.burnOwner = nil
                f.status.freezeTime = 0
                rollStarted = true
            }
        }
        if rollStarted {
            state.fighters[i] = f
            for p in perkPackages { p.onRollStart(&state, i, stats) }
            f = state.fighters[i]
        }

        // Movement.
        var rollEnded = false
        let blockers = state.blockers
        if f.dodgeTime > 0 {
            f.vel = f.dodgeDir * (stats.speed * Tuning.dodgeSpeedFactor)
            f.dodgeTime = max(0, f.dodgeTime - dt)
            if stats.butter > 0 {
                f.slickClock += 1
                if f.slickClock >= Tuning.slickEverySteps {
                    f.slickClock = 0
                    state.slicks.append(Slick(pos: f.pos, owner: f.seat,
                                              life: Tuning.slickLife + Double(stats.butter - 1)))
                }
            }
            if f.dodgeTime == 0 {
                f.vel = f.vel * 0.3
                rollEnded = true
            }
        } else {
            let onSlick = !stats.statusImmune && state.slicks.contains {
                $0.owner != f.seat && $0.pos.distanceSquared(to: f.pos) <= pow(Tuning.slickRadius + stats.radius * 0.5, 2)
            }
            var move = MoveTuning(speed: stats.speed * (f.slowTime > 0 ? Tuning.slowFactor : 1),
                                  accel: onSlick ? min(Tuning.slickAccel, stats.accel) : stats.accel,
                                  canMove: !f.status.frozen)
            state.fighters[i] = f
            for p in perkPackages { p.adjustMove(state, i, stats, &move) }
            if move.canMove {
                let desired = f.input.move.clamped(length: 1) * move.speed
                f.vel += (desired - f.vel) * min(1, move.accel * dt)
            } else {
                f.vel = .zero
            }
        }
        f.pos += f.vel * dt
        if let contact = state.arena.contact(center: f.pos, radius: stats.radius, obstacles: blockers), contact.depth > 0 {
            f.vel = Collision.bounce(velocity: f.vel, normal: contact.normal, restitution: 0)
        }
        state.arena.resolve(&f.pos, radius: stats.radius, obstacles: blockers)

        // Aim and flick.
        let aim = f.input.aim
        if aim.lengthSquared > 1e-6 { f.aim = aim.angle }
        state.fighters[i] = f
        if f.input.fire && f.cooldown <= 0 && f.ammo > 0 && f.dodgeTime <= 0 && !f.status.frozen
            && peaCount(state, owner: f.seat) < Tuning.maxShotsPerOwner
            && perkPackages.allSatisfy({ $0.canFire(state, i) }) {
            flick(&state, i, stats)
        }
        if rollEnded {
            for p in perkPackages { p.onRollEnd(&state, i, stats) }
        }
    }

    /// One flick from fighter `i`: the main pea through the `onFire` hooks, then ammo and cooldown.
    static func flick(_ state: inout State, _ i: Int, _ stats: Stats) {
        state.fighters[i].reload = 0   // flicking cancels a top-up reload of a part-full bowl
        var shot = makeShot(state, i, stats: stats, angle: state.fighters[i].aim)
        shot.volley = state.nextVolley
        state.nextVolley = state.nextVolley % 1_000_000 + 1
        if state.fighters[i].status.soggy {
            shot.kind = ShotKind.soggy.rawValue
            shot.damage *= 0.5
            shot.vel *= 0.8
            state.fighters[i].status.soggyCount -= 1
        }
        var ctx = FireContext()
        for p in perkPackages { p.onFire(&state, i, stats, &shot, &ctx) }
        if !ctx.dud, let id = spawnShot(&state, shot) { shot.id = id }
        var f = state.fighters[i]
        f.cooldown = stats.fireInterval * ctx.cooldownMul
        f.sinceShot = 0
        f.ammo = max(0, f.ammo - ctx.ammoCost)
        if f.ammo <= 0 { f.reload = stats.reloadTime }
        state.fighters[i] = f
        for p in perkPackages { p.afterFire(&state, i, stats, shot) }
        flushSpawned(&state)
    }

    static func addPop(_ state: inout State, at pos: Vec2, _ kind: PopKind, data: Int? = nil) {
        state.pops.append(Pop(pos: pos, kind: kind, steps: Tuning.popSteps, data: data))
        if state.pops.count > Tuning.maxPops { state.pops.removeFirst(state.pops.count - Tuning.maxPops) }
    }

    /// Moves every pea. Peas are processed in place (index order); hooks may mark other peas `dead` and spawn
    /// new ones with `spawnShot` (they fly from the next step).
    static func moveShots(_ state: inout State, stats: [Stats], obstacles: [Obstacle]) {
        var k = 0
        let count = state.shots.count
        while k < count {
            defer { k += 1 }
            guard !state.shots[k].dead else { continue }
            var shot = state.shots[k]
            shot.age += dt
            if shot.hangLeft > 0 {
                shot.hangLeft = max(0, shot.hangLeft - dt)
            } else {
                shot.life -= dt
            }
            if shot.life <= 0 {
                if !endShot(&state, &shot, .expired) || shot.life <= 0 {
                    shot.dead = true
                    state.shots[k] = shot
                    continue
                }
            }

            // Homing nudge toward the nearest rival in range.
            if shot.homing > 0 && !shot.returning {
                var best: (Int, Double)?
                for (j, f) in state.fighters.enumerated()
                where f.alive && f.isPresent && f.seat != shot.owner && f.untouchable <= 0 {
                    let d = f.pos.distanceSquared(to: shot.pos)
                    if best == nil || d < best!.1 { best = (j, d) }
                }
                if let (j, d) = best, d <= Tuning.homingRange * Tuning.homingRange {
                    let speed = shot.vel.length
                    let heading = AngleMath.rotate(shot.vel.angle, toward: (state.fighters[j].pos - shot.pos).angle,
                                                   maxDelta: shot.homing * dt)
                    shot.vel = Vec2(angle: heading, length: speed)
                }
            }
            for p in perkPackages { p.onShotTick(&state, &shot) }

            // Split Pea: break into pieces once, early in the flight (piece 0 keeps the id and slot).
            if shot.splits > 0 && shot.age >= Tuning.splitAge && !shot.noProc {
                let pieces = shot.splits + 1
                let speed = shot.vel.length, heading = shot.vel.angle
                var first = shot
                for n in 0..<pieces {
                    var piece = shot
                    let offset = (Double(n) - Double(pieces - 1) / 2) * Tuning.splitSpread
                    piece.vel = Vec2(angle: heading + offset, length: speed)
                    piece.damage = shot.damage * Tuning.splitDamage
                    piece.radius = max(2, shot.radius * Tuning.splitRadius)
                    piece.splits = 0
                    if n == 0 { first = piece } else { spawnShot(&state, piece) }
                }
                state.shots[k] = first   // pieces fly from the next step on (they already moved as the parent)
                continue
            }

            if !advance(&shot, state: &state, stats: stats, obstacles: obstacles) { shot.dead = true }
            state.shots[k] = shot
        }
        flushSpawned(&state)
    }

    /// Moves a shot through clutter, objects and fighters in small sub-steps. Returns false when it is used up.
    static func advance(_ shot: inout Shot, state: inout State, stats: [Stats], obstacles: [Obstacle]) -> Bool {
        let speed = shot.hangLeft > 0 ? 0 : shot.vel.length
        let travel = speed * dt
        let parts = max(1, Int((travel / 5).rounded(.up)))
        let stepDt = dt / Double(parts)
        for _ in 0..<parts {
            let from = shot.pos
            if shot.hangLeft <= 0 { shot.pos += shot.vel * stepDt }
            shot.travelled += from.distance(to: shot.pos)

            // Fighters.
            for i in state.fighters.indices {
                let f = state.fighters[i]
                guard f.alive, f.isPresent, f.seat != shot.owner || shot.hitsOwner, !shot.hit.contains(f.seat) else { continue }
                let reach = Collision.distanceToSegment(f.pos, from, shot.pos)
                if f.dodgeTime > 0 {
                    // Rolling: the pea whizzes past (a close one is a perfect roll).
                    if f.seat != shot.owner, reach <= stats[i].radius + Tuning.perfectRollMargin,
                       !state.fighters[i].rollPeas.contains(shot.id) {
                        state.fighters[i].rollPeas.append(shot.id)
                        for p in perkPackages { p.onPerfectRoll(&state, i, &shot) }
                    }
                    continue
                }
                guard reach <= stats[i].radius + shot.radius, f.untouchable <= 0 else { continue }
                shot.hit.append(f.seat)
                let result = hurt(&state, i, peaHit(shot, amount: shot.damage, dir: shot.vel.normalized))
                switch result {
                case .blocked, .parried, .prevented:
                    endShot(&state, &shot, .spent)
                    return false
                case .ignored:
                    continue
                case .dealt:
                    addPop(&state, at: shot.pos, .hit)
                    if shot.splash > 0 { splash(shot, at: shot.pos, skip: f.seat, state: &state, stats: stats) }
                    if shot.pierce > 0 {
                        shot.pierce -= 1
                    } else {
                        endShot(&state, &shot, .spent)
                        return false
                    }
                }
            }

            // Table objects that catch rival peas.
            for k in state.objects.indices where k < state.objects.count {
                let o = state.objects[k]
                guard o.catchesPeas, o.owner != shot.owner,
                      sweptTouch(from, shot.pos, radius: shot.radius, o.pos, o.radius) else { continue }
                if perkPackages.contains(where: { $0.onObjectStruck(&state, k, &shot) }) {
                    addPop(&state, at: shot.pos, .wall)
                    endShot(&state, &shot, .spent)
                    return false
                }
            }

            // Clutter, boards and table edges.
            if let contact = state.arena.contact(center: shot.pos, radius: shot.radius, obstacles: obstacles) {
                let isEdge = contact.point.x <= 0 || contact.point.y <= 0
                    || contact.point.x >= state.arena.width || contact.point.y >= state.arena.height
                if perkPackages.contains(where: { $0.onShotContact(&state, &shot, contact, isEdge: isEdge) }) {
                    continue
                }
                if shot.bounces > 0 {
                    shot.bounces -= 1
                    shot.bounced += 1
                    shot.pos += contact.normal * (contact.depth + 0.01)
                    shot.vel = shot.vel.reflected(normal: contact.normal)
                    addPop(&state, at: contact.point, .wall)
                    for p in perkPackages { p.onShotBounce(&state, &shot) }
                } else {
                    if shot.splash > 0 { splash(shot, at: shot.pos, skip: nil, state: &state, stats: stats) }
                    addPop(&state, at: contact.point, .wall)
                    endShot(&state, &shot, .wall)
                    return false
                }
            }
        }
        return true
    }

    /// Tells the packages a pea is going; true when one of them kept it (the rest are then not asked).
    @discardableResult
    static func endShot(_ state: inout State, _ shot: inout Shot, _ reason: ShotEnd) -> Bool {
        for p in perkPackages where p.onShotEnd(&state, &shot, reason) { return true }
        return false
    }

    /// Popcorn Pop: everyone (but the shooter and the fighter hit directly) near the burst takes part damage.
    static func splash(_ shot: Shot, at point: Vec2, skip: Int?, state: inout State, stats: [Stats]) {
        addPop(&state, at: point, .splash)
        for i in state.fighters.indices {
            let f = state.fighters[i]
            guard f.alive, f.isPresent, f.seat != shot.owner, f.seat != skip, f.dodgeTime <= 0, f.untouchable <= 0 else { continue }
            guard f.pos.distance(to: point) <= shot.splash + stats[i].radius else { continue }
            hurt(&state, i, peaHit(shot, amount: shot.damage * Tuning.splashFactor, source: .splash,
                                   dir: (f.pos - point).normalized))
        }
    }
}
