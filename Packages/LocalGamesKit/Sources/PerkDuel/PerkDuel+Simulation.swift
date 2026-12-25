import Foundation
import GameCore
import RealtimeKit

// MARK: - Fixed-step simulation (spec 2.5, 12.3)
//
// One combat step, in order: input timeouts; kettle and silent-seat checks; terrain, hazards and loose bodies
// advance; each living fighter in seat order (timers and statuses, `onFighterTick`, `adjustMove`, hazards,
// `Movement.step`, `onMove`, fall check, aim and flick); fighters push apart; peas move; splats act and age;
// crumbs fall and are eaten; `onTick`; knockouts; round end. Fighters, peas and pieces are always visited in
// index order and only `state.rng` is used, so the same inputs give the same match.

extension PerkDuel {
    static let dt = Tuning.dt

    // MARK: Round flow

    /// Sets up the next round: the next map in this match's order (mirrored or not by a seeded roll), everyone
    /// healed and dropped in at a start spot, bowls full.
    static func startRound(_ state: inout State) {
        state.round += 1
        let order = state.mapOrder.isEmpty ? [MapID.tableEdge] : state.mapOrder
        state.map = order[(state.round - 1) % order.count]
        state.mirror = state.rng.int(in: 0...1) == 1
        state.wide = state.widerMaps && DuelMaps.widenings[state.map] != nil
            && state.fighters.filter(\.isPresent).count >= Tuning.widerMapsFrom
        state.shots = []
        state.spawned = []
        state.patches = []
        state.objects = []
        state.crumbs = []
        state.crumbLife = []
        state.pops = []
        state.roundSteps = 0
        state.lastRoundWinner = nil
        state.patchesChangedAt = state.clock.tick
        let map = state.mapBuild
        state.dyn = DynState(map: map)
        let world = state.world
        var present = state.fighters.indices.filter { state.fighters[$0].isPresent }
        if state.round % 2 == 0 { present.reverse() }   // swap start spots every round
        for (k, i) in present.enumerated() {
            var f = state.fighters[i]
            let stats = f.stats
            let params = stats.moveParams(seat: i, status: StatusBlock())
            let spawn = map.spawns.isEmpty ? Vec2(map.size.x / 2, 0) : map.spawns[k % map.spawns.count]
            Movement.place(&f.body, feet: Vec2(spawn.x, spawn.y - Tuning.setBackHeight), params: params)
            world.resolve(&f.body.pos, half: params.half)
            f.body.facing = spawn.x <= map.size.x / 2 ? 1 : -1
            f.body.jumpsSeen = f.input.jumps
            f.body.dodgesSeen = f.input.dodges
            f.tapsSeen = f.input.tap
            f.aim = Vec2(Double(f.body.facing), 0)
            f.power = 1
            f.hp = stats.maxHP
            f.ammo = stats.magazine
            f.reload = 0
            f.cooldown = 0
            f.sinceShot = 0
            f.shield = stats.shields
            f.untouchable = 0
            f.status = StatusBlock()
            f.alive = true
            f.offer = []
            f.picksLeft = 0
            f.lastPick = nil
            f.lastHitBy = nil
            f.lastHitAt = 0
            f.flickCount = 0
            f.splatCount = 0
            f.rollGrace = 0
            f.hobClock = 0
            f.wasFiring = false
            state.fighters[i] = f
        }
        for p in perkPackages { p.onRoundStart(&state) }
        flushSpawned(&state)
        state.phase = .countdown
        state.phaseSteps = Tuning.countdownSteps
    }

