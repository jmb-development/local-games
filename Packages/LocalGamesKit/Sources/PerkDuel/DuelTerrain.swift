import Foundation
import RealtimeKit

// What the kitchen is made of: terrain classes (what a piece does), piece kinds (what it is), the data format a
// map is written in, and `MapBuild`, which turns a map into colliders once.

// MARK: - Classes

/// What a piece of terrain does. Perks refer to these, never to a particular object. A piece can have several.
public struct TerrainClass: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// One-way platform: land on it from above, jump up through it, stick down to drop through.
    public static let ledge = TerrainClass(rawValue: 1)
    /// A plank on a pivot that tilts under weight.
    public static let tippable = TerrainClass(rawValue: 2)
    /// A body that moves when pushed or hit.
    public static let loose = TerrainClass(rawValue: 4)
    /// Launches a body that lands on it; reflects peas for free.
    public static let springy = TerrainClass(rawValue: 8)
    /// Low traction.
    public static let slippery = TerrainClass(rawValue: 16)
    /// Breaks under fire or under feet.
    public static let crumbly = TerrainClass(rawValue: 32)
    /// Rings: reflects peas for free and keeps their speed.
    public static let steel = TerrainClass(rawValue: 64)
    /// Faces a Suction Cups fighter can use (worked out by `MapBuild`, not authored).
    public static let grip = TerrainClass(rawValue: 128)
    /// Hob rings and steam.
    public static let hot = TerrainClass(rawValue: 256)

    public static let all: [(name: String, value: TerrainClass)] = [
        ("ledge", .ledge), ("tippable", .tippable), ("loose", .loose), ("springy", .springy),
        ("slippery", .slippery), ("crumbly", .crumbly), ("steel", .steel), ("grip", .grip), ("hot", .hot),
    ]
}

// MARK: - Pieces

/// The numbers behind one kind of piece.
public struct PieceSpec: Hashable, Sendable {
    public enum Shape: Hashable, Sendable {
        /// A Box with an explicit rectangle.
        case slab
        /// A Box of `size` standing on a surface.
        case box
        /// A fixed Plank between two x positions.
        case plank
        /// Four short Planks one above the other.
        case ladder
        /// A fixed Ball placed by its centre.
        case ball
        /// A fixed Ball centred on the surface line (a dome).
        case dome
        /// A Plank on a pivot, `lift` above the surface, with an optional Box under it (`size`).
        case tippable
        case looseBall
        case looseBox
        case crumblyPlank
        case crumblyBox
        /// A hot zone along a surface.
        case hobRing
        /// A column of steam above a point.
        case steamVent
    }

    public var shape: Shape
    /// Box size; for a tippable, the size of the Box under the plank (zero for none).
    public var size: Vec2 = .zero
    /// Plank length (tippables and ladder rungs).
    public var length: Double = 0
    /// Height of a tippable's plank above the surface it stands on.
    public var lift: Double = 0
    public var radius: Double = 0
    public var classes: TerrainClass = []
    /// Most a tippable tilts either way (radians).
    public var maxTilt: Double = 0
    /// Upward speed given to a body that lands on a springy piece (0 = none of its own).
    public var launch: Double = 0
    /// Sideways speed added by a diving board, toward its free end.
    public var launchOut: Double = 0
    public var hitPoints: Int = 0
    public var crumbs: Int = 0
    public var mass: Double = 1
    /// Ground friction of a loose piece (u/s²).
    public var friction: Double = 0
    /// A Box that is hot on top while the ring it stands on is hot.
    public var conductsHeat = false
    /// Hazard cycle: whole length, the harmless lead-in, then the time it is on (seconds).
    public var cycle: Double = 0
    public var lead: Double = 0
    public var on: Double = 0

    /// True for pieces placed by two x positions.
    public var isSpan: Bool {
        switch shape {
        case .slab, .plank, .crumblyPlank, .hobRing: return true
        default: return false
        }
    }
}

