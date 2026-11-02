import Foundation
import GameCore
import RealtimeKit

// MARK: - Fixed-step simulation

extension PerkDuel {
    static let dt = Tuning.dt

    /// Sets the table for the next round: a new layout, everyone healed at a start spot, bowls full.
    static func startRound(_ state: inout State) {
        state.round += 1
        state.layout = state.rng.int(in: 0...(Arena.layoutCount - 1))
        state.mirror = state.rng.int(in: 0...1) == 1
        state.shots = []
        state.slicks = []
        state.pops = []
        state.roundSteps = 0
        state.lastRoundWinner = nil
        var present = state.fighters.indices.filter { state.fighters[$0].isPresent }
        if state.round % 2 == 0 { present.reverse() }   // swap corners every round
        for (k, i) in present.enumerated() {
            let stats = state.fighters[i].stats
            var f = state.fighters[i]
            f.pos = Arena.spawns[k % Arena.spawns.count]
            Arena.resolve(&f.pos, radius: stats.radius, obstacles: state.obstacles)
            f.vel = .zero
            f.aim = (Arena.center - f.pos).angle
            f.hp = stats.maxHP
            f.ammo = stats.magazine
            f.reload = 0
            f.cooldown = 0
            f.sinceShot = 0
            f.dodgeTime = 0
            f.dodgeCooldown = 0
            f.shield = stats.shields
            f.slowTime = 0
            f.sinceHurt = 99
            f.lastHitBy = nil
            f.lastHitAt = 0
            f.alive = true
            f.offer = []
            f.lastPick = nil
            f.slickClock = 0
            state.fighters[i] = f
        }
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
                for i in state.fighters.indices where state.fighters[i].isPresent && state.fighters[i].isPicking {
                    let f = state.fighters[i]
                    if let perk = bestPerk(in: f.offer, owned: f.perks) { take(perk, fighter: i, in: &state) }
                }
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

    /// Ends the round once at most one fighter is standing (or time runs out).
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
        if let winner, let i = state.index(of: winner) {
            state.fighters[i].wins += 1
            effects.append(.announce("\(name(winner, in: state)) wins round \(state.round)!"))
            effects.append(.haptic(.success, players: [winner]))
        } else {
            effects.append(.announce("Round \(state.round) is a splat-tie!"))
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
        var anyPicker = false
        for i in state.fighters.indices where state.fighters[i].isPresent {
            state.fighters[i].lastPick = nil
            guard state.fighters[i].id != state.lastRoundWinner else { continue }
            let offer = makeOffer(for: state.fighters[i].perks, rng: &state.rng)
            state.fighters[i].offer = offer
            if !offer.isEmpty { anyPicker = true }
        }
        if anyPicker {
            state.phase = .picking
            state.phaseSteps = Tuning.pickSteps
        } else {
            startRound(&state)
        }
    }

    // MARK: Combat

    static func combatStep(_ state: inout State, effects: inout [GameEffect]) {
        let obstacles = state.obstacles
        let statsList = state.fighters.map(\.stats)

        // Timers, dodges, movement, firing.
        for i in state.fighters.indices where state.fighters[i].alive && state.fighters[i].isPresent {
            let stats = statsList[i]
            var f = state.fighters[i]
            f.cooldown = max(0, f.cooldown - dt)
            f.dodgeCooldown = max(0, f.dodgeCooldown - dt)
            f.slowTime = max(0, f.slowTime - dt)
            f.sinceHurt += dt
            f.sinceShot += dt
            if f.reload > 0 {
                f.reload -= dt
                if f.reload <= 0 {
                    f.reload = 0
                    f.ammo = stats.magazine
                }
            } else if f.ammo < stats.magazine && !f.input.fire && f.sinceShot >= Tuning.idleReloadDelay {
                f.reload = stats.reloadTime
            }
            if stats.regen > 0 && f.sinceHurt >= Tuning.regenDelay {
                f.hp = min(stats.maxHP, f.hp + stats.regen * dt)
            }

            // Dodge roll.
            if f.input.dodges != f.dodgesSeen {
                f.dodgesSeen = f.input.dodges
                if f.dodgeCooldown <= 0 && f.dodgeTime <= 0 {
                    let move = f.input.move
                    f.dodgeDir = move.lengthSquared > 0.01 ? move.normalized : Vec2(angle: f.aim)
                    f.dodgeTime = Tuning.dodgeTime + Double(stats.butter) * Tuning.butterDodgeBonus
                    f.dodgeCooldown = Tuning.dodgeCooldown
                    f.slickClock = Tuning.slickEverySteps
                }
            }

            // Movement.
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
                if f.dodgeTime == 0 { f.vel = f.vel * 0.3 }
            } else {
                let slowed = f.slowTime > 0
                let desired = f.input.move.clamped(length: 1) * (stats.speed * (slowed ? Tuning.slowFactor : 1))
                let onSlick = state.slicks.contains {
                    $0.owner != f.seat && $0.pos.distanceSquared(to: f.pos) <= pow(Tuning.slickRadius + stats.radius * 0.5, 2)
                }
                let rate = onSlick ? Tuning.slickAccel : Tuning.accel
                f.vel += (desired - f.vel) * min(1, rate * dt)
            }
            f.pos += f.vel * dt
            if let contact = Arena.contact(center: f.pos, radius: stats.radius, obstacles: obstacles), contact.depth > 0 {
                f.vel = Collision.bounce(velocity: f.vel, normal: contact.normal, restitution: 0)
            }
            Arena.resolve(&f.pos, radius: stats.radius, obstacles: obstacles)

            // Aim and fire.
            let aim = f.input.aim
            if aim.lengthSquared > 1e-6 { f.aim = aim.angle }
            if f.input.fire && f.cooldown <= 0 && f.ammo > 0 && f.dodgeTime <= 0
                && state.shots.count < Tuning.maxShots {
                f.reload = 0   // flicking cancels a top-up reload of a part-full bowl
                fire(from: f, stats: stats, into: &state)
                f.cooldown = stats.fireInterval
                f.sinceShot = 0
                f.ammo -= 1
                if f.ammo <= 0 { f.reload = stats.reloadTime }
            }
            state.fighters[i] = f
        }

        // Fighters push each other apart.
        for a in state.fighters.indices where state.fighters[a].alive && state.fighters[a].isPresent {
            for b in state.fighters.indices where b > a && state.fighters[b].alive && state.fighters[b].isPresent {
                var pa = state.fighters[a].pos, pb = state.fighters[b].pos
                if Collision.resolveCircles(&pa, radiusA: statsList[a].radius, &pb, radiusB: statsList[b].radius) != nil {
                    Arena.resolve(&pa, radius: statsList[a].radius, obstacles: obstacles)
                    Arena.resolve(&pb, radius: statsList[b].radius, obstacles: obstacles)
                    state.fighters[a].pos = pa
                    state.fighters[b].pos = pb
                }
            }
        }

        moveShots(&state, stats: statsList, obstacles: obstacles)

        // Safe zone and wilting.
        let t = state.roundTime
        let zone = Arena.zoneRadius(atRoundTime: t)
        for i in state.fighters.indices where state.fighters[i].alive && state.fighters[i].isPresent {
            var dps = 0.0
            if state.fighters[i].pos.distance(to: Arena.center) > zone { dps += Tuning.zoneDPS }
            if t >= Tuning.zoneEnd { dps += Tuning.spoilDPS + Tuning.spoilRamp * (t - Tuning.zoneEnd) }
            if dps > 0 {
                state.fighters[i].hp -= dps * dt
                state.fighters[i].sinceHurt = 0
            }
        }

        // Knockouts, credited to whoever hurt the fighter last (if recently).
        for i in state.fighters.indices where state.fighters[i].alive && state.fighters[i].hp <= 0 {
            state.fighters[i].alive = false
            state.fighters[i].hp = 0
            addPop(&state, at: state.fighters[i].pos, .knockout)
            effects.append(.haptic(.heavy, players: [state.fighters[i].id]))
            let victim = state.fighters[i]
            if let seat = victim.lastHitBy, seat != victim.seat,
               state.roundSteps - victim.lastHitAt <= Tuning.knockCreditSteps,
               let k = state.fighters.firstIndex(where: { $0.seat == seat }) {
                state.fighters[k].knockouts += 1
                effects.append(.announce("\(name(state.fighters[k].id, in: state)) splatted \(name(victim.id, in: state))!"))
            } else {
                effects.append(.announce("\(name(victim.id, in: state)) wilted!"))
            }
        }

        for i in state.slicks.indices { state.slicks[i].life -= dt }
        state.slicks.removeAll { $0.life <= 0 }
        if state.slicks.count > Tuning.maxSlicks { state.slicks.removeFirst(state.slicks.count - Tuning.maxSlicks) }
    }