    /// One 1/30 s step.
    static func step(_ state: inout State, effects: inout [GameEffect]) {
        for i in state.fighters.indices {
            state.fighters[i].inputAge += 1
            if state.fighters[i].inputAge > Tuning.inputTimeoutSteps {
                // Hands off: stop and hold fire, but keep every press counter (and the aim, by sending none). A counter
                // that fell to zero here would look like new presses once the phone is heard again.
                let old = state.fighters[i].input
                state.fighters[i].input = DuelInput(jumps: old.jumps, dodges: old.dodges, tap: old.tap,
                                                    shots: old.shots, shotAim: old.shotAim)
            }
        }
        if !state.pops.isEmpty {
            for i in state.pops.indices { state.pops[i].steps -= 1 }
            state.pops.removeAll { $0.steps <= 0 }
        }

        switch state.phase {
        case .countdown:
            // Figures drop onto the map; controls are live for aiming only.
            let world = state.world
            for i in state.fighters.indices where state.fighters[i].alive {
                var f = state.fighters[i]
                let aim = f.input.aim
                if aim.lengthSquared > 1e-6 {
                    f.aim = aim.normalized
                    f.power = min(max(aim.length, Tuning.minPower), 1)
                }
                // Presses during the countdown don't bank a jump, a roll or a flick for later.
                f.body.jumpsSeen = f.input.jumps
                f.body.dodgesSeen = f.input.dodges
                f.tapsSeen = f.input.tap
                f.shotsSeen = f.input.shots
                var params = f.stats.moveParams(seat: i, status: f.status)
                params.canMove = false
                params.canRoll = false
                _ = Movement.step(&f.body, input: f.input, params: params, world: world, dt: dt)
                state.fighters[i] = f
            }
            state.phaseSteps -= 1
            if state.phaseSteps <= 0 {
                state.phase = .combat
                state.phaseSteps = 0
                effects.append(.haptic(.medium, players: []))
            }
        case .combat:
            state.roundSteps += 1
            if state.lessonHeld != nil && state.roundSteps >= lessonClockLoop {
                // Learn, computers held back: the clock goes round again, so the kettle never boils.
                state.roundSteps -= lessonClockLoop
                for i in state.fighters.indices { state.fighters[i].lastHitBy = nil }
            }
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

    /// Ends the round once at most one fighter is standing, or at the hard cap (the healthiest wins; an exact
    /// tie is a tied round).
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
            // No announcement: the round result card says who won (an app toast repeated it over the capsule).
            effects.append(.haptic(.success, players: [winner]))
        }
        state.phase = .roundOver
        state.phaseSteps = Tuning.roundOverSteps
    }

    /// After the round banner: the match ends, or everyone who did not win picks a perk.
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

    /// What the phones are sent of a patch; when this changes the slow list goes out again.
    static func patchSignature(_ state: State) -> [Int] {
        state.patches.flatMap { [$0.surface.code, Int($0.x.rounded()), $0.traits.rawValue, $0.owner, $0.stacks] }
    }

    static func combatStep(_ state: inout State, effects: inout [GameEffect]) {
        let patchesBefore = patchSignature(state)

        // The kettle boils: from now on a fall is a knockout and every shove grows.
        if state.roundSteps == Int((Tuning.kettleStart * Tuning.stepRate).rounded()) {
            let size = state.mapBuild.size
            addPop(&state, at: Vec2(size.x / 2, size.y / 2), .kettle)
            // Each phone says so in its notice line under the score capsule (`DuelHUDState.kettleNotice`).
            effects.append(.haptic(.medium, players: []))
        }

        // A phone on an old build never sends an input (spec 8.6): its seat is dropped 3 s into the first fight.
        if state.round == 1, !state.silentChecked, state.roundSteps >= Tuning.silentSeatSteps {
            state.silentChecked = true
            for i in state.fighters.indices where state.fighters[i].isPresent && !state.fighters[i].everSentInput {
                effects.append(.announce("\(name(seat: i, in: state)) needs the latest KTG to play Splat Pack"))
                leave(&state, i, effects: &effects)
                if state.phase != .combat { return }
            }
        }

        // Terrain: tippables turn, crumbly planks wear, loose bodies roll and fall. Perk objects age.
        let riders = riders(state)
        let moved = withWorld(&state) { $0.advance(riders: riders, dt: dt) }
        apply(moved, to: &state)
        if !state.objects.isEmpty {
            for k in state.objects.indices { state.objects[k].life -= dt }
            state.objects.removeAll { $0.life <= 1e-9 }
        }

        for i in state.fighters.indices where state.fighters[i].alive { fighterStep(&state, i, effects: &effects) }
        pushApart(&state)
        flushSpawned(&state)

        stepShots(&state)
        flushSpawned(&state)

        patchEffects(&state)
        if !state.patches.isEmpty { withWorld(&state) { $0.agePatches(dt: dt) } }
        crumbStep(&state)

        let stats = state.fighters.map(\.stats)
        for p in perkPackages { p.onTick(&state, stats, &effects) }
        flushSpawned(&state)

        for i in state.fighters.indices where state.fighters[i].alive && state.fighters[i].hp <= 0 {
            // Learn, computers held back: nobody is knocked out.
            if state.lessonHeld != nil { state.fighters[i].hp = 1; continue }
            knockOut(&state, i, credited: creditedSeat(state, i), effects: &effects)
        }
        if patchSignature(state) != patchesBefore { state.patchesChangedAt = state.clock.tick }
    }

