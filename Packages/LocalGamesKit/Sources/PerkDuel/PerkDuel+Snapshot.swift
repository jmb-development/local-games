import Foundation
import GameCore
import RealtimeKit

// MARK: - Snapshots (spec 8.3)
//
// Short keys, quantised numbers, capped lists; values at their usual setting are left out. The worst case (four
// fighters, 24 peas, 16 patches, 10 objects, 8 crumbs, 8 pops, every moving piece displaced) stays under the
// 2 KB an unreliable message may carry. The map id `mp` is required and the old key `ly` is gone, so an older
// build and this one fail cleanly on each other's snapshots instead of misreading them (spec 8.6).

extension PerkDuel {
    /// One fighter in the snapshot. `id` and `perks` are only sent outside combat (neither changes mid-round):
    /// phones and bots cache them per seat (`PerkCache`).
    public struct FighterView: Codable, Sendable, Equatable, Identifiable {
        public var id: PlayerID
        /// Centre of the collision box (0.1 u).
        public var x: Double
        public var y: Double
        /// Velocity (whole u/s).
        public var vx: Double
        public var vy: Double
        /// Aim angle in radians (0.01).
        public var aim: Double
        public var hp: Int
        public var maxHP: Int
        public var ammo: Int
        public var magazine: Int
        /// Reload progress 0...1 while reloading, else nil.
        public var reload: Double?
        /// Roll cooldown left as a fraction 0...1 (nil = a roll is ready).
        public var dodgeWait: Double?
        public var shield: Int?
        /// `FighterFlag` bits (nil = none).
        public var flags: Int?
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
                 reload = "rl", dodgeWait = "dw", shield = "sh", flags = "fl", wins = "w", perks = "p", alive = "al",
                 pick = "pk", picked = "pp"
        }

        public init(id: PlayerID, x: Double, y: Double, vx: Double = 0, vy: Double = 0, aim: Double = 0, hp: Int, maxHP: Int,
                    ammo: Int, magazine: Int, reload: Double? = nil, dodgeWait: Double? = nil, shield: Int? = nil,
                    flags: Int? = nil, wins: Int = 0, perks: [Perk] = [], alive: Bool = true, pick: Int? = nil,
                    picked: Perk? = nil) {
            self.id = id; self.x = x; self.y = y; self.vx = vx; self.vy = vy; self.aim = aim; self.hp = hp
            self.maxHP = maxHP; self.ammo = ammo; self.magazine = magazine; self.reload = reload
            self.dodgeWait = dodgeWait; self.shield = shield; self.flags = flags; self.wins = wins
            self.perks = perks; self.alive = alive; self.pick = pick; self.picked = picked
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
            maxHP = try c.decodeIfPresent(Int.self, forKey: .maxHP) ?? Int(Tuning.baseHP)
            ammo = try c.decodeIfPresent(Int.self, forKey: .ammo) ?? 0
            magazine = try c.decodeIfPresent(Int.self, forKey: .magazine) ?? Tuning.magazine
            reload = try c.decodeIfPresent(Double.self, forKey: .reload)
            dodgeWait = try c.decodeIfPresent(Double.self, forKey: .dodgeWait)
            shield = try c.decodeIfPresent(Int.self, forKey: .shield)
            flags = try c.decodeIfPresent(Int.self, forKey: .flags)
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
            if vx != 0 { try c.encode(vx, forKey: .vx) }
            if vy != 0 { try c.encode(vy, forKey: .vy) }
            if aim != 0 { try c.encode(aim, forKey: .aim) }
            try c.encode(hp, forKey: .hp)
            if maxHP != Int(Tuning.baseHP) { try c.encode(maxHP, forKey: .maxHP) }
            if ammo != 0 { try c.encode(ammo, forKey: .ammo) }
            if magazine != Tuning.magazine { try c.encode(magazine, forKey: .magazine) }
            try c.encodeIfPresent(reload, forKey: .reload)
            try c.encodeIfPresent(dodgeWait, forKey: .dodgeWait)
            try c.encodeIfPresent(shield, forKey: .shield)
            try c.encodeIfPresent(flags, forKey: .flags)
            if wins != 0 { try c.encode(wins, forKey: .wins) }
            if !perks.isEmpty { try c.encode(perks.map(\.rawValue), forKey: .perks) }
            if !alive { try c.encode(false, forKey: .alive) }
            try c.encodeIfPresent(pick, forKey: .pick)
            try c.encodeIfPresent(picked?.rawValue, forKey: .picked)
        }