    /// Flicks one pea from `f` along its aim.
    static func fire(from f: Fighter, stats: Stats, into state: inout State) {
        let dir = Vec2(angle: f.aim)
        let shot = Shot(id: state.nextShotID, owner: f.seat,
                        pos: f.pos + dir * (stats.radius + stats.shotRadius + 1),
                        vel: dir * stats.shotSpeed, radius: stats.shotRadius, damage: stats.damage,
                        bounces: stats.bounces, pierce: stats.pierce, life: stats.shotLife, splits: stats.splits,
                        homing: stats.homing, splash: stats.splash, slow: stats.slow, knock: stats.knockback,
                        lifesteal: stats.lifesteal)
        state.nextShotID = state.nextShotID % Tuning.maxShotID + 1
        state.shots.append(shot)
    }

    static func addPop(_ state: inout State, at pos: Vec2, _ kind: PopKind) {
        state.pops.append(Pop(pos: pos, kind: kind, steps: Tuning.popSteps))
        if state.pops.count > Tuning.maxPops { state.pops.removeFirst(state.pops.count - Tuning.maxPops) }
    }

    static func moveShots(_ state: inout State, stats: [Stats], obstacles: [Obstacle]) {
        var survivors: [Shot] = []
        var spawned: [Shot] = []
        for var shot in state.shots {
            shot.age += dt
            shot.life -= dt
            if shot.life <= 0 { continue }

            // Homing nudge toward the nearest rival in range.
            if shot.homing > 0 {
                let rivals = state.fighters.filter { $0.alive && $0.isPresent && $0.seat != shot.owner }
                if let target = rivals.min(by: { $0.pos.distanceSquared(to: shot.pos) < $1.pos.distanceSquared(to: shot.pos) }),
                   target.pos.distance(to: shot.pos) <= Tuning.homingRange {
                    let speed = shot.vel.length
                    let heading = AngleMath.rotate(shot.vel.angle, toward: (target.pos - shot.pos).angle,
                                                   maxDelta: shot.homing * dt)
                    shot.vel = Vec2(angle: heading, length: speed)
                }
            }

            // Split Pea: break into pieces once, early in the flight.
            if shot.splits > 0 && shot.age >= Tuning.splitAge {
                let pieces = shot.splits + 1
                let speed = shot.vel.length, heading = shot.vel.angle
                for k in 0..<pieces {
                    var piece = shot
                    let offset = (Double(k) - Double(pieces - 1) / 2) * Tuning.splitSpread
                    piece.vel = Vec2(angle: heading + offset, length: speed)
                    piece.damage = shot.damage * Tuning.splitDamage
                    piece.radius = max(2, shot.radius * Tuning.splitRadius)
                    piece.splits = 0
                    if k > 0 {
                        piece.id = state.nextShotID
                        state.nextShotID = state.nextShotID % Tuning.maxShotID + 1
                    }
                    spawned.append(piece)
                }
                continue
            }

            if advance(&shot, state: &state, stats: stats, obstacles: obstacles) { survivors.append(shot) }
        }
        // Pieces made this step fly from the next step on (they already moved as the parent).
        let room = max(0, Tuning.maxShots - survivors.count)
        state.shots = survivors + spawned.prefix(room)
    }

