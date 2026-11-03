import Foundation
import GameCore
import RealtimeKit

/// Splat Pack: a top-down perk-duel shooter on a kitchen table. Little vinyl figures flick peas at each other
/// from behind mugs, cereal boxes and salt shakers; the last one standing wins the round. Everyone who did not win
/// the round picks one of three perks that change their build for the rest of the match, so the underdogs
/// snowball into wild builds. First to `winsToTake` round wins takes the table.
///
/// Real time: the host simulates in fixed 30 Hz steps (`FixedStep`) — movement, shots, perks, the shrinking safe
/// zone — and the public view is a compact full snapshot (short keys, quantised numbers, capped lists). Inputs
/// are latest-state controls with a sequence number on a heartbeat; perk picks are ordinary one-shot actions, so
/// actions stay on the reliable channel (`sendsActionsUnreliably` is false) while snapshots go unreliably.
public enum PerkDuel: GameDefinition {
    // MARK: Tuning

    public enum Tuning {
        public static let stepRate: Double = 30
        public static let dt: Double = 1 / stepRate

        public static let fighterRadius: Double = 12
        public static let minFighterRadius: Double = 7
        public static let baseHP: Double = 100
        public static let moveSpeed: Double = 140
        public static let maxMoveSpeed: Double = 250
        /// How quickly movement reaches the stick's speed (per second), and on butter.
        public static let accel: Double = 18
        public static let slickAccel: Double = 2.5
        public static let slowFactor: Double = 0.55

        public static let damage: Double = 20
        public static let fireInterval: Double = 0.28
        public static let minFireInterval: Double = 0.08
        public static let shotSpeed: Double = 330
        public static let maxShotSpeed: Double = 660
        public static let shotRadius: Double = 4
        public static let maxShotRadius: Double = 13
        public static let shotLife: Double = 1.15
        public static let magazine = 6
        public static let maxMagazine = 18
        public static let reloadTime: Double = 1.4
        /// Not firing for this long with a part-empty bowl starts a reload by itself.
        public static let idleReloadDelay: Double = 0.7
        public static let knockback: Double = 110

        public static let dodgeTime: Double = 0.22
        public static let butterDodgeBonus: Double = 0.08
        public static let dodgeSpeedFactor: Double = 3
        public static let dodgeCooldown: Double = 2.2

        public static let regenDelay: Double = 2.5
        public static let splashFactor: Double = 0.5
        public static let splitAge: Double = 0.2
        public static let splitSpread: Double = 0.28
        public static let splitDamage: Double = 0.6
        public static let splitRadius: Double = 0.8
        public static let homingRange: Double = 190
        /// How much further a flick reaches on the wide table than on the old portrait one (380 / 330). Perk
        /// ranges that are about finding or reaching a rival (not the size of an effect round a figure) are
        /// written as their old value times this, so they keep the same share of a fight's distance.
        public static let reachScale: Double = (shotSpeed * shotLife) / (300 * 1.1)

        // Pace for the wide table (840 x 480 for two): a little quicker on foot and a longer flick than on the
        // old portrait table, so rivals still find each other within a few seconds of the start.

        /// Safe zone: starts shrinking at `zoneStart` s and is smallest at `zoneEnd` s; outside it hurts.
        public static let zoneStart: Double = 15
        public static let zoneEnd: Double = 30
        public static let zoneMinRadius: Double = 48
        public static let zoneDPS: Double = 18
        /// After `zoneEnd` everyone spoils: this much damage per second, growing by `spoilRamp` every second.
        public static let spoilDPS: Double = 8
        public static let spoilRamp: Double = 3
        /// Hard stop: the healthiest fighter takes the round.
        public static let roundCap: Double = 60

        public static let countdownSteps = 60
        public static let roundOverSteps = 75
        public static let pickSteps = 450
        public static let matchOverSteps = 105

