import Foundation
import GameCore
import RealtimeKit

// MARK: - Snapshots

extension PerkDuel {
    /// One fighter in the snapshot. Short keys; fields at their usual value are left out of the JSON.
    /// `perks` is only sent outside combat (it can't change mid-round): phones and bots cache it per seat.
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
        /// Dodge cooldown left as a fraction 0...1 (nil = a roll is ready).
        public var dodgeWait: Double?
        public var shield: Int?
        /// `FighterFlag` bits (nil = none).
        public var flags: Int?
        /// Lazy Susan orbiters up.
        public var orbiters: Int?
        /// Copycat Cook's borrowed perk id this round.
        public var borrowedID: Int?
        /// Plate Swap target seat (during its telegraph only).
        public var swapTarget: Int?
        public var radius: Double
        public var wins: Int
        /// Empty in combat snapshots (see above). Unknown ids from newer builds are dropped.
        public var perks: [Perk]
        public var alive: Bool
        /// 1 = choosing a perk, 2 = picked (only while picking).
        public var pick: Int?
        /// The perk just picked (only while picking).
        public var picked: Perk?

        enum CodingKeys: String, CodingKey {
            case id = "i", x, y, vx = "u", vy = "v", aim = "a", hp = "h", maxHP = "m", ammo = "am", magazine = "mg",
                 reload = "rl", dodgeWait = "dw", shield = "sh", flags = "fl", orbiters = "lz", borrowedID = "cc",
                 swapTarget = "sw", radius = "r", wins = "w", perks = "p", alive = "al", pick = "pk", picked = "pp"
        }

        public init(id: PlayerID, x: Double, y: Double, vx: Double, vy: Double, aim: Double, hp: Int, maxHP: Int,
                    ammo: Int, magazine: Int, reload: Double? = nil, dodgeWait: Double? = nil, shield: Int? = nil,
                    flags: Int? = nil, radius: Double, wins: Int, perks: [Perk], alive: Bool, pick: Int? = nil,
                    picked: Perk? = nil) {
            self.id = id; self.x = x; self.y = y; self.vx = vx; self.vy = vy; self.aim = aim; self.hp = hp
            self.maxHP = maxHP; self.ammo = ammo; self.magazine = magazine; self.reload = reload
            self.dodgeWait = dodgeWait; self.shield = shield; self.flags = flags; self.radius = radius
            self.wins = wins; self.perks = perks; self.alive = alive; self.pick = pick; self.picked = picked
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // Combat snapshots leave the id out: the seat says who it is (see `PerkCache.resolve`).
            id = try c.decodeIfPresent(PlayerID.self, forKey: .id) ?? PlayerID("")
            x = try c.decode(Double.self, forKey: .x)
            y = try c.decode(Double.self, forKey: .y)
            vx = try c.decodeIfPresent(Double.self, forKey: .vx) ?? 0
            vy = try c.decodeIfPresent(Double.self, forKey: .vy) ?? 0
            aim = try c.decodeIfPresent(Double.self, forKey: .aim) ?? 0
            hp = try c.decode(Int.self, forKey: .hp)
            maxHP = try c.decode(Int.self, forKey: .maxHP)
            ammo = try c.decodeIfPresent(Int.self, forKey: .ammo) ?? 0
            magazine = try c.decodeIfPresent(Int.self, forKey: .magazine) ?? Tuning.magazine
            reload = try c.decodeIfPresent(Double.self, forKey: .reload)
            dodgeWait = try c.decodeIfPresent(Double.self, forKey: .dodgeWait)
            shield = try c.decodeIfPresent(Int.self, forKey: .shield)
            flags = try c.decodeIfPresent(Int.self, forKey: .flags)
            orbiters = try c.decodeIfPresent(Int.self, forKey: .orbiters)
            borrowedID = try c.decodeIfPresent(Int.self, forKey: .borrowedID)
            swapTarget = try c.decodeIfPresent(Int.self, forKey: .swapTarget)
            radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? Tuning.fighterRadius
            wins = try c.decodeIfPresent(Int.self, forKey: .wins) ?? 0
            perks = Perk.known(try c.decodeIfPresent([Int].self, forKey: .perks) ?? [])
            alive = try c.decodeIfPresent(Bool.self, forKey: .alive) ?? true
            pick = try c.decodeIfPresent(Int.self, forKey: .pick)
            picked = try c.decodeIfPresent(Int.self, forKey: .picked).flatMap(Perk.init(rawValue:))
        }

