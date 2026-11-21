import Foundation
import GameCore
import RealtimeKit

/// What a scene does to karts, run by the host once a step after the karts have driven (`RaceSimulation.step`):
/// events coming on, platforms carrying karts, karts dropping off open edges and into gaps, and timed hazards
/// catching karts. Falling never knocks anyone out: giant kitchen tongs put the kart back on the road after
/// about two seconds (`fallSteps`), a little further on if it fell into a gap.
public enum RaceSceneRules {
    // MARK: Falling

    /// Steps of dropping out of sight after going over the edge.
    public static let dropSteps = 18
    /// Steps of the tongs lowering the kart back onto the road.
    public static let liftSteps = 42
    /// A whole fall, from going over the edge to driving again (2 s).
    public static var fallSteps: Int { dropSteps + liftSteps }
    /// How far past a gap's far end the tongs put a kart down.
    public static let clearAfterGap: Double = 40
    /// How far down the kart drops before the tongs pick it up (drawn, faded out).
    public static let dropDepth: Double = 70
    /// How high the tongs carry it in from.
    public static let liftHeight: Double = 55

    /// The height to draw a falling kart at (below the road while dropping, above it while the tongs lower it), with
    /// `left` steps of the fall to go, `partial` of a step on.
    public static func fallHeight(left: Int, partial: Double = 0) -> Double {
        let remaining = Double(left) - min(max(partial, 0), 1)
        guard remaining > 0 else { return 0 }
        if remaining > Double(liftSteps) {
            let t = (Double(fallSteps) - remaining) / Double(dropSteps)
            return -dropDepth * t * t
        }
        let u = remaining / Double(liftSteps)
        return liftHeight * u * u * (3 - 2 * u)
    }

    /// How see-through to draw a falling kart (1 = solid): it fades as it drops and comes back in the tongs.
    public static func fallOpacity(left: Int) -> Double {
        guard left > 0 else { return 1 }
        if left > liftSteps {
            let t = Double(fallSteps - left) / Double(dropSteps)
            return max(0, 1 - t * 1.2)
        }
        return min(1, Double(liftSteps - left) / 6)
    }

    // MARK: The host's step

    /// The scene's step: events coming on, then timed hazards catching karts. (Platforms carrying karts and karts
    /// dropping off edges are part of the kart's own physics, `RacePhysics.kartStep`, so my phone predicts them
    /// exactly as the host runs them.) Does nothing on a course without a scene.
    static func step(_ s: inout Racing.State, course: RaceCourse, effects: inout [GameEffect]) {
        guard let scene = course.scene else { return }
        setOffEvents(&s, scene: scene)
        guard !scene.traps.isEmpty else { return }
        let step = Double(s.raceSteps)
        let moment = RaceSceneMoment(on: s.sceneOn, step: s.raceSteps)
        for i in s.racers.indices {
            let r = s.racers[i]
            // A kart flying over a hazard, or falling, is safe; one already caught waits for the next go.
            guard r.collides, r.kart.fall == 0, r.kart.air == 0, r.hazardCooldown == 0 else { continue }
            for trap in scene.traps where scene.phase(trap, step: step, events: moment).phase == .acting {
                guard scene.covers(trap, r.car.position) else { continue }
                catchKart(i, by: trap, in: &s, course: course, effects: &effects)
                break
            }
        }
    }

    /// Sets off any event whose lap the leader has just started.
    static func setOffEvents(_ s: inout Racing.State, scene: RaceSceneCourse) {
        guard !scene.scene.events.isEmpty else { return }
        if s.sceneOn.count != scene.scene.events.count {
            s.sceneOn = Array(repeating: nil, count: scene.scene.events.count)
        }
        let leaderLap = (s.racers.filter { !$0.hasLeft }.map(\.lap).max() ?? 0) + 1
        for (e, event) in scene.scene.events.enumerated() where s.sceneOn[e] == nil {
            let lap = s.sceneLaps.indices.contains(e) ? s.sceneLaps[e] : event.laps.lowerBound
            if leaderLap >= lap { s.sceneOn[e] = s.raceSteps + max(0, event.warn) }
        }
    }

    /// Picks which lap each of `scene`'s events comes on (`Event.laps`, clamped to the race's laps).
    static func pickEventLaps(_ s: inout Racing.State, scene: RaceScene?) {
        s.sceneOn = []
        s.sceneLaps = []
        guard let scene, !scene.events.isEmpty else { return }
        s.sceneOn = Array(repeating: nil, count: scene.events.count)
        s.sceneLaps = scene.events.map { e in
            let low = min(max(e.laps.lowerBound, 1), s.laps), high = min(max(e.laps.upperBound, low), s.laps)
            return Int.random(in: low...high, using: &s.rng)
        }
    }

    /// Hazard `trap` catches kart `i`: a Jelly Shield takes it, a Toaster Rocket shrugs it off, otherwise it
    /// spins, shoves, tosses or slows the kart. Either way the kart can't be caught again until this go of the
    /// hazard is over.
    static func catchKart(_ i: Int, by trap: RaceSceneCourse.Trap, in s: inout Racing.State, course: RaceCourse,
                          effects: inout [GameEffect]) {
        s.racers[i].hazardCooldown = trap.hazard.active + 4
        guard s.racers[i].kart.rocket == 0 else { return }
        switch trap.hazard.effect {
        case .spin:
            RaceItems.hit(i, in: &s, effects: &effects)
        case .slow:
            RaceItems.hit(i, in: &s, sticky: true, effects: &effects)
        case let .knock(speed):
            if s.racers[i].shield > 0 {
                s.racers[i].shield = 0
                effects.append(.haptic(.light, players: [s.racers[i].id]))
                return
            }
            var k = s.racers[i].kart
            let p = s.racers[i].car.position
            var direction: Vec2
            if speed == 0 {
                direction = (p - trap.center).normalized
                if !direction.isFinite || direction.length < 0.5 { direction = Vec2(angle: trap.heading).perpendicular }
            } else {
                let d = course.track.closestPoint(to: p).distanceAlong
                direction = course.track.direction(atDistance: d).perpendicular * (speed > 0 ? 1 : -1)
            }
            let strength = speed == 0 ? RaceKart.maxPush : min(abs(speed), RaceKart.maxPush * 1.6)
            k.push = direction * strength
            k.wobble = RaceKart.wobbleSteps
            k.drift = 0
            k.driftSide = 0
            k.boost = 0
            s.racers[i].kart = k
            effects.append(.haptic(.heavy, players: [s.racers[i].id]))
        case let .toss(steps):
            if s.racers[i].shield > 0 {
                s.racers[i].shield = 0
                effects.append(.haptic(.light, players: [s.racers[i].id]))
                return
            }
            let hop = min(max(steps, 6), 40)
            s.racers[i].kart.air = hop
            s.racers[i].kart.airSteps = hop
            s.racers[i].kart.drift = 0
            s.racers[i].kart.driftSide = 0
            effects.append(.haptic(.heavy, players: [s.racers[i].id]))
        }
    }
}