    /// The rival who gets credit for what happens to fighter `i` now: whoever hit it in the last 3 s.
    static func creditedSeat(_ state: State, _ i: Int) -> Int? {
        let f = state.fighters[i]
        guard let s = f.lastHitBy, s != i, state.fighters.indices.contains(s), state.fighters[s].isPresent,
              state.roundSteps - f.lastHitAt <= Tuning.fallCreditSteps else { return nil }
        return s
    }

    static func knockOut(_ state: inout State, _ i: Int, credited: Int?, effects: inout [GameEffect]) {
        guard state.fighters[i].alive else { return }
        state.fighters[i].alive = false
        state.fighters[i].hp = 0
        if let credited { state.fighters[credited].knockouts += 1 }
        addPop(&state, at: state.fighters[i].body.pos, .knockout, data: i)
        effects.append(.haptic(.heavy, players: [state.fighters[i].id]))
        for p in perkPackages { p.onKnockout(&state, i, credited: credited, &effects) }
    }

    /// One living fighter's step.
    static func fighterStep(_ state: inout State, _ i: Int, effects: inout [GameEffect]) {
        var f = state.fighters[i]
        let stats = f.stats

        // Timers and the bowl.
        f.cooldown = max(0, f.cooldown - dt)
        f.sinceShot += dt
        f.untouchable = max(0, f.untouchable - dt)
        if f.untouchable <= 1e-9 { f.untouchable = 0 }
        if f.rollGrace > 0 { f.rollGrace -= 1 }
        f.hobClock = max(0, f.hobClock - dt)
        if f.reload > 0 {
            f.reload -= dt
            if f.reload <= 1e-9 {
                f.reload = 0
                f.ammo = stats.magazine
            }
        } else if f.ammo <= 0 || (f.ammo < stats.magazine && f.sinceShot >= Tuning.idleReloadDelay) {
            f.reload = stats.reloadTime
        }
        f.ammo = min(f.ammo, stats.magazine)
        f.hp = min(f.hp, stats.maxHP)

        // Statuses.
        let burn: (dps: Double, owner: Int?)? = f.status.burning ? (f.status.burnDPS, f.status.burnOwner) : nil
        f.status.tick(dt)
        state.fighters[i] = f
        if let burn { hurt(&state, i, Hit(source: .burn, shooter: burn.owner, amount: burn.dps * dt)) }

        for p in perkPackages { p.onFighterTick(&state, i, stats, &effects) }
        guard state.fighters[i].alive else { return }

        var params = stats.moveParams(seat: i, status: state.fighters[i].status)
        for p in perkPackages { p.adjustMove(state, i, stats, &params) }
        let world = state.world

        // The map's own hazards: steam burns (its lift is inside `Movement.step`), a hot ring burns and makes
        // whoever stands on it hop.
        let before = state.fighters[i].body
        let steam = world.hazardBurn(at: before.pos)
        if steam > 0 { hurt(&state, i, Hit(source: .hazard, shooter: nil, amount: steam * dt)) }
        if before.grounded, world.isHot(before.support, at: before.pos.x) {
            hurt(&state, i, Hit(source: .hazard, shooter: nil, amount: Tuning.hobDamage * dt))
            if state.fighters[i].hobClock <= 0, state.fighters[i].untouchable <= 0 {
                state.fighters[i].hobClock = Tuning.hobHopEvery
                Movement.launch(&state.fighters[i].body, velocity: Vec2(before.vel.x, -Tuning.hobHopSpeed))
            }
        }

        var body = state.fighters[i].body
        let input = state.fighters[i].input
        let result = Movement.step(&body, input: input, params: params, world: world, dt: dt)
        state.fighters[i].body = body

        if result.events.contains(.rollStarted) {
            // A roll puts out a burn.
            state.fighters[i].status.burnTime = 0
            state.fighters[i].status.burnDPS = 0
            state.fighters[i].status.burnOwner = nil
        }
        if result.events.contains(.rollEnded) { state.fighters[i].rollGrace = Tuning.rollGraceSteps }
        if result.events.contains(.landed) {
            if case .dynamic? = result.landedOn {
                // The spoon throws whoever is on its other half.
                let riders = riders(state)
                let thrown = withWorld(&state) {
                    $0.landed(on: result.landedOn, at: body.pos.x, speed: result.landingSpeed, weight: stats.weight, seat: i, riders: riders)
                }
                apply(thrown, to: &state)
            }
            if result.landingSpeed > Tuning.jellyBounceMinSpeed, !result.events.contains(.launched), !result.events.contains(.pogoed) {
                // A rival's bouncy splat throws the lander back up, out of control for a moment.
                for k in world.patches(under: result.landedOn, at: body.pos.x)
                where world.patches[k].traits.contains(.bouncy) && world.patches[k].owner != i {
                    shove(&state, i, velocity: Vec2(body.vel.x, -Tuning.jellyBounceSpeed), by: world.patches[k].owner,
                          stun: Tuning.jellyBounceStun)
                    addPop(&state, at: body.pos, .launch, data: i)
                    break
                }
            }
        }
        if result.events.contains(.launched) { addPop(&state, at: body.pos, .launch, data: i) }

        for p in perkPackages { p.onMove(&state, i, stats, result) }

        if state.fighters[i].alive, world.map.hasFallen(pos: state.fighters[i].body.pos, half: params.half) {
            fall(&state, i, effects: &effects)
        }
        guard state.fighters[i].alive else { return }
        aimAndFlick(&state, i, stats)
    }

