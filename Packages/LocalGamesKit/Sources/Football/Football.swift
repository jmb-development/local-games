import Foundation
import GameCore
import RealtimeKit

/// Table Kickabout: 2v2 tabletop football for 1 to 4 phones, played in landscape.
///
/// Four little peg figurines (two in mint, two in mustard) play on a chopping board with a wooden rim, kicking a
/// cherry tomato into the other team's goal (a kitchen sieve lying on its side at each end). Every figurine is always on the
/// board: a player controls one of their team's two, and the computer runs any figurine nobody controls (so 1v1
/// is really 2v2 with helpers, and a player who leaves is replaced at once).
///
/// Controls: a floating stick moves; with the ball, Pass (to your teammate unless you steer well away from them) and Shoot
/// (hold: a shared slow-motion moment, drag to aim at a spot in the goal's mouth, the hold length sets power,
/// release to shoot); without it, Tackle (a short lunge that bends toward a nearby carrier; a whiff leaves you
/// dizzy for a moment) and Switch (take over your computer-run teammate).
///
/// Host-authoritative and deterministic: the host steps at 30 Hz, and each step simulates `dt * timeScale`
/// seconds (the slow-motion moment lowers `timeScale` for everyone). Phones send a latest-state input on change
/// and on a heartbeat, unreliably: the stick, a `seq`, and running press counters for the buttons (`Buttons`), so a
/// lost packet only delays a press (the next input repeats the counts) and a lost packet never holds up the ones
/// behind it the way the ordered reliable channel does. The one-shot button actions (`.pass`, `.tackle`, ...)
/// stay valid for computer players and older phones. The public view is a small full snapshot sent unreliably.
public enum Football: GameDefinition {
    // MARK: Timing

    /// Host steps per second, also `info.tickRate`.
    public static let stepRate: Double = 30
    /// Real seconds per host step.
    public static let dt: Double = 1 / stepRate

    /// Length of regular time, in simulated seconds (slow motion stretches it a little in real time).
    public static let matchSeconds: Double = 180
    /// Golden-goal extra time when level at the end, in simulated seconds; still level after it is a draw.
    public static let overtimeSeconds: Double = 60
    /// The first team to this many goals wins at once.
    public static let goalsToWin = 5

    /// "3-2-1" before the opening kickoff, in steps.
    public static let firstCountdownSteps = 90
    /// Countdown before a kickoff after a goal.
    public static let countdownSteps = 45
    /// How long the goal card shows.
    public static let goalCardSteps = 80
    /// How long the full-time card shows.
    public static let fullTimeSteps = 70

    // MARK: Court (world units; x along the board, y across it, +y toward the camera's sideline)

    /// Half the board's length: the goal lines are at x = ±halfLength.
    public static let halfLength: Double = 300
    /// Half the board's width: the side walls are at y = ±halfWidth.
    public static let halfWidth: Double = 170
    /// Radius of a goal's mouth (the goal is the round rim of a sieve lying on its side).
    public static let goalRadius: Double = 58
    /// Height of the mouth's centre above the board (the sieve rests on the counter, a little below the board).
    public static let goalCenterHeight: Double = 46

    // MARK: Figurines

    public static let figureRadius: Double = 15
    /// Push (units/s² at full stick).
    public static let accel: Double = 1500
    /// Grip: velocity decays by `exp(-friction * h)` (top speed ≈ accel / friction ≈ 230 units/s).
    public static let friction: Double = 6.5
    /// Share of the push a figurine dribbling the ball gets (defenders can catch up).
    public static let carrierControl: Double = 0.86
    /// Facing turns toward the stick at this rate (rad/s).
    public static let turnRate: Double = 11
    public static let maxSpeed: Double = 600

    /// Tackle lunge speed and length (simulated seconds).
    public static let lungeSpeed: Double = 380
    public static let lungeSeconds: Double = 0.2
    /// A lunge wins the ball when the carrier's centre comes this close (generous: touching bases plus a bit).
    public static let tackleReach: Double = 2 * figureRadius + 16
    /// A player's lunge bends toward an opposing carrier within this distance...
    public static let tackleAssistRange: Double = 120
    /// ...and within this angle (radians, about 45 degrees) of the way the stick (or facing) points.
    public static let tackleAssistAngle: Double = 0.8
    /// Dizzy time after a whiffed tackle, and the stumble of a figurine that was tackled.
    public static let whiffStunSeconds: Double = 0.65
    public static let tackledStunSeconds: Double = 0.35
    /// Gap between tackles.
    public static let tackleCooldownSeconds: Double = 0.45

