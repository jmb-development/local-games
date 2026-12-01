import Foundation
import GameCore
import RealtimeKit

/// Splat Pack: a side-on scrap between small toy figures on a cross-section of a kitchen. Run, jump and lob
/// arcing peas; every hit shoves, and the edge of the counter is as dangerous as running out of health. Before
/// the first round everyone picks a starter perk, and after each round everyone who did not win it picks another.
/// First to `winsToTake` round wins takes the match.
///
/// Real time: the host simulates in fixed 30 Hz steps (`FixedStep`) and sends a compact snapshot every step
/// (unreliably). Inputs are latest-state controls with press counters on a heartbeat; perk picks are ordinary
/// one-shot actions, so actions stay on the reliable channel.
public enum PerkDuel: GameDefinition {
    // MARK: Types

    public enum Phase: String, Codable, Sendable, Hashable {
        /// Figures drop onto the map; controls are live for aiming only.
        case countdown
        case combat
        /// The round's winner is shown.
        case roundOver
        /// Perk picks: the starter pick before round 1 (`round == 0`), then everyone who did not win the round.
        case picking
        /// The match winner is shown; the result follows.
        case matchOver
        case finished
    }

    /// Latest-state controls (spec 8.2). Presses are counters, so a late copy is harmless: each increase of
    /// `jumps` is one jump press, of `dodges` one roll press, of `tap` one auto-aimed flick, of `shots` one flick
    /// along `shotAim` (the aim thumb let go: aim and release).
    public struct DuelInput: Codable, Sendable, Hashable {
        /// Run, -1...1.
        public var mx: Double
        /// -1 up ... 1 down (drop through, fast fall, roll direction).
        public var my: Double
        public var jumpHeld: Bool
        public var jumps: Int
        public var dodges: Int
        /// Aim vector; its length is the power 0.55...1. (0, 0) keeps the last aim.
        public var ax: Double
        public var ay: Double
        /// Keep flicking at the fire interval while true (hold to fire). Computer players use it; a person's phone
        /// aims with `aiming` and flicks on release (`shots`).
        public var fire: Bool
        public var tap: Int
        /// The aim thumb is down and aiming (draws the arc, air-aim hover) without flicking.
        public var aiming: Bool
        /// Release flicks: each increase is one flick along `sx, sy` (direction times power, as `aim`).
        public var shots: Int
        public var sx: Double
        public var sy: Double

        enum CodingKeys: String, CodingKey {
            case mx = "x", my = "y", jumpHeld = "j", jumps = "J", dodges = "d", ax = "u", ay = "v", fire = "f", tap = "t"
            case aiming = "a", shots = "s", sx = "p", sy = "q"
        }

        public init(mx: Double = 0, my: Double = 0, jumpHeld: Bool = false, jumps: Int = 0, dodges: Int = 0,
                    aim: Vec2 = .zero, fire: Bool = false, tap: Int = 0, aiming: Bool = false, shots: Int = 0,
                    shotAim: Vec2 = .zero) {
            self.mx = mx
            self.my = my
            self.jumpHeld = jumpHeld
            self.jumps = jumps
            self.dodges = dodges
            ax = aim.x
            ay = aim.y
            self.fire = fire
            self.tap = tap
            self.aiming = aiming
            self.shots = shots
            sx = shotAim.x
            sy = shotAim.y
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mx = try c.decode(Double.self, forKey: .mx)
            my = try c.decode(Double.self, forKey: .my)
            jumpHeld = try c.decode(Bool.self, forKey: .jumpHeld)
            jumps = try c.decode(Int.self, forKey: .jumps)
            dodges = try c.decode(Int.self, forKey: .dodges)
            ax = try c.decode(Double.self, forKey: .ax)
            ay = try c.decode(Double.self, forKey: .ay)
            fire = try c.decode(Bool.self, forKey: .fire)
            tap = try c.decode(Int.self, forKey: .tap)
            // Absent from wire version 2 inputs.
            aiming = try c.decodeIfPresent(Bool.self, forKey: .aiming) ?? false
            shots = try c.decodeIfPresent(Int.self, forKey: .shots) ?? 0
            sx = try c.decodeIfPresent(Double.self, forKey: .sx) ?? 0
            sy = try c.decodeIfPresent(Double.self, forKey: .sy) ?? 0
        }