        public var position: Vec2 { Vec2(x, y) }
        public var velocity: Vec2 { Vec2(vx, vy) }
        public var feet: Vec2 { Vec2(x, y + Tuning.bodyHalf.y) }
        public var aimDirection: Vec2 { Vec2(angle: aim) }
        public func has(_ flag: Int) -> Bool { (flags ?? 0) & flag != 0 }
        public var isGrounded: Bool { has(FighterFlag.grounded) }
        /// 1 facing right, -1 facing left.
        public var facing: Int { has(FighterFlag.facingLeft) ? -1 : 1 }
        public var isRolling: Bool { has(FighterFlag.rolling) }
        public var isUntouchable: Bool { has(FighterFlag.untouchable) }
        public var isStunned: Bool { has(FighterFlag.stunned) }
        public var isBurning: Bool { has(FighterFlag.burning) }
        public var isFrozen: Bool { has(FighterFlag.frozen) }
        public var isSlowed: Bool { has(FighterFlag.slowed) }
        public var isHanging: Bool { has(FighterFlag.hanging) }
        public var shields: Int { shield ?? 0 }
        public var isChoosing: Bool { pick == 1 }
        public var hasPicked: Bool { pick == 2 }
        /// The statuses that change movement, rebuilt from the flag bits (for prediction).
        public var status: StatusBlock {
            var s = StatusBlock()
            if isSlowed { s.slowTime = 1 }
            if isFrozen { s.freezeTime = 1 }
            return s
        }
    }

    /// A pea, encoded as `[id, x, y, vx/4, vy/4, radius, owner + 8 * kind (+ 64 if stuck)]`, all whole numbers.
    public struct ShotView: Codable, Sendable, Equatable, Identifiable {
        public var id: Int
        public var x: Double
        public var y: Double
        /// Velocity, to the nearest 4 u/s.
        public var vx: Double
        public var vy: Double
        public var radius: Double
        public var owner: Int
        public var kind: ShotKind
        /// Stuck to something and waiting to pop (its velocity is then meaningless).
        public var stuck: Bool

        public init(id: Int, x: Double, y: Double, vx: Double = 0, vy: Double = 0, radius: Double = Tuning.shotRadius,
                    owner: Int, kind: ShotKind = .plain, stuck: Bool = false) {
            self.id = id; self.x = x; self.y = y; self.vx = vx; self.vy = vy; self.radius = radius
            self.owner = owner; self.kind = kind; self.stuck = stuck
        }

        public static let velocityGrid: Double = 4

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            id = try c.decode(Int.self)
            x = Double(try c.decode(Int.self))
            y = Double(try c.decode(Int.self))
            vx = Double(try c.decode(Int.self)) * Self.velocityGrid
            vy = Double(try c.decode(Int.self)) * Self.velocityGrid
            radius = Double(try c.decode(Int.self))
            let packed = try c.decode(Int.self)
            owner = packed & 7
            kind = ShotKind(rawValue: (packed >> 3) & 7) ?? .plain
            stuck = packed & 64 != 0
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(id)
            try c.encode(wholeInt(x))
            try c.encode(wholeInt(y))
            try c.encode(wholeInt(vx / Self.velocityGrid))
            try c.encode(wholeInt(vy / Self.velocityGrid))
            try c.encode(wholeInt(radius))
            try c.encode((owner & 7) + 8 * (kind.rawValue & 7) + (stuck ? 64 : 0))
        }

        public var position: Vec2 { Vec2(x, y) }
        public var velocity: Vec2 { Vec2(vx, vy) }
    }

    /// A splat, encoded as `[surface, x, traits + 32 * owner (+ 128 when doubled)]`. `x` is the distance along the
    /// surface; `World.point(on:along:)` turns it into a place.
    public struct PatchView: Codable, Sendable, Equatable {
        public var surface: SurfaceRef
        public var x: Double
        public var traits: PatchTraits
        public var owner: Int
        public var stacks: Int

        public init(surface: SurfaceRef, x: Double, traits: PatchTraits, owner: Int, stacks: Int = 1) {
            self.surface = surface; self.x = x; self.traits = traits; self.owner = owner; self.stacks = stacks
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            let code = try c.decode(Int.self)
            guard let ref = SurfaceRef(code: code) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "unknown surface \(code)")
            }
            surface = ref
            x = Double(try c.decode(Int.self))
            let packed = try c.decode(Int.self)
            traits = PatchTraits(rawValue: packed & 31)
            owner = (packed >> 5) & 3
            stacks = packed & 128 != 0 ? 2 : 1
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(surface.code)
            try c.encode(wholeInt(x))
            try c.encode((traits.rawValue & 31) + 32 * (owner & 3) + (stacks >= 2 ? 128 : 0))
        }

        /// The patch as the collision code wants it (its life is not sent; it is alive while it is listed).
        public var patch: Patch {
            var p = Patch(surface: surface, x: x, owner: owner, traits: traits, life: 1)
            p.stacks = stacks
            return p
        }
    }

    /// A perk object, encoded as `[kind, x, y, owner, data, serial]`.
    public struct ObjectView: Codable, Sendable, Equatable {
        public var kind: ObjectKind
        public var x: Double
        public var y: Double
        public var owner: Int
        public var data: Int
        /// The number `SurfaceRef.object` and `.loose` carry for this object.
        public var serial: Int

        public init(kind: ObjectKind, x: Double, y: Double, owner: Int, data: Int = 0, serial: Int = 0) {
            self.kind = kind; self.x = x; self.y = y; self.owner = owner; self.data = data; self.serial = serial
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            let raw = try c.decode(Int.self)
            guard let k = ObjectKind(rawValue: raw) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "unknown object \(raw)")
            }
            kind = k
            x = Double(try c.decode(Int.self))
            y = Double(try c.decode(Int.self))
            owner = try c.decode(Int.self)
            data = c.isAtEnd ? 0 : try c.decode(Int.self)
            serial = c.isAtEnd ? 0 : try c.decode(Int.self)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(kind.rawValue)
            try c.encode(wholeInt(x))
            try c.encode(wholeInt(y))
            try c.encode(owner)
            try c.encode(data)
            try c.encode(serial)
        }

        public var position: Vec2 { Vec2(x, y) }
        public var object: WorldObject {
            WorldObject(kind: kind, owner: owner, pos: position, life: 1, data: data, serial: serial)
        }
    }

    /// A pop, encoded as `[x, y, kind]` plus `data` when it has some, plus `by` (a fall's credited rival) after
    /// `data` when there is one. An older phone reads the first four and ignores the fifth.
    public struct PopView: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double
        public var kind: PopKind
        public var data: Int?
        /// A fall's credited rival seat (`Pop.by`).
        public var by: Int?

        public init(x: Double, y: Double, kind: PopKind, data: Int? = nil, by: Int? = nil) {
            self.x = x; self.y = y; self.kind = kind; self.data = data; self.by = by
        }

        public init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            x = Double(try c.decode(Int.self))
            y = Double(try c.decode(Int.self))
            kind = PopKind(rawValue: try c.decode(Int.self)) ?? .hit
            data = c.isAtEnd ? nil : try c.decode(Int.self)
            by = c.isAtEnd ? nil : try c.decode(Int.self)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(wholeInt(x))
            try c.encode(wholeInt(y))
            try c.encode(kind.rawValue)
            if let by {
                try c.encode(data ?? -1)
                try c.encode(by)
            } else if let data {
                try c.encode(data)
            }
        }

        public var position: Vec2 { Vec2(x, y) }
    }

    /// Everything on screen, re-sent every step.
    public struct PublicView: Codable, Sendable, Equatable {
        public var tick: Int
        public var phase: Phase
        /// Seconds left in a timed phase (countdown, roundOver, picking, matchOver).
        public var phaseTime: Double
        /// 0 during the starter pick.
        public var round: Int
        /// Steps since the round's combat began (sent whole, so hazard cycles are exact on every phone).
        public var roundSteps: Int
        public var map: MapID
        public var mirror: Bool
        /// The map's wider cut (`DuelMaps.widenings`); absent on the wire means the two-player map.
        public var wide: Bool
        public var winsToTake: Int
        /// Fighters still at the table, in seat order.
        public var fighters: [FighterView]
        /// Seat of each entry in `fighters` (kept separately so the JSON stays small).
        public var seatList: [Int]
        /// At most `Tuning.maxShotsSent`, the nearest to any fighter.
        public var shots: [ShotView]
        /// Moving terrain as flat whole numbers in map order: a tippable is its angle in tenths of a degree, a
        /// loose piece is x then y (-1, -1 when gone), a crumbly piece is its hit points. See `dynState`.
        public var dyn: [Int]
        /// Splats. A slow list: nil means "as before" (it is sent when it changed in the last 3 steps and every
        /// sixth tick, and always outside combat); empty means none.
        public var patches: [PatchView]?
        public var objects: [ObjectView]
        public var crumbs: [Vec2]
        public var pops: [PopView]
        public var roundWinner: PlayerID?
        public var matchWinner: PlayerID?

        enum CodingKeys: String, CodingKey {
            case tick = "t", phase = "ph", phaseTime = "pt", round = "rd", roundSteps = "rt", map = "mp", mirror = "mr",
                 wide = "wd", winsToTake = "wt", fighters = "f", shots = "s", dyn = "d", patches = "k", objects = "o", crumbs = "c",
                 pops = "e", roundWinner = "lw", matchWinner = "mw"
        }

        public init(tick: Int, phase: Phase, phaseTime: Double = 0, round: Int, roundSteps: Int = 0, map: MapID,
                    mirror: Bool = false, wide: Bool = false, winsToTake: Int, fighters: [FighterView], seatList: [Int], shots: [ShotView] = [],
                    dyn: [Int] = [], patches: [PatchView]? = [], objects: [ObjectView] = [], crumbs: [Vec2] = [],
                    pops: [PopView] = [], roundWinner: PlayerID? = nil, matchWinner: PlayerID? = nil) {
            self.tick = tick; self.phase = phase; self.phaseTime = phaseTime; self.round = round
            self.roundSteps = roundSteps; self.map = map; self.mirror = mirror; self.wide = wide
            self.winsToTake = winsToTake
            self.fighters = fighters; self.seatList = seatList; self.shots = shots; self.dyn = dyn
            self.patches = patches; self.objects = objects; self.crumbs = crumbs; self.pops = pops
            self.roundWinner = roundWinner; self.matchWinner = matchWinner
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tick = try c.decode(Int.self, forKey: .tick)
            phase = try c.decode(Phase.self, forKey: .phase)
            phaseTime = try c.decodeIfPresent(Double.self, forKey: .phaseTime) ?? 0
            round = try c.decode(Int.self, forKey: .round)
            roundSteps = try c.decodeIfPresent(Int.self, forKey: .roundSteps) ?? 0
            // Required: a snapshot without a map id is from an older build and must not be shown.
            map = try c.decode(MapID.self, forKey: .map)
            mirror = try c.decodeIfPresent(Bool.self, forKey: .mirror) ?? false
            wide = try c.decodeIfPresent(Bool.self, forKey: .wide) ?? false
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
            dyn = try c.decodeIfPresent([Int].self, forKey: .dyn) ?? []
            patches = try c.decodeIfPresent([PatchView].self, forKey: .patches)
            objects = try c.decodeIfPresent([ObjectView].self, forKey: .objects) ?? []
            let flat = try c.decodeIfPresent([Int].self, forKey: .crumbs) ?? []
            crumbs = stride(from: 0, to: flat.count - 1, by: 2).map { Vec2(Double(flat[$0]), Double(flat[$0 + 1])) }
            pops = try c.decodeIfPresent([PopView].self, forKey: .pops) ?? []
            roundWinner = try c.decodeIfPresent(PlayerID.self, forKey: .roundWinner)
            matchWinner = try c.decodeIfPresent(PlayerID.self, forKey: .matchWinner)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(tick, forKey: .tick)
            try c.encode(phase, forKey: .phase)
            if phaseTime != 0 { try c.encode(phaseTime, forKey: .phaseTime) }
            try c.encode(round, forKey: .round)
            if roundSteps != 0 { try c.encode(roundSteps, forKey: .roundSteps) }
            try c.encode(map, forKey: .map)
            if mirror { try c.encode(true, forKey: .mirror) }
            if wide { try c.encode(true, forKey: .wide) }
            try c.encode(winsToTake, forKey: .winsToTake)
            let withIDs = phase != .combat
            try c.encode(zip(fighters, seatList).enumerated().map { k, pair in
                SeatedFighter(fighter: pair.0, seat: pair.1 == k ? nil : pair.1, includeID: withIDs)
            }, forKey: .fighters)
            if !shots.isEmpty { try c.encode(shots, forKey: .shots) }
            if !dyn.isEmpty { try c.encode(dyn, forKey: .dyn) }
            try c.encodeIfPresent(patches, forKey: .patches)
            if !objects.isEmpty { try c.encode(objects, forKey: .objects) }
            if !crumbs.isEmpty { try c.encode(crumbs.flatMap { [wholeInt($0.x), wholeInt($0.y)] }, forKey: .crumbs) }
            if !pops.isEmpty { try c.encode(pops, forKey: .pops) }
            try c.encodeIfPresent(roundWinner, forKey: .roundWinner)
            try c.encodeIfPresent(matchWinner, forKey: .matchWinner)
        }

        public func fighter(_ id: PlayerID) -> FighterView? { fighters.first { $0.id == id } }
        /// The fighter in `seat`, if still at the table.
        public func fighter(seat: Int) -> FighterView? {
            seatList.firstIndex(of: seat).flatMap { fighters.indices.contains($0) ? fighters[$0] : nil }
        }
        /// Seat number of a fighter (its index in `fighters` is not the seat once someone has left).
        public func seat(of id: PlayerID) -> Int? { seats[id] }
        public var seats: [PlayerID: Int] {
            Dictionary(zip(fighters.map(\.id), seatList), uniquingKeysWith: { first, _ in first })
        }
        /// True during the pick before round 1.
        public var isStarterPick: Bool { phase == .picking && round == 0 }
        /// This round's map, built (cached per id, mirror and cut).
        public var mapBuild: MapBuild { MapBuild.cached(map, mirror: mirror, wide: wide) }
        public var mapName: String { DuelMaps.def(map).name }
        /// Seconds since the round's combat began.
        public var roundTime: Double { Double(roundSteps) * Tuning.dt }
        /// True once the kettle has boiled (a fall is then a knockout).
        public var kettleBoiling: Bool { phase == .combat && roundTime >= Tuning.kettleStart }

        /// Moving terrain rebuilt from `dyn` (velocities are not sent; they are zero here).
        public var dynState: DynState { PerkDuel.dynState(from: dyn, map: mapBuild) }

        /// The room as this snapshot shows it, for collision, prediction and drawing. `patches` is the patch list
        /// to use (the caller keeps the last one it was sent, because this snapshot may not carry one).
        public func world(patches known: [PatchView]? = nil) -> World {
            World(map: mapBuild, dyn: dynState, patches: (known ?? patches ?? []).map(\.patch),
                  objects: objects.map(\.object), roundSteps: roundSteps)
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

    /// What only one player is sent: their offer, the input the host has seen, and their own body in full so the
    /// phone can predict it with `Movement.step`.
    public struct PrivateView: Codable, Sendable, Equatable {
        /// Perks on offer to this player right now (empty unless picking). Unknown ids are dropped.
        public var offer: [Perk]
        /// Picks still to make from `offer` (sent only when it is not the usual 1).
        public var picksLeft: Int
        /// Latest input `seq` the host has received from this player.
        public var ack: Int
        /// My own body as the host has it (nil when I am not in play). Timers are whole steps on the wire.
        public var body: DuelBody?

        enum CodingKeys: String, CodingKey { case offer = "o", picksLeft = "n", ack = "a", body = "b" }

        public init(offer: [Perk] = [], picksLeft: Int? = nil, ack: Int = 0, body: DuelBody? = nil) {
            self.offer = offer
            self.picksLeft = picksLeft ?? (offer.isEmpty ? 0 : 1)
            self.ack = ack
            self.body = body.map { PerkDuel.body(wire: PerkDuel.wire($0)) ?? $0 }
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            offer = Perk.known(try c.decodeIfPresent([Int].self, forKey: .offer) ?? [])
            picksLeft = try c.decodeIfPresent(Int.self, forKey: .picksLeft) ?? (offer.isEmpty ? 0 : 1)
            ack = try c.decodeIfPresent(Int.self, forKey: .ack) ?? 0
            body = try c.decodeIfPresent([Int].self, forKey: .body).flatMap(PerkDuel.body(wire:))
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            if !offer.isEmpty { try c.encode(offer.map(\.rawValue), forKey: .offer) }
            if picksLeft != (offer.isEmpty ? 0 : 1) { try c.encode(picksLeft, forKey: .picksLeft) }
            if ack != 0 { try c.encode(ack, forKey: .ack) }
            if let body { try c.encode(PerkDuel.wire(body), forKey: .body) }
        }
    }

    // MARK: Body on the wire

    /// Bits of the 5th element of `PrivateView.b`.
    enum BodyBit {
        static let grounded = 1, facingLeft = 2, airRollUsed = 4, jumpCut = 8, hanging = 16
        static let wallLeft = 32, wallRight = 64, rolling = 128
        /// The roll direction's octant (0 = right, counting clockwise on screen) in three bits from here.
        static let rollShift = 8
    }

    /// `[x*10, y*10, vx, vy, bits, airJumpsLeft, coyoteSteps, bufferSteps, rollSteps, rollCooldownSteps,
    /// rollCharges, stunSteps, dropSteps, jumpsSeen, dodgesSeen, warp, hoverSteps]` (spec 8.3). `hoverSteps` (the
    /// air-aim hover used, whole steps) came later: a list without it reads as none used.
    static func wire(_ b: DuelBody) -> [Int] {
        func steps(_ seconds: Double) -> Int { seconds > 1e-9 ? max(1, wholeInt(seconds * Tuning.stepRate)) : 0 }
        var bits = 0
        if b.grounded { bits |= BodyBit.grounded }
        if b.facing < 0 { bits |= BodyBit.facingLeft }
        if b.airRollUsed { bits |= BodyBit.airRollUsed }
        if b.jumpCut { bits |= BodyBit.jumpCut }
        if b.hanging { bits |= BodyBit.hanging }
        if b.onWall < 0 { bits |= BodyBit.wallLeft }
        if b.onWall > 0 { bits |= BodyBit.wallRight }
        if b.rollTime > 0 {
            bits |= BodyBit.rolling
            let octant = Int((b.rollDir.angle / (.pi / 4)).rounded())
            bits |= ((octant % 8 + 8) % 8) << BodyBit.rollShift
        }
        return [wholeInt(b.pos.x * 10), wholeInt(b.pos.y * 10), wholeInt(b.vel.x), wholeInt(b.vel.y), bits, b.airJumpsLeft,
                steps(b.coyote), steps(b.jumpBuffer), steps(b.rollTime), steps(b.rollCooldown), b.rollCharges,
                steps(b.stun), steps(b.dropTimer), b.jumpsSeen, b.dodgesSeen, b.warp, steps(b.hoverTime)]
    }

    /// The body `wire` describes (nil when the list is too short). `support` is left nil: `Movement.step` works it
    /// out again from `grounded` and the room.
    static func body(wire w: [Int]) -> DuelBody? {
        guard w.count >= 16 else { return nil }
        var b = DuelBody()
        b.pos = Vec2(Double(w[0]) / 10, Double(w[1]) / 10)
        b.vel = Vec2(Double(w[2]), Double(w[3]))
        let bits = w[4]
        b.grounded = bits & BodyBit.grounded != 0
        b.facing = bits & BodyBit.facingLeft != 0 ? -1 : 1
        b.airRollUsed = bits & BodyBit.airRollUsed != 0
        b.jumpCut = bits & BodyBit.jumpCut != 0
        b.hanging = bits & BodyBit.hanging != 0
        b.onWall = bits & BodyBit.wallLeft != 0 ? -1 : (bits & BodyBit.wallRight != 0 ? 1 : 0)
        b.airJumpsLeft = w[5]
        b.coyote = Double(w[6]) * Tuning.dt
        b.jumpBuffer = Double(w[7]) * Tuning.dt
        b.rollTime = Double(w[8]) * Tuning.dt
        if bits & BodyBit.rolling != 0 { b.rollDir = Vec2(angle: Double((bits >> BodyBit.rollShift) & 7) * .pi / 4) }
        b.rollCooldown = Double(w[9]) * Tuning.dt
        b.rollCharges = w[10]
        b.stun = Double(w[11]) * Tuning.dt
        b.dropTimer = Double(w[12]) * Tuning.dt
        b.jumpsSeen = w[13]
        b.dodgesSeen = w[14]
        b.warp = w[15]
        if w.count > 16 { b.hoverTime = Double(max(0, w[16])) * Tuning.dt }
        b.peakFeetY = b.pos.y + Tuning.bodyHalf.y
        return b
    }

    // MARK: Moving terrain on the wire

    /// `dyn` as flat whole numbers in map order (see `PublicView.dyn`).
    static func dynInts(_ dyn: DynState, map: MapBuild) -> [Int] {
        guard dyn.fits(map) else { return [] }
        var out: [Int] = []
        out.reserveCapacity(map.dynamic.count * 2)
        for (i, piece) in map.dynamic.enumerated() {
            switch piece.role {
            case .tippable:
                out.append(wholeInt(dyn.angle[i] * 1800 / .pi))
            case .looseBall, .looseBox:
                if dyn.looseGone[i] > 0 {
                    out.append(-1)
                    out.append(-1)
                } else {
                    out.append(max(0, wholeInt(dyn.loosePos[i].x)))
                    out.append(max(0, wholeInt(dyn.loosePos[i].y)))
                }
            case .crumblyPlank, .crumblyBox:
                out.append(dyn.hitPoints[i])
            }
        }
        return out
    }

    /// Moving terrain rebuilt from a snapshot's flat list. A list of the wrong length gives the map at rest.
    public static func dynState(from ints: [Int], map: MapBuild) -> DynState {
        var dyn = DynState(map: map)
        var k = 0
        for (i, piece) in map.dynamic.enumerated() {
            switch piece.role {
            case .tippable:
                guard k < ints.count else { return DynState(map: map) }
                dyn.angle[i] = Double(ints[k]) * .pi / 1800
                k += 1
            case .looseBall, .looseBox:
                guard k + 1 < ints.count else { return DynState(map: map) }
                if ints[k] < 0 && ints[k + 1] < 0 {
                    dyn.looseGone[i] = 1
                } else {
                    dyn.loosePos[i] = Vec2(Double(ints[k]), Double(ints[k + 1]))
                }
                k += 2
            case .crumblyPlank, .crumblyBox:
                guard k < ints.count else { return DynState(map: map) }
                dyn.hitPoints[i] = ints[k]
                k += 1
            }
        }
        return dyn
    }

    // MARK: Building views

    /// The flag bits the core owns for fighter `i` (packages add theirs in `decorate`).
    static func coreFlags(_ state: State, _ i: Int) -> Int {
        let f = state.fighters[i]
        var flags = 0
        if f.body.grounded { flags |= FighterFlag.grounded }
        if f.body.facing < 0 { flags |= FighterFlag.facingLeft }
        if f.body.isRolling { flags |= FighterFlag.rolling }
        if f.untouchable > 0 { flags |= FighterFlag.untouchable }
        if f.body.stun > 0 { flags |= FighterFlag.stunned }
        if f.status.burning { flags |= FighterFlag.burning }
        if f.status.frozen { flags |= FighterFlag.frozen }
        if f.status.slowed { flags |= FighterFlag.slowed }
        if f.body.hanging { flags |= FighterFlag.hanging }
        if f.body.onWall != 0 { flags |= FighterFlag.onWall }
        if f.shield > 0 { flags |= FighterFlag.bubbleUp }
        if state.shots.contains(where: { !$0.dead && $0.stuckLeft > 0 && $0.stuckSeat == i }) { flags |= FighterFlag.carryingPea }
        return flags
    }

    public static func publicView(_ state: State) -> PublicView {
        let present = state.fighters.indices.filter { state.fighters[$0].isPresent }
        let picking = state.phase == .picking
        let sendPerks = state.phase != .combat
        let fighters = present.map { i -> FighterView in
            let f = state.fighters[i]
            let s = f.stats
            var v = FighterView(
                id: f.id, x: round1(f.body.pos.x), y: round1(f.body.pos.y), vx: whole(f.body.vel.x), vy: whole(f.body.vel.y),
                aim: round2(f.aim.angle), hp: Int(max(0, f.hp).rounded(.up)), maxHP: Int(s.maxHP.rounded()),
                ammo: f.ammo, magazine: s.magazine,
                reload: f.reload > 0 ? round2(min(max(1 - f.reload / s.reloadTime, 0), 1)) : nil,
                dodgeWait: f.body.rollCharges <= 0 && f.body.rollCooldown > 0
                    ? round1(min(f.body.rollCooldown / max(s.rollCooldown, 0.01), 1)) : nil,
                shield: f.shield > 0 ? f.shield : nil,
                wins: f.wins, perks: sendPerks ? f.perks : [], alive: f.alive,
                pick: picking ? (f.isPicking ? 1 : (f.lastPick != nil ? 2 : nil)) : nil,
                picked: picking ? f.lastPick : nil)
            var flags = coreFlags(state, i)
            for p in perkPackages {
                v.flags = flags
                p.decorate(&v, state, i)
                flags |= v.flags ?? 0
            }
            v.flags = flags == 0 ? nil : flags
            return v
        }
        let timed: Bool = [.countdown, .roundOver, .picking, .matchOver].contains(state.phase)
        let tick = state.clock.tick
        let sendPatches = state.phase != .combat || tick - state.patchesChangedAt < 3 || tick % 6 == 0
        return PublicView(
            tick: tick, phase: state.phase,
            phaseTime: timed ? round1(Double(max(0, state.phaseSteps)) * Tuning.dt) : 0,
            round: state.round, roundSteps: state.roundSteps, map: state.map, mirror: state.mirror, wide: state.wide,
            winsToTake: state.winsToTake, fighters: fighters, seatList: present.map { state.fighters[$0].seat },
            shots: sentShots(state).map {
                ShotView(id: $0.id, x: whole($0.pos.x), y: whole($0.pos.y),
                         vx: $0.stuckLeft > 0 ? 0 : whole($0.vel.x / ShotView.velocityGrid) * ShotView.velocityGrid,
                         vy: $0.stuckLeft > 0 ? 0 : whole($0.vel.y / ShotView.velocityGrid) * ShotView.velocityGrid,
                         radius: whole(max(1, $0.radius)), owner: $0.owner, kind: $0.kind, stuck: $0.stuckLeft > 0)
            },
            dyn: dynInts(state.dyn, map: state.mapBuild),
            patches: sendPatches ? state.patches.suffix(Tuning.maxPatches).map {
                PatchView(surface: $0.surface, x: whole($0.x), traits: $0.traits, owner: $0.owner, stacks: min(max($0.stacks, 1), 2))
            } : nil,
            objects: state.objects.suffix(Tuning.maxObjects).map {
                ObjectView(kind: $0.kind, x: whole($0.pos.x), y: whole($0.pos.y), owner: $0.owner, data: $0.data, serial: $0.serial)
            },
            crumbs: state.crumbs.suffix(Tuning.maxCrumbs).map { Vec2(whole($0.x), whole($0.y)) },
            pops: state.pops.suffix(Tuning.maxPops).map {
                PopView(x: whole($0.pos.x), y: whole($0.pos.y), kind: $0.kind, data: $0.data, by: $0.by)
            },
            roundWinner: state.lastRoundWinner, matchWinner: state.matchWinner)
    }

    /// The peas a snapshot carries: all of them up to `Tuning.maxShotsSent`, else the ones nearest to any
    /// standing fighter (kept in creation order). The host still simulates up to `Tuning.maxShots`.
    static func sentShots(_ state: State) -> [Shot] {
        let live = state.shots.filter { !$0.dead }
        guard live.count > Tuning.maxShotsSent else { return live }
        let standing = state.fighters.filter { $0.alive && $0.isPresent }.map(\.body.pos)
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
        let inPlay = f.alive && (state.phase == .combat || state.phase == .countdown)
        return PrivateView(offer: picking ? f.offer : [], picksLeft: picking ? f.picksLeft : 0, ack: f.lastSeq,
                           body: inPlay ? f.body : nil)
    }

    /// The movement numbers a phone should predict fighter `seat` with: the build's, the statuses in its flags,
    /// the countdown's lock, and the one package change a phone can see in its flags (Soap Bubble's slower fall
    /// while a bubble is up). The other things packages change in `adjustMove` (Butter Slide's faster run on
    /// slippery footing, a rival's whirlpool) are not known to the phone; the host's correction covers them.
    public static func clientMoveParams(perks: [Perk], flags: Int, seat: Int, phase: Phase) -> MoveParams {
        var status = StatusBlock()
        if flags & FighterFlag.slowed != 0 { status.slowTime = 1 }
        if flags & FighterFlag.frozen != 0 { status.freezeTime = 1 }
        let stats = Stats(perks: perks)
        var params = stats.moveParams(seat: seat, status: status)
        BodyPerks.adjust(&params, counts: stats.counts, bubbleUp: flags & FighterFlag.bubbleUp != 0)
        if phase != .combat {
            params.canMove = false
            params.canRoll = false
        }
        return params
    }

    /// Rounds to a whole number; non-finite values become 0.
    static func whole(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        let r = v.rounded()
        return r == 0 ? 0 : r
    }

    /// Rounds to 1 decimal; non-finite values become 0 (`GameCoding` cannot encode NaN or infinity).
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

    /// Blends two snapshots for drawing: fighters by id and peas by id (aim along the shorter arc); everything
    /// else is taken from the newer one. Things that jumped (a new round, a set-back, a swap) are not blended.
    public static func interpolate(_ a: PublicView, _ b: PublicView, _ t: Double) -> PublicView {
        var out = b
        guard a.round == b.round, a.map == b.map, a.mirror == b.mirror, a.wide == b.wide else { return b }
        out.fighters = b.fighters.enumerated().map { k, fb in
            // Combat snapshots carry no ids, so fighters are matched by seat.
            let seat = b.seatList.indices.contains(k) ? b.seatList[k] : k
            guard let fa = a.fighter(seat: seat), fa.position.distance(to: fb.position) < 90 else { return fb }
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
            guard let sa = older[sb.id], sa.owner == sb.owner, sa.position.distance(to: sb.position) < 90 else { return sb }
            var s = sb
            s.x = Easing.lerp(sa.x, sb.x, t)
            s.y = Easing.lerp(sa.y, sb.y, t)
            return s
        }
        return out
    }
}

/// A value rounded to a whole number for the wire; non-finite values become 0.
func wholeInt(_ v: Double) -> Int {
    guard v.isFinite else { return 0 }
    return Int(max(min(v, 1e9), -1e9).rounded())
}
