import Foundation
import GameCore
import RealtimeKit

/// The host's fixed-step race simulation (one call = one 1/30 s step). Pure and deterministic: iterates arrays
/// only (never dictionaries), so two hosts fed the same seed and inputs produce identical states.
extension Racing.Racer {
    /// Still on the track and racing (not finished, not gone): only these karts bump, pick up boxes and get hit.
    var collides: Bool { !hasLeft && finishTime == nil }
    /// Flying off a spoon ramp (sails over other karts, marbles and corks), or falling off a scene's edge and
    /// being put back by the tongs (out of everyone's way).
    var isAirborne: Bool { kart.air > 0 || kart.fall > 0 }
    /// High enough in the air to fly over an item box (or out of reach, falling).
    var isAboveBoxes: Bool { kart.fall > 0 || kart.airHeight() > 22 }

    /// How heavy the kart is in a bump: its build sets the base (`KartBuild.massFactor`), boosting karts are
    /// heavier, shielded ones heavier still, and a Toaster Rocket shoves everything aside.
    var bumpMass: Double { RaceSimulation.bumpMass(kart: kart, shielded: shield > 0) }
}

/// One kart in a bump, as the shared contact maths sees it (`RaceSimulation.bump`).
struct BumpBody {
    var position: Vec2
    /// Its motion plus its knockback (`CarState.velocity + KartState.push`).
    var velocity: Vec2
    var mass: Double

    init(position: Vec2, velocity: Vec2, mass: Double) {
        self.position = position
        self.velocity = velocity
        self.mass = mass
    }

    init(car: CarState, kart: KartState, mass: Double) {
        self.init(position: car.position, velocity: car.velocity + kart.push, mass: mass)
    }
}

/// What a bump does to one of the two karts.
struct BumpSide {
    /// Where the kart ends up, pushed out of the other one (the lighter kart further).
    var position: Vec2
    /// The bumper-car impulse (a velocity change; `nil` when the karts weren't closing).
    var impulse: Vec2?
    /// The sideways shove every contact gets (all knockback).
    var shove: Vec2

    /// Applies the velocity changes to a kart (its position is set separately: the host moves both karts out of
    /// each other first, then knocks them).
    func knock(_ car: inout CarState, _ kart: inout KartState) {
        if let impulse { RaceSimulation.knock(&car, &kart, by: impulse) }
        RaceSimulation.knock(&car, &kart, by: shove, speedShare: 0)
    }

    func knock(_ r: inout Racing.Racer) { knock(&r.car, &r.kart) }
}

/// A contact between two karts: what happens to each, and how fast they were closing.
struct Bump {
    var a: BumpSide
    var b: BumpSide
    /// Closing speed along the line between them (units/s; positive = coming together).
    var closing: Double
    /// A real bump: both noses wobble and both phones buzz.
    var isHard: Bool { closing > RaceSimulation.bumpSpeed }
}

enum RaceSimulation {
    /// Steps between two bump buzzes for the same kart.
    static let bumpBuzzCooldown = 15
    /// Karts closing faster than this (units/s) count as a real bump (wobble and a buzz).
    static let bumpSpeed: Double = 35
    /// Bounciness of a bump (0 = dead, 1 = perfectly elastic).
    static let restitution: Double = 0.5
    /// Sideways shove (units/s of knockback, before mass) every contact gets, so karts never grind together.
    static let shove: Double = 55
    /// Share of a bump's impulse along the kart's nose that changes its speed (the rest is knockback).
    static let speedShare: Double = 0.7

    /// How heavy a kart is in a bump: its build sets the base (`KartBuild.massFactor`), boosting karts are
    /// heavier, shielded ones heavier still, and a Toaster Rocket shoves everything aside.
    static func bumpMass(kart: KartState, shielded: Bool) -> Double {
        if kart.rocket > 0 { return 5 }
        var m = kart.build.massFactor
        if shielded { m *= 2 }
        if kart.boost > 0 { m *= 1.6 }
        return m
    }

