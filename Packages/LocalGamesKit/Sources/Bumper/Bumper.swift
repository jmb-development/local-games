import Foundation
import GameCore
import RealtimeKit

/// Bumper Pan: a real-time knock-each-other-off arena game for 2–6 phones (or one phone against the computer).
///
/// Everyone is a round wind-up toy puck sliding on a giant frying pan. Steer with a floating joystick, hit Bonk
/// for a short burst that knocks hard, and shove the others over the rim. The last puck on the pan wins the
/// round; the pan's usable surface shrinks as it heats up so every round ends, and a hard time limit backs that
/// up (the puck closest to the middle wins then). First to `winsNeeded` round wins takes the match.
///
/// Spice: a butter patch (slippery: low grip, low control) somewhere on the pan each round, and pickups that spawn
/// on the pan: **cast iron** (heavy: hard to shove, shoves harder) and **jelly** (bouncy: whoever bumps you flies).
///
/// Host-authoritative and deterministic: the host steps at 30 Hz with `FixedStep`, the public view is a small
/// full snapshot sent unreliably, and phones send a latest-state input (stick + a monotonically increasing
/// `dash` counter + `seq`) on change and on a 100 ms heartbeat, so a lost packet never loses a Bonk press.
public enum Bumper: GameDefinition {
    // MARK: Constants

    /// Host simulation rate (steps per second), also `info.tickRate`.
    public static let stepRate: Double = 30
    /// Seconds per simulation step.
    public static let dt: Double = 1 / stepRate

    /// Radius of the pan at the start of each round (world units; world y points down like the screen).
    /// Large enough that a slide has room to be saved and a bump somewhere to go; the camera follows the toys
    /// (`BumperStage.shot`), so they stay big on a small phone all the same.
    public static let panRadius: Double = 340
    /// The pan never shrinks below this radius.
    public static let minRadius: Double = 64
    /// The pan starts shrinking after this many fight steps (8 s)...
    public static let shrinkDelaySteps = 240
    /// ...by this much per step (9 units per second, so it is down to `minRadius` a few seconds before the time limit).
    public static let shrinkPerStep: Double = 9.0 / 30
    /// Hard round time limit in fight steps (45 s): then the puck closest to the middle wins.
    public static let roundTimeLimitSteps = 45 * 30

    /// "3-2-1" before the first round, in steps.
    public static let firstCountdownSteps = 90
    /// "2-1" before later rounds, in steps.
    public static let countdownSteps = 60
    /// How long the round-over (or match-over) card shows, in steps.
    public static let roundOverSteps = 75
    /// Safety net: the match ends after this many rounds even without a clear winner. Enough for every way a match
    /// can go without a round nobody wins (six players at 2 wins each, then the decider: 13).
    public static let maxRounds = 13

    /// Puck radius.
    public static let puckRadius: Double = 22
    /// Stick acceleration (units/s² at full push).
    public static let accel: Double = 900
    /// Grip: velocity decays by `exp(-friction * dt)` per step (top speed = accel / friction ≈ 280 units/s).
    public static let friction: Double = 3.2
    /// Grip while a dash is active (it carries its momentum).
    public static let dashFriction: Double = 1.0
    /// Grip on the butter patch.
    public static let butterFriction: Double = 0.6
    /// Share of the stick's push that works on butter.
    public static let butterControl: Double = 0.4
    /// Safety cap on any puck's speed.
    public static let maxSpeed: Double = 900

    /// Rim grip: within this distance of the live rim, a puck whose stick pulls back toward the middle gets extra
    /// grip against sliding outward, so a late correction can still save it...
    public static let rimBand: Double = 30
    /// ...this much extra grip on the outward part of its slide at a full inward pull (scaled by how much of the
    /// stick points inward). Crossing the whole band takes about `rimGrip * rimBand` off the outward speed: enough
    /// to save a slip at top speed, not enough to stop a real bonk.
    public static let rimGrip: Double = 6

