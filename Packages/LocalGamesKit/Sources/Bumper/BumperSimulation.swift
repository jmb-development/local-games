import Foundation
import GameCore
import RealtimeKit

/// Single-puck motion, shared by the host simulation and the client's prediction of its own puck, so both move
/// a puck exactly the same way (collisions are host-only).
public enum BumperPhysics {
    /// The surface a puck is sliding on this step.
    public struct Conditions: Hashable, Sendable {
        public var onButter: Bool
        public var heavy: Bool
        public var dashing: Bool
        /// The live pan radius (rim grip works within `Bumper.rimBand` of it); infinite means no rim.
        public var radius: Double
        /// How cold the pan still is (1 at the start of a round, 0 once it is hot): the cold rim holds on to toys.
        public var cold: Double

        public init(onButter: Bool = false, heavy: Bool = false, dashing: Bool = false, radius: Double = .infinity,
                    cold: Double = 0) {
            self.onButter = onButter; self.heavy = heavy; self.dashing = dashing; self.radius = radius
            self.cold = cold
        }
    }

    /// One step: the stick pushes, grip slows, the puck slides. `stick` must already be clamped to length 1.
    public static func move(position: inout Vec2, velocity: inout Vec2, stick: Vec2, conditions c: Conditions,
                            dt: Double) {
        var push = Bumper.accel
        if c.onButter { push *= Bumper.butterControl }
        if c.heavy { push *= Bumper.heavyControl }
        // On a cold pan's rim the stick doesn't push further out either.
        var stick = stick
        if onColdRim(position, c) {
            let out = position.normalized
            stick -= out * (max(stick.dot(out), 0) * min(c.cold, 1))
        }
        velocity += stick * (push * dt)
        let grip = c.dashing ? Bumper.dashFriction : (c.onButter ? Bumper.butterFriction : Bumper.friction)
        velocity *= exp(-grip * dt)
        // Rim grip: near the edge, pulling back toward the middle bites into the outward slide.
        // A cold pan's rim does it by itself.
        let extra = max(rimGrip(position: position, stick: stick, conditions: c),
                        coldGrip(position: position, conditions: c))
        if extra > 0 {
            let out = position.normalized
            let outward = velocity.dot(out)
            if outward > 0 { velocity -= out * (outward * (1 - exp(-extra * dt))) }
        }
        velocity = velocity.clamped(length: Bumper.maxSpeed)
        position += velocity * dt
        holdOnColdPan(position: &position, velocity: &velocity, conditions: c)
        if !position.isFinite || !velocity.isFinite {
            position = .zero
            velocity = .zero
        }
    }

    /// The extra grip (per second) against sliding outward for a puck at `position` holding `stick`: up to
    /// `Bumper.rimGrip` within `Bumper.rimBand` of the rim, in proportion to how much of the stick points back toward
    /// the middle. None while dashing (a Bonk carries its momentum) or away from the rim.
    public static func rimGrip(position: Vec2, stick: Vec2, conditions c: Conditions) -> Double {
        guard !c.dashing, c.radius.isFinite else { return 0 }
        let d = position.length
        guard d > 1, d > c.radius - Bumper.rimBand else { return 0 }
        let inward = -stick.dot(position / d)
        guard inward > 0 else { return 0 }
        return Bumper.rimGrip * min(inward, 1)
    }

    /// The cold rim's grip (per second) against sliding outward for a puck at `position`: `Bumper.coldGrip` within
    /// `Bumper.coldBand` of the live rim while the pan is cold, whatever the player does.
    public static func coldGrip(position: Vec2, conditions c: Conditions) -> Double {
        onColdRim(position, c) ? Bumper.coldGrip * min(c.cold, 1) : 0
    }

    private static func onColdRim(_ position: Vec2, _ c: Conditions) -> Bool {
        c.cold > 0 && c.radius.isFinite && position.length > c.radius - Bumper.coldBand
    }

    /// While the pan is all cold nobody goes over its edge at all, however hard they are pushed: a toy stops at it.
    /// As it warms up it stops only slower and slower ones (`Bumper.coldHold`), so a toy leaned on at the rim has the
    /// time to get away, and a good Bonk already counts.
    public static func holdOnColdPan(position: inout Vec2, velocity: inout Vec2, conditions c: Conditions) {
        let limit = c.radius - 1
        guard c.cold > 0, limit.isFinite, limit > 0, position.length > limit else { return }
        let out = position.normalized
        let outward = max(velocity.dot(out), 0)
        guard c.cold >= 1 || outward < Bumper.coldHold * c.cold else { return }
        position = out * limit
        velocity -= out * outward
    }