    /// The bumper-kart contact maths, shared by the host (`collide`, both karts) and my phone's prediction
    /// (`CarPredictor`, my kart against where a rival is now), so the two can never drift apart. Overlapping karts
    /// are pushed apart (the lighter one further) and exchange momentum like bumper cars (restitution
    /// `restitution`); every contact adds a small sideways shove (`shove`) so karts never grind together. `nil`
    /// when they don't overlap.
    static func bump(_ a: BumpBody, _ b: BumpBody) -> Bump? {
        var pa = a.position, pb = b.position
        let ma = a.mass, mb = b.mass
        let radius = RacePhysics.carRadius
        guard let contact = Collision.resolveCircles(&pa, radiusA: radius, massA: ma, &pb, radiusB: radius,
                                                     massB: mb),
              contact.depth > 0 else { return nil }
        // `normal` points from A to B.
        let nrm = contact.normal
        let closing = (a.velocity - b.velocity).dot(nrm)
        var impulseA: Vec2?, impulseB: Vec2?
        if closing > 0 {
            let j = (1 + restitution) * closing / (1 / ma + 1 / mb)
            impulseA = nrm * (-j / ma)
            impulseB = nrm * (j / mb)
        }
        return Bump(a: BumpSide(position: pa, impulse: impulseA, shove: nrm * (-shove / ma)),
                    b: BumpSide(position: pb, impulse: impulseB, shove: nrm * (shove / mb)),
                    closing: closing)
    }

    static func step(_ s: inout Racing.State, course: RaceCourse, effects: inout [GameEffect]) {
        switch s.phase {
        case .finished, .setup, .standings:
            // Nothing moves before the first race or between cup races (`Racing.reduce` runs those timers).
            return
        case .countdown:
            s.countdownSteps -= 1
            for i in s.racers.indices { s.racers[i].inputAge += 1 }
            if s.countdownSteps <= 0 {
                s.countdownSteps = 0
                s.phase = .racing
                // Holding the brake at "GO" primes a rocket start: let go straight away for a boost.
                for i in s.racers.indices where !s.racers[i].hasLeft {
                    let r = s.racers[i]
                    if r.inputAge < Racing.inputTimeoutSteps && r.input.throttle < 0 {
                        s.racers[i].kart.launch = RaceKart.launchWindowSteps
                    }
                }
                effects.append(.haptic(.medium, players: []))
            }
        case .racing:
            s.raceSteps += 1
            if !s.hits.isEmpty {
                let now = s.raceSteps
                s.hits.removeAll { now - $0.step >= Racing.hitEventSteps }
            }
            for i in s.racers.indices where s.racers[i].hazardCooldown > 0 { s.racers[i].hazardCooldown -= 1 }
            lift(&s, lapLength: course.track.length)
            drive(&s, course: course, effects: &effects)
            collide(&s, effects: &effects)
            RaceItems.step(&s, course: course, effects: &effects)
            burn(&s, course: course, effects: &effects)
            RaceSceneRules.step(&s, course: course, effects: &effects)
            countLaps(&s, track: course.track, effects: &effects)
            checkEnd(&s, effects: &effects)
        }
    }

    /// Spins out any kart on the road in a lit burner's flame (`RaceBurner`): a Jelly Shield pops instead and a
    /// Toaster Rocket shrugs it off, as for an item. A kart already spinning, flying over it or finished is left be.
    static func burn(_ s: inout Racing.State, course: RaceCourse, effects: inout [GameEffect]) {
        let burners = course.obstacles.filter { $0.kind == .burner }
        guard !burners.isEmpty else { return }
        for i in s.racers.indices {
            let r = s.racers[i]
            guard !r.hasLeft, r.finishTime == nil, r.kart.air == 0, r.kart.fall == 0, r.kart.spin == 0,
                  r.hazardCooldown == 0 else {
                continue
            }
            if burners.contains(where: { RaceBurner.burns($0, at: r.car.position, step: s.raceSteps) }) {
                RaceItems.hit(i, in: &s, effects: &effects)
                // One flame, one hit: a shield that took it isn't popped again (and a spin-out isn't repeated)
                // while the same flame is still up.
                s.racers[i].hazardCooldown = RaceBurner.litSteps
            }
        }
    }