        public var aim: Vec2 { Vec2(ax, ay) }
        /// The aim of the newest release flick.
        public var shotAim: Vec2 { Vec2(sx, sy) }
        /// Aiming in any way: holding fire or aiming to release.
        public var aimHeld: Bool { fire || aiming }
        public static let idle = DuelInput()

        var isFinite: Bool { mx.isFinite && my.isFinite && ax.isFinite && ay.isFinite && sx.isFinite && sy.isFinite }
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Controls; `seq` increases with every send (0 = unnumbered) and is echoed back as `ack`.
        case input(DuelInput, seq: Int)
        /// Take one of the perks on offer.
        case pick(Perk)
    }

    /// One fighter (host only). Its index in `State.fighters` is its seat.
    public struct Fighter: Codable, Sendable, Equatable {
        public var id: PlayerID
        public var seat: Int
        public var body = DuelBody()
        /// Unit vector the spoon points along.
        public var aim: Vec2 = Vec2(1, 0)
        /// Flick power, `Tuning.minPower`...1.
        public var power = 1.0
        public var hp = Tuning.baseHP
        public var ammo = Tuning.magazine
        /// Seconds of reload left (0 = not reloading).
        public var reload = 0.0
        /// Seconds until the next flick may leave.
        public var cooldown = 0.0
        public var sinceShot = 0.0
        /// Shield bubbles left this round.
        public var shield = 0
        /// Seconds during which nothing can hurt or shove this fighter (set back after a fall, perk effects).
        public var untouchable = 0.0
        public var status = StatusBlock()
        public var alive = true
        public var hasLeft = false
        /// False until this seat's first input arrives (spec 8.6: an old build never sends one).
        public var everSentInput = false
        public var wins = 0
        /// Rivals knocked out this match.
        public var knockouts = 0
        /// Times this fighter fell off this match.
        public var falls = 0
        public var perks: [Perk] = []
        /// Perks on offer while picking (empty otherwise).
        public var offer: [Perk] = []
        /// The previous offer (not repeated next time unless nothing else fits).
        public var lastOffer: [Perk] = []
        /// The perk taken in the current pick break.
        public var lastPick: Perk?
        /// Picks still to make from `offer`.
        public var picksLeft = 0
        /// Offers in a row with nothing rare or better.
        public var dryOffers = 0
        public var input = DuelInput.idle
        public var inputAge = 0
        public var lastSeq = 0
        /// The last `DuelInput.tap` value acted on.
        public var tapsSeen = 0
        /// The last `DuelInput.shots` value acted on.
        public var shotsSeen = 0
        /// Seat of the rival who last hurt or shoved this fighter this round, and when (`roundSteps`).
        public var lastHitBy: Int?
        public var lastHitAt = 0
        /// Flicks made this round (a flick of several pellets counts once; perk-made peas never count).
        public var flickCount = 0
        /// Splats made on terrain this round.
        public var splatCount = 0
        /// Steps left of the pass-through window after a roll ends.
        public var rollGrace = 0
        /// Seconds stood on a hot ring since the last forced hop.
        public var hobClock = 0.0
        /// The aim thumb was down last step (for the first-flick delay).
        public var wasFiring = false
        // Package scratch (each package owns its struct; see PerkDuel+Hooks.swift)
        public var pea = PeaFighterData()
        public var bodyData = BodyFighterData()
        public var kitchen = KitchenFighterData()
        public var rare = RareFighterData()

        public init(id: PlayerID, seat: Int) {
            self.id = id
            self.seat = seat
        }

        /// This fighter's numbers after every perk (rebuilt each call; perks are the only thing stored).
        public var stats: Stats { Stats(perks: perks) }
        public var isPresent: Bool { !hasLeft }
        public var isPicking: Bool { !offer.isEmpty }
        /// Peas, bursts and contact pass through: rolling (plus the grace steps after it) or untouchable.
        public var isPassThrough: Bool { body.isRolling || rollGrace > 0 || untouchable > 0 }
    }

    public enum PopKind: Int, Codable, Sendable, Hashable {
        case hit = 0, splat, bounce, burst, shield, parry, knockout, fall, setBack, stomp, crumb, eat,
             launch, catapult, breakPiece, steamStart, sneeze, freeze, swap, yank, panic, whirl, kettle
    }

