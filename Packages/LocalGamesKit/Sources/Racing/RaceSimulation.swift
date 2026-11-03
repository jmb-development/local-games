import Foundation
import GameCore
import RealtimeKit

/// The host's fixed-step race simulation (one call = one 1/30 s step). Pure and deterministic: iterates arrays
/// only (never dictionaries), so two hosts fed the same seed and inputs produce identical states.
extension Racing.Racer {
    /// Still on the track and racing (not finished, not gone): only these karts bump, pick up boxes and get hit.
    var collides: Bool { !hasLeft && finishTime == nil }
    /// Flying off a spoon ramp: sails over other karts, marbles and corks.
    var isAirborne: Bool { kart.air > 0 }
    /// High enough in the air to fly over an item box.
    var isAboveBoxes: Bool { kart.airHeight() > 22 }

    /// How heavy the kart is in a bump: its build sets the base (`KartBuild.massFactor`), boosting karts are
    /// heavier, shielded ones heavier still, and a Toaster Rocket shoves everything aside.
    var bumpMass: Double {
        if kart.rocket > 0 { return 5 }
        var m = kart.build.massFactor
        if shield > 0 { m *= 2 }
        if kart.boost > 0 { m *= 1.6 }
        return m
    }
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
            drive(&s, course: course, effects: &effects)
            collide(&s, effects: &effects)
            RaceItems.step(&s, course: course, effects: &effects)
            countLaps(&s, track: course.track, effects: &effects)
            checkEnd(&s, effects: &effects)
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
            let out = RacePhysics.step(r.car, kart: r.kart, input: racing ? r.input : .none,
                                       drift: racing && r.driftHeld, course: course, segment: r.segment, dt: Racing.dt)
            r.car = out.car
            r.kart = out.kart
            r.segment = out.segment
            r.offTrack = out.offTrack
            if r.bumpCooldown > 0 { r.bumpCooldown -= 1 }
            if racing && !r.isBot && (out.landed || out.bonked) {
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
        let radius = RacePhysics.carRadius
        // Plain index loops: no per-step allocation.
        for ia in 0..<(n - 1) where s.racers[ia].collides {
            for ib in (ia + 1)..<n where s.racers[ib].collides {
                // A kart in the air sails over everyone on the ground (two in the air never meet either).
                guard !s.racers[ia].isAirborne && !s.racers[ib].isAirborne else { continue }
                var pa = s.racers[ia].car.position, pb = s.racers[ib].car.position
                let ma = s.racers[ia].bumpMass, mb = s.racers[ib].bumpMass
                guard let contact = Collision.resolveCircles(&pa, radiusA: radius, massA: ma, &pb, radiusB: radius,
                                                             massB: mb),
                      contact.depth > 0 else { continue }
                s.racers[ia].car.position = pa
                s.racers[ib].car.position = pb
                // `normal` points from A to B.
                let nrm = contact.normal
                let va = s.racers[ia].car.velocity + s.racers[ia].kart.push
                let vb = s.racers[ib].car.velocity + s.racers[ib].kart.push
                let closing = (va - vb).dot(nrm)
                if closing > 0 {
                    let j = (1 + restitution) * closing / (1 / ma + 1 / mb)
                    knock(&s.racers[ia], by: nrm * (-j / ma))
                    knock(&s.racers[ib], by: nrm * (j / mb))
                }
                knock(&s.racers[ia], by: nrm * (-shove / ma), speedShare: 0)
                knock(&s.racers[ib], by: nrm * (shove / mb), speedShare: 0)
                guard closing > bumpSpeed else { continue }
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

    /// Applies a velocity change `dv` to a kart: `speedShare` of the part along its nose changes its speed, the
    /// rest goes into knockback.
    static func knock(_ r: inout Racing.Racer, by dv: Vec2, speedShare share: Double = speedShare) {
        let forward = r.car.forward
        let along = dv.dot(forward)
        r.car.speed = min(max(r.car.speed + along * share, -RacePhysics.params.maxReverseSpeed), RaceKart.topSpeed)
        var push = r.kart.push + dv - forward * (along * share)
        let length = push.length
        if length > RaceKart.maxPush { push = push * (RaceKart.maxPush / length) }
        r.kart.push = push.isFinite ? push : .zero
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
        guard r.lap >= Racing.laps else {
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
            effects.append(.announce("Time's up!"))
        } else if s.raceSteps >= Racing.maxRaceSteps {
            s.phase = .finished
            effects.append(.announce("Time's up!"))
        }
    }
}