    /// How cold the pan still is `steps` fight steps into a round: 1 for `Bumper.coldSteps`, then down to 0 over
    /// `Bumper.coldFadeSteps`. (Not whole steps on a phone, which predicts between them.)
    public static func cold(atFightStep steps: Double) -> Double {
        min(max(1 - (steps - Double(Bumper.coldSteps)) / Double(Bumper.coldFadeSteps), 0), 1)
    }

    /// A stick at least this long counts as pointing somewhere (Bonk goes that way, the face turns to it). Low,
    /// because the phone's response curve makes a deliberate half push only about 0.3 long and the dead zone has
    /// already removed thumb wobble.
    public static let steerThreshold: Double = 0.08

    /// The direction a Bonk goes: the stick if it is pushed, else the way the puck slides, else where it faces.
    public static func dashDirection(stick: Vec2, velocity: Vec2, heading: Double) -> Vec2 {
        if stick.length > steerThreshold { return stick.normalized }
        if velocity.length > 20 { return velocity.normalized }
        return Vec2(angle: heading)
    }

    /// The usable pan radius `fightSteps` into a round.
    public static func radius(atFightStep steps: Int) -> Double {
        let shrinking = max(0, steps - Bumper.shrinkDelaySteps)
        return max(Bumper.minRadius, Bumper.panRadius - Double(shrinking) * Bumper.shrinkPerStep)
    }

    /// True when a puck at `position` is on the butter patch centred at `butter`.
    public static func isOnButter(_ position: Vec2, butter: Vec2) -> Bool {
        position.distanceSquared(to: butter) < Bumper.butterRadius * Bumper.butterRadius
    }

    /// The velocity changes for a hit between two pucks. `normal` points from A to B; `closing` is the speed at
    /// which they approach along it (> 0). Momentum-style elastic bounce plus a symmetric "bonk", plus extra
    /// knockback dealt by a dashing or jelly puck to the other one.
    public static func hitImpulses(closing: Double, massA: Double, massB: Double, aDashing: Bool, bDashing: Bool,
                                   aJelly: Bool, bJelly: Bool) -> (deltaA: Double, deltaB: Double) {
        guard closing > 0 else { return (0, 0) }
        let invA = 1 / massA, invB = 1 / massB
        let pair = 1 / (invA + invB)   // reduced mass
        let bounce = (1 + Bumper.restitution) * closing * pair
        let bonk = 2 * Bumper.bonkFactor * closing * pair
        var extraToB = 0.0, extraToA = 0.0
        if aDashing { extraToB += Bumper.dashKnock }
        if bDashing { extraToA += Bumper.dashKnock }
        if aJelly { extraToB += Bumper.jellyKnock }
        if bJelly { extraToA += Bumper.jellyKnock }
        // A jelly puck soaks up some of what it receives.
        let soakA = aJelly ? Bumper.jellySoak : 1.0, soakB = bJelly ? Bumper.jellySoak : 1.0
        let deltaA = (bounce + bonk + 2 * extraToA * closing * pair) * invA * soakA
        let deltaB = (bounce + bonk + 2 * extraToB * closing * pair) * invB * soakB
        return (deltaA, deltaB)
    }
}

/// The host's fixed-step simulation and round flow (one call = one 1/30 s step). Pure and deterministic: arrays
/// only, never dictionaries, and all randomness from the state's `GameRNG`.
enum BumperSimulation {
    static func step(_ s: inout Bumper.State, effects: inout [GameEffect]) {
        switch s.phase {
        case .finished:
            return
        case .countdown:
            s.phaseSteps -= 1
            for i in s.pucks.indices { s.pucks[i].inputAge += 1 }
            if s.phaseSteps <= 0 {
                s.phaseSteps = 0
                s.phase = .fight
                s.fightSteps = 0
                effects.append(.haptic(.medium, players: []))
            }
        case .fight:
            // A Learn match holding its computer players back stands still: no clock, and nobody falls off.
            let held = s.lessonHeld != nil
            if !held { s.fightSteps += 1 }
            s.radius = BumperPhysics.radius(atFightStep: s.fightSteps)
            move(&s, steer: true, effects: &effects)
            collide(&s, effects: &effects)
            pickups(&s, effects: &effects)
            // Held in a lesson, or shoved by another toy while the pan is cold: stopped at the rim.
            let conditions = BumperPhysics.Conditions(radius: s.radius,
                                                      cold: BumperPhysics.cold(atFightStep: Double(s.fightSteps)))
            for i in s.pucks.indices where s.pucks[i].isActive {
                var p = s.pucks[i]
                BumperPhysics.holdOnColdPan(position: &p.position, velocity: &p.velocity, conditions: conditions)
                s.pucks[i] = p
            }
            if held { keepOnPan(&s) } else { edges(&s, effects: &effects) }
            checkRoundEnd(&s, effects: &effects)
        case .roundOver:
            s.phaseSteps -= 1
            move(&s, steer: false, effects: &effects)
            // Survivors coast to a stop on the pan: nobody loses after the round is decided.
            keepOnPan(&s)
            if s.phaseSteps <= 0 {
                if s.matchDecided {
                    s.phase = .finished
                } else {
                    s.round += 1
                    setUpRound(&s)
                }
            }
        }
    }

