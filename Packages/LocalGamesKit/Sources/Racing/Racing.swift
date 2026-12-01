import Foundation
import GameCore
import RealtimeKit

/// Real-time kart racer for 1–6 phones (solo = time trial), shown in a 3D chase view with a minimap, on twelve
/// household-themed classic circuits or a freshly generated one.
///
/// A match opens with a quick vote (`RaceSetup`): a four-race cup (`RaceCups`, points for every finish, standings
/// between races, the cup result at the end) or a single race on a chosen or random circuit.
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

    /// Laps to win range from 3 on the longest tracks to 5 on the shortest (`laps(lapLength:)`).
    public static let lapRange = 3...5
    /// How long a race aims to last for a quick driver (seconds).
    public static let raceSeconds = 90.0
    /// A quick driver's average speed round a lap (units per second): the best bots average 245 to 271 on every
    /// classic, near enough the same whatever the corners.
    public static let lapPace = 255.0

    /// Laps for a track whose lap is `lapLength` long: whichever count brings a quick driver nearest a
    /// `raceSeconds` race (a 4,500 lap gets 5, a 5,800 lap 4, a 6,700 lap 3).
    public static func laps(lapLength: Double) -> Int {
        guard lapLength.isFinite, lapLength > 0 else { return lapRange.lowerBound }
        let ideal = (raceSeconds * lapPace / lapLength).rounded()
        return Int(min(max(ideal, Double(lapRange.lowerBound)), Double(lapRange.upperBound)))
    }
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
    /// Time to pick a cup or a circuit before the first race (30 s)...
    public static let setupSteps = 30 * 30
    /// ...cut to this once anyone has voted (12 s), so nobody is kept waiting by a player who wandered off.
    public static let setupAfterVoteSteps = 12 * 30
    /// The cup standings between two races (12 s, or until everyone taps "Next race").
    public static let standingsSteps = 12 * 30

    // MARK: Types

    public enum Phase: String, Codable, Sendable, Hashable {
        /// Before the first race: everyone votes for a cup or a single race.
        case setup
        case countdown, racing
        /// Between two races of a cup: the race result and the running cup points.
        case standings
        case finished
    }

    /// One car and its driver's race record (host only).
    public struct Racer: Codable, Sendable, Hashable {
        public var id: PlayerID
        public var seat: Int
        public var car: CarState
        public var input: CarInput = .none
        /// The Drift button is held (rides on every input with the steering).
        public var driftHeld = false
        /// What this driver's kart is built from (also copied into `kart`, where the physics reads it).
        public var build: KartBuild = .standard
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
        /// Steps before a stove burner (or another timed hazard) can catch this kart again: one flame, one hit,
        /// even when a Jelly Shield took it.
        public var hazardCooldown: Int = 0
        /// A computer player (it doesn't vote and is never waited for).
        public var isBot = false
        /// This player's pick in the setup phase.
        public var vote: RaceChoice?
        /// Tapped "Next race" on the cup standings.
        public var ready = false
        /// Cup points so far.
        public var points = 0
        /// Points from the last race of the cup.
        public var gained = 0
        /// Place in the last race of the cup (0 = left before finishing).
        public var lastPlace = 0
        /// Total race time over the cup so far (a time trial cup is won on this).
        public var cupTime: Double = 0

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
        /// Single race or cup; nil while still being picked.
        public var mode: RaceMode?
        /// The circuit "Random" means, drawn when the match was created (so it is the same track the match would
        /// have raced on before there was a choice).
        public var randomTrack: RaceTrackID = 0
        /// Laps to win this race (`Racing.laps(lapLength:)`, set as it starts).
        public var laps: Int = Racing.lapRange.lowerBound
        /// On a scene track: the lap each scene event comes on (picked at the start), and the race step it is on
        /// from once the leader has set it off (`RaceSceneRules`). Empty elsewhere.
        public var sceneLaps: [Int] = []
        public var sceneOn: [Int?] = []
        /// Steps left in the setup phase or on the cup standings.
        public var waitSteps: Int = 0
        /// The cup race being run, 0-based.
        public var race: Int = 0
        /// A Learn match (`GameSetting.isLesson`): the computer players it is still holding back, until the first
        /// input from any of them (the lesson lets them race). Meanwhile nobody can finish: the last lap goes round
        /// again. Nil in an ordinary match and once they race.
        public var lessonHeld: [PlayerID]?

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
        /// packet just delays a press instead of losing it); phones that predate items leave it out. `drift` is
        /// true while the Drift button is held (left out otherwise).
        case input(steer: Double, throttle: Double, seq: Int = 0, uses: Int? = nil, drift: Bool? = nil)
        /// Setup phase: vote for a cup, a circuit or a random single race (tap again to change your mind).
        case choose(RaceChoice)
        /// Cup standings: ready for the next race (it starts when everyone is, or when the timer runs out).
        case ready
        /// Build my kart from these parts (`KartBuild.code`). Allowed before a race (setup, the countdown, the cup
        /// standings), never mid-race.
        case build(Int)
    }

    /// One player's pick in the setup phase.
    public struct Vote: Codable, Sendable, Equatable {
        public var player: PlayerID
        public var choice: RaceChoice

        enum CodingKeys: String, CodingKey { case player = "i", choice = "c" }

        public init(player: PlayerID, choice: RaceChoice) { self.player = player; self.choice = choice }
    }

    /// Where a cup has got to. Scores ride along only on the standings and at the end (not while racing).
    public struct CupView: Codable, Sendable, Equatable {
        /// The cup's id (`RaceCups.cup(_:)`).
        public var id: Int
        /// The race being run (or just run), 0-based.
        public var race: Int
        public var scores: [CupScore]?

        enum CodingKeys: String, CodingKey { case id = "k", race = "r", scores = "s" }

        public init(id: Int, race: Int, scores: [CupScore]? = nil) { self.id = id; self.race = race; self.scores = scores }

        public var cup: RaceCup? { RaceCups.cup(id) }
        /// True after the last race.
        public var isLastRace: Bool { race + 1 >= (cup?.tracks.count ?? RaceCups.racesPerCup) }
    }

    /// One driver's cup score, in seat order.
    public struct CupScore: Codable, Sendable, Equatable, Identifiable {
        public var id: PlayerID
        public var points: Int
        /// Points from the last race (nil when none).
        public var gained: Int?
        /// Place in the last race (nil when they didn't take part).
        public var place: Int?
        /// Total race time so far (time trial cups only).
        public var time: Double?
        /// Ready for the next race.
        public var ready: Bool?
        /// Left the match.
        public var left: Bool?

        enum CodingKeys: String, CodingKey { case id = "i", points = "p", gained = "g", place = "l", time = "t", ready = "rd", left = "x" }

        public init(id: PlayerID, points: Int, gained: Int? = nil, place: Int? = nil, time: Double? = nil,
                    ready: Bool = false, left: Bool = false) {
            self.id = id; self.points = points; self.gained = gained; self.place = place; self.time = time
            self.ready = ready ? true : nil
            self.left = left ? true : nil
        }

        public var isReady: Bool { ready == true }
        public var hasLeft: Bool { left == true }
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
        /// The kart's parts (`KartBuild.code`); nil for the standard kart.
        public var build: Int?
        /// Flying off a spoon ramp: `airSteps * 100 + air` (one short number; nil on the ground). Negative while
        /// falling off a scene's edge: minus the steps of the fall left (`KartState.fall`).
        public var air: Int?
        /// Height above the road to draw the kart at, when the phone has worked out a smoother one than `air`
        /// alone gives (blended between snapshots, or predicted). Never sent.
        public var airLift: Double? = nil

        enum CodingKeys: String, CodingKey {
            case id = "i", x, y, heading = "h", speed = "s", lap = "l", progress = "p", place = "r", finishTime = "f"
            case boost = "b", rocket = "rk", spin = "sp", sticky = "st", wobble = "wb", drift = "d", pushX = "kx",
                 pushY = "ky", launch = "ln", item = "it", shield = "sh", build = "kb", air = "a"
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
        /// The kart's parts.
        public var kartBuild: KartBuild { build.flatMap { KartBuild(code: $0) } ?? .standard }
        /// Height above the road to draw the kart at (0 on the ground).
        public var height: Double { airLift ?? kart.airHeight() }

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
                k.build = kartBuild
                if let a = air, a < 0 {
                    k.fall = a == .min ? RaceSceneRules.fallSteps : min(-a, RaceSceneRules.fallSteps)
                } else if let a = air, a > 0 {
                    let total = min(a / 100, RaceKart.maxAirSteps), left = min(a % 100, total)
                    if left > 0 {
                        k.air = left
                        k.airSteps = total
                    }
                }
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
                build = newValue.build != .standard ? newValue.build.code : nil
                let left = min(max(newValue.air, 0), 99), total = min(max(newValue.airSteps, left), 99)
                air = left > 0 ? total * 100 + left : nil
                // Falling (scene tracks) rides in the same number, negative: no new bytes in a full snapshot.
                if newValue.fall > 0 { air = -min(newValue.fall, RaceSceneRules.fallSteps) }
            }
        }
    }

    /// Full snapshot, re-sent every step.
    public struct PublicView: Codable, Sendable, Equatable {
        /// Simulation step number (strictly increasing for the whole match).
        public var tick: Int
        public var phase: Phase
        /// Seconds left in the countdown, or to pick a race (setup), or until the next cup race (standings); 0
        /// while racing.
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
        /// Setup phase: everyone's pick so far (nil outside setup).
        public var votes: [Vote]? = nil
        /// The cup being raced (nil in a single race and during setup).
        public var cup: CupView? = nil

        enum CodingKeys: String, CodingKey {
            case tick = "t", phase = "ph", countdown = "cd", raceTime = "rt", trackID = "tr", laps = "n",
                 closing = "cl", cars = "c", boxesTaken = "bx", shots = "pj", traps = "tp", noItems = "ni",
                 circuit = "cs", hits = "hx", votes = "vt", cup = "cu"
        }

        /// `player`'s vote in the setup phase.
        public func vote(of player: PlayerID) -> RaceChoice? { votes?.first { $0.player == player }?.choice }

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
        /// My slipstream and catch-up, thousandths of top speed (`KartState.lift`; nil at 0). Only my own phone
        /// needs it (to predict my top speed), so it rides here rather than on every car in the public view.
        public var lift: Int?
        /// On a scene track with events: the race step each event is on from, -1 while not yet set off
        /// (`RaceSceneMoment.wire`); nil elsewhere.
        public var events: [Int]?

        enum CodingKeys: String, CodingKey {
            case bestLap, place, ack, uses, lift, events = "ev"
        }

        public init(bestLap: Double? = nil, place: Int? = nil, ack: Int = 0, uses: Int? = nil, lift: Int? = nil,
                    events: [Int]? = nil) {
            self.bestLap = bestLap; self.place = place; self.ack = ack; self.uses = uses; self.lift = lift
            self.events = events
        }
    }

    // MARK: Info

    public static let info = GameInfo(
        id: "racing",
        title: "Racing",
        tagline: "Kart round giant kitchen tables — race one track or a whole cup",
        rules: """
        Everyone races little karts round the same track — a breakfast table, a toy box, a bubble bath and lots more. Finish the laps before anyone else to win: 3 to 5 of them, about a minute and a half of racing. Playing on your own? It's a time trial — try to beat your best time.

        First, pick what to race. Tap a Cup for four races in a row: every finish scores points (10 for 1st, then 7, 5, 3, 2 and 1) and the most points after the last race wins the cup. Or tap Single race and pick a track, or Surprise me. Everyone taps their favourite and the most votes wins; tap another card to change your mind. The race starts as soon as everyone has picked.

        While you vote, build your kart in the Garage: a body (Lunchbox, Toaster, Teacup, Gravy Boat or Butter Dish), wheels (Bottle Caps, Cookies, Meatballs or Donuts) and a topping. Every part trades one thing for another — speed, pickup, grip or weight — so no kart is the best at everything. Heavy karts win bumps. Your device remembers your kart for next time.

        Turn your device sideways to race. Your kart drives forward by itself. Pick how you steer in the Garage. Simple: hold the left half of the screen to steer left and the right half to steer right. Hold both halves to brake (keep holding to back up). Already steering? Add your other thumb to drift. Your item button sits at the bottom in the middle. Buttons: your left thumb steers with the two arrows, and your right thumb has Drift, Brake and your item; you can also switch on tilt steering. The little map in the corner shows where everyone is.

        Wait for 3, 2, 1, Go. Hold Brake (or both halves) during the countdown and let go right at GO for a rocket start. Stay on the road: off it your kart slows right down.

        Fast karts can't turn quite as sharply, so ease off or drift through the tightest bends. To drift, hold Drift as you turn (or, steering with Simple, put your other thumb down while you turn): your kart slides round the bend with sparks flying from its wheels. While you slide, steer into the bend to turn tighter or away to go wider. The longer you slide, the bigger the sparks — blue, then orange, then purple. Let go of Drift to zoom off with a boost. Driving over a glowing arrow pad gives you a boost too.

        The tracks are covered in kitchen stuff. Drive off the end of a giant spoon fast and you fly — you can't steer in the air, so line up first, and land on the road for a little boost. Butter slicks make you zoom but slide. Steaks are chewy and slow you down, so go round them or jump them. Bump a meatball and you bounce off. Some tracks climb right over a giant loaf of bread.

        Drive through a biscuit tin to get an item, then tap the item button to use it. Pepper Puff is a long boost. Jelly Shield blocks the next hit. Marble Drop leaves three marbles behind you. Cork Shot chases the kart ahead. Syrup Storm rains on whoever is in front, and anyone right beside them. Toaster Rocket is a huge boost nothing can stop. Karts near the back get the best items.

        Karts bump like bumper cars: the faster one wins, and boosting or shielded karts push hardest. Get hit by an item and you spin for a moment — then off you go again.

        A lap only counts if you drive the whole way round in the right direction. When the first kart finishes, everyone else has 20 seconds to cross the line.
        """,
        quickStart: [
            QuickStep(symbol: "car.fill", text: "Race your kart round the track for 3 to 5 laps"),
            QuickStep(symbol: "hand.tap.fill", text: "Hold the left or right side of the screen to steer"),
            QuickStep(symbol: "flag.checkered", text: "Finish first to win the race"),
        ],
        symbol: "flag.checkered",
        categories: [.realtime, .kids, .solo],
        minPlayers: 1, maxPlayers: 6, minimumAge: 6, estimatedMinutes: 6,
        tickRate: Racing.stepRate, sendsViewsUnreliably: true, sendsActionsUnreliably: true)

    // MARK: Setup

    /// A new match starts in the setup phase (everyone votes for a cup or a single race; see `RaceSetup`). A match
    /// of computer players only has nobody to ask and goes straight to a single race on `randomTrack`.
    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        let picked = RaceTracks.pick(using: &rng)
        #if DEBUG
        // `-LGDebugRaceTrack <track>` races a chosen track instead (DEBUG builds only, `RaceTracks.debugQuickStart`).
        let trackID = RaceTracks.debugQuickStart ?? picked
        #else
        let trackID = picked
        #endif
        let circuit = RaceCircuit.local(trackID)
        let track = RaceCourse.course(for: circuit).track
        let racers = players.enumerated().map { seat, player -> Racer in
            let pose = RaceGrid.pose(slot: seat, track: track)
            let proj = track.closestPoint(to: pose.position)
            var racer = Racer(id: player.id, seat: seat,
                              car: CarState(position: pose.position, heading: pose.heading, speed: 0),
                              segment: proj.segmentIndex, progress: track.progress(atDistance: proj.distanceAlong))
            racer.isBot = player.isBot
            if player.isBot {
                // Computer players bring a sensible kart of their own (people send theirs from the setup screen).
                racer.build = KartBuild.botPick(seed: seed, seat: seat)
                racer.kart.build = racer.build
            }
            return racer
        }
        var state = State(rng: rng,
                          names: Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
                          circuit: circuit, racers: racers, startedWith: players.count)
        state.randomTrack = trackID
        state.itemsOn = players.count > 1
        if racers.isEmpty {
            state.phase = .finished
        } else if racers.allSatisfy(\.isBot) {
            state.mode = .single
            startRace(&state, on: trackID)
        } else {
            state.phase = .setup
            state.waitSteps = setupSteps
        }
        return state
    }

    /// A Learn match skips the vote and goes straight to a single race on `randomTrack`, which nobody can finish
    /// until its computer players race too (`State.lessonHeld`).
    public static func initialState(players: [PlayerInfo], seed: UInt64, settings: GameSettingValues) -> State {
        var state = initialState(players: players, seed: seed)
        guard GameSetting.isLesson(settings), state.phase == .setup else { return state }
        let bots = players.filter(\.isBot).map(\.id)
        if !bots.isEmpty { state.lessonHeld = bots }
        state.mode = .single
        startRace(&state, on: state.randomTrack)
        return state
    }

    // MARK: Reduce

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.choose(choice), from: player):
            return try choose(&state, choice, by: player)

        case let .action(.ready, from: player):
            return try markReady(&state, player)

        case let .action(.build(code), from: player):
            return try chooseBuild(&state, code, by: player)

        case let .action(.input(steer, throttle, seq, uses, drift), from: player):
            guard state.phase != .finished else { throw GameError.gameOver }
            guard let i = state.racers.firstIndex(where: { $0.id == player && !$0.hasLeft }) else {
                throw GameError("You're not driving in this race")
            }
            guard steer.isFinite, throttle.isFinite else { throw GameError("Those controls didn't make sense") }
            guard seq >= 0, (uses ?? 0) >= 0 else { throw GameError("Those controls arrived scrambled") }
            // Between races there is nothing to drive: a stray input (a phone still on the race screen) is ignored.
            guard state.phase == .countdown || state.phase == .racing else { return [] }
            if state.lessonHeld?.contains(player) == true { state.lessonHeld = nil }   // the lesson let them race
            let last = state.racers[i].lastSeq
            // A late, out-of-order input is simply stale: ignore it quietly (no toast).
            if seq != 0 && seq < last && last - seq <= staleInputWindow { return [] }
            state.racers[i].input = CarInput(steer: steer, throttle: throttle)
            state.racers[i].driftHeld = drift == true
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
            switch state.phase {
            case .setup: return tickSetup(&state, steps: steps)
            case .standings: return tickStandings(&state, steps: steps)
            default: break
            }
            let course = RaceCourse.course(for: state.circuit)
            var effects: [GameEffect] = []
            for _ in 0..<steps {
                RaceSimulation.step(&state, course: course, effects: &effects)
                if state.phase == .finished { break }
            }
            if state.phase == .finished { effects += raceEnded(&state) }
            return effects

        case let .playerLeft(player):
            guard state.phase != .finished,
                  let i = state.racers.firstIndex(where: { $0.id == player && !$0.hasLeft }) else { return [] }
            state.racers[i].hasLeft = true
            state.racers[i].input = .none
            state.racers[i].driftHeld = false
            state.racers[i].vote = nil
            state.racers[i].ready = false
            switch state.phase {
            case .setup: return leftDuringSetup(&state, player)
            case .standings: return leftDuringStandings(&state, player)
            default: break
            }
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
            if state.phase == .finished { effects += raceEnded(&state) }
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
                    place: places[r.id] ?? 0, finishTime: r.finishTime.map(round2),
                    kart: r.kart, item: r.item, shield: r.shield)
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
        let countdown: Double
        switch state.phase {
        case .countdown: countdown = round2(Double(state.countdownSteps) * dt)
        case .setup, .standings: countdown = round2(Double(max(0, state.waitSteps)) * dt)
        case .racing, .finished: countdown = 0
        }
        var view = PublicView(
            tick: state.stepper.tick, phase: state.phase,
            countdown: countdown,
            raceTime: round2(Double(state.raceSteps) * dt), trackID: state.trackID, laps: state.laps,
            closing: state.closingAt.map { round2(Double(max(0, $0 - state.raceSteps)) * dt) },
            cars: cars, boxesTaken: taken != 0 ? taken : nil, shots: shots.isEmpty ? nil : shots,
            traps: traps.isEmpty ? nil : traps, noItems: state.itemsOn ? nil : true)
        view.circuit = circuitChunk(state)
        view.hits = hits.isEmpty ? nil : hits
        if state.phase == .setup {
            view.votes = state.racers.compactMap { r in
                guard !r.hasLeft, let choice = r.vote else { return nil }
                return Vote(player: r.id, choice: choice)
            }
        }
        view.cup = cupView(state)
        return view
    }

    /// The piece of the circuit that rides on this step's public view: one per view during the countdown, one
    /// every `circuitStride` views after that, going round all of them in turn.
    static func circuitChunk(_ state: State) -> RaceCircuit.Chunk? {
        // Nothing to draw yet while the circuit is being picked.
        guard state.phase != .setup else { return nil }
        let chunks = state.circuit.chunks
        guard !chunks.isEmpty else { return nil }
        let stride = state.phase == .countdown ? 1 : circuitStride
        let tick = max(0, state.stepper.tick)
        guard tick % stride == 0 else { return nil }
        return chunks[(tick / stride) % chunks.count]
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let r = state.racers.first(where: { $0.id == player && !$0.hasLeft }) else {
            // Watching: still told when the scene's events come on, so hazards and the road look right.
            return PrivateView(events: RaceSceneMoment(on: state.sceneOn).wire)
        }
        let place = liveOrder(state).firstIndex { $0.id == player }.map { $0 + 1 }
        return PrivateView(bestLap: r.bestLap.map(round2), place: place, ack: r.lastSeq,
                           uses: r.usesSeen > 0 ? r.usesSeen : nil, lift: r.kart.lift > 0 ? r.kart.lift : nil,
                           events: RaceSceneMoment(on: state.sceneOn).wire)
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
        if let id = state.mode?.cupID { return cupResult(state, cup: id) }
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
                detail = "DNF — lap \(min(r.lap + 1, state.laps)) of \(state.laps)"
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
            return first.hasLeft ? "Race abandoned" : "Time's up"
        }
        if first.hasLeft && first.finishTime == nil { return "Race abandoned" }
        if state.endedByDepartures && first.finishTime == nil { return "\(winner) wins — everyone else left" }
        // Nobody crossed the line in time (the 10-minute safety net): the leader takes it.
        if first.finishTime == nil { return "Time's up — \(winner) was leading" }
        return "\(winner) wins"
    }
}