    /// Sets each kart's slipstream and catch-up (`RaceKart.lift`) from where everyone is. Only while more than one
    /// kart started the race; a finished kart, or one in the air or spinning, gets none.
    static func lift(_ s: inout Racing.State, lapLength: Double) {
        let racing = s.racers.indices.filter { !s.racers[$0].hasLeft && s.racers[$0].finishTime == nil }
        guard s.startedWith > 1, racing.count > 1 || s.finishers > 0 else {
            for i in s.racers.indices { s.racers[i].kart.lift = 0 }
            return
        }
        let leader = s.racers.filter { !$0.hasLeft }.map(\.raceScore).max() ?? 0
        for i in s.racers.indices {
            let r = s.racers[i]
            guard racing.contains(i), r.kart.air == 0, r.kart.spin == 0 else {
                s.racers[i].kart.lift = 0
                continue
            }
            var lift = RaceKart.catchUp(behind: (leader - r.raceScore) * lapLength)
            for j in racing where j != i {
                let o = s.racers[j]
                if RaceKart.inSlipstream(me: r.car.position, heading: r.car.heading, other: o.car.position,
                                         mySpeed: r.car.speed, otherSpeed: o.car.speed) {
                    lift += RaceKart.slipstreamLift
                    break
                }
            }
            s.racers[i].kart.lift = min(lift, RaceKart.maxLift)
        }
    }

    /// Moves every kart with its latest input (neutral once it is a second old; finished karts coast).
    static func drive(_ s: inout Racing.State, course: RaceCourse, effects: inout [GameEffect]) {
        for i in s.racers.indices where !s.racers[i].hasLeft {
            var r = s.racers[i]
            if r.inputAge >= Racing.inputTimeoutSteps {
                r.input = .none
                r.driftHeld = false
            }
            r.inputAge += 1
            let racing = r.finishTime == nil
            let moment = course.scene == nil ? RaceSceneMoment.none
                : RaceSceneMoment(on: s.sceneOn, step: s.raceSteps, lap: r.lap)
            let out = RacePhysics.step(r.car, kart: r.kart, input: racing ? r.input : .none,
                                       drift: racing && r.driftHeld, course: course, segment: r.segment, dt: Racing.dt,
                                       moment: moment)
            r.car = out.car
            r.kart = out.kart
            r.segment = out.segment
            r.offTrack = out.offTrack
            if r.bumpCooldown > 0 { r.bumpCooldown -= 1 }
            if racing && !r.isBot && out.fell {
                effects.append(.haptic(.warning, players: [r.id]))
            } else if racing && !r.isBot && (out.landed || out.bonked) {
                effects.append(.haptic(out.bonked ? .medium : .light, players: [r.id]))
            }
            s.racers[i] = r
        }
    }

    /// Bumper-kart contact between racing karts. Overlapping karts are pushed apart (the lighter one further) and
    /// exchange momentum like bumper cars: the part of the impulse along a kart's nose changes its speed, the rest
    /// becomes knockback that fades over a third of a second, and every contact adds a small sideways shove so
    /// karts never grind together. A real bump makes both noses wobble and buzzes both phones. A Toaster Rocket
    /// spins out whatever it hits (unless it is shielded). Finished karts are ghosts so they never block the line.
    static func collide(_ s: inout Racing.State, effects: inout [GameEffect]) {
        let n = s.racers.count
        guard n > 1 else { return }
        // Plain index loops: no per-step allocation.
        for ia in 0..<(n - 1) where s.racers[ia].collides {
            for ib in (ia + 1)..<n where s.racers[ib].collides {
                // A kart in the air sails over everyone on the ground (two in the air never meet either).
                guard !s.racers[ia].isAirborne && !s.racers[ib].isAirborne else { continue }
                let a = s.racers[ia], b = s.racers[ib]
                guard let hit = bump(BumpBody(car: a.car, kart: a.kart, mass: a.bumpMass),
                                     BumpBody(car: b.car, kart: b.kart, mass: b.bumpMass)) else { continue }
                s.racers[ia].car.position = hit.a.position
                s.racers[ib].car.position = hit.b.position
                hit.a.knock(&s.racers[ia])
                hit.b.knock(&s.racers[ib])
                guard hit.isHard else { continue }
                var buzz: [PlayerID] = []
                for (i, other) in [(ia, ib), (ib, ia)] {
                    if s.racers[i].kart.rocket == 0 && s.racers[i].kart.spin == 0 {
                        s.racers[i].kart.wobble = RaceKart.wobbleSteps
                    }
                    if s.racers[other].kart.rocket > 0 && s.racers[i].kart.rocket == 0 {
                        let rocketSeat = s.racers[other].seat
                        RaceItems.hit(i, in: &s, by: rocketSeat, kind: .rocket, effects: &effects)
                    }
                    if s.racers[i].bumpCooldown == 0 { buzz.append(s.racers[i].id) }
                    s.racers[i].bumpCooldown = bumpBuzzCooldown
                }
                if !buzz.isEmpty { effects.append(.haptic(.medium, players: buzz)) }
            }
        }
    }