    /// Sprint: the stick pushed out to (nearly) its rim runs this much harder (top speed about 270 instead of
    /// 205) while stamina lasts. Stamina drains in `sprintSeconds` of sprinting and refills in `recoverSeconds`
    /// of easier running (faster standing still); run dry and you can't sprint again until it is back to
    /// `windedUntil`.
    public static let sprintStick: Double = 0.9
    public static let sprintBoost: Double = 1.3
    public static let sprintSeconds: Double = 2.2
    public static let recoverSeconds: Double = 3.6
    public static let windedUntil: Double = 0.5

    /// Diving: a lunge also stops a struck shot up to this high (arms out), a little further out than a
    /// standing figurine reaches; a standing figurine's body stops a shot up to `bodyBlockHeight`.
    public static let diveReachHeight: Double = 60
    public static let diveReachExtra: Double = 8
    public static let bodyBlockHeight: Double = 36

    // MARK: Ball (a cherry tomato)

    public static let ballRadius: Double = 9
    /// Where a dribbled ball sits in front of its carrier.
    public static let dribbleOffset: Double = figureRadius + ballRadius + 2
    public static let gravity: Double = 980
    /// Rolling friction (velocity decays by `exp(-rollFriction * h)`) and air drag.
    public static let rollFriction: Double = 1.2
    public static let airDrag: Double = 0.15
    /// Share of speed kept bouncing off the rim, and of vertical speed bouncing off the board.
    public static let wallBounce: Double = 0.75
    public static let floorBounce: Double = 0.45
    /// A loose ball is picked up within this distance of a figurine's centre, below `grabHeight`.
    public static let grabDistance: Double = figureRadius + ballRadius + 7
    public static let grabHeight: Double = 24
    /// A shot faster than this bounces off a figurine instead of being trapped (a block).
    public static let blockSpeed: Double = 300

    // MARK: Passing and shooting

    /// A pass goes to the teammate if they are within this angle of where you aim (radians, about 100 degrees).
    /// With the stick at rest it always goes to the teammate.
    public static let passCone: Double = 1.75
    /// A stick shorter than this counts as "at rest" for passing.
    public static let passAimStick: Double = 0.3
    /// Without a teammate in the cone the pass goes this far straight ahead.
    public static let blindPassDistance: Double = 170
    /// A pass whose line runs this close (centre to line) to an opponent is chipped over them.
    public static let laneBlockDistance: Double = grabDistance + 8
    /// A chipped pass leaves the board at least this fast upward (it clears `grabHeight` by a good margin).
    public static let chipLift: Double = 330
    /// Shot speed is `shotBaseSpeed + shotPowerSpeed * power`.
    public static let shotBaseSpeed: Double = 330
    public static let shotPowerSpeed: Double = 430
    /// Real steps of holding Shoot for full power (0.67 s); a shot is never weaker than `minPower`.
    public static let chargeSteps = 20
    public static let minPower: Double = 0.25
    /// Shoot releases by itself after this many real steps of holding (1.5 s).
    public static let maxHoldSteps = 45
    /// Facing more than this far (radians) from the shot line makes it wilder.
    public static let freeShotAngle: Double = 0.6
    /// Shots from further than this get a little wilder with distance.
    public static let cleanShotDistance: Double = 120
    /// Largest aim values accepted (1 = the mouth's rim).
    public static let maxAim: Double = 1.6

    // MARK: Slow motion

    /// Simulation speed during the shared slow-motion moment.
    public static let slowScale: Double = 0.3
    /// The moment lasts at most this many real steps (1 s).
    public static let slowSteps = 30
    /// A player can start a new moment this many real steps after starting one (6 s).
    public static let slowCooldownSteps = 180
    /// Nobody can start a moment for this many real steps after one ends.
    public static let slowGapSteps = 45

