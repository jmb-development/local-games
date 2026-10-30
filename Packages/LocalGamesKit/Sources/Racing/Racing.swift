import Foundation
import GameCore
import RealtimeKit

/// Real-time arcade racer for 1–6 phones (solo = time trial), shown in a 3D chase view or a 2D top-down view.
///
/// The host simulates at 30 Hz with fixed steps (`FixedStep` in `State`), so the race is deterministic for a given
/// seed and input sequence. Every step it moves cars with `RacePhysics`, separates touching cars, counts laps
/// through four checkpoints, and the public view is a compact full snapshot. Clients interpolate other cars ~100 ms
/// in the past and predict their own car (see `RaceClient`).
public enum Racing: GameDefinition {
    // MARK: Constants

    /// Laps to win.
    public static let laps = 3
    /// Host simulation rate (steps per second) — also `info.tickRate`.
    public static let stepRate: Double = 30
    /// Seconds per simulation step.
    public static let dt: Double = 1 / stepRate
    /// "3-2-1" before the start, in steps.
    public static let countdownSteps = 90
    /// How long the others get after the first car finishes, in steps (20 s).
    public static let closingSteps = 600
    /// Safety net so a race can never run forever (10 minutes), in steps.
    public static let maxRaceSteps = 30 * 60 * 10
    /// An input older than this (1 s of silence) is treated as "hands off".
    public static let inputTimeoutSteps = 30
    /// Checkpoints per lap (at 1/4, 1/2, 3/4 and the finish line); they must be passed in order.
    public static let checkpoints = 4
    /// An input whose `seq` is at most this far below the newest one seen is a late, out-of-order copy and is
    /// ignored. Anything further below means the phone restarted its numbering (its race screen was rebuilt), so it
    /// is accepted — otherwise that player could never steer again.
    public static let staleInputWindow = 60

    // MARK: Types

    public enum Phase: String, Codable, Sendable, Hashable {
        case countdown, racing, finished
    }

    /// One car and its driver's race record (host only).
    public struct Racer: Codable, Sendable, Hashable {
        public var id: PlayerID
        public var seat: Int
        public var car: CarState
        public var input: CarInput = .none
        /// Steps since the last input arrived.
        public var inputAge: Int = 0
        /// Highest input sequence number seen (sent back in the private view for latency measurement).
        public var lastSeq: Int = 0
        /// Nearest centreline segment last step (hint for the next projection).
        public var segment: Int
        /// Lap fraction `[0, 1)` last step.
        public var progress: Double
        /// Completed laps.
        public var lap: Int = 0
        /// The checkpoint to pass next, `1...checkpoints` (the last one is the finish line).
        public var nextCheckpoint: Int = 1
        /// Race time when the current lap started.
        public var lapStart: Double = 0
        public var bestLap: Double?
        /// Race time at which the car crossed the line for the last time.
        public var finishTime: Double?
        public var offTrack = false
        public var hasLeft = false

        /// Race distance used for ranking unfinished cars: laps plus progress since the last checkpoint passed
        /// (capped so it never exceeds the next checkpoint before it is really crossed).
        public var raceScore: Double {
            let quarter = 1 / Double(Racing.checkpoints)
            let last = Double(nextCheckpoint - 1) * quarter
            let since = min(max(Track.progressDelta(from: last, to: progress), -quarter), quarter)
            return Double(lap) + last + since
        }
    }