    /// Fighter `i` went over the edge: 40 health and a set-back, or a knockout once the kettle has boiled.
    static func fall(_ state: inout State, _ i: Int, effects: inout [GameEffect]) {
        let credited = creditedSeat(state, i)
        state.fighters[i].falls += 1
        for p in perkPackages { p.onFall(&state, i, credited: credited) }
        guard state.fighters[i].alive else { return }
        let map = state.mapBuild
        let pos = state.fighters[i].body.pos
        // Who knocked whom off rides on the pop (`by`); each phone says it in its own notice line under the score
        // capsule (`DuelKnock`), not as an app toast, which would sit over the capsule.
        addPop(&state, at: Vec2(min(max(pos.x, 0), map.size.x), min(pos.y, map.size.y)), .fall, data: i, by: credited)
        effects.append(.haptic(.medium, players: [state.fighters[i].id]))
        state.fighters[i].hp = state.kettleBoiling ? 0 : max(0, state.fighters[i].hp - Tuning.fallDamage)
        // Learn, computers held back: a fall always sets you back.
        if state.lessonHeld != nil { state.fighters[i].hp = max(state.fighters[i].hp, 1) }
        if state.fighters[i].hp <= 0 {
            knockOut(&state, i, credited: credited, effects: &effects)
            return
        }
        // Set back in play above the start spot furthest from every living rival.
        let rivals = state.fighters.indices.filter { $0 != i && state.fighters[$0].alive }.map { state.fighters[$0].body.pos }
        var best = map.spawns.first ?? Vec2(map.size.x / 2, 0)
        var bestGap = -1.0
        for spawn in map.spawns {
            let gap = rivals.map { $0.distance(to: spawn) }.min() ?? 0
            if gap > bestGap {
                bestGap = gap
                best = spawn
            }
        }
        teleport(&state, i, feet: Vec2(best.x, best.y - Tuning.setBackHeight))
        state.fighters[i].untouchable = Tuning.setBackUntouchable
        state.fighters[i].status = StatusBlock()
        state.fighters[i].rollGrace = 0
        addPop(&state, at: state.fighters[i].body.pos, .setBack, data: i)
    }