    /// Moves a shot through walls and fighters in small sub-steps. Returns false when it is used up.
    static func advance(_ shot: inout Shot, state: inout State, stats: [Stats], obstacles: [Obstacle]) -> Bool {
        let travel = shot.vel.length * dt
        let parts = max(1, Int((travel / 5).rounded(.up)))
        let stepDt = dt / Double(parts)
        for _ in 0..<parts {
            let from = shot.pos
            shot.pos += shot.vel * stepDt

            // Fighters.
            for i in state.fighters.indices {
                let f = state.fighters[i]
                guard f.alive, f.isPresent, f.seat != shot.owner, !shot.hit.contains(f.seat) else { continue }
                guard Collision.distanceToSegment(f.pos, from, shot.pos) <= stats[i].radius + shot.radius else { continue }
                if f.dodgeTime > 0 { continue }   // rolling: the pea whizzes past
                shot.hit.append(f.seat)
                if state.fighters[i].shield > 0 {
                    state.fighters[i].shield -= 1
                    addPop(&state, at: shot.pos, .shield)
                    return false
                }
                hurt(i, by: shot, amount: shot.damage, push: shot.vel.normalized, state: &state)
                addPop(&state, at: shot.pos, .hit)
                if shot.splash > 0 { splash(shot, at: shot.pos, skip: f.seat, state: &state, stats: stats) }
                if shot.pierce > 0 {
                    shot.pierce -= 1
                } else {
                    return false
                }
            }

            // Clutter and table edges.
            if let contact = Arena.contact(center: shot.pos, radius: shot.radius, obstacles: obstacles) {
                if shot.bounces > 0 {
                    shot.bounces -= 1
                    shot.pos += contact.normal * (contact.depth + 0.01)
                    shot.vel = shot.vel.reflected(normal: contact.normal)
                    addPop(&state, at: contact.point, .wall)
                } else {
                    if shot.splash > 0 { splash(shot, at: shot.pos, skip: nil, state: &state, stats: stats) }
                    addPop(&state, at: contact.point, .wall)
                    return false
                }
            }
        }
        return true
    }