    /// The pan starts cold: for the first moments of a round nobody goes over its edge (stick or not, Bonk or not), so
    /// an opening clash or a wild first Bonk skids to a stop at the rim instead of ending a player's round in a second
    /// or two. All cold until `coldSteps` (3 s)...
    public static let coldSteps = 90
    /// ...then it lets go evenly over this many steps (2 s), so nobody at the rim drops the moment it ends.
    public static let coldFadeSteps = 60
    /// The cold rim's band and grip: together they take about `coldGrip * coldBand` off an outward slide, and the
    /// stick pushes out that much less there.
    public static let coldBand: Double = 45
    public static let coldGrip: Double = 18
    /// The rim stops a toy sliding out slower than this (units/s) as the pan starts to warm up, less and less until it
    /// is hot.
    public static let coldHold: Double = 250

    /// Velocity added by a dash (Bonk).
    public static let dashBoost: Double = 380
    /// Steps a dash stays "active" (hits knock harder, grip is low).
    public static let dashSteps = 8
    /// Steps between dashes (1.6 s).
    public static let dashCooldownSteps = 48
    /// A Bonk pressed this many steps before the cooldown ends still fires when it ends.
    public static let dashBufferSteps = 6

    /// Bounciness of puck-on-puck hits (1 = perfectly elastic).
    public static let restitution: Double = 0.8
    /// Extra knockback both pucks get, as a share of their closing speed (the "bonk").
    public static let bonkFactor: Double = 0.3
    /// Extra knockback a dashing puck deals.
    public static let dashKnock: Double = 0.35
    /// Extra knockback a jelly puck deals (and receives less of).
    public static let jellyKnock: Double = 0.3
    /// Share of a hit a jelly puck takes (it soaks up the rest).
    public static let jellySoak: Double = 0.75
    /// Hits closing slower than this make no haptic or flash.
    public static let feltHitSpeed: Double = 70

    /// Mass of a cast-iron puck (everyone else weighs 1).
    public static let heavyMass: Double = 1.8
    /// Share of the stick's push a cast-iron puck gets (it is slow to steer).
    public static let heavyControl: Double = 0.85

    /// Steps a pickup's effect lasts (4.5 s). Everyone sees it run down as a ring round the toy (`effectFraction`).
    public static let effectSteps = 135
    /// First pickup of a round appears after this many fight steps.
    public static let pickupFirstSteps = 150
    /// When someone has fewer round wins than the leader, the next pickup lands within this angle (radians, either
    /// side) of where the trailing players are on the pan: a nudge toward them, never on top of them.
    public static let comebackSpread: Double = 1.05
    /// Gap after a pickup is taken or expires before the next one.
    public static let pickupGapSteps = 210
    /// An untaken pickup disappears after this many steps.
    public static let pickupLifeSteps = 240
    public static let pickupRadius: Double = 16
    /// Radius of the butter patch.
    public static let butterRadius: Double = 52

    /// Steps the fall animation takes.
    public static let fallSteps = 18
    /// A fall within this many steps of being hit counts as a knockout for the hitter.
    public static let knockCreditSteps = 60
    /// Steps a hit flash shows.
    public static let hitFlashSteps = 6

    /// An input older than this (1 s of silence) is treated as "hands off".
    public static let inputTimeoutSteps = 30
    /// An input whose `seq` is at most this far below the newest one seen is a late copy and is ignored; anything
    /// further below means the phone restarted its numbering, so it is accepted. Early on (newest `seq` under twice
    /// this) the window is half the newest `seq`, so a phone that restarts in the first seconds of a match is not
    /// shut out until its new numbering catches up.
    public static let staleInputWindow = 60

    /// True when an input numbered `seq` is a late copy of something already handled, given the newest `seq` seen
    /// (`last`). Unnumbered inputs (0) are never stale. Anything further below `last` than the window is a phone
    /// that restarted its numbering.
    public static func isStale(seq: Int, last: Int) -> Bool {
        guard seq != 0, seq < last else { return false }
        return last - seq <= min(staleInputWindow, last / 2)
    }

    // MARK: Types

