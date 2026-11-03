import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// A simple driver that follows the centreline: steer toward a point ahead, ease off in tight turns.
func autopilot(_ car: Racing.CarView, track: Track, lookAhead: Double = 110) -> (steer: Double, throttle: Double) {
    let proj = track.closestPoint(to: car.position)
    let target = track.point(atDistance: proj.distanceAlong + lookAhead)
    let diff = AngleMath.shortestDifference(from: car.heading, to: (target - car.position).angle)
    let steer = min(max(diff * 3, -1), 1)
    return (steer, abs(diff) > 0.5 ? 0.5 : 1)
}

extension GameSimulator where G == Racing {
    /// A match where everyone votes "Random" at once: a single race on the seed's random circuit, exactly as a
    /// match started before there was a setup vote (no random numbers are drawn for a unanimous vote).
    static func quickRace(players: [PlayerInfo], seed: UInt64 = 42) -> GameSimulator<Racing> {
        var sim = GameSimulator<Racing>(players: players, seed: seed)
        for id in sim.ids where sim.state.phase == .setup { try! sim.send(.choose(.random), as: id) }
        return sim
    }

    static func quickRace(playerCount: Int, seed: UInt64 = 42) -> GameSimulator<Racing> {
        quickRace(players: .sample(playerCount), seed: seed)
    }

    /// One 1/30 s tick.
    mutating func step(_ count: Int = 1) throws {
        for _ in 0..<count { try tick(Racing.dt) }
    }

    /// Runs the countdown out.
    mutating func skipCountdown() throws {
        try step(Racing.countdownSteps)
    }

    /// Drives every listed (or every remaining) car with the autopilot for up to `maxSteps` steps, or until `until`.
    mutating func autodrive(_ drivers: [PlayerID]? = nil, maxSteps: Int = 6000,
                            until: (Racing.PublicView) -> Bool = { _ in false }) throws {
        let track = RaceTracks.track(publicView().trackID)
        for _ in 0..<maxSteps {
            let view = publicView()
            if isOver || until(view) { return }
            for car in view.cars where drivers?.contains(car.id) ?? true {
                let (steer, throttle) = autopilot(car, track: track)
                try send(.input(steer: steer, throttle: throttle), as: car.id)
            }
            try step()
        }
    }

    func racer(_ id: PlayerID) -> Racing.Racer { state.racers.first { $0.id == id }! }
}

/// A bare racing state on `trackID` for unit-testing the simulation pieces directly.
func makeState(players: Int = 2, trackID: RaceTrackID = 0) -> Racing.State {
    var s = Racing.initialState(players: .sample(players), seed: 1)
    let track = RaceTracks.track(trackID)
    s.trackID = trackID
    for i in s.racers.indices {
        let pose = RaceGrid.pose(slot: i, track: track)
        let proj = track.closestPoint(to: pose.position)
        s.racers[i].car = CarState(position: pose.position, heading: pose.heading, speed: 0)
        s.racers[i].segment = proj.segmentIndex
        s.racers[i].progress = track.progress(atDistance: proj.distanceAlong)
    }
    s.phase = .racing
    s.countdownSteps = 0
    return s
}

/// Seeds that pick each classic track (found by scanning, so the tests cover every circuit).
func seed(forTrack id: RaceTrackID) -> UInt64 {
    for seed in UInt64(1)...2000 where Racing.initialState(players: .sample(1), seed: seed).trackID == id { return seed }
    fatalError("no seed picks track \(id)")
}

/// `Racing.initialState` with everyone having voted "Random" (the countdown of a single race).
func quickState(players: Int, seed: UInt64) -> Racing.State {
    var s = Racing.initialState(players: .sample(players), seed: seed)
    for r in s.racers where s.phase == .setup { _ = try! Racing.reduce(&s, .action(.choose(.random), from: r.id)) }
    return s
}
