import Foundation
import GameCore
import RealtimeKit

// MARK: - Snapshots

extension PerkDuel {
    /// One fighter in the snapshot. Short keys; fields at their usual value are left out of the JSON.
    public struct FighterView: Codable, Sendable, Equatable, Identifiable {
        public var id: PlayerID
        public var x: Double
        public var y: Double
        /// Velocity, for interpolation hints and bots' aim lead.
        public var vx: Double
        public var vy: Double
        public var aim: Double
        public var hp: Int
        public var maxHP: Int
        public var ammo: Int
        public var magazine: Int
        /// Reload progress 0...1 while reloading, else nil.
        public var reload: Double?
        /// True while rolling.
        public var dodging: Bool?
        /// Dodge cooldown left as a fraction 0...1 (nil = ready).
        public var dodgeWait: Double?
        public var shield: Int?
        public var slowed: Bool?
        public var radius: Double
        public var wins: Int
        public var perks: [Perk]
        public var alive: Bool
        /// 1 = choosing a perk, 2 = picked (only while picking).
        public var pick: Int?
        /// The perk just picked (only while picking).
        public var picked: Perk?

        enum CodingKeys: String, CodingKey {
            case id = "i", x, y, vx = "u", vy = "v", aim = "a", hp = "h", maxHP = "m", ammo = "am", magazine = "mg",
                 reload = "rl", dodging = "dg", dodgeWait = "dw", shield = "sh", slowed = "sl", radius = "r",
                 wins = "w", perks = "p", alive = "al", pick = "pk", picked = "pp"
        }

        public var position: Vec2 { Vec2(x, y) }
        public var velocity: Vec2 { Vec2(vx, vy) }
        public var isDodging: Bool { dodging ?? false }
        public var isSlowed: Bool { slowed ?? false }
        public var shields: Int { shield ?? 0 }
        public var isChoosing: Bool { pick == 1 }
        public var hasPicked: Bool { pick == 2 }
    }

    /// A pea, encoded as `[id, x, y, radius, ownerSeat]` with whole-number coordinates.
    public struct ShotView: Codable, Sendable, Equatable, Identifiable {
        public var id: Int
        public var x: Double
        public var y: Double
        public var radius: Double
        public var owner: Int

        public init(id: Int, x: Double, y: Double, radius: Double, owner: Int) {
            self.id = id; self.x = x; self.y = y; self.radius = radius; self.owner = owner
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            id = try c.decode(Int.self)
            x = Double(try c.decode(Int.self))
            y = Double(try c.decode(Int.self))
            radius = Double(try c.decode(Int.self))
            owner = try c.decode(Int.self)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(id)
            try c.encode(Int(x.rounded()))
            try c.encode(Int(y.rounded()))
            try c.encode(Int(radius.rounded()))
            try c.encode(owner)
        }

        public var position: Vec2 { Vec2(x, y) }
    }

    /// A butter patch or a pop, encoded as `[x, y, kind]` (kind = owner seat for butter).
    public struct Mark: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var kind: Int

        public init(x: Double, y: Double, kind: Int) {
            self.x = x; self.y = y; self.kind = kind
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            x = Double(try c.decode(Int.self))
            y = Double(try c.decode(Int.self))
            kind = try c.decode(Int.self)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(Int(x.rounded()))
            try c.encode(Int(y.rounded()))
            try c.encode(kind)
        }