    /// A short-lived visual effect, sent to the phones for `Tuning.popSteps` steps.
    public struct Pop: Codable, Sendable, Equatable {
        public var pos: Vec2
        public var kind: PopKind
        public var steps: Int
        /// Extra detail for the phones (a seat, a radius, a direction in whole degrees), by kind.
        public var data: Int?
        /// A fall's credited rival (the seat who knocked them off), so each phone can say so in its own notice
        /// line instead of an app toast. Nil for every other kind.
        public var by: Int?

        public init(pos: Vec2, kind: PopKind, steps: Int = Tuning.popSteps, data: Int? = nil, by: Int? = nil) {
            self.pos = pos
            self.kind = kind
            self.steps = steps
            self.data = data
            self.by = by
        }
    }

    public struct State: Codable, Sendable, Equatable {
        public var rng: GameRNG
        public var names: [PlayerID: String]
        public var clock = FixedStep(rate: Tuning.stepRate, maxSteps: 5)
        public var phase: Phase = .picking
        /// Steps left in a timed phase (countdown, roundOver, picking, matchOver).
        public var phaseSteps: Int = Tuning.pickSteps
        /// 0 during the starter pick, then the round being played.
        public var round = 0
        /// Steps since the round's combat began.
        public var roundSteps = 0
        public var winsToTake: Int
        /// The maps in this match's order; round `r` plays `mapOrder[(r - 1) % mapOrder.count]`.
        public var mapOrder: [MapID]
        public var map: MapID
        public var mirror = false
        /// This round is on the map's wider cut (three or more players at its start, `Tuning.widerMapsForMore`).
        public var wide = false
        /// This match uses the wider cuts at all (`Tuning.widerMapsForMore`; the crowding soak turns it off to
        /// compare).
        public var widerMaps = Tuning.widerMapsForMore
        public var fighters: [Fighter]
        public var shots: [Shot] = []
        /// Peas made this step, merged into `shots` by `flushSpawned`.
        public var spawned: [Shot] = []
        public var dyn: DynState
        public var patches: [Patch] = []
        public var objects: [WorldObject] = []
        public var crumbs: [Vec2] = []
        /// Seconds left for each crumb (same order as `crumbs`).
        public var crumbLife: [Double] = []
        public var pops: [Pop] = []
        public var nextShotID = 1
        public var nextVolley = 1
        public var nextObjectSerial = 1
        /// `clock.tick` when the patch list last changed (for the slow list in the snapshot).
        public var patchesChangedAt = 0
        public var lastRoundWinner: PlayerID?
        public var matchWinner: PlayerID?
        public var startedWith: Int
        public var endedByDepartures = false
        /// The silent-seat check (spec 8.6) has run.
        public var silentChecked = false
        /// A Learn match (`GameSetting.isLesson`): the computer players it is still holding back, until the first
        /// input from any of them (the lesson lets them play). Meanwhile the round holds still: its clock goes round
        /// the first `lessonClockLoop` steps again and again (the hazards keep their rhythm, the kettle never boils,
        /// no time limit) and nobody is knocked out (health stops at 1, a fall sets you back). Nil in an ordinary
        /// match and once they play.
        public var lessonHeld: [PlayerID]?
        // Package scratch
        public var pea = PeaStateData()
        public var bodyData = BodyStateData()
        public var kitchen = KitchenStateData()
        public var rare = RareStateData()

        public init(rng: GameRNG, names: [PlayerID: String], winsToTake: Int, mapOrder: [MapID], fighters: [Fighter]) {
            self.rng = rng
            self.names = names
            self.winsToTake = winsToTake
            self.mapOrder = mapOrder
            map = mapOrder.first ?? .tableEdge
            self.fighters = fighters
            dyn = DynState(map: MapBuild.cached(map, mirror: false))
            startedWith = fighters.count
        }

        /// This round's map, built.
        public var mapBuild: MapBuild { MapBuild.cached(map, mirror: mirror, wide: wide) }
        /// The room as it is now. Building it lists every collider, so fetch it once per phase of a step, not per
        /// query; after changing `dyn`, `patches` or `objects` fetch it again.
        public var world: World { World(map: mapBuild, dyn: dyn, patches: patches, objects: objects, roundSteps: roundSteps) }
        public var roundTime: Double { Double(roundSteps) * Tuning.dt }
        /// Knockback multiplier from the kettle: 1 until it boils, then growing every second.
        public var kettleMul: Double { 1 + Tuning.kettleRamp * max(0, roundTime - Tuning.kettleStart) }
        public var kettleBoiling: Bool { phase == .combat && roundTime >= Tuning.kettleStart }