    // MARK: Aiming and flicking

    /// Takes the aim from the controls and flicks when the thumb is down (at the fire interval) or was tapped
    /// (one auto-aimed flick per tap).
    static func aimAndFlick(_ state: inout State, _ i: Int, _ stats: Stats) {
        var f = state.fighters[i]
        let input = f.input
        let a = input.aim
        if a.lengthSquared > 1e-6 {
            f.aim = a.normalized
            f.power = min(max(a.length, Tuning.minPower), 1)
        } else if !input.aimHeld {
            // Hands off the aim: the spoon turns with the figure, so it faces the way it runs.
            f.aim = restingAim(f.aim, facing: f.body.facing)
        }
        // The first pea of a hold leaves a moment after touch-down, so a drag has time to form.
        if input.fire && !f.wasFiring { f.cooldown = max(f.cooldown, Tuning.firstFlickDelay) }
        f.wasFiring = input.fire
        if input.tap < f.tapsSeen { f.tapsSeen = input.tap }
        let tapped = input.tap > f.tapsSeen
        // A tap on an empty bowl is spent, not saved up for after the reload.
        if tapped && f.ammo <= 0 { f.tapsSeen = input.tap }
        if input.shots < f.shotsSeen { f.shotsSeen = input.shots }
        // A release waits out the fire interval like a tap (one flick per release, never lost to a quick
        // re-aim), but a release on an empty bowl is spent too.
        let released = input.shots > f.shotsSeen
        if released && f.ammo <= 0 { f.shotsSeen = input.shots }
        // Releases waiting out the interval queue up to `maxQueuedReleases`, so mashing doesn't fire on for seconds.
        if input.shots - f.shotsSeen > Tuning.maxQueuedReleases { f.shotsSeen = input.shots - Tuning.maxQueuedReleases }
        state.fighters[i] = f
        guard tapped || released || input.fire, f.ammo > 0, f.cooldown <= 1e-9, !f.status.frozen else { return }
        for p in perkPackages where !p.canFire(state, i) { return }
        var aim = f.aim, power = f.power
        if tapped {
            state.fighters[i].tapsSeen = input.tap
            if let auto = autoAim(state, i, stats) {
                aim = auto
                power = 1
                state.fighters[i].aim = auto
                state.fighters[i].power = 1
            }
        } else if released {
            // One release per flick: a second release in the fire interval leaves next, along the latest aim.
            state.fighters[i].shotsSeen += 1
            let s = input.shotAim
            if s.lengthSquared > 1e-6 {
                aim = s.normalized
                power = min(max(s.length, Tuning.minPower), 1)
                state.fighters[i].aim = aim
                state.fighters[i].power = power
            }
        }
        flick(&state, i, stats, aim: aim, power: power)
    }