public enum PieceKind: Int, Codable, Sendable, CaseIterable {
    case slab = 0, shelf, mug, jar, saltShaker, glass, uprightPlate, tin, pan, panHandle, pot, kettle, knife, tap,
         rackSlat, forkLadder, ladle, colander, plateOnCup, potLid, spoonSeesaw, spatula, sponge, butter, cracker,
         sugarCubes, toast, apple, tomato, soap, hobRing, steamVent

    /// Size, classes and behaviour numbers (spec 6.2).
    public var spec: PieceSpec {
        typealias T = PerkDuel.Tuning
        func box(_ w: Double, _ h: Double, _ classes: TerrainClass = []) -> PieceSpec {
            PieceSpec(shape: .box, size: Vec2(w, h), classes: classes)
        }
        func plank(_ classes: TerrainClass) -> PieceSpec { PieceSpec(shape: .plank, classes: classes) }
        let degree = Double.pi / 180
        switch self {
        case .slab: return PieceSpec(shape: .slab)
        case .shelf: return plank(.ledge)
        case .mug: return box(36, 40)
        case .jar: return box(32, 48)
        case .saltShaker: return box(18, 36)
        case .glass: return box(24, 46)
        case .uprightPlate: return box(8, 52)
        case .tin: return box(30, 38, .steel)
        case .pan:
            var s = box(100, 18, .steel)
            s.conductsHeat = true
            return s
        case .panHandle: return plank([.ledge, .steel])
        case .pot: return box(80, 56, .steel)
        case .kettle: return box(64, 54, .steel)
        case .knife: return plank([.ledge, .steel])
        case .tap: return plank([.ledge, .steel])
        case .rackSlat: return plank(.ledge)
        case .forkLadder: return PieceSpec(shape: .ladder, length: 28, lift: 26, classes: [.ledge, .steel])
        case .ladle: return PieceSpec(shape: .ball, radius: 14, classes: .steel)
        case .colander: return PieceSpec(shape: .dome, radius: 28, classes: .steel)
        case .plateOnCup:
            return PieceSpec(shape: .tippable, size: Vec2(14, 24), length: 80, lift: 26, classes: [.tippable, .ledge],
                             maxTilt: 20 * degree)
        case .potLid:
            return PieceSpec(shape: .tippable, length: 92, lift: 6, classes: [.tippable, .ledge, .steel],
                             maxTilt: 12 * degree)
        case .spoonSeesaw:
            return PieceSpec(shape: .tippable, length: 104, lift: 12, classes: [.tippable, .springy, .steel],
                             maxTilt: 14 * degree)
        case .spatula:
            var s = plank([.springy, .ledge])
            s.launch = 600
            s.launchOut = 140
            return s
        case .sponge:
            var s = box(56, 18, .springy)
            s.launch = 640
            return s
        case .butter: return box(46, 14, .slippery)
        case .cracker: return PieceSpec(shape: .crumblyPlank, classes: [.crumbly, .ledge], hitPoints: 3, crumbs: 3)
        case .sugarCubes:
            return PieceSpec(shape: .crumblyBox, size: Vec2(28, 28), classes: .crumbly, hitPoints: 2, crumbs: 2)
        case .toast:
            return PieceSpec(shape: .crumblyBox, size: Vec2(40, 40), classes: .crumbly, hitPoints: 3, crumbs: 3)
        case .apple:
            return PieceSpec(shape: .looseBall, radius: 17, classes: .loose, mass: 2, friction: T.rollFriction)
        case .tomato:
            return PieceSpec(shape: .looseBall, radius: 12, classes: .loose, mass: 1, friction: T.rollFriction)
        case .soap:
            return PieceSpec(shape: .looseBox, size: Vec2(40, 16), classes: [.loose, .slippery], mass: 1.5,
                             friction: T.soapFriction)
        case .hobRing:
            return PieceSpec(shape: .hobRing, classes: .hot, cycle: T.hobCycle, lead: T.hobWarm, on: T.hobHot)
        case .steamVent:
            return PieceSpec(shape: .steamVent, size: Vec2(T.steamWidth, T.steamHeight), classes: .hot,
                             cycle: T.steamCycle, lead: T.steamWisps, on: T.steamOn)
        }
    }
}

// MARK: - Map data