    /// Applies a velocity change `dv` to a kart (on the host, in my phone's prediction, or to a rival as my phone
    /// pictures it): `speedShare` of the part along its nose changes its speed, the rest goes into knockback.
    static func knock(_ car: inout CarState, _ kart: inout KartState, by dv: Vec2,
                      speedShare share: Double = speedShare) {
        let forward = car.forward
        let along = dv.dot(forward)
        car.speed = min(max(car.speed + along * share, -RacePhysics.params.maxReverseSpeed), RaceKart.topSpeed)
        var push = kart.push + dv - forward * (along * share)
        let length = push.length
        if length > RaceKart.maxPush { push = push * (RaceKart.maxPush / length) }
        kart.push = push.isFinite ? push : .zero
    }

    /// Updates progress and passes checkpoints in order; crossing the line after the last checkpoint completes a
    /// lap. Backwards driving can never pass a checkpoint (it needs a forward crossing of the next one).
    static func countLaps(_ s: inout Racing.State, track: Track, effects: inout [GameEffect]) {
        for i in s.racers.indices where !s.racers[i].hasLeft && s.racers[i].finishTime == nil {
            var r = s.racers[i]
            let proj = RacePhysics.project(r.car.position, track: track, segment: r.segment)
            r.segment = proj.segmentIndex
            let newProgress = track.progress(atDistance: proj.distanceAlong)
            let before = r.progress
            let after = before + Track.progressDelta(from: before, to: newProgress)   // unwrapped
            r.progress = newProgress
            let target = Double(r.nextCheckpoint) / Double(Racing.checkpoints)
            if before < target && after >= target {
                if r.nextCheckpoint < Racing.checkpoints {
                    r.nextCheckpoint += 1
                } else {
                    completeLap(&r, in: &s, crossingFraction: (target - before) / (after - before), effects: &effects)
                }
            }
            s.racers[i] = r
        }
    }

    /// Lap complete. `crossingFraction` (0…1] is where in this step the line was crossed, so finish times are
    /// accurate to well under a step.
    static func completeLap(_ r: inout Racing.Racer, in s: inout Racing.State, crossingFraction: Double,
                            effects: inout [GameEffect]) {
        let frac = min(max(crossingFraction.isFinite ? crossingFraction : 1, 0), 1)
        let crossTime = (Double(s.raceSteps - 1) + frac) * Racing.dt
        let lapTime = crossTime - r.lapStart
        r.bestLap = min(r.bestLap ?? lapTime, lapTime)
        r.lapStart = crossTime
        r.lap += 1
        r.nextCheckpoint = 1
        // Learn: nobody finishes while the computer players are held back; the last lap goes round again.
        if s.lessonHeld != nil && r.lap >= s.laps { r.lap = max(s.laps - 1, 0) }
        guard r.lap >= s.laps else {
            effects.append(.haptic(.light, players: [r.id]))
            return
        }
        r.finishTime = crossTime
        // A finished kart is a ghost: it drops whatever it was holding and coasts.
        r.item = nil
        r.shield = 0
        r.wantsItem = false
        s.finishers += 1
        effects.append(.haptic(.success, players: [r.id]))
        let name = Racing.name(r.id, in: s)
        if s.startedWith > 1 {
            let place = RaceFormat.ordinal(s.finishers)
            effects.append(.announce("\(name) finishes \(place) in \(RaceFormat.time(crossTime))"))
        }
        if s.closingAt == nil { s.closingAt = s.raceSteps + Racing.closingSteps }
    }

    static func checkEnd(_ s: inout Racing.State, effects: inout [GameEffect]) {
        if s.racers.allSatisfy({ $0.hasLeft || $0.finishTime != nil }) {
            s.phase = .finished
        } else if let closing = s.closingAt, s.raceSteps >= closing {
            s.phase = .finished
            effects.append(.announce("Time's up"))
        } else if s.raceSteps >= Racing.maxRaceSteps {
            s.phase = .finished
            effects.append(.announce("Time's up"))
        }
    }
}