    /// Where a tap flick goes: at the nearest rival in sight (else the nearest), by the low arc if it is clear,
    /// else the high arc, else straight at them. Nil when there is no rival.
    static func autoAim(_ state: State, _ i: Int, _ stats: Stats) -> Vec2? {
        let me = state.fighters[i].body.pos
        let from = me + Tuning.muzzleOffset
        let world = state.world
        var target: (seat: Int, pos: Vec2, score: Double)?
        for j in state.fighters.indices where j != i && state.fighters[j].alive {
            let pos = state.fighters[j].body.pos
            // A rival out of sight counts as much further away.
            let score = pos.distance(to: me) + (world.clearSegment(from, pos, radius: 0) ? 0 : 10_000)
            if target == nil || score < target!.score { target = (j, pos, score) }
        }
        guard let target else { return nil }
        let speed = min(Tuning.shotSpeed * stats.shotSpeedMul, Tuning.maxShotSpeed)
        let gravity = Tuning.shotGravity * stats.shotGravityMul
        let straight = (target.pos - from).normalized
        guard let arcs = Ballistics.solve(from: from, to: target.pos, speed: speed, gravity: gravity) else {
            return straight == .zero ? nil : straight
        }
        for angle in [arcs.low, arcs.high] {
            let dir = Vec2(angle: angle)
            let trace = Ballistics.trace(from: Ballistics.muzzle(pos: me, aim: dir), velocity: dir * speed, gravity: gravity,
                                         radius: stats.shotRadius, world: world, bounces: 0, restitution: stats.restitution,
                                         maxTime: Tuning.shotLife,
                                         targets: [(seat: target.seat, center: target.pos, radius: Tuning.hurtRadius)])
            if trace.hitsSeat == target.seat { return dir }
        }
        return straight == .zero ? Vec2(angle: arcs.low) : straight
    }

    /// One flick: the pea (or a fan of pellets) leaves, a pea of ammo is spent, the shooter recoils.
    static func flick(_ state: inout State, _ i: Int, _ stats: Stats, aim: Vec2, power: Double) {
        var shot = makeShot(state, i, stats: stats, aim: aim, power: power)
        shot.id = takeShotID(&state)
        shot.volley = takeVolley(&state)
        let pellets = stats.pellets
        if pellets > 1 {
            shot.kind = .pellet
            shot.damage *= stats.pelletDamageMul
        }
        var ctx = FireContext()
        for p in perkPackages { p.onFire(&state, i, stats, &shot, &ctx) }

        var f = state.fighters[i]
        f.ammo = max(0, f.ammo - max(0, ctx.ammoCost))
        f.cooldown = max(stats.fireInterval * max(ctx.cooldownMul, 0), Tuning.minFireInterval)
        f.sinceShot = 0
        f.reload = 0
        f.flickCount += 1
        state.fighters[i] = f

        if !ctx.dud {
            // The main pea keeps its id (the phone's ghost pea hands over to it); the rest of a fan are copies.
            spawnShot(&state, shot)
            if pellets > 1 {
                for k in 0..<pellets {
                    let offset = (Double(k) - Double(pellets - 1) / 2) * Tuning.pelletSpread
                    guard abs(offset) > 1e-9 else { continue }
                    var s = shot
                    s.id = 0
                    s.vel = shot.vel.rotated(by: offset)
                    spawnShot(&state, s)
                }
            }
        }

        // Recoil (Kickback Ladle): once per flick, opposite the aim. On the ground the sideways part is halved;
        // aimed well downward it is a full upward kick.
        let recoil = min(stats.recoil * max(ctx.recoilMul, 0), Tuning.maxRecoil)
        if recoil > 0 {
            let d = aim.normalized
            let kick = d * -recoil
            var body = state.fighters[i].body
            if body.grounded {
                if d.y > sin(Tuning.recoilHopAngle) {
                    Movement.launch(&body, velocity: Vec2(body.vel.x + kick.x * 0.5, kick.y))
                } else {
                    body.vel.x += kick.x * 0.5
                }
            } else {
                var v = body.vel
                if kick.y < 0 { v.y = min(v.y, 0) }   // an upward kick first cancels the fall
                Movement.launch(&body, velocity: v + kick)
            }
            state.fighters[i].body = body
        }
        for p in perkPackages { p.afterFire(&state, i, stats, shot) }
    }