public enum MapID: Int, Codable, Sendable, CaseIterable {
    case tableEdge = 0, shelfStack, dishRack, hob
    /// A flat test floor with one piece of each class. Never in the rotation.
    case practice = 99
}

/// One piece on a map (spec 6.4).
public struct Placement: Hashable, Sendable {
    public var kind: PieceKind
    /// Centre x; left x for spans and slabs.
    public var x: Double
    /// y of the surface it stands on; the plank's y for spans; top y for slabs; centre y for a ladle.
    public var y: Double
    /// Right x for spans and slabs.
    public var x1: Double = 0
    /// Bottom y for slabs.
    public var y1: Double = 0
    /// Hazard cycle offset, seconds.
    public var phase: Double = 0

    public init(kind: PieceKind, x: Double, y: Double, x1: Double = 0, y1: Double = 0, phase: Double = 0) {
        self.kind = kind
        self.x = x
        self.y = y
        self.x1 = x1
        self.y1 = y1
        self.phase = phase
    }

    public static func slab(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Placement {
        Placement(kind: .slab, x: x0, y: y0, x1: x1, y1: y1)
    }

    public static func span(_ kind: PieceKind, _ x0: Double, _ x1: Double, _ y: Double, phase: Double = 0) -> Placement {
        Placement(kind: kind, x: x0, y: y, x1: x1, phase: phase)
    }

    public static func put(_ kind: PieceKind, _ x: Double, on y: Double, phase: Double = 0) -> Placement {
        Placement(kind: kind, x: x, y: y, phase: phase)
    }

    /// This piece flipped left to right on a map `width` wide (spans swap ends).
    public func mirrored(width: Double) -> Placement {
        var p = self
        if kind.spec.isSpan {
            p.x = width - x1
            p.x1 = width - x
        } else {
            p.x = width - x
        }
        return p
    }
}

public struct MapDef: Hashable, Sendable {
    public var id: MapID
    public var name: String
    public var size: Vec2
    /// Feet positions in seat order; four of them.
    public var spawns: [Vec2]
    public var pieces: [Placement]
    /// The wider cut for three or four players (`DuelMaps.widened`).
    public var wide = false

    public init(id: MapID, name: String, size: Vec2, spawns: [Vec2], pieces: [Placement], wide: Bool = false) {
        self.id = id
        self.name = name
        self.size = size
        self.spawns = spawns
        self.pieces = pieces
        self.wide = wide
    }
}

// MARK: - Built pieces

/// A piece that moves or breaks during a round. Its state lives in `DynState`, at the same index.
public struct DynamicPiece: Hashable, Sendable {
    public enum Role: Hashable, Sendable { case tippable, looseBall, looseBox, crumblyPlank, crumblyBox }

    public var kind: PieceKind
    public var role: Role
    public var classes: TerrainClass
    /// Tippable: the pivot. Loose: the centre it starts at and returns to. Crumbly box: its centre. Crumbly plank:
    /// its left end.
    public var home: Vec2
    /// Crumbly plank: its right end.
    public var end: Vec2 = .zero
    /// Box half-size (loose box, crumbly box).
    public var half: Vec2 = .zero
    /// Tippable: half the plank's length.
    public var halfLength: Double = 0
    public var radius: Double = 0
    public var mass: Double = 1
    public var friction: Double = 0
    public var maxTilt: Double = 0
    public var hitPoints: Int = 0
    public var crumbs: Int = 0
    /// Planks: something lies below, so a fighter may drop through.
    public var canDrop = true
    /// A pot lid: index into `MapBuild.hazards` of the steam that rattles it.
    public var vent: Int?

    public var isLoose: Bool { role == .looseBall || role == .looseBox }
    public var isCrumbly: Bool { role == .crumblyPlank || role == .crumblyBox }
}

public enum HazardState: Int, Sendable { case off = 0, warming, on }

/// A hob ring or a steam vent. Its cycle is a pure function of the round's step count, so it costs nothing on the
/// wire and phones predict it exactly.
public struct Hazard: Hashable, Sendable {
    public var kind: PieceKind
    /// The zone: a ring's span along its surface (`y0 == y1`), or the steam column's rectangle.
    public var x0: Double
    public var x1: Double
    public var y0: Double
    public var y1: Double
    public var phase: Double
    /// A ring: the surfaces that are hot while it is on (the slab top, and a pan standing on it).
    public var surfaces: [SurfaceRef] = []