    public enum Phase: String, Codable, Sendable, Hashable {
        case countdown = "c", fight = "f", roundOver = "r", finished = "x"
    }

    public enum PuckStatus: Int, Codable, Sendable, Hashable {
        case active = 0, falling = 1, out = 2
    }

    public enum PickupKind: String, Codable, Sendable, Hashable, CaseIterable {
        /// Cast iron: heavy. Hard to shove, shoves harder, a little slower to steer.
        case iron = "i"
        /// Jelly: bouncy. Anyone bumping into you is flung away.
        case jelly = "j"

        public var title: String {
            switch self {
            case .iron: return "Cast iron"
            case .jelly: return "Jelly"
            }
        }
    }

    public struct Pickup: Codable, Sendable, Hashable {
        public var kind: PickupKind
        public var position: Vec2
        /// Fight step at which it disappears.
        public var expiresAt: Int
    }

    /// One player's puck and match record (host only).
    public struct Puck: Codable, Sendable, Hashable {
        public var id: PlayerID
        public var seat: Int
        public var position: Vec2 = .zero
        public var velocity: Vec2 = .zero
        /// Which way the face looks (radians, world space).
        public var heading: Double = 0
        public var status: PuckStatus = .active
        /// Steps into the fall animation.
        public var fall: Int = 0
        public var hasLeft = false

        /// Latest stick (length ≤ 1).
        public var stick: Vec2 = .zero
        /// Steps since the last input arrived.
        public var inputAge: Int = 0
        /// Highest input `seq` seen.
        public var lastSeq: Int = 0
        /// Highest dash counter seen.
        public var lastDash: Int = 0
        /// Steps left in which a buffered Bonk press fires once the cooldown ends (0 = none).
        public var dashQueued: Int = 0
        /// Steps left of an active dash.
        public var dashing: Int = 0
        /// Steps until the next dash is allowed.
        public var cooldown: Int = 0

        public var effect: PickupKind?
        public var effectLeft: Int = 0
        /// Steps left of the hit flash.
        public var hitFlash: Int = 0
        /// Who last hit this puck, and when (fight step), for knockout credit.
        public var lastHitBy: PlayerID?
        public var lastHitAt: Int = 0

        /// Rounds won.
        public var wins: Int = 0
        /// Pucks knocked off the pan this match.
        public var knockouts: Int = 0

        public init(id: PlayerID, seat: Int) {
            self.id = id
            self.seat = seat
        }

        public var isActive: Bool { !hasLeft && status == .active }
        public var mass: Double { effect == .iron ? Bumper.heavyMass : 1 }
    }

    public struct State: Codable, Sendable, Equatable {
        public var rng: GameRNG
        public var names: [PlayerID: String]
        public var phase: Phase = .countdown
        public var stepper = FixedStep(rate: Bumper.stepRate, maxSteps: 5)
        /// 1-based round number.
        public var round: Int = 1
        /// Round wins needed to take the match.
        public var winsNeeded: Int
        /// Steps left in the countdown or round-over card.
        public var phaseSteps: Int = Bumper.firstCountdownSteps
        /// Steps since "GO" this round.
        public var fightSteps: Int = 0
        /// Current usable pan radius.
        public var radius: Double = Bumper.panRadius
        /// Every puck in seat order (players who left stay, flagged `hasLeft`, for the standings).
        public var pucks: [Puck]
        public var pickup: Pickup?
        /// Fight step at which the next pickup appears.
        public var nextPickupAt: Int = Bumper.pickupFirstSteps
        /// Centre of this round's butter patch.
        public var butter: Vec2 = .zero
        /// Pucks on the pan when the round started.
        public var contestants: Int = 0
        /// Winner of the round that just ended (nil during a round, or after a round nobody won).
        public var roundWinner: PlayerID?
        /// Set when the round that just ended decided the match (the card says so, then the match ends).
        public var matchDecided = false
        /// Players at the start.
        public var startedWith: Int
        /// True when the match ended because too few players were left.
        public var endedByDepartures = false
        /// A Learn match (`GameSetting.isLesson`): the computer players it is still holding back, until the first
        /// input from any of them (the lesson lets them play). Meanwhile the round stands still: the clock doesn't
        /// run (no shrinking, no pickups, no time limit) and nobody slides off (a toy at the rim stays on it).
        /// Nil in an ordinary match and once they play.
        public var lessonHeld: [PlayerID]?
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Latest controls: the stick (`x`, `y` in -1…1, screen axes, y down; longer than 1 is shortened to 1),
        /// `dash` a counter the phone bumps on every Bonk press (never decreases; a jump fires one dash), and
        /// `seq` increasing with every send (0 = unnumbered). Sent on change and on a heartbeat.
        case input(x: Double, y: Double, dash: Int, seq: Int)
    }