    /// Popcorn Pop: everyone (but the shooter and the fighter hit directly) near the burst takes part damage.
    static func splash(_ shot: Shot, at point: Vec2, skip: Int?, state: inout State, stats: [Stats]) {
        addPop(&state, at: point, .splash)
        for i in state.fighters.indices {
            let f = state.fighters[i]
            guard f.alive, f.isPresent, f.seat != shot.owner, f.seat != skip, f.dodgeTime <= 0 else { continue }
            guard f.pos.distance(to: point) <= shot.splash + stats[i].radius else { continue }
            if state.fighters[i].shield > 0 {
                state.fighters[i].shield -= 1
                addPop(&state, at: f.pos, .shield)
                continue
            }
            hurt(i, by: shot, amount: shot.damage * Tuning.splashFactor, push: (f.pos - point).normalized, state: &state)
        }
    }

    /// Applies damage, knockback, slow and the shooter's lifesteal.
    static func hurt(_ i: Int, by shot: Shot, amount: Double, push: Vec2, state: inout State) {
        state.fighters[i].hp -= amount
        state.fighters[i].sinceHurt = 0
        state.fighters[i].lastHitBy = shot.owner
        state.fighters[i].lastHitAt = state.roundSteps
        state.fighters[i].vel += push * shot.knock
        if shot.slow > 0 { state.fighters[i].slowTime = max(state.fighters[i].slowTime, shot.slow) }
        if shot.lifesteal > 0,
           let o = state.fighters.firstIndex(where: { $0.seat == shot.owner && $0.alive && $0.isPresent }) {
            let maxHP = state.fighters[o].stats.maxHP
            state.fighters[o].hp = min(maxHP, state.fighters[o].hp + amount * shot.lifesteal)
        }
    }
}