    /// Where the cycle is at `roundSteps` steps into the round.
    public func state(roundSteps: Int) -> HazardState {
        let spec = kind.spec
        let rate = PerkDuel.Tuning.stepRate
        let cycle = Int((spec.cycle * rate).rounded())
        guard cycle > 0 else { return .off }
        let lead = Int((spec.lead * rate).rounded()), on = Int((spec.on * rate).rounded())
        var s = (roundSteps + Int((phase * rate).rounded())) % cycle
        if s < 0 { s += cycle }
        if s < lead { return .warming }
        return s < lead + on ? .on : .off
    }

    public func contains(_ p: Vec2) -> Bool { p.x >= x0 && p.x <= x1 && p.y >= y0 && p.y <= y1 }
}

/// A face a Suction Cups fighter can cling to.
public struct GripFace: Hashable, Sendable {
    public enum Side: Hashable, Sendable { case left, right, under }
    public var surface: SurfaceRef
    public var side: Side
    public var a: Vec2
    public var b: Vec2
}

/// A stretch a fighter can stand on with the map at rest.
public struct Standable: Hashable, Sendable {
    public var surface: SurfaceRef
    public var a: Vec2
    public var b: Vec2
    public var classes: TerrainClass
}

// MARK: - MapBuild

/// A map turned into colliders. Built once per `(id, mirror)` and shared.
public struct MapBuild: Sendable {
    public let def: MapDef
    public let mirror: Bool
    public let size: Vec2
    public let boxes: [Box]
    public let boxClasses: [TerrainClass]
    public let boxKinds: [PieceKind]
    public let planks: [Plank]
    public let plankClasses: [TerrainClass]
    public let plankKinds: [PieceKind]
    /// Which way a diving board throws: +1 right, -1 left, 0 for other planks.
    public let plankOut: [Double]
    public let balls: [Ball]
    public let ballClasses: [TerrainClass]
    public let ballKinds: [PieceKind]
    /// Tippables, loose bodies and crumbly pieces, in map order.
    public let dynamic: [DynamicPiece]
    public let hazards: [Hazard]
    /// Feet positions, seat order.
    public let spawns: [Vec2]
    public let gripFaces: [GripFace]
    public let standables: [Standable]
    /// How many placed pieces carry each class (`grip` counts faces, `hot` counts hazards).
    public let classCounts: [TerrainClass: Int]

    /// Feet below this have fallen.
    public var killY: Double { size.y + PerkDuel.Tuning.killMargin }
    /// A body whose x is outside this has fallen.
    public var killX: ClosedRange<Double> { -PerkDuel.Tuning.sideMargin...(size.x + PerkDuel.Tuning.sideMargin) }

    /// True when a body centred at `pos` with half-size `half` has left the map.
    public func hasFallen(pos: Vec2, half: Vec2 = PerkDuel.Tuning.bodyHalf) -> Bool {
        pos.y + half.y > killY || !killX.contains(pos.x)
    }

    /// The wider cut for three or four players.
    public var wide: Bool { def.wide }

    public static func cached(_ id: MapID, mirror: Bool, wide: Bool = false) -> MapBuild {
        table[key(id, mirror, wide)] ?? MapBuild(def: DuelMaps.def(id, wide: wide), mirror: mirror)
    }

    /// A small whole number per id, mirror and cut (also the bots' and the tests' cache key).
    public static func key(_ id: MapID, _ mirror: Bool, _ wide: Bool) -> Int {
        id.rawValue * 4 + (wide ? 2 : 0) + (mirror ? 1 : 0)
    }

    private static let table: [Int: MapBuild] = {
        var t: [Int: MapBuild] = [:]
        for id in MapID.allCases {
            for wide in [false, true] {
                for mirror in [false, true] {
                    t[key(id, mirror, wide)] = MapBuild(def: DuelMaps.def(id, wide: wide), mirror: mirror)
                }
            }
        }
        return t
    }()