    /// One puck in the snapshot. Short JSON keys keep 6 pucks around 0.6 KB.
    public struct PuckView: Codable, Sendable, Equatable, Identifiable {
        public var id: PlayerID
        public var x: Double
        public var y: Double
        public var vx: Double
        public var vy: Double
        public var heading: Double
        public var status: PuckStatus
        /// Fall animation progress 0…1 while falling.
        public var fall: Double?
        public var wins: Int
        /// True while dashing.
        public var dashing: Bool?
        /// True for a few steps after a hard hit (flash).
        public var hit: Bool?
        public var effect: PickupKind?
        /// Share of the effect still to run (1 just taken, toward 0 as it wears off), drawn as a ring round the toy
        /// that everyone sees. Nil without an effect, and from hosts older than the ring.
        public var effectShare: Double?

        enum CodingKeys: String, CodingKey {
            case id = "i", x, y, vx = "u", vy = "v", heading = "h", status = "s", fall = "f", wins = "w",
                 dashing = "d", hit = "k", effect = "e", effectShare = "el"
        }

        public init(id: PlayerID, x: Double, y: Double, vx: Double = 0, vy: Double = 0, heading: Double = 0,
                    status: PuckStatus = .active, fall: Double? = nil, wins: Int = 0, dashing: Bool? = nil,
                    hit: Bool? = nil, effect: PickupKind? = nil, effectShare: Double? = nil) {
            self.id = id; self.x = x; self.y = y; self.vx = vx; self.vy = vy; self.heading = heading
            self.status = status; self.fall = fall; self.wins = wins; self.dashing = dashing; self.hit = hit
            self.effect = effect; self.effectShare = effectShare
        }

        public var position: Vec2 { Vec2(x, y) }
        public var velocity: Vec2 { Vec2(vx, vy) }
        public var isActive: Bool { status == .active }
        public var isDashing: Bool { dashing == true }
    }

    public struct PickupView: Codable, Sendable, Equatable {
        public var kind: PickupKind
        public var x: Double
        public var y: Double

        enum CodingKeys: String, CodingKey { case kind = "k", x, y }

        public var position: Vec2 { Vec2(x, y) }
    }

    /// Full snapshot, re-sent every step.
    public struct PublicView: Codable, Sendable, Equatable {
        /// Simulation step number (strictly increasing for the whole match).
        public var tick: Int
        public var phase: Phase
        public var round: Int
        public var winsNeeded: Int
        /// Seconds left in the countdown or the round-over card.
        public var countdown: Double
        /// Seconds left before the round's time limit (fight only).
        public var timeLeft: Double?
        /// Current usable pan radius.
        public var radius: Double
        /// Pucks of players still in the match, in seat order.
        public var pucks: [PuckView]
        public var pickup: PickupView?
        public var butter: Vec2
        /// Winner of the round just ended (round-over card).
        public var roundWinner: PlayerID?
        /// True on the round-over card when that round decided the match.
        public var matchDecided: Bool?

        enum CodingKeys: String, CodingKey {
            case tick = "t", phase = "ph", round = "n", winsNeeded = "wn", countdown = "cd", timeLeft = "tl",
                 radius = "r", pucks = "p", pickup = "pk", butter = "b", roundWinner = "rw", matchDecided = "md"
        }