    // MARK: Fighters, patches, crumbs

    /// Overlapping fighters drift apart sideways (never into a wall).
    static func pushApart(_ state: inout State) {
        let living = state.fighters.indices.filter { state.fighters[$0].alive }
        guard living.count > 1 else { return }
        var world: World?
        let half = Tuning.bodyHalf
        for a in living.indices {
            for b in living.indices where b > a {
                let i = living[a], j = living[b]
                if state.fighters[i].body.isRolling || state.fighters[j].body.isRolling { continue }
                let pi = state.fighters[i].body.pos, pj = state.fighters[j].body.pos
                let overlapX = 2 * half.x - abs(pj.x - pi.x), overlapY = 2 * half.y - abs(pj.y - pi.y)
                guard overlapX > 0, overlapY > 4 else { continue }
                let push = min(overlapX / 2, Tuning.pushApartSpeed * dt)
                let side: Double = pj.x >= pi.x ? 1 : -1
                if world == nil { world = state.world }
                let ni = Vec2(pi.x - side * push, pi.y), nj = Vec2(pj.x + side * push, pj.y)
                if world!.solidTouch(center: ni, half: half) == nil { state.fighters[i].body.pos = ni }
                if world!.solidTouch(center: nj, half: half) == nil { state.fighters[j].body.pos = nj }
            }
        }
    }

    /// Hot splats burn rivals touching them (standing on one, or against one on a wall or an underside).
    static func patchEffects(_ state: inout State) {
        guard state.patches.contains(where: { $0.traits.contains(.hot) }) else { return }
        let world = state.world
        let half = Tuning.bodyHalf
        for i in state.fighters.indices where state.fighters[i].alive {
            let pos = state.fighters[i].body.pos
            var worst: (dps: Double, owner: Int)?
            for patch in state.patches where patch.traits.contains(.hot) && patch.owner != i && patch.life > 0 {
                guard let at = world.point(on: patch.surface, along: patch.x) else { continue }
                let along = at.normal.perpendicular
                guard abs(pos.x - at.point.x) <= half.x + patch.halfWidth * abs(along.x) + 2,
                      abs(pos.y - at.point.y) <= half.y + patch.halfWidth * abs(along.y) + 2 else { continue }
                let dps = Tuning.hotPatchDPS * Double(max(1, patch.stacks))
                if worst == nil || dps > worst!.dps { worst = (dps, patch.owner) }
            }
            if let worst { hurt(&state, i, Hit(source: .burn, shooter: worst.owner, amount: worst.dps * dt)) }
        }
    }

    /// Crumbs drop until they rest, dry up after a while, and are eaten on touch for a pea and a little health.
    static func crumbStep(_ state: inout State) {
        guard !state.crumbs.isEmpty else { return }
        let world = state.world
        let killY = world.map.killY
        var k = 0
        while k < state.crumbs.count {
            state.crumbLife[k] -= dt
            let p = world.crumbAfterStep(state.crumbs[k], dt: dt)
            state.crumbs[k] = p
            if state.crumbLife[k] <= 1e-9 || p.y > killY {
                state.crumbs.remove(at: k)
                state.crumbLife.remove(at: k)
                continue
            }
            if let i = state.fighters.indices.first(where: {
                state.fighters[$0].alive && World.crumbTouches(p, body: state.fighters[$0].body.pos)
            }) {
                state.crumbs.remove(at: k)
                state.crumbLife.remove(at: k)
                giveAmmo(&state, i, Tuning.crumbPeas)
                heal(&state, i, Tuning.crumbHealth)
                addPop(&state, at: p, .eat, data: i)
                for pkg in perkPackages { pkg.onPickup(&state, i, crumbAt: p) }
                continue
            }
            k += 1
        }
    }
}