        public func encode(to encoder: Encoder) throws { try encode(to: encoder, includeID: true) }

        func encode(to encoder: Encoder, includeID: Bool) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            if includeID { try c.encode(id, forKey: .id) }
            try c.encode(x, forKey: .x)
            try c.encode(y, forKey: .y)
            try c.encode(vx, forKey: .vx)
            try c.encode(vy, forKey: .vy)
            try c.encode(aim, forKey: .aim)
            try c.encode(hp, forKey: .hp)
            try c.encode(maxHP, forKey: .maxHP)
            try c.encode(ammo, forKey: .ammo)
            try c.encode(magazine, forKey: .magazine)
            try c.encodeIfPresent(reload, forKey: .reload)
            try c.encodeIfPresent(dodgeWait, forKey: .dodgeWait)
            try c.encodeIfPresent(shield, forKey: .shield)
            try c.encodeIfPresent(flags, forKey: .flags)
            try c.encodeIfPresent(orbiters, forKey: .orbiters)
            try c.encodeIfPresent(borrowedID, forKey: .borrowedID)
            try c.encodeIfPresent(swapTarget, forKey: .swapTarget)
            try c.encode(radius, forKey: .radius)
            try c.encode(wins, forKey: .wins)
            if !perks.isEmpty { try c.encode(perks.map(\.rawValue), forKey: .perks) }
            if !alive { try c.encode(false, forKey: .alive) }
            try c.encodeIfPresent(pick, forKey: .pick)
            try c.encodeIfPresent(picked?.rawValue, forKey: .picked)
        }

        public var position: Vec2 { Vec2(x, y) }
        public var velocity: Vec2 { Vec2(vx, vy) }
        public func has(_ flag: Int) -> Bool { (flags ?? 0) & flag != 0 }
        public var isDodging: Bool { has(FighterFlag.dodging) }
        public var isSlowed: Bool { has(FighterFlag.slowed) }
        public var isHidden: Bool { has(FighterFlag.hidden) }
        public var shields: Int { shield ?? 0 }
        public var isChoosing: Bool { pick == 1 }
        public var hasPicked: Bool { pick == 2 }
        /// Seasoning level 0–5.
        public var seasoning: Int { ((flags ?? 0) & FighterFlag.seasoningMask) >> FighterFlag.seasoningShift }
        public var borrowed: Perk? { borrowedID.flatMap(Perk.init(rawValue:)) }
        /// The build for `Stats` on phones and bots: perks plus this round's borrowed one.
        public var build: [Perk] { borrowed.map { perks + [$0] } ?? perks }
    }

    /// A pea, encoded as `[id, x/2, y/2, radius, ownerSeat]` (coordinates on a 2-px grid), plus a 6th element for
    /// its `ShotKind` when it isn't plain.
    public struct ShotView: Codable, Sendable, Equatable, Identifiable {
        public var id: Int
        public var x: Double
        public var y: Double
        public var radius: Double
        public var owner: Int
        /// `ShotKind` raw value (unknown kinds draw as plain peas).
        public var kind: Int

        public init(id: Int, x: Double, y: Double, radius: Double, owner: Int, kind: Int = 0) {
            self.id = id; self.x = x; self.y = y; self.radius = radius; self.owner = owner; self.kind = kind
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            id = try c.decode(Int.self)
            x = Double(try c.decode(Int.self)) * Self.grid
            y = Double(try c.decode(Int.self)) * Self.grid
            radius = Double(try c.decode(Int.self))
            owner = try c.decode(Int.self)
            kind = c.isAtEnd ? 0 : try c.decode(Int.self)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(id)
            try c.encode(Int((x / Self.grid).rounded()))
            try c.encode(Int((y / Self.grid).rounded()))
            try c.encode(Int(radius.rounded()))
            try c.encode(owner)
            if kind != 0 { try c.encode(kind) }
        }

        /// Positions are sent in steps of this many table units (2 px: a pea is 8 px across).
        public static let grid: Double = 2

        /// A coordinate snapped to the grid (what a phone will see).
        public static func snap(_ v: Double) -> Double {
            guard v.isFinite else { return 0 }
            let r = (v / grid).rounded() * grid
            return r == 0 ? 0 : r
        }

        public var shotKind: ShotKind { ShotKind(rawValue: kind) ?? .plain }

        public var position: Vec2 { Vec2(x, y) }
    }

    /// A butter patch, a pop or a table object, encoded as `[x, y, kind]` (kind = owner seat for butter), plus a
    /// 4th element when `data` is set (a pop's detail, a table object's owner seat).
    public struct Mark: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var kind: Int
        public var data: Int?

        public init(x: Double, y: Double, kind: Int, data: Int? = nil) {
            self.x = x; self.y = y; self.kind = kind; self.data = data
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            x = Double(try c.decode(Int.self))
            y = Double(try c.decode(Int.self))
            kind = try c.decode(Int.self)
            data = c.isAtEnd ? nil : try c.decode(Int.self)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(Int(x.rounded()))
            try c.encode(Int(y.rounded()))
            try c.encode(kind)
            if let data { try c.encode(data) }
        }

        /// For table objects (`fx`): the owner seat.
        public var seat: Int { data ?? 0 }
        public var objectKind: TableObjectKind? { TableObjectKind(rawValue: kind) }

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
        /// Pops (`kind` = `PopKind`, `data` = detail).
        public var pops: [Mark]
        /// Table objects (`kind` = `TableObjectKind`, `data` = owner seat), in creation order.
        public var objects: [Mark]
        public var roundWinner: PlayerID?
        public var matchWinner: PlayerID?
        /// Players the match started with, which sizes the table (sent only when it isn't 2, so a two-player
        /// snapshot is byte-for-byte what it was).
        public var tableSeats: Int = 2

        enum CodingKeys: String, CodingKey {
            case tick = "t", phase = "ph", phaseTime = "pt", round = "rd", roundTime = "rt", zone = "z", layout = "ly",
                 mirror = "mr", winsToTake = "wt", fighters = "f", shots = "s", slicks = "k", pops = "e",
                 objects = "fx", roundWinner = "lw", matchWinner = "mw", tableSeats = "n"
        }

        public func fighter(_ id: PlayerID) -> FighterView? { fighters.first { $0.id == id } }
        /// This match's table.
        public var arena: Arena { Arena(players: tableSeats) }
        public var obstacles: [Obstacle] { arena.obstacles(layout: layout, mirror: mirror) }
        /// Clutter plus cutting boards (what bots and prediction should treat as solid).
        public var blockers: [Obstacle] {
            obstacles + objects.compactMap { o in
                guard let k = o.objectKind, k.isBoard else { return nil }
                return Obstacle.board(at: o.position, angle: Double(k.rawValue - 4) * .pi / 4)
            }
        }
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
                    shots: [ShotView], slicks: [Mark], pops: [Mark], objects: [Mark] = [], roundWinner: PlayerID?,
                    matchWinner: PlayerID?, tableSeats: Int = 2) {
            self.tableSeats = tableSeats
            self.tick = tick; self.phase = phase; self.phaseTime = phaseTime; self.round = round
            self.roundTime = roundTime; self.zone = zone; self.layout = layout; self.mirror = mirror
            self.winsToTake = winsToTake; self.fighters = fighters; self.seatList = seatList; self.shots = shots
            self.slicks = slicks; self.pops = pops; self.objects = objects; self.roundWinner = roundWinner; self.matchWinner = matchWinner
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tick = try c.decode(Int.self, forKey: .tick)
            phase = try c.decode(Phase.self, forKey: .phase)
            phaseTime = try c.decodeIfPresent(Double.self, forKey: .phaseTime) ?? 0
            round = try c.decode(Int.self, forKey: .round)
            roundTime = try c.decode(Double.self, forKey: .roundTime)
            zone = try c.decodeIfPresent(Double.self, forKey: .zone)
            layout = try c.decode(Int.self, forKey: .layout)
            mirror = try c.decodeIfPresent(Bool.self, forKey: .mirror) ?? false
            winsToTake = try c.decode(Int.self, forKey: .winsToTake)
            var list = try c.nestedUnkeyedContainer(forKey: .fighters)
            fighters = []
            seatList = []
            while !list.isAtEnd {
                let packed = try list.decode(SeatedFighter.self)
                seatList.append(packed.seat ?? fighters.count)
                fighters.append(packed.fighter)
            }
            shots = try c.decodeIfPresent([ShotView].self, forKey: .shots) ?? []
            slicks = try c.decodeIfPresent([Mark].self, forKey: .slicks) ?? []
            pops = try c.decodeIfPresent([Mark].self, forKey: .pops) ?? []
            objects = try c.decodeIfPresent([Mark].self, forKey: .objects) ?? []
            roundWinner = try c.decodeIfPresent(PlayerID.self, forKey: .roundWinner)
            matchWinner = try c.decodeIfPresent(PlayerID.self, forKey: .matchWinner)
            tableSeats = try c.decodeIfPresent(Int.self, forKey: .tableSeats) ?? 2
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(tick, forKey: .tick)
            try c.encode(phase, forKey: .phase)
            if phaseTime != 0 { try c.encode(phaseTime, forKey: .phaseTime) }
            try c.encode(round, forKey: .round)
            try c.encode(roundTime, forKey: .roundTime)
            try c.encodeIfPresent(zone, forKey: .zone)
            try c.encode(layout, forKey: .layout)
            if mirror { try c.encode(true, forKey: .mirror) }
            try c.encode(winsToTake, forKey: .winsToTake)
            let withIDs = phase != .combat
            try c.encode(zip(fighters, seatList).enumerated().map { k, pair in
                SeatedFighter(fighter: pair.0, seat: pair.1 == k ? nil : pair.1, includeID: withIDs)
            }, forKey: .fighters)
            if !shots.isEmpty { try c.encode(shots, forKey: .shots) }
            if !slicks.isEmpty { try c.encode(slicks, forKey: .slicks) }
            if !pops.isEmpty { try c.encode(pops, forKey: .pops) }
            if !objects.isEmpty { try c.encode(objects, forKey: .objects) }
            try c.encodeIfPresent(roundWinner, forKey: .roundWinner)
            try c.encodeIfPresent(matchWinner, forKey: .matchWinner)
            if tableSeats != 2 { try c.encode(tableSeats, forKey: .tableSeats) }
        }
    }

    /// A fighter plus its seat number in one JSON object (`"st"` key, left out when it equals the fighter's index
    /// in the list). Combat snapshots also leave out the id.
    struct SeatedFighter: Codable {
        var fighter: FighterView
        var seat: Int?
        var includeID = true

        enum SeatKey: String, CodingKey { case seat = "st" }

        init(fighter: FighterView, seat: Int?, includeID: Bool) {
            self.fighter = fighter
            self.seat = seat
            self.includeID = includeID
        }

        init(from decoder: Decoder) throws {
            fighter = try FighterView(from: decoder)
            seat = try decoder.container(keyedBy: SeatKey.self).decodeIfPresent(Int.self, forKey: .seat)
        }

        func encode(to encoder: Encoder) throws {
            try fighter.encode(to: encoder, includeID: includeID)
            if let seat {
                var c = encoder.container(keyedBy: SeatKey.self)
                try c.encode(seat, forKey: .seat)
            }
        }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        /// Perks on offer to this player right now (empty unless picking). Unknown ids are dropped.
        public var offer: [Perk]
        /// Latest input `seq` the host has received from this player.
        public var ack: Int
        /// Picks still to make from `offer` (2 when redeeming a Rain Check; sent only when not 1).
        public var picksLeft: Int

        enum CodingKeys: String, CodingKey { case offer = "o", ack = "a", picksLeft = "n" }

        public init(offer: [Perk] = [], ack: Int = 0, picksLeft: Int? = nil) {
            self.offer = offer
            self.ack = ack
            self.picksLeft = picksLeft ?? (offer.isEmpty ? 0 : 1)
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            offer = Perk.known(try c.decodeIfPresent([Int].self, forKey: .offer) ?? [])
            ack = try c.decodeIfPresent(Int.self, forKey: .ack) ?? 0
            picksLeft = try c.decodeIfPresent(Int.self, forKey: .picksLeft) ?? (offer.isEmpty ? 0 : 1)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(offer.map(\.rawValue), forKey: .offer)
            try c.encode(ack, forKey: .ack)
            if picksLeft != (offer.isEmpty ? 0 : 1) { try c.encode(picksLeft, forKey: .picksLeft) }
        }
    }

    // MARK: Building views

    public static func publicView(_ state: State) -> PublicView {
        let present = state.fighters.indices.filter { state.fighters[$0].isPresent }
        let picking = state.phase == .picking
        let sendPerks = state.phase != .combat
        let fighters = present.map { i -> FighterView in
            let f = state.fighters[i]
            let s = f.stats
            var v = FighterView(
                id: f.id, x: round1(f.pos.x), y: round1(f.pos.y), vx: whole(f.vel.x), vy: whole(f.vel.y),
                aim: round2(f.aim), hp: Int(max(0, f.hp).rounded(.up)), maxHP: Int(s.maxHP.rounded()),
                ammo: f.ammo, magazine: s.magazine,
                reload: f.reload > 0 ? round2(1 - f.reload / s.reloadTime) : nil,
                dodgeWait: f.rollCharges <= 0 && f.dodgeCooldown > 0 ? round1(f.dodgeCooldown / s.dodgeCooldown) : nil,
                shield: f.shield > 0 ? f.shield : nil,
                radius: round1(s.radius), wins: f.wins, perks: sendPerks ? f.perks : [], alive: f.alive,
                pick: picking ? (f.isPicking ? 1 : (f.lastPick != nil ? 2 : nil)) : nil,
                picked: picking ? f.lastPick : nil)
            var flags = foundationFlags(f, s)
            for p in perkPackages {
                v.flags = flags
                p.decorate(&v, state, i)
                flags |= v.flags ?? 0
            }
            v.flags = flags == 0 ? nil : flags
            return v
        }
        let timed: Bool = [.countdown, .roundOver, .picking, .matchOver].contains(state.phase)
        let t = state.roundTime
        let zone = state.phase == .combat && t > Tuning.zoneStart ? round1(state.arena.zoneRadius(atRoundTime: t)) : nil
        return PublicView(
            tick: state.clock.tick, phase: state.phase,
            phaseTime: timed ? round1(Double(max(0, state.phaseSteps)) * Tuning.dt) : 0,
            round: state.round, roundTime: round1(t), zone: zone, layout: state.layout, mirror: state.mirror,
            winsToTake: state.winsToTake, fighters: fighters, seatList: present.map { state.fighters[$0].seat },
            shots: sentShots(state).map {
                ShotView(id: $0.id, x: ShotView.snap($0.pos.x), y: ShotView.snap($0.pos.y), radius: whole(max(2, $0.radius)),
                         owner: $0.owner, kind: $0.kind)
            },
            slicks: state.slicks.suffix(Tuning.maxSlicks).map { Mark(x: whole($0.pos.x), y: whole($0.pos.y), kind: $0.owner) },
            pops: state.pops.suffix(Tuning.maxPops).map {
                Mark(x: whole($0.pos.x), y: whole($0.pos.y), kind: $0.kind.rawValue, data: $0.data)
            },
            objects: state.objects.suffix(Tuning.maxObjects).map {
                Mark(x: whole($0.pos.x), y: whole($0.pos.y), kind: $0.kind.rawValue, data: $0.owner)
            },
            roundWinner: state.lastRoundWinner, matchWinner: state.matchWinner, tableSeats: state.startedWith)
    }

    /// The peas a snapshot carries: all of them up to `Tuning.maxShotsSent`, else the ones nearest to any
    /// standing fighter (kept in table order). The host still simulates up to `Tuning.maxShots`.
    static func sentShots(_ state: State) -> [Shot] {
        let live = state.shots.filter { !$0.dead }
        guard live.count > Tuning.maxShotsSent else { return live }
        let standing = state.fighters.filter { $0.alive && $0.isPresent }.map(\.pos)
        let near = live.indices.map { k -> (Int, Double) in
            (k, standing.map { $0.distanceSquared(to: live[k].pos) }.min() ?? 0)
        }
        let keep = near.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }.prefix(Tuning.maxShotsSent).map(\.0).sorted()
        return keep.map { live[$0] }
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let i = state.index(of: player) else { return PrivateView() }
        let f = state.fighters[i]
        let picking = state.phase == .picking
        return PrivateView(offer: picking ? f.offer : [], ack: f.lastSeq, picksLeft: picking ? f.picksLeft : 0)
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