        public func puck(_ id: PlayerID) -> PuckView? { pucks.first { $0.id == id } }

        /// Fight steps since "GO", worked back from `timeLeft`; nil outside the fight.
        public var fightStep: Int? {
            guard phase == .fight, let timeLeft, timeLeft.isFinite else { return nil }
            return Bumper.roundTimeLimitSteps - Int((timeLeft / Bumper.dt).rounded())
        }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        /// Latest input `seq` the host has received from this player.
        public var ack: Int
        /// Latest dash counter the host has processed.
        public var dashAck: Int
        /// Seconds until Bonk is ready again (0 = ready).
        public var cooldown: Double
        /// Seconds left on a pickup's effect.
        public var effectLeft: Double?

        enum CodingKeys: String, CodingKey { case ack = "a", dashAck = "dk", cooldown = "c", effectLeft = "e" }

        public init(ack: Int = 0, dashAck: Int = 0, cooldown: Double = 0, effectLeft: Double? = nil) {
            self.ack = ack; self.dashAck = dashAck; self.cooldown = cooldown; self.effectLeft = effectLeft
        }
    }

    // MARK: Info

    public static let info = GameInfo(
        id: "bumper",
        title: "Bumper Pan",
        tagline: "Knock the other wind-up toys off the frying pan.",
        rules: """
        Everyone is a wind-up toy sliding around on a large frying pan. Knock the others over the edge. The last toy on the pan wins the round. Win 4 rounds to win the match (3 rounds when four or more are playing).

        Drag anywhere on the left half of the screen to roll. The further you drag, the faster you go. You slide a little, so start turning early.

        Tap Bonk on the right for a quick burst forward. Hit someone during the burst and they are pushed much further. Bonk needs a moment to wind up again; the ring around the button shows when it is ready.

        The pan starts cold, and for the first three seconds nobody can go over its edge. Then it heats up and the safe middle gets smaller. The hot ring outside it knocks you out, and a dashed line shows where the edge goes next. The butter puddle is slippery and hard to steer on. Near the edge, pull back toward the middle and your toy grips the pan harder, so a quick save can keep you on.

        Grab a pickup when one appears. Cast iron makes you heavy and hard to push. Jelly makes you bouncy, so anyone who hits you is pushed away. Each lasts a few seconds, and a ring round the toy shows how long is left. Pickups tend to appear nearer whoever has won the fewest rounds.

        If a round runs out of time, the toy closest to the middle wins it.
        """,
        quickStart: [
            QuickStep(symbol: "frying.pan.fill", text: "Knock the other toys off the frying pan"),
            QuickStep(symbol: "hand.draw.fill", text: "Drag on the left to roll, tap Bonk to bash"),
            QuickStep(symbol: "trophy.fill", text: "Last toy on the pan wins the round"),
        ],
        symbol: "frying.pan.fill",
        categories: [.realtime, .party, .kids],
        minPlayers: 2, maxPlayers: 6, minimumAge: 6, estimatedMinutes: 6,
        tickRate: Bumper.stepRate, sendsViewsUnreliably: true, sendsActionsUnreliably: true,
        // 2: the larger pan and its cold start. A phone on version 1 frames, draws and predicts the smaller pan.
        wireVersion: 2)