    /// Stops every toy on the pan at its rim instead of letting it slide off.
    static func keepOnPan(_ s: inout Bumper.State) {
        for i in s.pucks.indices where s.pucks[i].isActive {
            let p = s.pucks[i].position, limit = s.radius - 1
            if p.length > limit {
                s.pucks[i].position = p.normalized * limit
                s.pucks[i].velocity = .zero
            }
        }
    }

    // MARK: Rounds

    /// Puts every present puck back on the pan in a ring facing the middle, a new butter patch, no pickup.
    static func setUpRound(_ s: inout Bumper.State) {
        s.phase = .countdown
        s.phaseSteps = Bumper.countdownSteps
        s.fightSteps = 0
        s.radius = Bumper.panRadius
        s.pickup = nil
        s.nextPickupAt = Bumper.pickupFirstSteps
        s.roundWinner = nil
        s.matchDecided = false
        let present = s.pucks.indices.filter { !s.pucks[$0].hasLeft }
        s.contestants = present.count
        let n = max(1, present.count)
        // Rotate the ring a little each round so nobody always starts in the same spot.
        let spin = Double(s.round - 1) * 0.9 - Double.pi / 2
        for (k, i) in present.enumerated() {
            let angle = spin + 2 * Double.pi * Double(k) / Double(n)
            var p = s.pucks[i]
            p.position = Vec2(angle: angle, length: n == 1 ? 0 : Bumper.panRadius * 0.55)
            p.velocity = .zero
            p.heading = AngleMath.wrap(angle + Double.pi)
            p.status = .active
            p.fall = 0
            p.dashQueued = 0
            p.dashing = 0
            p.cooldown = 0
            p.effect = nil
            p.effectLeft = 0
            p.hitFlash = 0
            p.lastHitBy = nil
            p.lastHitAt = 0
            s.pucks[i] = p
        }
        let r = Double.random(in: 0...(Bumper.panRadius * 0.45), using: &s.rng)
        let a = Double.random(in: 0..<(2 * Double.pi), using: &s.rng)
        s.butter = Vec2(angle: a, length: r)
    }

    static func checkRoundEnd(_ s: inout Bumper.State, effects: inout [GameEffect]) {
        let alive = s.pucks.filter { $0.isActive }
        if s.contestants >= 2 && alive.count <= 1 {
            endRound(&s, winner: alive.first?.id, effects: &effects)
        } else if alive.isEmpty {
            endRound(&s, winner: nil, effects: &effects)
        } else if s.fightSteps >= Bumper.roundTimeLimitSteps {
            // Time: the puck closest to the middle takes it (seat order breaks an exact tie).
            let best = alive.min { a, b in
                let da = a.position.lengthSquared, db = b.position.lengthSquared
                return da != db ? da < db : a.seat < b.seat
            }
            effects.append(.announce("Time is up. Closest to the middle wins"))
            endRound(&s, winner: best?.id, effects: &effects)
        }
    }

    static func endRound(_ s: inout Bumper.State, winner: PlayerID?, effects: inout [GameEffect]) {
        s.phase = .roundOver
        s.phaseSteps = Bumper.roundOverSteps
        s.roundWinner = winner
        s.pickup = nil
        if let winner, let i = s.pucks.firstIndex(where: { $0.id == winner }) {
            s.pucks[i].wins += 1
            s.pucks[i].stick = .zero
            effects.append(.announce("\(Bumper.name(winner, in: s)) wins round \(s.round)"))
            effects.append(.haptic(.success, players: [winner]))
        } else {
            effects.append(.announce("Nobody is left. Nobody wins round \(s.round)"))
        }
        let top = s.pucks.filter { !$0.hasLeft }.map(\.wins).max() ?? 0
        s.matchDecided = top >= s.winsNeeded || s.round >= Bumper.maxRounds
    }