        func index(of id: PlayerID) -> Int? { fighters.firstIndex { $0.id == id && !$0.hasLeft } }
    }

    // MARK: Info

    public static let info = GameInfo(
        id: "splat-pack",
        title: "Splat Pack",
        tagline: "Flick peas, grab perks, knock them off the table.",
        rules: """
        Everyone is a small toy figure in the kitchen with a pea flicker. Be the last one standing to win the round. The first player to win 5 rounds takes the match (4 rounds with three or four players). With three or four players the kitchen is wider, so there is room to spread out.

        The left thumb moves: slide to run, push down to drop through a ledge. The right thumb aims: drag toward where the pea should go, then let go to flick. Slide back to the middle before letting go to cancel, or just tap to flick at the nearest player. Jump and Roll are the big buttons beside it. Press Jump to jump, press it again in the air for a second jump, and keep your thumb down to jump higher. Roll slips you through peas. After pressing either one, slide your thumb on to aim, and let go to flick. Holding aim while falling slows your fall for a moment, so you can line up a shot in the air.

        Every hit shoves, and shoves harder the lower your health. Peas leave splats that change the footing. Plates tip, crackers break and loose things roll when they are hit or landed on.

        Fall off and you lose 40 health and are set back in play. After 25 seconds the kettle boils. From then on a fall knocks you out and every shove keeps growing. At 45 seconds the round goes to whoever has the most health.

        Everyone picks a perk before the first round. After each round everyone who did not win it picks another, and a player two rounds behind the leader picks two. Perks last for the whole match and work together.

        Everyone needs the latest KTG.
        """,
        quickStart: [
            QuickStep(symbol: "target", text: "Flick peas to splat the others off the table"),
            QuickStep(symbol: "hand.draw.fill", text: "Left thumb runs. Right thumb drags to aim, lets go to flick"),
            QuickStep(symbol: "trophy.fill", text: "Last one standing, or most health at the end, wins"),
        ],
        symbol: "circle.hexagongrid.fill",
        categories: [.realtime, .party],
        minPlayers: 2, maxPlayers: 4, minimumAge: 7, estimatedMinutes: 6,
        tickRate: Tuning.stepRate, sendsViewsUnreliably: true, sendsActionsUnreliably: false,
        // 2: wider maps for three or four players (`PublicView.wide`), which version 1 would draw and predict on
        // the two-player map; and the movement retune (run, roll, hover, ledge assist) its prediction lacks.
        // 3: aim and release (`DuelInput.shots`, `aiming`), which a version 2 host would ignore: no flicks at all.
        wireVersion: 3)