    // MARK: Network

    /// An input older than this (1 s of silence) is treated as "hands off".
    public static let inputTimeoutSteps = 30
    /// See `Bumper.isStale`: a late copy of an input is ignored; a much lower `seq` is a restarted phone.
    public static let staleInputWindow = 60

    static func isStale(seq: Int, last: Int) -> Bool {
        guard seq != 0, seq < last else { return false }
        return last - seq <= min(staleInputWindow, last / 2)
    }

    // MARK: Teams

    public static let teamNames = ["Mint", "Mustard"]
    /// Figurines `2t` and `2t + 1` play for team `t`.
    public static func team(ofFigure f: Int) -> Int { f / 2 }
    public static func teammate(of f: Int) -> Int { f ^ 1 }
    public static func figures(ofTeam t: Int) -> [Int] { [2 * t, 2 * t + 1] }
    /// Team 0 (Mint) attacks +x, team 1 (Mustard) attacks -x.
    public static func attackSign(team: Int) -> Double { team == 0 ? 1 : -1 }

    // MARK: Types

    public enum Phase: String, Codable, Sendable, Hashable {
        case countdown = "c", play = "p", goal = "g", fullTime = "o", finished = "x"
    }

    public struct Figure: Codable, Sendable, Hashable {
        public var position: Vec2
        public var velocity: Vec2 = .zero
        /// Which way it faces (radians, world space).
        public var facing: Double
        /// Simulated seconds left of being dizzy (whiffed tackle) or stumbling (was tackled).
        public var stun: Double = 0
        /// Simulated seconds left of a tackle lunge.
        public var lunge: Double = 0
        /// True once the current lunge touched the ball (no dizziness when it ends).
        public var lungeWon = false
        public var tackleCooldown: Double = 0
        /// The computer's stick for this figurine when nobody controls it.
        public var aiStick: Vec2 = .zero
        /// Sprint stamina (0…1) and whether it ran dry (no sprinting until it refills to `windedUntil`).
        public var stamina: Double = 1
        public var winded = false
        /// The current lunge is a dive at a shot (drawn lower and longer).
        public var diving = false

        public init(position: Vec2, facing: Double) {
            self.position = position
            self.facing = facing
        }

        public var isBusy: Bool { stun > 0 || lunge > 0 }
    }

    public struct Ball: Codable, Sendable, Hashable {
        public var position: Vec2 = .zero
        /// Height of the ball's bottom above the board.
        public var z: Double = 0
        public var velocity: Vec2 = .zero
        public var vz: Double = 0
        /// The figurine dribbling it.
        public var owner: Int?
        /// This figurine can't pick it up again until `noGrabLeft` runs out (it just kicked it).
        public var noGrabFigure: Int?
        public var noGrabLeft: Double = 0
        /// Who kicked it last (goal credit) and for which team.
        public var lastKicker: PlayerID?
        public var lastKickTeam: Int?
        /// True for a struck shot until it slows down or is touched (fast shots bounce off figurines).
        public var isShot = false
        /// A 0…1 roll drawn when a shot is struck: whether each computer figurine reads it (see `FootballBrain.dive`),
        /// decided once per shot rather than on every think.
        public var shotRoll: Double = 0
    }

    /// One phone (or computer seat) and the figurine it controls.
    public struct Controller: Codable, Sendable, Hashable {
        public var id: PlayerID
        public var team: Int
        public var seat: Int
        public var figure: Int?
        public var stick: Vec2 = .zero
        public var inputAge = 0
        public var lastSeq = 0
        /// Real steps until this player can start a slow-motion moment again.
        public var slowCooldown = 0
        public var hasLeft = false
        public var goals = 0
        /// Match stats for the results screen.
        public var shots = 0
        public var passes = 0
        public var tackles = 0
        public var saves = 0
        /// Button press counts last read from this phone's `Buttons` (nil until it sends some).
        public var presses: Buttons?

        public var isPresent: Bool { !hasLeft }
    }