    public struct State: Codable, Sendable, Equatable {
        public var rng: GameRNG
        /// Display names for announcements and headlines.
        public var names: [PlayerID: String]
        /// The circuit (a classic or a generated one).
        public var trackID: RaceTrackID
        public var phase: Phase = .countdown
        public var stepper = FixedStep(rate: Racing.stepRate, maxSteps: 5)
        public var countdownSteps: Int = Racing.countdownSteps
        /// Steps since "GO".
        public var raceSteps: Int = 0
        /// `raceSteps` value at which the race closes (set when the first car finishes).
        public var closingAt: Int?
        /// Every car in seat order (cars of players who left stay, flagged `hasLeft`, for the standings).
        public var racers: [Racer]
        /// Players at the start.
        public var startedWith: Int
        public var finishers: Int = 0
        /// True when the race ended because too few players were left.
        public var endedByDepartures = false
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Controls, each clamped to -1…1. `seq` increases with every send (0 = unnumbered); it is echoed in the
        /// sender's private view so the client can measure its round-trip time for prediction.
        case input(steer: Double, throttle: Double, seq: Int = 0)
    }

    /// One car in the snapshot. Short JSON keys keep 6 cars well under 1.5 KB.
    public struct CarView: Codable, Sendable, Equatable, Identifiable {
        public var id: PlayerID
        public var x: Double
        public var y: Double
        public var heading: Double
        public var speed: Double
        /// Completed laps.
        public var lap: Int
        /// Lap fraction `[0, 1)`.
        public var progress: Double
        /// Current race position, 1 = leading.
        public var place: Int
        public var finishTime: Double?

        enum CodingKeys: String, CodingKey {
            case id = "i", x, y, heading = "h", speed = "s", lap = "l", progress = "p", place = "r", finishTime = "f"
        }

        public init(id: PlayerID, x: Double, y: Double, heading: Double, speed: Double, lap: Int, progress: Double,
                    place: Int, finishTime: Double? = nil) {
            self.id = id; self.x = x; self.y = y; self.heading = heading; self.speed = speed
            self.lap = lap; self.progress = progress; self.place = place; self.finishTime = finishTime
        }

        public var position: Vec2 { Vec2(x, y) }
        public var carState: CarState { CarState(position: position, heading: heading, speed: speed) }
        public var isFinished: Bool { finishTime != nil }
    }

    /// Full snapshot, re-sent every step.
    public struct PublicView: Codable, Sendable, Equatable {
        /// Simulation step number (strictly increasing for the whole match).
        public var tick: Int
        public var phase: Phase
        /// Seconds left in the countdown (0 once racing).
        public var countdown: Double
        /// Seconds since "GO".
        public var raceTime: Double
        /// The circuit; every phone rebuilds it from this id.
        public var trackID: RaceTrackID
        public var laps: Int
        /// Seconds left for the others once someone has finished.
        public var closing: Double?
        /// Cars still in the race, in seat order.
        public var cars: [CarView]

        enum CodingKeys: String, CodingKey {
            case tick = "t", phase = "ph", countdown = "cd", raceTime = "rt", trackID = "tr", laps = "n",
                 closing = "cl", cars = "c"
        }

        public func car(_ id: PlayerID) -> CarView? { cars.first { $0.id == id } }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        public var bestLap: Double?
        public var place: Int?
        /// Latest input `seq` the host has received from this player.
        public var ack: Int

        public init(bestLap: Double? = nil, place: Int? = nil, ack: Int = 0) {
            self.bestLap = bestLap; self.place = place; self.ack = ack
        }
    }

    // MARK: Info

    public static let info = GameInfo(
        id: "racing",
        title: "Racing",
        tagline: "Zoom round the track — first to finish 3 laps wins!",
        rules: """
        Everyone races little cars around the same track. Finish 3 laps before anyone else to win! Playing on your own? It's a time trial — try to beat your best time.

        Your car drives forward by itself. Hold the left arrow at the bottom-left of the screen to turn left and the right arrow at the bottom-right to turn right — you can slide your thumb across to switch. Hold the brake button in the middle to slow down — keep holding it to back up. You can also switch on tilt steering and steer by tilting your phone like a wheel, and tap 3D / 2D to switch between the chase view and the top-down view.

        Wait for 3-2-1-GO! Then stay on the grey road: on the grass your car slows right down. Bumping into other cars slows you down too, so find a gap and go around.

        A lap only counts if you drive the whole way round in the right direction — cutting corners or driving backwards won't help.

        When the first car crosses the finish line after 3 laps, everyone else has 20 seconds to finish. Cars that don't make it are ranked by how far they got.
        """,
        symbol: "flag.checkered",
        categories: [.realtime, .kids, .solo],
        minPlayers: 1, maxPlayers: 6, minimumAge: 6, estimatedMinutes: 5,
        tickRate: Racing.stepRate, sendsViewsUnreliably: true, sendsActionsUnreliably: true)