    // MARK: Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var names: [PlayerID: String] = [:]
        var fighters: [Fighter] = []
        for p in players where names[p.id] == nil {
            names[p.id] = p.name
            fighters.append(Fighter(id: p.id, seat: fighters.count))
        }
        var rng = GameRNG(seed: seed)
        let order = rng.shuffled(DuelMaps.all.map(\.id))
        var state = State(rng: rng, names: names, winsToTake: Tuning.winsToTake(players: fighters.count),
                          mapOrder: order.isEmpty ? [.tableEdge] : order, fighters: fighters)
        if fighters.isEmpty {
            state.phase = .finished
        } else if makeOffers(&state) {
            // The starter pick: one card each before round 1.
            state.phase = .picking
            state.phaseSteps = Tuning.pickSteps
        } else {
            startRound(&state)
        }
        return state
    }

    /// A Learn match starts straight on round 1 with no starter perk, and holds still until its computer players
    /// join in (`State.lessonHeld`). They never send an input before that, so the silent-seat check is off.
    public static func initialState(players: [PlayerInfo], seed: UInt64, settings: GameSettingValues) -> State {
        var state = initialState(players: players, seed: seed)
        let bots = players.filter(\.isBot).map(\.id)
        guard GameSetting.isLesson(settings), !bots.isEmpty, state.phase != .finished else { return state }
        state.lessonHeld = bots
        state.silentChecked = true
        if state.phase == .picking {
            for i in state.fighters.indices {
                state.fighters[i].offer = []
                state.fighters[i].picksLeft = 0
            }
            startRound(&state)
        }
        return state
    }

    /// While a Learn match holds its computer players back, the round's clock runs round this many steps (12 s, a
    /// whole number of every hazard's cycle, and well short of the kettle).
    public static let lessonClockLoop = 360

    // MARK: Reduce

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.input(controls, seq), from: player):
            guard state.phase != .finished else { throw GameError.gameOver }
            guard let i = state.index(of: player) else { throw GameError("You're not at the table") }
            guard controls.isFinite else { throw GameError("Those controls didn't make sense") }
            guard seq >= 0, controls.jumps >= 0, controls.dodges >= 0, controls.tap >= 0 else {
                throw GameError("Those controls arrived scrambled")
            }
            if state.lessonHeld?.contains(player) == true { state.lessonHeld = nil }   // the lesson let them play
            let last = state.fighters[i].lastSeq
            if Tuning.isStale(seq: seq, last: last) { return [] }   // late copy
            // The phone rebuilt its screen: its press counters started again too, so take them as already seen
            // (presses only count when a counter rises above what was seen).
            if seq != 0 && seq < last {
                state.fighters[i].body.jumpsSeen = controls.jumps
                state.fighters[i].body.dodgesSeen = controls.dodges
                state.fighters[i].tapsSeen = controls.tap
            }
            var c = controls
            c.mx = min(max(c.mx, -1), 1)
            c.my = min(max(c.my, -1), 1)
            let aim = c.aim.clamped(length: 1)
            c.ax = aim.x
            c.ay = aim.y
            state.fighters[i].input = c
            state.fighters[i].inputAge = 0
            state.fighters[i].everSentInput = true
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
            var effects: [GameEffect] = [.announce("\(name(player, in: state)) left the table")]
            leave(&state, i, effects: &effects)
            return effects
        }
    }

    /// Takes seat `i` out of the match and ends or continues it as the old rules did.
    static func leave(_ state: inout State, _ i: Int, effects: inout [GameEffect]) {
        state.fighters[i].hasLeft = true
        state.fighters[i].alive = false
        state.fighters[i].offer = []
        state.fighters[i].picksLeft = 0
        state.fighters[i].input = .idle
        let present = state.fighters.filter(\.isPresent)
        if present.count < 2 && state.startedWith >= 2 || present.isEmpty {
            state.endedByDepartures = true
            state.matchWinner = present.first?.id
            state.phase = .finished
            if let w = present.first { effects.append(.haptic(.success, players: [w.id])) }
            return
        }
        switch state.phase {
        case .combat:
            checkRoundEnd(&state, effects: &effects)
        case .picking:
            if !state.fighters.contains(where: { $0.isPresent && $0.isPicking }) { startRound(&state) }
        default:
            break
        }
    }

    static func name(_ id: PlayerID?, in state: State) -> String {
        guard let id else { return "Nobody" }
        return state.names[id] ?? "A player"
    }

    static func name(seat: Int, in state: State) -> String {
        state.fighters.indices.contains(seat) ? name(state.fighters[seat].id, in: state) : "A player"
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
            headline = state.endedByDepartures ? "\(name(w, in: state)) wins. Everyone else left."
                                               : "\(name(w, in: state)) takes the match"
        } else {
            headline = "Table cleared"
        }
        return GameResult(standings: standings, headline: headline, scoreUnit: .rounds)
    }

    /// What the result row adds to the round count: knockouts, then the perks taken (by name when there are at
    /// most two different ones, else a count). Nil when there is nothing to tell.
    static func resultDetail(_ f: Fighter) -> String? {
        var parts: [String] = []
        if f.knockouts > 0 { parts.append(f.knockouts == 1 ? "1 knockout" : "\(f.knockouts) knockouts") }
        var kinds: [Perk] = []
        for perk in f.perks where !kinds.contains(perk) { kinds.append(perk) }
        if kinds.count > 2 {
            parts.append("\(f.perks.count) perks")
        } else if !kinds.isEmpty {
            parts.append(kinds.map { perk -> String in
                let n = f.perks.filter { $0 == perk }.count
                return n > 1 ? "\(perk.title) x\(n)" : perk.title
            }.joined(separator: ", "))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