    public init(def: MapDef, mirror: Bool) {
        self.def = def
        self.mirror = mirror
        size = def.size
        let width = def.size.x
        let pieces = mirror ? def.pieces.map { $0.mirrored(width: width) } : def.pieces
        spawns = mirror ? def.spawns.map { Vec2(width - $0.x, $0.y) } : def.spawns

        var boxes: [Box] = [], boxClasses: [TerrainClass] = [], boxKinds: [PieceKind] = []
        var planks: [Plank] = [], plankClasses: [TerrainClass] = [], plankKinds: [PieceKind] = []
        var balls: [Ball] = [], ballClasses: [TerrainClass] = [], ballKinds: [PieceKind] = []
        var dynamic: [DynamicPiece] = []
        var hazards: [Hazard] = []
        var counts: [TerrainClass: Int] = [:]

        for p in pieces {
            let spec = p.kind.spec
            for (_, c) in TerrainClass.all where spec.classes.contains(c) { counts[c, default: 0] += 1 }
            switch spec.shape {
            case .slab:
                boxes.append(Box(min: Vec2(min(p.x, p.x1), min(p.y, p.y1)), max: Vec2(max(p.x, p.x1), max(p.y, p.y1))))
                boxClasses.append(spec.classes)
                boxKinds.append(p.kind)
            case .box:
                boxes.append(Box(min: Vec2(p.x - spec.size.x / 2, p.y - spec.size.y), max: Vec2(p.x + spec.size.x / 2, p.y)))
                boxClasses.append(spec.classes)
                boxKinds.append(p.kind)
            case .plank:
                planks.append(Plank(a: Vec2(min(p.x, p.x1), p.y), b: Vec2(max(p.x, p.x1), p.y)))
                plankClasses.append(spec.classes)
                plankKinds.append(p.kind)
            case .ladder:
                for rung in 1...4 {
                    let y = p.y - spec.lift * Double(rung)
                    planks.append(Plank(a: Vec2(p.x - spec.length / 2, y), b: Vec2(p.x + spec.length / 2, y)))
                    plankClasses.append(spec.classes)
                    plankKinds.append(p.kind)
                }
            case .ball, .dome:
                balls.append(Ball(center: Vec2(p.x, p.y), radius: spec.radius))
                ballClasses.append(spec.classes)
                ballKinds.append(p.kind)
            case .tippable:
                if spec.size.x > 0 {
                    boxes.append(Box(min: Vec2(p.x - spec.size.x / 2, p.y - spec.size.y), max: Vec2(p.x + spec.size.x / 2, p.y)))
                    boxClasses.append([])
                    boxKinds.append(p.kind)
                }
                dynamic.append(DynamicPiece(kind: p.kind, role: .tippable, classes: spec.classes,
                                            home: Vec2(p.x, p.y - spec.lift), halfLength: spec.length / 2,
                                            maxTilt: spec.maxTilt))
            case .looseBall:
                dynamic.append(DynamicPiece(kind: p.kind, role: .looseBall, classes: spec.classes,
                                            home: Vec2(p.x, p.y - spec.radius), radius: spec.radius, mass: spec.mass,
                                            friction: spec.friction))
            case .looseBox:
                dynamic.append(DynamicPiece(kind: p.kind, role: .looseBox, classes: spec.classes,
                                            home: Vec2(p.x, p.y - spec.size.y / 2), half: spec.size * 0.5,
                                            mass: spec.mass, friction: spec.friction))
            case .crumblyPlank:
                dynamic.append(DynamicPiece(kind: p.kind, role: .crumblyPlank, classes: spec.classes,
                                            home: Vec2(min(p.x, p.x1), p.y), end: Vec2(max(p.x, p.x1), p.y),
                                            hitPoints: spec.hitPoints, crumbs: spec.crumbs))
            case .crumblyBox:
                dynamic.append(DynamicPiece(kind: p.kind, role: .crumblyBox, classes: spec.classes,
                                            home: Vec2(p.x, p.y - spec.size.y / 2), half: spec.size * 0.5,
                                            hitPoints: spec.hitPoints, crumbs: spec.crumbs))
            case .hobRing:
                hazards.append(Hazard(kind: p.kind, x0: min(p.x, p.x1), x1: max(p.x, p.x1), y0: p.y, y1: p.y,
                                      phase: p.phase))
            case .steamVent:
                hazards.append(Hazard(kind: p.kind, x0: p.x - spec.size.x / 2, x1: p.x + spec.size.x / 2,
                                      y0: p.y - spec.size.y, y1: p.y, phase: p.phase))
            }
        }

        // Everything a fighter can stand on with the map at rest.
        var standables: [Standable] = []
        for (i, b) in boxes.enumerated() {
            standables.append(Standable(surface: .box(i), a: b.min, b: Vec2(b.max.x, b.min.y), classes: boxClasses[i]))
        }
        for (i, p) in planks.enumerated() {
            standables.append(Standable(surface: .plank(i), a: p.a, b: p.b, classes: plankClasses[i]))
        }
        for (i, d) in dynamic.enumerated() {
            switch d.role {
            case .tippable:
                standables.append(Standable(surface: .dynamic(i), a: d.home - Vec2(d.halfLength, 0),
                                            b: d.home + Vec2(d.halfLength, 0), classes: d.classes))
            case .crumblyPlank:
                standables.append(Standable(surface: .dynamic(i), a: d.home, b: d.end, classes: d.classes))
            case .crumblyBox:
                standables.append(Standable(surface: .dynamic(i), a: d.home - d.half,
                                            b: Vec2(d.home.x + d.half.x, d.home.y - d.half.y), classes: d.classes))
            case .looseBall, .looseBox:
                break
            }
        }

        // A plank may be dropped through only when something to land on lies below all of it.
        let mapHeight = def.size.y
        func groundBelow(_ x0: Double, _ x1: Double, _ y: Double) -> Bool {
            MapBuild.covered(x0, x1, below: y, bottom: mapHeight, by: standables)
        }
        for i in planks.indices { planks[i].canDrop = groundBelow(planks[i].a.x, planks[i].b.x, planks[i].a.y) }
        for i in dynamic.indices {
            switch dynamic[i].role {
            case .tippable:
                dynamic[i].canDrop = groundBelow(dynamic[i].home.x - dynamic[i].halfLength,
                                                 dynamic[i].home.x + dynamic[i].halfLength, dynamic[i].home.y)
            case .crumblyPlank:
                dynamic[i].canDrop = groundBelow(dynamic[i].home.x, dynamic[i].end.x, dynamic[i].home.y)
            default:
                break
            }
        }

        // Diving boards throw toward their free end: the end with nothing under it, else away from the middle.
        var plankOut = [Double](repeating: 0, count: planks.count)
        for i in planks.indices where plankKinds[i].spec.launchOut > 0 {
            let p = planks[i]
            let leftHeld = boxes.contains { abs($0.max.x - p.a.x) < 1 && $0.min.y <= p.a.y + 1 && $0.max.y > p.a.y }
            let rightHeld = boxes.contains { abs($0.min.x - p.b.x) < 1 && $0.min.y <= p.a.y + 1 && $0.max.y > p.a.y }
            if leftHeld != rightHeld {
                plankOut[i] = leftHeld ? 1 : -1
            } else {
                plankOut[i] = (p.a.x + p.b.x) / 2 >= width / 2 ? 1 : -1
            }
        }

        // Hot surfaces under each ring, and the steam under each lid.
        for h in hazards.indices where hazards[h].kind.spec.shape == .hobRing {
            let ring = hazards[h]
            for (i, b) in boxes.enumerated() where b.max.x > ring.x0 && b.min.x < ring.x1 {
                if abs(b.min.y - ring.y0) < 0.5 || (boxKinds[i].spec.conductsHeat && abs(b.max.y - ring.y0) < 0.5) {
                    hazards[h].surfaces.append(.box(i))
                }
            }
        }
        for i in dynamic.indices where dynamic[i].kind == .potLid {
            let d = dynamic[i]
            dynamic[i].vent = hazards.firstIndex {
                $0.kind.spec.shape == .steamVent && ($0.x0 + $0.x1) / 2 > d.home.x - d.halfLength
                    && ($0.x0 + $0.x1) / 2 < d.home.x + d.halfLength && abs($0.y1 - d.home.y) < 12
            }
        }

        // Grip faces: Box sides tall enough to cling to, and undersides with air below.
        let grip = PerkDuel.Tuning.gripMinHeight
        var faces: [GripFace] = []
        func open(_ region: Box, except: Int?) -> Bool {
            !boxes.enumerated().contains { $0.offset != except && $0.element.overlaps(center: region.center, half: region.half) }
        }
        for (i, b) in boxes.enumerated() {
            if b.height >= grip {
                if open(Box(min: Vec2(b.min.x - 4, b.min.y + 2), max: Vec2(b.min.x, b.max.y - 2)), except: i) {
                    faces.append(GripFace(surface: .box(i), side: .left, a: b.min, b: Vec2(b.min.x, b.max.y)))
                }
                if open(Box(min: Vec2(b.max.x, b.min.y + 2), max: Vec2(b.max.x + 4, b.max.y - 2)), except: i) {
                    faces.append(GripFace(surface: .box(i), side: .right, a: Vec2(b.max.x, b.min.y), b: b.max))
                }
            }
            if b.max.y < mapHeight - 0.5,
               open(Box(min: Vec2(b.min.x + 1, b.max.y), max: Vec2(b.max.x - 1, b.max.y + grip)), except: i) {
                faces.append(GripFace(surface: .box(i), side: .under, a: Vec2(b.min.x, b.max.y), b: b.max))
            }
        }
        for (i, p) in planks.enumerated()
        where open(Box(min: Vec2(p.a.x + 1, p.a.y + 1), max: Vec2(p.b.x - 1, p.a.y + grip)), except: nil) {
            faces.append(GripFace(surface: .plank(i), side: .under, a: p.a, b: p.b))
        }
        counts[.grip] = faces.count

        self.boxes = boxes
        self.boxClasses = boxClasses
        self.boxKinds = boxKinds
        self.planks = planks
        self.plankClasses = plankClasses
        self.plankKinds = plankKinds
        self.plankOut = plankOut
        self.balls = balls
        self.ballClasses = ballClasses
        self.ballKinds = ballKinds
        self.dynamic = dynamic
        self.hazards = hazards
        self.gripFaces = faces
        self.standables = standables
        self.classCounts = counts
    }