    /// Running press counts for the buttons, carried on every `.input` from phones (and the Shoot hold with its
    /// aim). Each count only goes up; the host acts once when one rises, so a dropped packet only delays a press.
    /// A count that went down is a restarted phone: the host takes the new counts without acting.
    public struct Buttons: Codable, Sendable, Hashable {
        public var pass: Int
        public var tackle: Int
        public var swap: Int
        /// Shoot presses so far.
        public var shots: Int
        /// True while the latest Shoot press is still held (the aim pad is open).
        public var held: Bool?
        /// The aim (see `Aim`) while held, and on the input that lets go.
        public var u: Double?
        public var v: Double?

        enum CodingKeys: String, CodingKey { case pass = "p", tackle = "t", swap = "w", shots = "k", held = "h", u, v }

        public init(pass: Int = 0, tackle: Int = 0, swap: Int = 0, shots: Int = 0, held: Bool? = nil,
                    u: Double? = nil, v: Double? = nil) {
            self.pass = pass; self.tackle = tackle; self.swap = swap; self.shots = shots; self.held = held
            self.u = u; self.v = v
        }

        public var isHeld: Bool { held == true }
        /// Sum of the counts (echoed in `PrivateView.presses`).
        public var total: Int { pass + tackle + swap + shots }
    }

    /// A shot being charged (Shoot held).
    public struct Aim: Codable, Sendable, Hashable {
        public var figure: Int
        public var player: PlayerID?
        /// Real steps held so far.
        public var hold = 0
        /// Aim in the goal's mouth, in the shooter's frame: `u` to their right, `v` up, 1 = the rim.
        public var u: Double = 0
        public var v: Double = 0
        /// True while this aim holds the shared slow motion.
        public var slowmo = false
        /// Facing when Shoot was pressed (turning away from it makes the shot wilder).
        public var startFacing: Double
    }

    public struct GoalInfo: Codable, Sendable, Hashable {
        public var team: Int
        public var scorer: PlayerID?
        public var ownGoal: Bool
    }

    public struct State: Codable, Sendable, Equatable {
        public var rng: GameRNG
        public var names: [PlayerID: String]
        public var phase: Phase = .countdown
        public var stepper = FixedStep(rate: Football.stepRate, maxSteps: 5)
        /// Real steps left in the countdown or a card.
        public var phaseSteps: Int = Football.firstCountdownSteps
        public var figures: [Figure]
        public var ball = Ball()
        public var controllers: [Controller]
        public var scores: [Int] = [0, 0]
        /// Simulated seconds of play so far.
        public var played: Double = 0
        public var overtime = false
        /// The team kicking off next (or now, during the countdown).
        public var kickoffTeam: Int
        public var aim: Aim?
        /// Simulation speed (1 normal, `slowScale` in slow motion; eased between).
        public var timeScale: Double = 1
        /// Real steps left of the slow-motion moment.
        public var slowLeft = 0
        /// Real steps before anyone can start a moment again.
        public var slowGap = 0
        public var lastGoal: GoalInfo?
        /// The goal on the card decided the match.
        public var decided = false
        public var startedWith: Int
        public var endedByDepartures = false
        /// Real steps since the last computer think (staggered per figurine).
        public var aiClock = 0
        /// Simulated seconds the current carrier has had the ball (the computer gives a fresh carrier a moment
        /// before it tackles).
        public var carried: Double = 0
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Latest stick (`x`, `y` in -1…1 in world axes, longer than 1 is shortened) and `seq` increasing with
        /// every send (0 = unnumbered). Sent on change and on a heartbeat. `buttons` carries the press counts
        /// (phones from this build on; left out by computer players and older phones, which send the actions below).
        case input(x: Double, y: Double, seq: Int, buttons: Buttons? = nil)
        /// With the ball: pass to the teammate you face (or straight ahead).
        case pass
        /// Without the ball: lunge to win it.
        case tackle
        /// Without the ball: take over your computer-run teammate.
        case switchPlayer
        /// With the ball: start charging a shot (slow motion when available).
        case shootStart
        /// While charging: where in the goal's mouth to aim (shooter's frame, see `Aim`).
        case aim(u: Double, v: Double)
        /// Release the shot at that aim.
        case shoot(u: Double, v: Double)
    }

    // MARK: Views