        public static let offerSize = 3
        public static let maxShots = 40
        /// Peas one owner may have in the air (sous chef and turret peas count); the table holds `maxShots`.
        public static let maxShotsPerOwner = 14
        /// Peas per snapshot (the nearest to anyone first); the host simulates up to `maxShots`.
        public static let maxShotsSent = 32
        public static let maxSlicks = 16
        /// Table objects (decoys, mines, boards…) alive at once; the creator's oldest goes first when full.
        public static let maxObjects = 10
        /// A rival pea passing this close to a rolling fighter's edge is a perfect roll.
        public static let perfectRollMargin: Double = 10
        public static let maxPops = 12
        public static let slickRadius: Double = 16
        public static let slickLife: Double = 3
        public static let slickEverySteps = 2
        public static let popSteps = 9

        /// An input older than this (1 s of silence) counts as hands off.
        public static let inputTimeoutSteps = 30
        /// Inputs at most this far below the newest `seq` are late copies and are ignored; further below means the
        /// phone restarted its numbering, so it is accepted. Early on (newest `seq` under twice this) the window is
        /// half the newest `seq`, so a phone that restarts in the first seconds is not shut out until it catches up.
        public static let staleInputWindow = 60
        /// A knockout within this many steps of being hit is credited to the shooter (zone or wilting finishing
        /// off a hurt fighter still counts).
        public static let knockCreditSteps = 90
        /// Pea ids count up to this and wrap; a pea lives about a second, and interpolation also checks the owner
        /// and distance, so a reused id is never mistaken for another pea.
        public static let maxShotID = 999

        /// True when an input numbered `seq` is a late copy of something already handled, given the newest `seq`
        /// seen (`last`). Unnumbered inputs (0) are never stale. Anything further below `last` than the window is
        /// a phone that restarted its numbering.
        public static func isStale(seq: Int, last: Int) -> Bool {
            guard seq != 0, seq < last else { return false }
            return last - seq <= min(staleInputWindow, last / 2)
        }

        /// Round wins needed to take the match.
        public static func winsToTake(players: Int) -> Int { players <= 2 ? 5 : 4 }
    }

    // MARK: Types

    public enum Phase: String, Codable, Sendable, Hashable {
        /// "3-2-1": everyone at their spot, aiming allowed.
        case countdown
        case combat
        /// The round's winner is shown.
        case roundOver
        /// Everyone who did not win the round picks a perk.
        case picking
        /// The match winner is shown; the result follows.
        case matchOver
        case finished
    }

    /// Latest-state controls. Move and aim are vectors (move is clamped to length 1; a zero aim keeps the old
    /// aim). `fire` is held. `dodges` counts dodge-button presses since the screen opened: each increase rolls.
    public struct DuelInput: Codable, Sendable, Hashable {
        public var mx: Double
        public var my: Double
        public var ax: Double
        public var ay: Double
        public var fire: Bool
        public var dodges: Int

        enum CodingKeys: String, CodingKey { case mx = "x", my = "y", ax = "u", ay = "v", fire = "f", dodges = "d" }

        public init(move: Vec2 = .zero, aim: Vec2 = .zero, fire: Bool = false, dodges: Int = 0) {
            mx = move.x; my = move.y; ax = aim.x; ay = aim.y
            self.fire = fire
            self.dodges = dodges
        }

        public var move: Vec2 { Vec2(mx, my) }
        public var aim: Vec2 { Vec2(ax, ay) }
        public static let idle = DuelInput()

        var isFinite: Bool { mx.isFinite && my.isFinite && ax.isFinite && ay.isFinite }
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Controls; `seq` increases with every send (0 = unnumbered) and is echoed back as `ack`.
        case input(DuelInput, seq: Int)
        /// Take one of the perks on offer (a Rain Check break takes two picks).
        case pick(Perk)
    }