    // MARK: Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        let pucks = players.enumerated().map { seat, player in Puck(id: player.id, seat: seat) }
        var state = State(rng: GameRNG(seed: seed),
                          names: Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
                          winsNeeded: winsNeeded(players: players.count), pucks: pucks,
                          startedWith: players.count)
        if pucks.isEmpty {
            state.phase = .finished
        } else {
            BumperSimulation.setUpRound(&state)
            state.phaseSteps = firstCountdownSteps
        }
        return state
    }

    /// A Learn match holds still until its computer players join in (`State.lessonHeld`).
    public static func initialState(players: [PlayerInfo], seed: UInt64, settings: GameSettingValues) -> State {
        var state = initialState(players: players, seed: seed)
        let bots = players.filter(\.isBot).map(\.id)
        if GameSetting.isLesson(settings), !bots.isEmpty { state.lessonHeld = bots }
        return state
    }

    /// Round wins to take the match: 4 at a small table, 3 with four or more players (so a big match stays short).
    public static func winsNeeded(players: Int) -> Int { players >= 4 ? 3 : 4 }

    // MARK: Reduce

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.input(x, y, dash, seq), from: player):
            guard state.phase != .finished else { throw GameError.gameOver }
            guard let i = state.pucks.firstIndex(where: { $0.id == player && !$0.hasLeft }) else {
                throw GameError("You're not playing in this match")
            }
            guard x.isFinite, y.isFinite else { throw GameError("Those controls didn't make sense") }
            guard seq >= 0, dash >= 0 else { throw GameError("Those controls arrived scrambled") }
            if state.lessonHeld?.contains(player) == true { state.lessonHeld = nil }   // the lesson let them play
            var p = state.pucks[i]
            let last = p.lastSeq
            // A late, out-of-order copy: ignore it quietly (the newer input already carries its dash count).
            if isStale(seq: seq, last: last) { return [] }
            let restarted = seq != 0 && seq < last
            if restarted { p.lastDash = 0 }   // the phone rebuilt its screen: both counters start again
            p.stick = clampedStick(x, y)
            p.inputAge = 0
            if seq != 0 { p.lastSeq = seq }
            if dash > p.lastDash {
                // One press (or several merged by a lost packet) fires one dash, only while fighting.
                if state.phase == .fight && p.status == .active { p.dashQueued = dashBufferSteps }
                p.lastDash = dash
            } else if dash < p.lastDash && seq == 0 {
                p.lastDash = dash   // an unnumbered sender restarted its counter
            }
            state.pucks[i] = p
            return []

        case let .tick(elapsed):
            guard state.phase != .finished else { return [] }
            let steps = state.stepper.advance(by: elapsed).steps
            var effects: [GameEffect] = []
            for _ in 0..<steps {
                BumperSimulation.step(&state, effects: &effects)
                if state.phase == .finished { break }
            }
            return effects

        case let .playerLeft(player):
            guard state.phase != .finished,
                  let i = state.pucks.firstIndex(where: { $0.id == player && !$0.hasLeft }) else { return [] }
            state.pucks[i].hasLeft = true
            state.pucks[i].status = .out
            state.pucks[i].stick = .zero
            if state.pickup != nil, state.pucks.allSatisfy({ $0.hasLeft }) { state.pickup = nil }
            var effects: [GameEffect] = [.announce("\(name(player, in: state)) left the game")]
            let present = state.pucks.filter { !$0.hasLeft }
            if present.isEmpty || (state.startedWith > 1 && present.count < 2) {
                state.phase = .finished
                state.endedByDepartures = true
                if let survivor = present.first { effects.append(.haptic(.success, players: [survivor.id])) }
            }
            // Mid-round, the leaver no longer counts: if one puck is left on the pan the round ends next step.
            return effects
        }
    }

    static func name(_ id: PlayerID, in state: State) -> String { state.names[id] ?? "A player" }

    /// A finite stick shortened to length 1 when longer (scaled first, so huge values can't overflow to ∞).
    static func clampedStick(_ x: Double, _ y: Double) -> Vec2 {
        let big = max(abs(x), abs(y))
        let v = big > 1 ? Vec2(x / big, y / big) : Vec2(x, y)
        return v.clamped(length: 1)
    }

    // MARK: Views

    public static func publicView(_ state: State) -> PublicView {
        let pucks = state.pucks.filter { !$0.hasLeft }.map { p in
            PuckView(id: p.id, x: round1(p.position.x), y: round1(p.position.y), vx: round1(p.velocity.x),
                     vy: round1(p.velocity.y), heading: round2(p.heading), status: p.status,
                     fall: p.status == .falling ? round2(Double(p.fall) / Double(fallSteps)) : nil, wins: p.wins,
                     dashing: p.dashing > 0 && p.status == .active ? true : nil,
                     hit: p.hitFlash > 0 && p.status == .active ? true : nil,
                     effect: p.status == .active ? p.effect : nil,
                     effectShare: p.status == .active && p.effect != nil && p.effectLeft > 0
                        ? round2(Double(p.effectLeft) / Double(effectSteps)) : nil)
        }
        let countdown: Double
        switch state.phase {
        case .countdown, .roundOver: countdown = round2(Double(max(0, state.phaseSteps)) * dt)
        case .fight, .finished: countdown = 0
        }
        return PublicView(
            tick: state.stepper.tick, phase: state.phase, round: state.round, winsNeeded: state.winsNeeded,
            countdown: countdown,
            timeLeft: state.phase == .fight ? round2(Double(max(0, roundTimeLimitSteps - state.fightSteps)) * dt) : nil,
            radius: round1(state.radius), pucks: pucks,
            pickup: state.pickup.map { PickupView(kind: $0.kind, x: round1($0.position.x), y: round1($0.position.y)) },
            butter: Vec2(round1(state.butter.x), round1(state.butter.y)),
            roundWinner: state.phase == .roundOver ? state.roundWinner : nil,
            matchDecided: state.phase == .roundOver && state.matchDecided ? true : nil)
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let p = state.pucks.first(where: { $0.id == player && !$0.hasLeft }) else { return PrivateView() }
        return PrivateView(ack: p.lastSeq, dashAck: p.lastDash, cooldown: round2(Double(p.cooldown) * dt),
                           effectLeft: p.effect != nil && p.effectLeft > 0 ? round2(Double(p.effectLeft) * dt) : nil)
    }

    /// Rounds to 1 decimal; non-finite values become 0 (`GameCoding` cannot encode NaN/∞).
    static func round1(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = (v * 10).rounded() / 10
        return r == 0 ? 0 : r
    }

    /// Rounds to 2 decimals; non-finite values become 0.
    static func round2(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = (v * 100).rounded() / 100
        return r == 0 ? 0 : r
    }

    // MARK: Result

    public static func result(_ state: State) -> GameResult? {
        guard state.phase == .finished else { return nil }
        // Players still here by round wins (then knockouts), then everyone who left.
        let present = state.pucks.filter { !$0.hasLeft }.sorted { a, b in
            a.wins != b.wins ? a.wins > b.wins : (a.knockouts != b.knockouts ? a.knockouts > b.knockouts : a.seat < b.seat)
        }
        let gone = state.pucks.filter { $0.hasLeft }.sorted { $0.seat < $1.seat }
        var standings: [PlayerStanding] = []
        var rank = 0
        var previous: (wins: Int, kos: Int)?
        for (i, p) in present.enumerated() {
            if previous.map({ $0.wins != p.wins || $0.kos != p.knockouts }) ?? true { rank = i + 1 }
            previous = (p.wins, p.knockouts)
            standings.append(PlayerStanding(playerID: p.id, rank: rank, score: p.wins, detail: detail(p)))
        }
        let leftRank = present.count + 1
        for p in gone {
            standings.append(PlayerStanding(playerID: p.id, rank: leftRank, score: p.wins, detail: "Left the game"))
        }
        return GameResult(standings: standings, headline: headline(state, order: present), scoreUnit: .rounds)
    }

    /// The score already shows round wins; the row adds how many toys this one bonked off the pan.
    static func detail(_ p: Puck) -> String {
        switch p.knockouts {
        case 0: return "No knockouts"
        case 1: return "1 knockout"
        default: return "\(p.knockouts) knockouts"
        }
    }

    static func headline(_ state: State, order: [Puck]) -> String {
        guard let first = order.first else { return "Everyone left the pan" }
        let winner = name(first.id, in: state)
        if state.endedByDepartures && state.startedWith > 1 { return "\(winner) wins — everyone else left" }
        if order.count > 1, order[1].wins == first.wins, order[1].knockouts == first.knockouts {
            return "It's a tie"
        }
        return "\(winner) wins the match"
    }
}