    // MARK: Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        let trackID = RaceTracks.pick(using: &rng)
        let track = RaceTracks.track(trackID)
        let racers = players.enumerated().map { seat, player -> Racer in
            let pose = RaceGrid.pose(slot: seat, track: track)
            let proj = track.closestPoint(to: pose.position)
            return Racer(id: player.id, seat: seat,
                         car: CarState(position: pose.position, heading: pose.heading, speed: 0),
                         segment: proj.segmentIndex, progress: track.progress(atDistance: proj.distanceAlong))
        }
        var state = State(rng: rng,
                          names: Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
                          trackID: trackID, racers: racers, startedWith: players.count)
        if racers.isEmpty { state.phase = .finished }
        return state
    }

    // MARK: Reduce

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.input(steer, throttle, seq), from: player):
            guard state.phase != .finished else { throw GameError.gameOver }
            guard let i = state.racers.firstIndex(where: { $0.id == player && !$0.hasLeft }) else {
                throw GameError("You're not driving in this race")
            }
            guard steer.isFinite, throttle.isFinite else { throw GameError("Those controls didn't make sense") }
            guard seq >= 0 else { throw GameError("Those controls arrived scrambled") }
            let last = state.racers[i].lastSeq
            // A late, out-of-order input is simply stale: ignore it quietly (no toast).
            if seq != 0 && seq < last && last - seq <= staleInputWindow { return [] }
            state.racers[i].input = CarInput(steer: steer, throttle: throttle)
            state.racers[i].inputAge = 0
            if seq != 0 { state.racers[i].lastSeq = seq }   // newer, or a restarted sequence
            return []

        case let .tick(elapsed):
            guard state.phase != .finished else { return [] }
            let steps = state.stepper.advance(by: elapsed).steps
            guard steps > 0 else { return [] }
            let track = RaceTracks.track(state.trackID)
            var effects: [GameEffect] = []
            for _ in 0..<steps {
                RaceSimulation.step(&state, track: track, effects: &effects)
                if state.phase == .finished { break }
            }
            return effects

        case let .playerLeft(player):
            guard state.phase != .finished,
                  let i = state.racers.firstIndex(where: { $0.id == player && !$0.hasLeft }) else { return [] }
            state.racers[i].hasLeft = true
            state.racers[i].input = .none
            var effects: [GameEffect] = [.announce("\(name(player, in: state)) left the race")]
            let present = state.racers.filter { !$0.hasLeft }
            if present.isEmpty || (state.startedWith > 1 && present.count < 2) {
                state.phase = .finished
                state.endedByDepartures = true
                // The last driver still here wins (unless someone already finished ahead of them).
                if let survivor = present.first, finalOrder(state).first?.id == survivor.id {
                    effects.append(.haptic(.success, players: [survivor.id]))
                }
            } else if present.allSatisfy({ $0.finishTime != nil }) {
                // Everyone still here has already finished (and had their buzz): just close the race.
                state.phase = .finished
            }
            return effects
        }
    }

    static func name(_ id: PlayerID, in state: State) -> String { state.names[id] ?? "A player" }

    // MARK: Views

    /// Live race order of the cars still in the race: finished cars by time, then by distance, then seat.
    public static func liveOrder(_ state: State) -> [Racer] {
        state.racers.filter { !$0.hasLeft }.sorted(by: raceOrder)
    }

    static func raceOrder(_ a: Racer, _ b: Racer) -> Bool {
        switch (a.finishTime, b.finishTime) {
        case let (ta?, tb?): return ta != tb ? ta < tb : a.seat < b.seat
        case (.some, nil): return true
        case (nil, .some): return false
        case (nil, nil):
            let sa = a.raceScore, sb = b.raceScore
            return sa != sb ? sa > sb : a.seat < b.seat
        }
    }

    public static func publicView(_ state: State) -> PublicView {
        var places: [PlayerID: Int] = [:]
        for (i, r) in liveOrder(state).enumerated() { places[r.id] = i + 1 }
        let cars = state.racers.filter { !$0.hasLeft }.map { r in
            CarView(id: r.id, x: round2(r.car.position.x), y: round2(r.car.position.y),
                    heading: round2(r.car.heading), speed: round2(r.car.speed), lap: r.lap,
                    progress: round2(r.progress) >= 1 ? 0 : round2(r.progress),
                    place: places[r.id] ?? 0, finishTime: r.finishTime.map(round2))
        }
        return PublicView(
            tick: state.stepper.tick, phase: state.phase,
            countdown: state.phase == .countdown ? round2(Double(state.countdownSteps) * dt) : 0,
            raceTime: round2(Double(state.raceSteps) * dt), trackID: state.trackID, laps: laps,
            closing: state.closingAt.map { round2(Double(max(0, $0 - state.raceSteps)) * dt) },
            cars: cars)
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let r = state.racers.first(where: { $0.id == player && !$0.hasLeft }) else { return PrivateView() }
        let place = liveOrder(state).firstIndex { $0.id == player }.map { $0 + 1 }
        return PrivateView(bestLap: r.bestLap.map(round2), place: place, ack: r.lastSeq)
    }

    /// Rounds to 2 decimals; non-finite values become 0 (`GameCoding` cannot encode NaN/∞).
    static func round2(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = (v * 100).rounded() / 100
        return r == 0 ? 0 : r   // no "-0"
    }

    // MARK: Result

    /// Final order: everyone who finished (by time, even if they left afterwards), then cars still racing by
    /// distance, then players who left before finishing.
    static func finalOrder(_ state: State) -> [Racer] {
        let finished = state.racers.filter { $0.finishTime != nil }.sorted(by: raceOrder)
        let running = state.racers.filter { $0.finishTime == nil && !$0.hasLeft }.sorted(by: raceOrder)
        let gone = state.racers.filter { $0.finishTime == nil && $0.hasLeft }.sorted { $0.seat < $1.seat }
        return finished + running + gone
    }

    public static func result(_ state: State) -> GameResult? {
        guard state.phase == .finished else { return nil }
        let order = finalOrder(state)
        var standings: [PlayerStanding] = []
        var rank = 0
        for r in order {
            let detail: String
            if let t = r.finishTime {
                rank += 1
                detail = RaceFormat.time(t)
            } else if r.hasLeft {
                // Everyone who left before finishing shares the last rank.
                if standings.last?.detail != "Left the race" { rank += 1 }
                detail = "Left the race"
            } else {
                rank += 1
                detail = "Lap \(min(r.lap + 1, laps)) of \(laps)"
            }
            standings.append(PlayerStanding(playerID: r.id, rank: rank, detail: detail))
        }
        return GameResult(standings: standings, headline: headline(state, order: order))
    }

    static func headline(_ state: State, order: [Racer]) -> String {
        guard let first = order.first else { return "Race over" }
        let winner = name(first.id, in: state)
        if state.startedWith == 1 {
            if let t = first.finishTime { return "Time trial: \(RaceFormat.time(t))" }
            return first.hasLeft ? "Race abandoned" : "Time's up!"
        }
        if first.hasLeft && first.finishTime == nil { return "Race abandoned" }
        if state.endedByDepartures && first.finishTime == nil { return "\(winner) wins — everyone else left" }
        return "\(winner) wins!"
    }
}