    /// One fighter (host only).
    public struct Fighter: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var seat: Int
        public var pos: Vec2 = .zero
        public var vel: Vec2 = .zero
        public var aim: Double = 0
        public var hp: Double = Tuning.baseHP
        public var ammo: Int = Tuning.magazine
        /// Seconds of reload left (0 = not reloading).
        public var reload: Double = 0
        /// Seconds until the next shot may leave.
        public var cooldown: Double = 0
        public var sinceShot: Double = 0
        public var dodgeTime: Double = 0
        public var dodgeCooldown: Double = 0
        public var dodgeDir: Vec2 = .zero
        /// Shield bubbles left this round.
        public var shield: Int = 0
        public var slowTime: Double = 0
        public var sinceHurt: Double = 99
        public var alive = true
        public var hasLeft = false
        public var wins = 0
        public var perks: [Perk] = []
        public var input: DuelInput = .idle
        public var inputAge = 0
        public var lastSeq = 0
        /// The last `DuelInput.dodges` value acted on.
        public var dodgesSeen = 0
        /// Seat of the rival whose pea last hurt this fighter this round, and when (`roundSteps`), for knockout
        /// credit.
        public var lastHitBy: Int?
        public var lastHitAt = 0
        /// Rivals splatted this match.
        public var knockouts = 0
        /// Perks on offer while picking (empty otherwise).
        public var offer: [Perk] = []
        /// The perk taken in the current pick break.
        public var lastPick: Perk?
        /// Steps since the last butter patch was dropped.
        public var slickClock = 0

        // Rolls
        /// Rolls ready (Double Dip holds 2); `dodgeCooldown` recharges one at a time.
        public var rollCharges = 1
        /// Ids of rival peas already counted as a perfect roll during the current roll.
        public var rollPeas: [Int] = []
        /// Seconds during which peas pass through (a hop landing, toasting). Set by packages.
        public var untouchable: Double = 0

        /// Burn, freeze, mark and soggy (slow is `slowTime`).
        public var status = StatusBlock()
        /// A perk on loan for this round (Copycat Cook), counted in `stats`.
        public var borrowed: Perk?

        // Offers (host only)
        /// The previous offer (not repeated next time unless nothing else fits).
        public var lastOffer: [Perk] = []
        /// Offers in a row with nothing rare or better (pity after 3).
        public var dryOffers = 0
        /// Picks still to make from `offer` (2 when redeeming a Rain Check).
        public var picksLeft = 0
        /// This break redeems a held Rain Check (the marker goes after the last pick).
        public var redeeming = false

        // Package scratch (see PerkDuel+Hooks.swift)
        public var tradeOff = TradeOffFighterData()
        public var pea = PeaFighterData()
        public var roll = RollFighterData()
        public var ground = GroundFighterData()
        public var rare = RareFighterData()

        public init(id: PlayerID, seat: Int) {
            self.id = id
            self.seat = seat
        }