        public var position: Vec2 { Vec2(x, y) }
    }

    /// Everything on screen, re-sent every step. With four fighters, a dozen perks each and a full sky of peas it
    /// stays under ~2 KB.
    public struct PublicView: Codable, Sendable, Equatable {
        public var tick: Int
        public var phase: Phase
        /// Seconds left in a timed phase (countdown, roundOver, picking, matchOver).
        public var phaseTime: Double
        public var round: Int
        /// Seconds since the round's combat began.
        public var roundTime: Double
        /// Safe-zone radius (nil while it still covers the whole table).
        public var zone: Double?
        public var layout: Int
        public var mirror: Bool
        public var winsToTake: Int
        /// Fighters still at the table, in seat order.
        public var fighters: [FighterView]
        public var shots: [ShotView]
        /// Butter patches (`kind` = owner seat).
        public var slicks: [Mark]
        /// Pops (`kind` = `PopKind`).
        public var pops: [Mark]
        public var roundWinner: PlayerID?
        public var matchWinner: PlayerID?

        enum CodingKeys: String, CodingKey {
            case tick = "t", phase = "ph", phaseTime = "pt", round = "rd", roundTime = "rt", zone = "z", layout = "ly",
                 mirror = "mr", winsToTake = "wt", fighters = "f", shots = "s", slicks = "k", pops = "e",
                 roundWinner = "lw", matchWinner = "mw"
        }

        public func fighter(_ id: PlayerID) -> FighterView? { fighters.first { $0.id == id } }
        public var obstacles: [Obstacle] { Arena.obstacles(layout: layout, mirror: mirror) }
        /// Seat number of a fighter (its index in `fighters` is not the seat once someone has left).
        public func seat(of id: PlayerID) -> Int? { seats[id] }
        /// Seats by id, rebuilt from fighter order plus `seatList`.
        public var seats: [PlayerID: Int] {
            Dictionary(zip(fighters.map(\.id), seatList), uniquingKeysWith: { first, _ in first })
        }
        /// Seat of each entry in `fighters` (kept separately so the JSON stays small).
        public var seatList: [Int]

        public init(tick: Int, phase: Phase, phaseTime: Double, round: Int, roundTime: Double, zone: Double?,
                    layout: Int, mirror: Bool, winsToTake: Int, fighters: [FighterView], seatList: [Int],
                    shots: [ShotView], slicks: [Mark], pops: [Mark], roundWinner: PlayerID?, matchWinner: PlayerID?) {
            self.tick = tick; self.phase = phase; self.phaseTime = phaseTime; self.round = round
            self.roundTime = roundTime; self.zone = zone; self.layout = layout; self.mirror = mirror
            self.winsToTake = winsToTake; self.fighters = fighters; self.seatList = seatList; self.shots = shots
            self.slicks = slicks; self.pops = pops; self.roundWinner = roundWinner; self.matchWinner = matchWinner
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tick = try c.decode(Int.self, forKey: .tick)
            phase = try c.decode(Phase.self, forKey: .phase)
            phaseTime = try c.decode(Double.self, forKey: .phaseTime)
            round = try c.decode(Int.self, forKey: .round)
            roundTime = try c.decode(Double.self, forKey: .roundTime)
            zone = try c.decodeIfPresent(Double.self, forKey: .zone)
            layout = try c.decode(Int.self, forKey: .layout)
            mirror = try c.decodeIfPresent(Bool.self, forKey: .mirror) ?? false
            winsToTake = try c.decode(Int.self, forKey: .winsToTake)
            let packed = try c.decode([SeatedFighter].self, forKey: .fighters)
            fighters = packed.map(\.fighter)
            seatList = packed.map(\.seat)
            shots = try c.decodeIfPresent([ShotView].self, forKey: .shots) ?? []
            slicks = try c.decodeIfPresent([Mark].self, forKey: .slicks) ?? []
            pops = try c.decodeIfPresent([Mark].self, forKey: .pops) ?? []
            roundWinner = try c.decodeIfPresent(PlayerID.self, forKey: .roundWinner)
            matchWinner = try c.decodeIfPresent(PlayerID.self, forKey: .matchWinner)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(tick, forKey: .tick)
            try c.encode(phase, forKey: .phase)
            try c.encode(phaseTime, forKey: .phaseTime)
            try c.encode(round, forKey: .round)
            try c.encode(roundTime, forKey: .roundTime)
            try c.encodeIfPresent(zone, forKey: .zone)
            try c.encode(layout, forKey: .layout)
            if mirror { try c.encode(true, forKey: .mirror) }
            try c.encode(winsToTake, forKey: .winsToTake)
            try c.encode(zip(fighters, seatList).map { SeatedFighter(fighter: $0, seat: $1) }, forKey: .fighters)
            if !shots.isEmpty { try c.encode(shots, forKey: .shots) }
            if !slicks.isEmpty { try c.encode(slicks, forKey: .slicks) }
            if !pops.isEmpty { try c.encode(pops, forKey: .pops) }
            try c.encodeIfPresent(roundWinner, forKey: .roundWinner)
            try c.encodeIfPresent(matchWinner, forKey: .matchWinner)
        }
    }

    /// A fighter plus its seat number in one JSON object (`"st"` key).
    struct SeatedFighter: Codable {
        var fighter: FighterView
        var seat: Int

        enum SeatKey: String, CodingKey { case seat = "st" }

        init(fighter: FighterView, seat: Int) {
            self.fighter = fighter
            self.seat = seat
        }

        init(from decoder: Decoder) throws {
            fighter = try FighterView(from: decoder)
            seat = try decoder.container(keyedBy: SeatKey.self).decode(Int.self, forKey: .seat)
        }

        func encode(to encoder: Encoder) throws {
            try fighter.encode(to: encoder)
            var c = encoder.container(keyedBy: SeatKey.self)
            try c.encode(seat, forKey: .seat)
        }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        /// Perks on offer to this player right now (empty unless picking).
        public var offer: [Perk]
        /// Latest input `seq` the host has received from this player.
        public var ack: Int

        enum CodingKeys: String, CodingKey { case offer = "o", ack = "a" }

        public init(offer: [Perk] = [], ack: Int = 0) {
            self.offer = offer
            self.ack = ack
        }
    }

    // MARK: Building views

    public static func publicView(_ state: State) -> PublicView {
        let present = state.fighters.filter(\.isPresent)
        let fighters = present.map { f -> FighterView in
            let s = f.stats
            let picking = state.phase == .picking
            return FighterView(
                id: f.id, x: round1(f.pos.x), y: round1(f.pos.y), vx: round1(f.vel.x), vy: round1(f.vel.y),
                aim: round2(f.aim), hp: Int(max(0, f.hp).rounded(.up)), maxHP: Int(s.maxHP.rounded()),
                ammo: f.ammo, magazine: s.magazine,
                reload: f.reload > 0 ? round2(1 - f.reload / s.reloadTime) : nil,
                dodging: f.dodgeTime > 0 ? true : nil,
                dodgeWait: f.dodgeCooldown > 0 ? round1(f.dodgeCooldown / Tuning.dodgeCooldown) : nil,
                shield: f.shield > 0 ? f.shield : nil,
                slowed: f.slowTime > 0 ? true : nil,
                radius: round1(s.radius), wins: f.wins, perks: f.perks, alive: f.alive,
                pick: picking ? (f.isPicking ? 1 : (f.lastPick != nil ? 2 : nil)) : nil,
                picked: picking ? f.lastPick : nil)
        }
        let timed: Bool = [.countdown, .roundOver, .picking, .matchOver].contains(state.phase)
        let t = state.roundTime
        let zone = state.phase == .combat && t > Tuning.zoneStart ? round1(Arena.zoneRadius(atRoundTime: t)) : nil
        return PublicView(
            tick: state.clock.tick, phase: state.phase,
            phaseTime: timed ? round1(Double(max(0, state.phaseSteps)) * Tuning.dt) : 0,
            round: state.round, roundTime: round1(t), zone: zone, layout: state.layout, mirror: state.mirror,
            winsToTake: state.winsToTake, fighters: fighters, seatList: present.map(\.seat),
            shots: state.shots.prefix(Tuning.maxShots).map {
                ShotView(id: $0.id, x: whole($0.pos.x), y: whole($0.pos.y), radius: whole(max(2, $0.radius)), owner: $0.owner)
            },
            slicks: state.slicks.suffix(Tuning.maxSlicks).map { Mark(x: whole($0.pos.x), y: whole($0.pos.y), kind: $0.owner) },
            pops: state.pops.suffix(Tuning.maxPops).map { Mark(x: whole($0.pos.x), y: whole($0.pos.y), kind: $0.kind.rawValue) },
            roundWinner: state.lastRoundWinner, matchWinner: state.matchWinner)
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let i = state.index(of: player) else { return PrivateView() }
        let f = state.fighters[i]
        return PrivateView(offer: state.phase == .picking ? f.offer : [], ack: f.lastSeq)
    }

    /// Rounds to a whole number (what peas and marks are sent as); non-finite values become 0.
    static func whole(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = v.rounded()
        return r == 0 ? 0 : r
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

    // MARK: Interpolation

    /// Blends two snapshots for drawing: fighters and peas by id (aim along the shorter arc); everything else is
    /// taken from the newer one. Things that jumped (a new round, a respawn) are not blended.
    public static func interpolate(_ a: PublicView, _ b: PublicView, _ t: Double) -> PublicView {
        var out = b
        guard a.round == b.round else { return b }
        out.fighters = b.fighters.map { fb in
            guard let fa = a.fighter(fb.id), fa.position.distance(to: fb.position) < 60 else { return fb }
            var f = fb
            f.x = Easing.lerp(fa.x, fb.x, t)
            f.y = Easing.lerp(fa.y, fb.y, t)
            f.aim = AngleMath.lerpAngle(fa.aim, fb.aim, t)
            return f
        }
        var older: [Int: ShotView] = [:]
        for s in a.shots { older[s.id] = s }
        out.shots = b.shots.map { sb in
            // Same id, same shooter and close by: the same pea (ids wrap, so an old id is never trusted alone).
            guard let sa = older[sb.id], sa.owner == sb.owner, sa.position.distance(to: sb.position) < 60 else {
                return sb
            }
            var s = sb
            s.x = Easing.lerp(sa.x, sb.x, t)
            s.y = Easing.lerp(sa.y, sb.y, t)
            return s
        }
        if let za = a.zone, let zb = b.zone { out.zone = Easing.lerp(za, zb, t) }
        return out
    }
}