    // MARK: Motion

    static func move(_ s: inout Bumper.State, steer: Bool, effects: inout [GameEffect]) {
        for i in s.pucks.indices where !s.pucks[i].hasLeft {
            var p = s.pucks[i]
            switch p.status {
            case .out:
                continue
            case .falling:
                p.fall += 1
                p.position += p.velocity * Bumper.dt
                p.velocity *= 0.9
                if p.fall >= Bumper.fallSteps { p.status = .out }
                s.pucks[i] = p
                continue
            case .active:
                break
            }
            if p.inputAge >= Bumper.inputTimeoutSteps { p.stick = .zero }
            p.inputAge += 1
            let stick = steer ? p.stick : .zero
            if steer, p.dashQueued > 0 {
                if p.cooldown == 0 {
                    let dir = BumperPhysics.dashDirection(stick: stick, velocity: p.velocity, heading: p.heading)
                    p.velocity += dir * Bumper.dashBoost
                    p.heading = dir.angle
                    p.dashing = Bumper.dashSteps
                    p.cooldown = Bumper.dashCooldownSteps
                    p.dashQueued = 0
                    effects.append(.haptic(.light, players: [p.id]))
                } else {
                    p.dashQueued -= 1
                }
            }
            let conditions = BumperPhysics.Conditions(onButter: BumperPhysics.isOnButter(p.position, butter: s.butter),
                                                      heavy: p.effect == .iron, dashing: p.dashing > 0,
                                                      radius: s.radius,
                                                      cold: BumperPhysics.cold(atFightStep: Double(s.fightSteps)))
            BumperPhysics.move(position: &p.position, velocity: &p.velocity, stick: stick, conditions: conditions,
                               dt: Bumper.dt)
            // The face turns toward the stick (or the slide) quickly but not instantly.
            if stick.length > BumperPhysics.steerThreshold {
                p.heading = AngleMath.rotate(p.heading, toward: stick.angle, maxDelta: 12 * Bumper.dt)
            } else if p.velocity.length > 40 {
                p.heading = AngleMath.rotate(p.heading, toward: p.velocity.angle, maxDelta: 5 * Bumper.dt)
            }
            if p.dashing > 0 { p.dashing -= 1 }
            if p.cooldown > 0 { p.cooldown -= 1 }
            if p.hitFlash > 0 { p.hitFlash -= 1 }
            if p.effectLeft > 0 {
                p.effectLeft -= 1
                if p.effectLeft == 0 { p.effect = nil }
            }
            s.pucks[i] = p
        }
    }

    /// Circle-circle hits between pucks on the pan: separate by mass, bounce, bonk.
    static func collide(_ s: inout Bumper.State, effects: inout [GameEffect]) {
        let n = s.pucks.count
        guard n > 1 else { return }
        let r = Bumper.puckRadius
        for ia in 0..<(n - 1) where s.pucks[ia].isActive {
            for ib in (ia + 1)..<n where s.pucks[ib].isActive {
                var a = s.pucks[ia], b = s.pucks[ib]
                var pa = a.position, pb = b.position
                guard let contact = Collision.resolveCircles(&pa, radiusA: r, massA: a.mass, &pb, radiusB: r,
                                                             massB: b.mass) else { continue }
                a.position = pa
                b.position = pb
                let closing = (a.velocity - b.velocity).dot(contact.normal)
                if closing > 0 {
                    let (da, db) = BumperPhysics.hitImpulses(
                        closing: closing, massA: a.mass, massB: b.mass, aDashing: a.dashing > 0, bDashing: b.dashing > 0,
                        aJelly: a.effect == .jelly, bJelly: b.effect == .jelly)
                    a.velocity -= contact.normal * da
                    b.velocity += contact.normal * db
                    a.velocity = a.velocity.clamped(length: Bumper.maxSpeed)
                    b.velocity = b.velocity.clamped(length: Bumper.maxSpeed)
                    // Whoever falls soon after a hit was knocked off by the other one.
                    b.lastHitBy = a.id
                    b.lastHitAt = s.fightSteps
                    a.lastHitBy = b.id
                    a.lastHitAt = s.fightSteps
                    if closing >= Bumper.feltHitSpeed {
                        a.hitFlash = Bumper.hitFlashSteps
                        b.hitFlash = Bumper.hitFlashSteps
                        let hard = a.dashing > 0 || b.dashing > 0 || closing > 400
                        effects.append(.haptic(hard ? .heavy : .medium, players: [a.id, b.id]))
                    }
                }
                s.pucks[ia] = a
                s.pucks[ib] = b
            }
        }
    }

