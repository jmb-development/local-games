import Foundation
import GameCore
import RealtimeKit

/// The host's fixed-step race simulation (one call = one 1/30 s step). Pure and deterministic: iterates arrays
/// only (never dictionaries), so two hosts fed the same seed and inputs produce identical states.
extension Racing.Racer {
    /// Still on the track and racing (not finished, not gone): only these cars bump each other.
    var collides: Bool { !hasLeft && finishTime == nil }
}

enum RaceSimulation {
    static func step(_ s: inout Racing.State, track: Track, effects: inout [GameEffect]) {
        switch s.phase {
        case .finished:
            return
        case .countdown:
            s.countdownSteps -= 1
            for i in s.racers.indices { s.racers[i].inputAge += 1 }
            if s.countdownSteps <= 0 {
                s.countdownSteps = 0
                s.phase = .racing
                effects.append(.haptic(.medium, players: []))
            }
        case .racing:
            s.raceSteps += 1
            drive(&s, track: track)
            collide(&s)
            countLaps(&s, track: track, effects: &effects)
            checkEnd(&s, effects: &effects)
        }
    }

    /// Moves every car with its latest input (neutral once it is a second old; finished cars coast).
    static func drive(_ s: inout Racing.State, track: Track) {
        for i in s.racers.indices where !s.racers[i].hasLeft {
            var r = s.racers[i]
            if r.inputAge >= Racing.inputTimeoutSteps { r.input = .none }
            r.inputAge += 1
            let input = r.finishTime == nil ? r.input : .none
            let out = RacePhysics.step(r.car, input: input, track: track, segment: r.segment, dt: Racing.dt)
            r.car = out.car
            r.segment = out.segment
            r.offTrack = out.offTrack
            s.racers[i] = r
        }
    }

    /// Equal-mass circle separation between racing cars. A car driving into another loses some speed.
    /// Finished cars are ghosts so they never block the line.
    static func collide(_ s: inout Racing.State) {
        let n = s.racers.count
        guard n > 1 else { return }
        let radius = RacePhysics.carRadius
        // Plain index loops: no per-step allocation.
        for ia in 0..<(n - 1) where s.racers[ia].collides {
            for ib in (ia + 1)..<n where s.racers[ib].collides {
                var pa = s.racers[ia].car.position, pb = s.racers[ib].car.position
                guard let contact = Collision.resolveCircles(&pa, radiusA: radius, &pb, radiusB: radius),
                      contact.depth > 0 else { continue }
                s.racers[ia].car.position = pa
                s.racers[ib].car.position = pb
                // `normal` points from A to B: A is ramming if it moves along it, B if it moves against it.
                if s.racers[ia].car.velocity.dot(contact.normal) > 0 { s.racers[ia].car.speed *= 0.85 }
                if s.racers[ib].car.velocity.dot(contact.normal) < 0 { s.racers[ib].car.speed *= 0.85 }
            }
        }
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
        s.finishers += 1
        effects.append(.haptic(.success, players: [r.id]))
        let name = Racing.name(r.id, in: s)
        if s.startedWith > 1 {
            let place = RaceFormat.ordinal(s.finishers)
            effects.append(.announce("🏁 \(name) finishes \(place) in \(RaceFormat.time(crossTime))"))
        }
        if s.closingAt == nil { s.closingAt = s.raceSteps + Racing.closingSteps }
    }

    static func checkEnd(_ s: inout Racing.State, effects: inout [GameEffect]) {
        if s.racers.allSatisfy({ $0.hasLeft || $0.finishTime != nil }) {
            s.phase = .finished
        } else if let closing = s.closingAt, s.raceSteps >= closing {
            s.phase = .finished
            effects.append(.announce("⏱️ Time's up!"))
        } else if s.raceSteps >= Racing.maxRaceSteps {
            s.phase = .finished
            effects.append(.announce("⏱️ Time's up!"))
        }
    }
}