    /// One figurine. Flags: 1 dizzy/stumbling, 2 lunging, 4 charging a shot, 8 diving (with 2, or with 1 while down
    /// after a missed dive), 16 sprinting.
    public struct FigureView: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var vx: Double
        public var vy: Double
        public var facing: Double
        public var flags: Int?
        /// Who controls it (nil: the computer).
        public var controller: PlayerID?

        enum CodingKeys: String, CodingKey { case x, y, vx = "u", vy = "v", facing = "f", flags = "s", controller = "c" }

        public init(x: Double, y: Double, vx: Double = 0, vy: Double = 0, facing: Double = 0, flags: Int? = nil,
                    controller: PlayerID? = nil) {
            self.x = x; self.y = y; self.vx = vx; self.vy = vy; self.facing = facing; self.flags = flags
            self.controller = controller
        }

        public var position: Vec2 { Vec2(x, y) }
        public var velocity: Vec2 { Vec2(vx, vy) }
        public var isStunned: Bool { (flags ?? 0) & 1 != 0 }
        public var isLunging: Bool { (flags ?? 0) & 2 != 0 }
        public var isAiming: Bool { (flags ?? 0) & 4 != 0 }
        public var isDiving: Bool { (flags ?? 0) & 8 != 0 }
        public var isSprinting: Bool { (flags ?? 0) & 16 != 0 }
        public var isBusy: Bool { isStunned || isLunging }
    }

    public struct BallView: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var z: Double
        public var vx: Double
        public var vy: Double
        public var vz: Double
        public var owner: Int?
        /// True while it is a struck shot (it can be blocked or dived at); nil otherwise.
        public var shot: Bool?

        enum CodingKeys: String, CodingKey { case x, y, z, vx = "u", vy = "v", vz = "w", owner = "o", shot = "k" }

        public init(x: Double, y: Double, z: Double = 0, vx: Double = 0, vy: Double = 0, vz: Double = 0,
                    owner: Int? = nil, shot: Bool? = nil) {
            self.x = x; self.y = y; self.z = z; self.vx = vx; self.vy = vy; self.vz = vz; self.owner = owner
            self.shot = shot
        }

        public var isShot: Bool { shot == true }

        public var position: Vec2 { Vec2(x, y) }
        public var velocity: Vec2 { Vec2(vx, vy) }
    }

    /// A shot being charged, for everyone to see.
    public struct AimView: Codable, Sendable, Equatable {
        public var figure: Int
        public var u: Double
        public var v: Double
        /// 0…1 power so far.
        public var charge: Double

        enum CodingKeys: String, CodingKey { case figure = "f", u, v, charge = "p" }
    }

    /// Full snapshot, re-sent every step (about 0.6 KB).
    public struct PublicView: Codable, Sendable, Equatable {
        public var tick: Int
        public var phase: Phase
        /// Seconds left in the countdown or card.
        public var countdown: Double
        /// Seconds of play left (regular time, then extra time).
        public var timeLeft: Double
        public var overtime: Bool?
        public var scores: [Int]
        /// The four figurines: 0 and 1 Mint, 2 and 3 Mustard.
        public var figures: [FigureView]
        public var ball: BallView
        /// Simulation speed when not 1 (slow motion).
        public var timeScale: Double?
        public var aim: AimView?
        public var kickoffTeam: Int
        /// The goal on the card.
        public var lastGoal: GoalInfo?
        public var decided: Bool?

        enum CodingKeys: String, CodingKey {
            case tick = "t", phase = "ph", countdown = "cd", timeLeft = "tl", overtime = "ot", scores = "sc",
                 figures = "fg", ball = "b", timeScale = "ts", aim = "am", kickoffTeam = "ko", lastGoal = "lg",
                 decided = "dc"
        }

        /// The figurine `player` controls.
        public func figure(controlledBy player: PlayerID) -> Int? {
            figures.firstIndex { $0.controller == player }
        }

        public var scale: Double { timeScale ?? 1 }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        /// Latest input `seq` the host has received from this player.
        public var ack: Int
        /// My team (nil when not playing).
        public var team: Int?
        /// Seconds until I can start a slow-motion moment again (0 = ready).
        public var slowCooldown: Double
        /// Seconds until my Tackle works again (lunging, dizzy or cooling down); nil when it is ready.
        public var tackleIn: Double?
        /// Sum of my button press counts the host has read (`Buttons.total`). Present from hosts that read
        /// `Buttons`, so a phone knows whether it must also send the one-shot actions (an older host).
        public var presses: Int?
        /// My figurine's sprint stamina (0…1) and whether it ran dry; nil from hosts without sprinting.
        public var stamina: Double?
        public var winded: Bool?

        enum CodingKeys: String, CodingKey {
            case ack = "a", team = "tm", slowCooldown = "sc", tackleIn = "tk", presses = "pr", stamina = "st",
                 winded = "wd"
        }

        public init(ack: Int = 0, team: Int? = nil, slowCooldown: Double = 0, tackleIn: Double? = nil,
                    presses: Int? = nil, stamina: Double? = nil, winded: Bool? = nil) {
            self.ack = ack; self.team = team; self.slowCooldown = slowCooldown; self.tackleIn = tackleIn
            self.presses = presses; self.stamina = stamina; self.winded = winded
        }
    }

    // MARK: Info

    public static let info = GameInfo(
        id: "football",
        title: "Table Kickabout",
        tagline: "2v2 tabletop football: knock the cherry tomato into the other team's goal.",
        rules: """
        Little peg figurines play two against two on a tiled board on the kitchen counter. Kick the cherry tomato into the other team's goal, a sieve lying on its side at the far end. First to 5 goals wins, or whoever leads after 3 minutes. Level at the end? The next goal wins.

        Turn your device sideways. Drag anywhere on the left half to run.

        Push the stick right out to its edge to sprint. Sprinting tires your figurine: the ring round the stick shows how much puff is left, and it refills when you ease off.

        With the ball: Pass sends it to your teammate (steer well away from them to pass into space instead). If an opponent stands in the way, the pass is chipped over them. Hold Shoot to slow time for everyone, drag to aim at a spot in the goal, and let go to shoot. The longer you hold, the harder the shot. Face the goal for an accurate shot. The slow motion needs a few seconds to recharge.

        Without the ball: Tackle lunges at a nearby opponent with the ball to win it. Miss, and you are dizzy for a moment; the Tackle button shows when it is ready again. When a shot flies at you, Tackle dives to save it. Switch takes over your teammate when the computer is running them.

        Everyone always has a teammate: the computer runs any figurine nobody controls. The rim keeps the tomato in play.
        """,
        quickStart: [
            QuickStep(symbol: "soccerball", text: "Kick the tomato into the other team's goal"),
            QuickStep(symbol: "hand.draw.fill", text: "Drag on the left to run, tap Pass or hold Shoot"),
            QuickStep(symbol: "trophy.fill", text: "Score 5 goals, or lead when the clock runs out"),
        ],
        symbol: "soccerball",
        categories: [.realtime, .party, .kids],
        minPlayers: 2, maxPlayers: 4, minimumAge: 6, estimatedMinutes: 4,
        tickRate: Football.stepRate, sendsViewsUnreliably: true, sendsActionsUnreliably: true)

    // MARK: Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var counts = [0, 0]
        let controllers = players.enumerated().map { seat, player -> Controller in
            let team = seat % 2
            let figure = counts[team] < 2 ? 2 * team + counts[team] : nil
            counts[team] += 1
            return Controller(id: player.id, team: team, seat: seat, figure: figure)
        }
        var rng = GameRNG(seed: seed)
        let kickoff = rng.int(in: 0...1)
        let figures = (0..<4).map { f in Figure(position: .zero, facing: attackSign(team: team(ofFigure: f)) > 0 ? 0 : .pi) }
        var state = State(rng: rng,
                          names: Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
                          figures: figures, controllers: controllers, kickoffTeam: kickoff,
                          startedWith: players.count)
        if players.isEmpty {
            state.phase = .finished
        } else {
            FootballSimulation.setUpKickoff(&state, team: kickoff)
            state.phaseSteps = firstCountdownSteps
        }
        return state
    }

    // MARK: Reduce

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            guard state.phase != .finished else { throw GameError.gameOver }
            guard let c = state.controllers.firstIndex(where: { $0.id == player && $0.isPresent }) else {
                throw GameError("You're not playing in this match")
            }
            return try FootballSimulation.apply(action, controller: c, to: &state)

        case let .tick(elapsed):
            guard state.phase != .finished else { return [] }
            let steps = state.stepper.advance(by: elapsed).steps
            var effects: [GameEffect] = []
            for _ in 0..<steps {
                FootballSimulation.step(&state, effects: &effects)
                if state.phase == .finished { break }
            }
            return effects

        case let .playerLeft(player):
            guard state.phase != .finished,
                  let c = state.controllers.firstIndex(where: { $0.id == player && $0.isPresent }) else { return [] }
            if state.aim?.player == player { FootballSimulation.cancelAim(&state) }
            state.controllers[c].hasLeft = true
            state.controllers[c].figure = nil
            state.controllers[c].stick = .zero
            var effects: [GameEffect] = [.announce("\(name(player, in: state)) left. The computer takes over.")]
            if !state.controllers.contains(where: \.isPresent) {
                state.phase = .finished
                state.endedByDepartures = true
                effects = []
            }
            return effects
        }
    }

    static func name(_ id: PlayerID, in state: State) -> String { state.names[id] ?? "A player" }

    /// A finite stick shortened to length 1 when longer (scaled first, so huge values can't overflow).
    static func clampedStick(_ x: Double, _ y: Double) -> Vec2 {
        let big = max(abs(x), abs(y))
        let v = big > 1 ? Vec2(x / big, y / big) : Vec2(x, y)
        return v.clamped(length: 1)
    }

    // MARK: Views

    public static func publicView(_ state: State) -> PublicView {
        let figures = state.figures.enumerated().map { f, fig -> FigureView in
            var flags = 0
            if fig.stun > 0 { flags |= 1 }
            if fig.lunge > 0 { flags |= 2 }
            if state.aim?.figure == f { flags |= 4 }
            if fig.diving { flags |= 8 }   // with 2 mid-dive, with 1 down after a dive that missed
            if isSprinting(state, figure: f) { flags |= 16 }
            return FigureView(x: round1(fig.position.x), y: round1(fig.position.y), vx: round1(fig.velocity.x),
                              vy: round1(fig.velocity.y), facing: round2(AngleMath.wrap(fig.facing)),
                              flags: flags == 0 ? nil : flags,
                              controller: state.controllers.first { $0.isPresent && $0.figure == f }?.id)
        }
        let b = state.ball
        let ball = BallView(x: round1(b.position.x), y: round1(b.position.y), z: round1(b.z),
                            vx: round1(b.velocity.x), vy: round1(b.velocity.y), vz: round1(b.vz), owner: b.owner,
                            shot: b.isShot ? true : nil)
        let countdown: Double
        switch state.phase {
        case .countdown, .goal, .fullTime: countdown = round2(Double(max(0, state.phaseSteps)) * dt)
        case .play, .finished: countdown = 0
        }
        let aim = state.aim.map { a in
            AimView(figure: a.figure, u: round2(a.u), v: round2(a.v), charge: round2(power(holdSteps: a.hold)))
        }
        return PublicView(
            tick: state.stepper.tick, phase: state.phase, countdown: countdown,
            timeLeft: round1(timeLeft(state)), overtime: state.overtime ? true : nil, scores: state.scores,
            figures: figures, ball: ball, timeScale: state.timeScale < 0.999 ? round2(state.timeScale) : nil,
            aim: aim, kickoffTeam: state.kickoffTeam,
            lastGoal: state.phase == .goal ? state.lastGoal : nil,
            decided: (state.phase == .goal && state.decided) ? true : nil)
    }

    /// True while figurine `f` is sprinting (free to run, stick pushed out, stamina to spare).
    static func isSprinting(_ state: State, figure f: Int) -> Bool {
        let fig = state.figures[f]
        guard state.phase == .play, !fig.isBusy, state.aim?.figure != f else { return false }
        let stick = FootballSimulation.controller(of: f, in: state).map { state.controllers[$0].stick } ?? fig.aiStick
        return FootballPhysics.isSprinting(stick: stick, stamina: fig.stamina, winded: fig.winded)
    }

    /// Seconds of play left: regular time, then golden-goal extra time.
    static func timeLeft(_ state: State) -> Double {
        let end = state.overtime ? matchSeconds + overtimeSeconds : matchSeconds
        return max(0, end - state.played)
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let c = state.controllers.first(where: { $0.id == player && $0.isPresent }) else {
            return PrivateView(presses: 0)
        }
        var tackleIn: Double?
        var stamina: Double?, winded: Bool?
        if let f = c.figure, f < state.figures.count {
            let fig = state.figures[f]
            stamina = round2(fig.stamina)
            winded = fig.winded ? true : nil
            // While lunging: the rest of the lunge plus what follows it (dizzy after a whiff, a short cooldown after a win).
            let after = fig.lungeWon ? tackleCooldownSeconds : max(whiffStunSeconds, tackleCooldownSeconds)
            let wait = fig.lunge > 0 ? fig.lunge + after : max(fig.stun, fig.tackleCooldown)
            if wait > 0.001 { tackleIn = round2(wait) }
        }
        return PrivateView(ack: c.lastSeq, team: c.team, slowCooldown: round2(Double(max(c.slowCooldown, 0)) * dt),
                           tackleIn: tackleIn, presses: c.presses?.total ?? 0, stamina: stamina, winded: winded)
    }

    /// Shot power for a hold of `holdSteps` real steps.
    public static func power(holdSteps: Int) -> Double {
        min(1, max(minPower, Double(holdSteps) / Double(chargeSteps)))
    }

    /// Rounds to 1 decimal; non-finite values become 0 (`GameCoding` cannot encode NaN/∞).
    static func round1(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = (v * 10).rounded() / 10
        return r == 0 ? 0 : r
    }

    static func round2(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = (v * 100).rounded() / 100
        return r == 0 ? 0 : r
    }

    // MARK: Result

    public static func result(_ state: State) -> GameResult? {
        guard state.phase == .finished else { return nil }
        let s = state.scores
        let winner: Int? = s[0] == s[1] ? nil : (s[0] > s[1] ? 0 : 1)
        let present = state.controllers.filter(\.isPresent).sorted { a, b in
            let ra = winner == nil || a.team == winner ? 0 : 1
            let rb = winner == nil || b.team == winner ? 0 : 1
            if ra != rb { return ra < rb }
            if a.goals != b.goals { return a.goals > b.goals }
            return a.seat < b.seat
        }
        var standings: [PlayerStanding] = present.map { c in
            let rank = winner == nil || c.team == winner ? 1 : 2
            return PlayerStanding(playerID: c.id, rank: rank, score: c.goals, detail: detail(c, scores: s))
        }
        let leftRank = (standings.map(\.rank).max() ?? 0) + 1
        for c in state.controllers.filter(\.hasLeft).sorted(by: { $0.seat < $1.seat }) {
            standings.append(PlayerStanding(playerID: c.id, rank: leftRank, score: c.goals, detail: "Left the game"))
        }
        return GameResult(standings: standings, headline: headline(state, winner: winner),
                          scoreUnit: ScoreUnit("goal", "goals"))
    }

    static func detail(_ c: Controller, scores: [Int]) -> String {
        let mine = scores[c.team], theirs = scores[1 - c.team]
        let outcome = mine > theirs ? "won" : (mine < theirs ? "lost" : "drew")
        return "Team \(teamNames[c.team]), \(outcome) \(mine)-\(theirs). \(stats(c))"
    }

    /// "3 shots, 5 passes, 2 tackles" (and saves when there were any).
    static func stats(_ c: Controller) -> String {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        var parts = [count(c.shots, "shot", "shots"), count(c.passes, "pass", "passes"),
                     count(c.tackles, "tackle", "tackles")]
        if c.saves > 0 { parts.append(count(c.saves, "save", "saves")) }
        return parts.joined(separator: ", ")
    }

    static func headline(_ state: State, winner: Int?) -> String {
        if state.endedByDepartures { return "Everyone left the board" }
        let s = state.scores
        guard let winner else { return "A \(s[0])-\(s[1]) draw" }
        return "Team \(teamNames[winner]) wins \(s[winner])-\(s[1 - winner])"
    }
}