    // MARK: Pickups

    static func pickups(_ s: inout Bumper.State, effects: inout [GameEffect]) {
        if let pickup = s.pickup {
            if s.fightSteps >= pickup.expiresAt || pickup.position.length > s.radius - Bumper.pickupRadius {
                s.pickup = nil
                s.nextPickupAt = s.fightSteps + Bumper.pickupGapSteps
                return
            }
            let reach = Bumper.puckRadius + Bumper.pickupRadius
            for i in s.pucks.indices where s.pucks[i].isActive {
                guard s.pucks[i].position.distanceSquared(to: pickup.position) <= reach * reach else { continue }
                s.pucks[i].effect = pickup.kind
                s.pucks[i].effectLeft = Bumper.effectSteps
                s.pickup = nil
                s.nextPickupAt = s.fightSteps + Bumper.pickupGapSteps
                effects.append(.haptic(.success, players: [s.pucks[i].id]))
                return
            }
        } else if s.fightSteps >= s.nextPickupAt && s.radius > Bumper.minRadius + 50 {
            let kind = Bumper.PickupKind.allCases[Int.random(in: 0..<Bumper.PickupKind.allCases.count, using: &s.rng)]
            var a = Double.random(in: 0..<(2 * Double.pi), using: &s.rng)
            var r = Double.random(in: 0...(s.radius * 0.6), using: &s.rng)
            if let side = comebackSide(s) {
                // A nudge for whoever is behind: the same draw, folded into the half of the pan on their side
                // (within about 60 degrees of it), and not right in the middle.
                a = side + (a - Double.pi) * Bumper.comebackSpread / Double.pi
                r = max(r, s.radius * 0.2)
            }
            s.pickup = Bumper.Pickup(kind: kind, position: Vec2(angle: a, length: r),
                                     expiresAt: s.fightSteps + Bumper.pickupLifeSteps)
        }
    }

    /// The direction (angle from the pan's centre) of the players with the fewest round wins still on the pan,
    /// when someone has more wins than they do; nil when everyone is level (or they are all off the pan, or
    /// gathered on the middle), so the pickup lands anywhere as before.
    static func comebackSide(_ s: Bumper.State) -> Double? {
        let present = s.pucks.filter { !$0.hasLeft }
        guard let low = present.map(\.wins).min(), let high = present.map(\.wins).max(), low < high else { return nil }
        let trailing = present.filter { $0.wins == low && $0.isActive }
        guard !trailing.isEmpty else { return nil }
        let centre = trailing.reduce(Vec2.zero) { $0 + $1.position } / Double(trailing.count)
        guard centre.length > 1 else { return nil }
        return centre.angle
    }

    // MARK: Falling off

    /// A puck whose centre is past the rim falls (it can teeter with half of it hanging over).
    static func edges(_ s: inout Bumper.State, effects: inout [GameEffect]) {
        for i in s.pucks.indices where s.pucks[i].isActive {
            var p = s.pucks[i]
            let dist = p.position.length
            guard dist > s.radius else { continue }
            p.status = .falling
            p.fall = 0
            p.dashing = 0
            p.dashQueued = 0
            p.effect = nil
            p.effectLeft = 0
            // Make sure it visibly slides out over the rim.
            let out = p.position.normalized
            let outward = p.velocity.dot(out)
            if outward < 60 { p.velocity += out * (60 - outward) }
            let name = Bumper.name(p.id, in: s)
            if let hitter = p.lastHitBy, hitter != p.id, s.fightSteps - p.lastHitAt <= Bumper.knockCreditSteps,
               let h = s.pucks.firstIndex(where: { $0.id == hitter }) {
                s.pucks[h].knockouts += 1
                effects.append(.announce("\(Bumper.name(hitter, in: s)) knocked \(name) off the pan"))
            } else {
                effects.append(.announce("\(name) slid off the pan"))
            }
            effects.append(.haptic(.heavy, players: [p.id]))
            s.pucks[i] = p
        }
    }
}