        public var stats: Stats { Stats(perks: borrowed.map { perks + [$0] } ?? perks) }
        public var isRolling: Bool { dodgeTime > 0 }
        public var isPresent: Bool { !hasLeft }
        public var isPicking: Bool { !offer.isEmpty }
    }

    /// A flying pea (host only). Its behaviour is copied from the shooter's perks when it is flicked.
    public struct Shot: Codable, Sendable, Equatable {
        public var id: Int
        public var owner: Int
        public var pos: Vec2
        public var vel: Vec2
        public var radius: Double
        public var damage: Double
        public var bounces: Int
        public var pierce: Int
        public var life: Double
        public var age: Double = 0
        public var splits: Int
        public var homing: Double
        public var splash: Double
        public var slow: Double
        public var knock: Double
        public var lifesteal: Double
        /// Seats already hit (a piercing shot hits each fighter once).
        public var hit: [Int] = []
        /// `ShotKind` raw value (sent to phones when not 0).
        public var kind: Int = 0
        /// A spawned extra: never spawns extras, returns, hangs, splits or crumbles.
        public var noProc = false
        /// The flick it came from (split pieces and pellets share it; per-hit counters count a volley once).
        public var volley: Int = 0
        /// Distance flown so far.
        public var travelled: Double = 0
        /// Bounces made so far.
        public var bounced: Int = 0
        /// Flying back to its owner (Ladle Return).
        public var returning = false
        /// Seconds left hanging in place (Drying Rack): still harmful, life paused.
        public var hangLeft: Double = 0
        /// Made by a legendary effect: damage cap 100.
        public var legendary = false
        /// Can hit its own shooter (Pinball Peas after a bounce).
        public var hitsOwner = false
        /// Paring Knife: ignores bubbles, parries, coasters and orbiters.
        public var cutsBlocks = false
        /// Direct shove in px on a hit.
        public var shove: Double = 0
        /// Removed at the end of the step (set it instead of removing peas from `state.shots`).
        public var dead = false
        // Package scratch
        public var tradeOff = TradeOffShotData()
        public var pea = PeaShotData()
        public var roll = RollShotData()
        public var ground = GroundShotData()
        public var rare = RareShotData()
    }

    /// What a pea is, for drawing (`ShotView` 6th element).
    public enum ShotKind: Int, Codable, Sendable {
        case plain = 0, plughole, watermelon, seed, salt, soggy, thorn, parried
    }

    /// A butter patch left by Butter Slide.
    public struct Slick: Codable, Sendable, Equatable {
        public var pos: Vec2
        public var owner: Int
        public var life: Double
    }

    public enum PopKind: Int, Codable, Sendable, Hashable {
        case hit = 0, splash, shield, wall, knockout
        case rewind = 5, yank = 6
        /// Cling Wrap jump to seat 0–3.
        case chain0 = 10, chain1, chain2, chain3
        case blink = 20, shave, pickle, slam, drop, boom, crack, parry, crumble, swap
    }

    /// A short-lived visual effect.
    public struct Pop: Codable, Sendable, Equatable {
        public var pos: Vec2
        public var kind: PopKind
        public var steps: Int
        /// Extra detail for the phones (e.g. a direction in whole degrees), sent as a 4th element.
        public var data: Int?
    }

    public struct State: Codable, Sendable, Equatable {
        public var rng: GameRNG
        public var names: [PlayerID: String]
        public var clock = FixedStep(rate: Tuning.stepRate, maxSteps: 5)
        public var phase: Phase = .countdown
        /// Steps left in a timed phase (countdown, roundOver, picking, matchOver).
        public var phaseSteps: Int = Tuning.countdownSteps
        public var round = 0
        /// Steps since the round's combat began.
        public var roundSteps = 0
        public var winsToTake: Int
        public var fighters: [Fighter]
        public var shots: [Shot] = []
        public var slicks: [Slick] = []
        public var pops: [Pop] = []
        public var nextShotID = 1
        public var nextVolley = 1
        /// Peas made this step, merged into `shots` (with the caps) by `flushSpawned`.
        public var spawned: [Shot] = []
        /// Decoys, mines, boards, whirlpools… in creation order (at most `Tuning.maxObjects`).
        public var objects: [TableObject] = []
        public var nextObjectSerial = 1
        // Package scratch
        public var tradeOff = TradeOffStateData()
        public var pea = PeaStateData()
        public var roll = RollStateData()
        public var ground = GroundStateData()
        public var rare = RareStateData()
        public var layout = 0
        public var mirror = false
        public var lastRoundWinner: PlayerID?
        public var matchWinner: PlayerID?
        public var startedWith: Int
        public var endedByDepartures = false

        /// This match's table (sized by how many players it started with).
        public var arena: Arena { Arena(players: startedWith) }
        public var obstacles: [Obstacle] { arena.obstacles(layout: layout, mirror: mirror) }
        /// Clutter plus table objects that block fighters and peas (cutting boards), in array order.
        public var blockers: [Obstacle] { obstacles + objects.compactMap(\.obstacle) }
        public var roundTime: Double { Double(roundSteps) * Tuning.dt }

        func index(of id: PlayerID) -> Int? { fighters.firstIndex { $0.id == id && !$0.hasLeft } }
    }

    // MARK: Info

    public static let info = GameInfo(
        id: "splat-pack",
        title: "Splat Pack",
        tagline: "Flick peas, grab perks, rule the kitchen table!",
        rules: """
        Everyone is a little figure on the kitchen table with a pea flicker. Knock out everyone else to win the round. The first player to win 5 rounds (4 with three or more players) takes the table.

        Move with the stick on the left. Drag on the right side to aim — you flick peas while your finger is down. A quick tap flicks toward the nearest rival. Your bowl holds 6 peas, then you reload by yourself. Tap the roll button to dodge: you can't be hit while rolling.

        The table is bigger than your screen: the view follows your figure, the map in the corner shows the whole table, and arrows at the edge point to rivals out of sight. Each round moves to the next table: breakfast, picnic or birthday party. Hide behind mugs, plates, baskets and presents — peas can't go through them. After a while the tablecloth starts folding in: stay inside the bright circle or you'll take damage. Hang on too long and everyone starts to wilt, so every round ends.

        After each round, everyone who didn't win picks one of three perks. Cards are common, uncommon, rare or, from the second break, legendary; trade-offs are strong with a catch. Perks last for the whole match and stack, so builds get wild: bouncing peas, burning hot sauce, mines, whirlpools, soap bubbles, butter trails and more. You have 15 seconds to choose, or one is picked for you.

        Prefer one thumb? Switch on auto-flick and your figure flicks at the nearest rival it can see while you move.
        """,
        symbol: "circle.hexagongrid.fill",
        categories: [.realtime, .party],
        minPlayers: 2, maxPlayers: 4, minimumAge: 7, estimatedMinutes: 6,
        tickRate: Tuning.stepRate, sendsViewsUnreliably: true, sendsActionsUnreliably: false)

    // MARK: Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var names: [PlayerID: String] = [:]
        var fighters: [Fighter] = []
        for p in players where names[p.id] == nil {
            names[p.id] = p.name
            fighters.append(Fighter(id: p.id, seat: fighters.count))
        }
        var state = State(rng: GameRNG(seed: seed), names: names,
                          winsToTake: Tuning.winsToTake(players: fighters.count),
                          fighters: fighters, startedWith: fighters.count)
        if fighters.isEmpty {
            state.phase = .finished
        } else {
            startRound(&state)
        }
        return state
    }

    // MARK: Reduce

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.input(controls, seq), from: player):
            guard state.phase != .finished else { throw GameError.gameOver }
            guard let i = state.index(of: player) else { throw GameError("You're not at the table") }
            guard controls.isFinite else { throw GameError("Those controls didn't make sense") }
            guard seq >= 0, controls.dodges >= 0 else { throw GameError("Those controls arrived scrambled") }
            let last = state.fighters[i].lastSeq
            if Tuning.isStale(seq: seq, last: last) { return [] }   // late copy
            // The phone rebuilt its screen: its dodge counter started again too, so take it as already seen
            // (otherwise any difference from the old count would roll at once).
            if seq != 0 && seq < last { state.fighters[i].dodgesSeen = controls.dodges }
            var c = controls
            let move = c.move.clamped(length: 1)
            c.mx = move.x
            c.my = move.y
            state.fighters[i].input = c
            state.fighters[i].inputAge = 0
            if seq != 0 { state.fighters[i].lastSeq = seq }
            return []

        case let .action(.pick(perk), from: player):
            guard state.phase != .finished, state.phase != .matchOver else { throw GameError.gameOver }
            guard let i = state.index(of: player) else { throw GameError("You're not at the table") }
            guard state.phase == .picking else { throw GameError("It's not time to pick a perk") }
            let f = state.fighters[i]
            guard f.isPicking else {
                throw GameError(f.lastPick != nil ? "You already picked a perk" : "Round winners don't pick a perk")
            }
            guard f.offer.contains(perk) else { throw GameError("That perk isn't on offer") }
            var effects: [GameEffect] = [.haptic(perk.rarity == .legendary ? .heavy : .success, players: [player])]
            take(perk, fighter: i, in: &state, effects: &effects)
            if !state.fighters.contains(where: { $0.isPresent && $0.isPicking }) {
                startRound(&state)
                effects.append(.haptic(.light, players: []))
            }
            return effects

        case let .tick(elapsed):
            guard state.phase != .finished else { return [] }
            let steps = state.clock.advance(by: elapsed).steps
            var effects: [GameEffect] = []
            for _ in 0..<steps {
                step(&state, effects: &effects)
                if state.phase == .finished { break }
            }
            return effects

        case let .playerLeft(player):
            guard state.phase != .finished, let i = state.index(of: player) else { return [] }
            state.fighters[i].hasLeft = true
            state.fighters[i].alive = false
            state.fighters[i].offer = []
            state.fighters[i].input = .idle
            var effects: [GameEffect] = [.announce("\(name(player, in: state)) left the table")]
            let present = state.fighters.filter(\.isPresent)
            if present.count < 2 && state.startedWith >= 2 || present.isEmpty {
                state.endedByDepartures = true
                state.matchWinner = present.first?.id
                state.phase = .finished
                if let w = present.first { effects.append(.haptic(.success, players: [w.id])) }
                return effects
            }
            switch state.phase {
            case .combat:
                checkRoundEnd(&state, effects: &effects)
            case .picking:
                if !state.fighters.contains(where: { $0.isPresent && $0.isPicking }) { startRound(&state) }
            default:
                break
            }
            return effects
        }
    }

    static func name(_ id: PlayerID?, in state: State) -> String {
        guard let id else { return "Nobody" }
        return state.names[id] ?? "A player"
    }

    // MARK: Result

    /// Final order: the match winner, then by round wins (seat breaks ties), then players who left.
    static func finalOrder(_ state: State) -> [Fighter] {
        let present = state.fighters.filter(\.isPresent).sorted { a, b in
            if a.id == state.matchWinner { return b.id != state.matchWinner }
            if b.id == state.matchWinner { return false }
            return a.wins != b.wins ? a.wins > b.wins : a.seat < b.seat
        }
        return present + state.fighters.filter(\.hasLeft).sorted { $0.seat < $1.seat }
    }

    public static func result(_ state: State) -> GameResult? {
        guard state.phase == .finished else { return nil }
        var standings: [PlayerStanding] = []
        var rank = 0
        var previous: (wins: Int, left: Bool, winner: Bool)?
        for (k, f) in finalOrder(state).enumerated() {
            let isWinner = f.id == state.matchWinner
            let key = (wins: f.wins, left: f.hasLeft, winner: isWinner)
            if previous == nil || previous!.wins != key.wins || previous!.left != key.left || previous!.winner || isWinner {
                rank = k + 1
            }
            previous = key
            let detail = f.hasLeft ? "Left the table" : resultDetail(f)
            standings.append(PlayerStanding(playerID: f.id, rank: rank, score: f.wins, detail: detail))
        }
        let headline: String
        if let w = state.matchWinner {
            headline = state.endedByDepartures ? "\(name(w, in: state)) wins — everyone else left"
                                               : "\(name(w, in: state)) takes the table!"
        } else {
            headline = "Table cleared"
        }
        return GameResult(standings: standings, headline: headline, scoreUnit: .rounds)
    }

    /// What the result row adds to the round count: splats, then the perks taken (by name when there are at
    /// most two different ones, else a count). Nil when there is nothing to tell.
    static func resultDetail(_ f: Fighter) -> String? {
        var parts: [String] = []
        if f.knockouts > 0 { parts.append(f.knockouts == 1 ? "1 splat" : "\(f.knockouts) splats") }
        var kinds: [Perk] = []
        for perk in f.perks where !kinds.contains(perk) { kinds.append(perk) }
        if kinds.count > 2 {
            parts.append("\(f.perks.count) perks")
        } else if !kinds.isEmpty {
            parts.append(kinds.map { perk -> String in
                let n = f.perks.filter { $0 == perk }.count
                return n > 1 ? "\(perk.title) ×\(n)" : perk.title
            }.joined(separator: ", "))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
