import Foundation
import GameCore
import RealtimeKit

/// Real-time kart racer for 1–6 phones (solo = time trial), shown in a 3D chase view with a minimap, on twelve
/// household-themed classic circuits or a freshly generated one.
///
/// The host simulates at 30 Hz with fixed steps (`FixedStep` in `State`), so the race is deterministic for a given
/// seed and input sequence. Every step it moves karts with `RacePhysics` (driving, drifts and mini-boosts, boost
/// pads, rocket starts, spin-outs, knockback), bumps touching karts like bumper cars (`RaceSimulation.collide`),
/// runs the items (`RaceItems`: boxes, uses, corks, syrup, marbles), counts laps through four checkpoints, and the
/// public view is a compact full snapshot. The circuit itself (road, pads, boxes, look) rides along in small
/// rotating pieces (`RaceCircuit`), so every phone races on exactly the host's road whatever build it runs.
/// Clients interpolate other karts ~100 ms in the past and predict their own kart with the same kart physics (see
/// `RaceClient`, `CarPredictor`).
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
    /// While racing, a piece of the circuit rides on every this-many-th public view (every view during the
    /// countdown), so a phone that joins late still gets the whole circuit within a couple of seconds.
    public static let circuitStride = 3
    /// How long (steps) a "who hit whom" event stays in the public view, so a lost snapshot can't lose it.
    public static let hitEventSteps = 45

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
        /// Drift, boosts, spin-out, wobble and knockback (shared with the client's prediction).
        public var kart = KartState()
        /// The item waiting to be used.
        public var item: RaceItem?
        /// Steps of Jelly Shield left.
        public var shield: Int = 0
        /// The highest "use item" press count seen from this player (the count rides on every input, so a lost
        /// packet can never lose a press).
        public var usesSeen: Int = 0
        /// A press arrived: use the item on the next step.
        public var wantsItem = false
        /// Steps until a bump may buzz this player's phone again.
        public var bumpCooldown: Int = 0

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
        /// The circuit (a classic or a generated one), exactly as it is sent to every phone.
        public var circuit: RaceCircuit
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
        /// Item boxes are out (not in a time trial).
        public var itemsOn = true
        /// Per item box (`RaceCourse.boxes`): steps until it comes back (0 = there).
        public var boxes: [Int] = []
        /// Corks and syrup in flight.
        public var shots: [RaceShot] = []
        /// Marbles on the road.
        public var traps: [RaceTrap] = []
        /// Recent item hits, for the "Ava corked Ben" announcements (dropped after `hitEventSteps`).
        public var hits: [RaceHit] = []
        /// Number of the next hit event.
        public var nextHit: Int = 1

        /// The circuit's id. Setting it switches to this phone's build of that circuit.
        public var trackID: RaceTrackID {
            get { circuit.id }
            set { circuit = RaceCircuit.local(newValue) }
        }
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Controls, each clamped to -1…1. `seq` increases with every send (0 = unnumbered); it is echoed in the
        /// sender's private view so the client can measure its round-trip time for prediction. `uses` counts every
        /// "use item" press the phone has made (it only ever goes up, and rides on every input, so a dropped
        /// packet just delays a press instead of losing it); phones that predate items leave it out.
        case input(steer: Double, throttle: Double, seq: Int = 0, uses: Int? = nil)
    }

    /// A Cork Shot or Syrup Storm in the snapshot.
    public struct ShotView: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var heading: Double
        public var kind: RaceShot.Kind
        /// Syrup: steps until it lands.
        public var landsIn: Int?

        enum CodingKeys: String, CodingKey { case x, y, heading = "h", kind = "k", landsIn = "t" }

        public var position: Vec2 { Vec2(x, y) }
    }

    /// "Who hit whom" in the snapshot: shown on every phone as a short toast with both avatars.
    public struct HitView: Codable, Sendable, Equatable, Identifiable {
        /// Increases with every hit in the match (phones show each one once).
        public var id: Int
        /// Who fired the item (or drove the rocket); nil when nobody can be named.
        public var by: PlayerID?
        /// Who was hit.
        public var to: PlayerID
        /// What hit them (`RaceHit.Kind` raw value; unknown kinds read as a plain hit).
        public var kind: Int
        /// True when a Jelly Shield took the hit instead.
        public var blocked: Bool?

        enum CodingKeys: String, CodingKey { case id = "n", by = "b", to = "v", kind = "k", blocked = "s" }

        public init(id: Int, by: PlayerID?, to: PlayerID, kind: RaceHit.Kind, blocked: Bool = false) {
            self.id = id; self.by = by; self.to = to; self.kind = kind.rawValue
            self.blocked = blocked ? true : nil
        }

        public var hitKind: RaceHit.Kind? { RaceHit.Kind(rawValue: kind) }
        public var wasBlocked: Bool { blocked == true }
    }

    /// A marble on the road in the snapshot.
    public struct TrapView: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double

        public var position: Vec2 { Vec2(x, y) }
    }

    /// One car in the snapshot. Short JSON keys (and kart extras left out while they are zero) keep 6 cars plus
    /// items well under 2 KB.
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
        // Kart extras (nil while zero; see `KartState`).
        public var boost: Int?
        public var rocket: Int?
        public var spin: Int?
        public var sticky: Int?
        public var wobble: Int?
        /// Drift steps, signed by side (negative = drifting left).
        public var drift: Int?
        public var pushX: Double?
        public var pushY: Double?
        public var launch: Int?
        /// The item this kart is holding.
        public var item: RaceItem?
        /// Steps of Jelly Shield left.
        public var shield: Int?

        enum CodingKeys: String, CodingKey {
            case id = "i", x, y, heading = "h", speed = "s", lap = "l", progress = "p", place = "r", finishTime = "f"
            case boost = "b", rocket = "rk", spin = "sp", sticky = "st", wobble = "wb", drift = "d", pushX = "kx",
                 pushY = "ky", launch = "ln", item = "it", shield = "sh"
        }

        public init(id: PlayerID, x: Double, y: Double, heading: Double, speed: Double, lap: Int, progress: Double,
                    place: Int, finishTime: Double? = nil, kart: KartState = .none, item: RaceItem? = nil,
                    shield: Int = 0) {
            self.id = id; self.x = x; self.y = y; self.heading = heading; self.speed = speed
            self.lap = lap; self.progress = progress; self.place = place; self.finishTime = finishTime
            self.item = item
            self.shield = shield > 0 ? shield : nil
            self.kart = kart
        }

        public var position: Vec2 { Vec2(x, y) }
        public var carState: CarState { CarState(position: position, heading: heading, speed: speed) }
        public var isFinished: Bool { finishTime != nil }
        public var isShielded: Bool { (shield ?? 0) > 0 }

        /// The kart extras as the physics uses them (zeros where the snapshot left them out).
        public var kart: KartState {
            get {
                var k = KartState()
                k.boost = max(0, boost ?? 0)
                k.rocket = max(0, rocket ?? 0)
                k.spin = max(0, spin ?? 0)
                k.sticky = max(0, sticky ?? 0)
                k.wobble = max(0, wobble ?? 0)
                let d = drift ?? 0
                k.drift = abs(d)
                k.driftSide = d > 0 ? 1 : (d < 0 ? -1 : 0)
                let push = Vec2(pushX ?? 0, pushY ?? 0)
                k.push = push.isFinite ? push : .zero
                k.launch = max(0, launch ?? 0)
                return k
            }
            set {
                func opt(_ v: Int) -> Int? { v != 0 ? v : nil }
                boost = opt(newValue.boost)
                rocket = opt(newValue.rocket)
                spin = opt(newValue.spin)
                sticky = opt(newValue.sticky)
                wobble = opt(newValue.wobble)
                drift = opt(newValue.driftSide.signum() * max(newValue.drift, 1))
                let px = Racing.round1(newValue.push.x), py = Racing.round1(newValue.push.y)
                pushX = px != 0 || py != 0 ? px : nil
                pushY = px != 0 || py != 0 ? py : nil
                launch = opt(newValue.launch)
            }
        }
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
        /// The circuit's id (a phone shows its own build of it until the host's copy has arrived).
        public var trackID: RaceTrackID
        public var laps: Int
        /// Seconds left for the others once someone has finished.
        public var closing: Double?
        /// Cars still in the race, in seat order.
        public var cars: [CarView]
        /// Item boxes currently taken (bit `i` = `RaceCourse.boxes[i]`); nil when all are there.
        public var boxesTaken: Int?
        /// Corks and syrup in flight (nil when none).
        public var shots: [ShotView]?
        /// Marbles on the road (nil when none).
        public var traps: [TrapView]?
        /// True in a time trial: no item boxes.
        public var noItems: Bool?
        /// One piece of the host's circuit (see `Racing.circuitChunk`); nil on most views.
        public var circuit: RaceCircuit.Chunk? = nil
        /// Item hits of the last moment (nil when none).
        public var hits: [HitView]? = nil

        enum CodingKeys: String, CodingKey {
            case tick = "t", phase = "ph", countdown = "cd", raceTime = "rt", trackID = "tr", laps = "n",
                 closing = "cl", cars = "c", boxesTaken = "bx", shots = "pj", traps = "tp", noItems = "ni",
                 circuit = "cs", hits = "hx"
        }

        public func car(_ id: PlayerID) -> CarView? { cars.first { $0.id == id } }

        /// True when item box `index` is on the road right now.
        public func hasBox(_ index: Int) -> Bool {
            noItems != true && index >= 0 && index < Int.bitWidth - 1 && ((boxesTaken ?? 0) >> index) & 1 == 0
        }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        public var bestLap: Double?
        public var place: Int?
        /// Latest input `seq` the host has received from this player.
        public var ack: Int
        /// The highest "use item" press count the host has seen from this player (a rebuilt race screen continues
        /// counting from here); nil before the first press.
        public var uses: Int?

        public init(bestLap: Double? = nil, place: Int? = nil, ack: Int = 0, uses: Int? = nil) {
            self.bestLap = bestLap; self.place = place; self.ack = ack; self.uses = uses
        }
    }

    // MARK: Info

    public static let info = GameInfo(
        id: "racing",
        title: "Racing",
        tagline: "Kart round giant kitchen tables — first to finish 3 laps wins!",
        rules: """
        Everyone races little karts round the same track — a breakfast table, a toy box, a bubble bath and lots more. Finish 3 laps before anyone else to win! Playing on your own? It's a time trial — try to beat your best time.

        Your kart drives forward by itself. Hold the left arrow at the bottom-left of the screen to turn left and the right arrow at the bottom-right to turn right. Hold Brake to slow down — keep holding it to back up. You can also switch on tilt steering. The little map in the corner shows where everyone is.

        Wait for 3-2-1-GO! Hold Brake during the countdown and let go right at GO for a rocket start. Stay on the road: off it your kart slows right down.

        Drift for a boost: hold a turn at full speed and your kart slides round the bend with sparks flying from its wheels. The longer you hold it, the bigger the sparks — blue, then orange, then purple. Straighten up to let go and zoom! Driving over a glowing arrow pad gives you a boost too.

        Drive through a gift-wrapped sugar cube to get an item, then tap the item button to use it. Pepper Puff is a quick boost. Jelly Shield blocks the next hit. Marble Drop leaves a marble behind you. Cork Shot fires at the kart ahead. Syrup Storm slows down whoever is in front. Toaster Rocket is a huge boost nothing can stop. Karts near the back get the best items!

        Karts bump like bumper cars: the faster one wins, and boosting or shielded karts push hardest. Get hit by an item and you spin for a moment — then off you go again.

        A lap only counts if you drive the whole way round in the right direction. When the first kart finishes, everyone else has 20 seconds to cross the line.
        """,
        symbol: "flag.checkered",
        categories: [.realtime, .kids, .solo],
        minPlayers: 1, maxPlayers: 6, minimumAge: 6, estimatedMinutes: 5,
        tickRate: Racing.stepRate, sendsViewsUnreliably: true, sendsActionsUnreliably: true)

    // MARK: Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        let trackID = RaceTracks.pick(using: &rng)
        let circuit = RaceCircuit.local(trackID)
        let track = RaceCourse.course(for: circuit).track
        let racers = players.enumerated().map { seat, player -> Racer in
            let pose = RaceGrid.pose(slot: seat, track: track)
            let proj = track.closestPoint(to: pose.position)
            return Racer(id: player.id, seat: seat,
                         car: CarState(position: pose.position, heading: pose.heading, speed: 0),
                         segment: proj.segmentIndex, progress: track.progress(atDistance: proj.distanceAlong))
        }
        var state = State(rng: rng,
                          names: Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
                          circuit: circuit, racers: racers, startedWith: players.count)
        state.itemsOn = players.count > 1
        state.boxes = Array(repeating: 0, count: state.itemsOn ? circuit.boxes.count : 0)
        if racers.isEmpty { state.phase = .finished }
        return state
    }

    // MARK: Reduce

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.input(steer, throttle, seq, uses), from: player):
            guard state.phase != .finished else { throw GameError.gameOver }
            guard let i = state.racers.firstIndex(where: { $0.id == player && !$0.hasLeft }) else {
                throw GameError("You're not driving in this race")
            }
            guard steer.isFinite, throttle.isFinite else { throw GameError("Those controls didn't make sense") }
            guard seq >= 0, (uses ?? 0) >= 0 else { throw GameError("Those controls arrived scrambled") }
            let last = state.racers[i].lastSeq
            // A late, out-of-order input is simply stale: ignore it quietly (no toast).
            if seq != 0 && seq < last && last - seq <= staleInputWindow { return [] }
            state.racers[i].input = CarInput(steer: steer, throttle: throttle)
            state.racers[i].inputAge = 0
            if let uses {
                let restarted = seq != 0 && seq < last
                if uses > state.racers[i].usesSeen {
                    // A new press (also from a rebuilt race screen: it only sends a count once it has caught up
                    // with ours, so anything above it is a real tap).
                    state.racers[i].usesSeen = uses
                    if state.phase == .racing { state.racers[i].wantsItem = true }
                } else if restarted || uses < state.racers[i].usesSeen {
                    // An older phone's rebuilt race screen counting afresh: take its count as the new baseline.
                    state.racers[i].usesSeen = uses
                }
            }
            if seq != 0 { state.racers[i].lastSeq = seq }   // newer, or a restarted sequence
            return []

        case let .tick(elapsed):
            guard state.phase != .finished else { return [] }
            let steps = state.stepper.advance(by: elapsed).steps
            guard steps > 0 else { return [] }
            let course = RaceCourse.course(for: state.circuit)
            var effects: [GameEffect] = []
            for _ in 0..<steps {
                RaceSimulation.step(&state, course: course, effects: &effects)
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
                    place: places[r.id] ?? 0, finishTime: r.finishTime.map(round2), kart: r.kart, item: r.item,
                    shield: r.shield)
        }
        var taken = 0
        for (i, wait) in state.boxes.enumerated() where wait > 0 && i < Int.bitWidth - 1 { taken |= 1 << i }
        let shots = state.shots.map { s in
            ShotView(x: round1(s.position.x), y: round1(s.position.y), heading: round2(s.heading), kind: s.kind,
                     landsIn: s.kind == .syrup ? max(0, RaceItems.syrupFallSteps - s.age) : nil)
        }
        let traps = state.traps.map { TrapView(x: round1($0.position.x), y: round1($0.position.y)) }
        let hits = state.hits.map { hit in
            HitView(id: hit.id, by: hit.by.flatMap { seat in state.racers.first { $0.seat == seat }?.id },
                    to: hit.victim, kind: hit.kind, blocked: hit.blocked)
        }
        var view = PublicView(
            tick: state.stepper.tick, phase: state.phase,
            countdown: state.phase == .countdown ? round2(Double(state.countdownSteps) * dt) : 0,
            raceTime: round2(Double(state.raceSteps) * dt), trackID: state.trackID, laps: laps,
            closing: state.closingAt.map { round2(Double(max(0, $0 - state.raceSteps)) * dt) },
            cars: cars, boxesTaken: taken != 0 ? taken : nil, shots: shots.isEmpty ? nil : shots,
            traps: traps.isEmpty ? nil : traps, noItems: state.itemsOn ? nil : true)
        view.circuit = circuitChunk(state)
        view.hits = hits.isEmpty ? nil : hits
        return view
    }

    /// The piece of the circuit that rides on this step's public view: one per view during the countdown, one
    /// every `circuitStride` views after that, going round all of them in turn.
    static func circuitChunk(_ state: State) -> RaceCircuit.Chunk? {
        let chunks = state.circuit.chunks
        guard !chunks.isEmpty else { return nil }
        let stride = state.phase == .countdown ? 1 : circuitStride
        let tick = max(0, state.stepper.tick)
        guard tick % stride == 0 else { return nil }
        return chunks[(tick / stride) % chunks.count]
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let r = state.racers.first(where: { $0.id == player && !$0.hasLeft }) else { return PrivateView() }
        let place = liveOrder(state).firstIndex { $0.id == player }.map { $0 + 1 }
        return PrivateView(bestLap: r.bestLap.map(round2), place: place, ack: r.lastSeq,
                           uses: r.usesSeen > 0 ? r.usesSeen : nil)
    }

    /// Rounds to 2 decimals; non-finite values become 0 (`GameCoding` cannot encode NaN/∞).
    static func round2(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = (v * 100).rounded() / 100
        return r == 0 ? 0 : r   // no "-0"
    }

    /// Rounds to 1 decimal, like `round2`.
    static func round1(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = (v * 10).rounded() / 10
        return r == 0 ? 0 : r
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
                detail = "DNF — lap \(min(r.lap + 1, laps)) of \(laps)"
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
        // Nobody crossed the line in time (the 10-minute safety net): the leader takes it.
        if first.finishTime == nil { return "Time's up — \(winner) was leading" }
        return "\(winner) wins!"
    }
}