    /// True when standable surfaces below `y` (and inside the map) lie under all of `x0...x1` but for a body's
    /// half width in total.
    static func covered(_ x0: Double, _ x1: Double, below y: Double, bottom: Double, by standables: [Standable]) -> Bool {
        var spans: [(Double, Double)] = []
        for s in standables {
            let top = min(s.a.y, s.b.y)
            guard top > y + 1, top <= bottom else { continue }
            let lo = max(min(s.a.x, s.b.x), x0), hi = min(max(s.a.x, s.b.x), x1)
            if hi > lo { spans.append((lo, hi)) }
        }
        spans.sort { $0.0 < $1.0 }
        var reached = x0, missing = 0.0
        for (lo, hi) in spans {
            if lo > reached { missing += lo - reached }
            reached = max(reached, hi)
        }
        missing += max(0, x1 - reached)
        return missing <= PerkDuel.Tuning.bodyHalf.x
    }

    /// True when something to land on lies below the stretch `x0...x1` at height `y` (used for perk-made planks).
    public func groundBelow(_ x0: Double, _ x1: Double, _ y: Double) -> Bool {
        MapBuild.covered(x0, x1, below: y, bottom: size.y, by: standables)
    }
}

/// The fewest pieces of each class every map in the rotation must carry (spec 6.6), so no terrain perk is ever
/// dead on a map.
public enum TerrainCoverage {
    public static let minimum: [(TerrainClass, Int)] = [
        (.ledge, 3), (.tippable, 1), (.loose, 1), (.springy, 1), (.slippery, 1), (.crumbly, 1), (.steel, 1), (.grip, 4),
    ]
}
