import Foundation
import RealtimeKit

// The room during a round: the map's colliders plus everything that moves or changes (tilting plates, loose
// fruit, crumbly pieces, hazard cycles, splat patches, perk objects). `World` answers collision questions for
// bodies and peas, and its mutating methods are the only code that moves terrain. The host and every phone build
// it the same way from the same numbers, so prediction matches the host.

// MARK: - State

/// The state of a map's moving pieces: one entry per `MapBuild.dynamic`, same order. Entries a piece does not use
/// stay at their rest value.
public struct DynState: Codable, Sendable, Equatable {
    /// Tippables: tilt in radians, positive when the right end is down.
    public var angle: [Double]
    /// Tippables: seconds left holding a jolted angle.
    public var angularHold: [Double]
    /// Loose pieces: centre.
    public var loosePos: [Vec2]
    public var looseVel: [Vec2]
    /// Loose pieces: seconds until it comes back at its home (0 = in play).
    public var looseGone: [Double]
    /// Loose pieces: seat that last pushed or hit it, -1 for nobody.
    public var lastPushedBy: [Int]
    /// Crumbly pieces: hit points left (0 = gone for the round).
    public var hitPoints: [Int]
    /// Crumbly planks: seconds stood on since the last hit point went.
    public var standTime: [Double]
    /// `roundSteps` of the last jolt, so a piece is jolted at most once a step.
    public var joltedAt: [Int]

    /// Everything at rest.
    public init(map: MapBuild) {
        let n = map.dynamic.count
        angle = Array(repeating: 0, count: n)
        angularHold = Array(repeating: 0, count: n)
        loosePos = map.dynamic.map { $0.isLoose ? $0.home : .zero }
        looseVel = Array(repeating: .zero, count: n)
        looseGone = Array(repeating: 0, count: n)
        lastPushedBy = Array(repeating: -1, count: n)
        hitPoints = map.dynamic.map(\.hitPoints)
        standTime = Array(repeating: 0, count: n)
        joltedAt = Array(repeating: -1, count: n)
    }

    /// False when the arrays do not fit `map` (a state decoded for another map).
    public func fits(_ map: MapBuild) -> Bool {
        let n = map.dynamic.count
        return angle.count == n && angularHold.count == n && loosePos.count == n && looseVel.count == n
            && looseGone.count == n && lastPushedBy.count == n && hitPoints.count == n && standTime.count == n
            && joltedAt.count == n
    }
}

/// What a splat does to whoever stands on it. An option set, so one patch can be sticky and hot.
public struct PatchTraits: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let slick = PatchTraits(rawValue: 1)
    public static let sticky = PatchTraits(rawValue: 2)
    public static let hot = PatchTraits(rawValue: 4)
    public static let bouncy = PatchTraits(rawValue: 8)
    public static let butter = PatchTraits(rawValue: 16)
}

/// A splat on a surface. `x` is measured along the surface (`Touch.along`), so it rides with a moving piece.
public struct Patch: Codable, Sendable, Equatable {
    public var surface: SurfaceRef
    public var x: Double
    public var halfWidth: Double
    public var owner: Int
    public var traits: PatchTraits
    public var life: Double
    public var stacks: Int

    public init(surface: SurfaceRef, x: Double, halfWidth: Double = PerkDuel.Tuning.patchHalfWidth, owner: Int,
                traits: PatchTraits, life: Double = PerkDuel.Tuning.patchLife, stacks: Int = 1) {
        self.surface = surface
        self.x = x
        self.halfWidth = halfWidth
        self.owner = owner
        self.traits = traits
        self.life = life
        self.stacks = stacks
    }
}

public enum ObjectKind: Int, Codable, Sendable {
    case board = 0, ventWarning, vent, whirlpool, pepperCloud, perkTomato, pinRoller
}

/// Something a perk added to the room. A `board` is a plank 60 u long centred at `pos`; a `perkTomato` is a loose
/// ball (radius 12, mass 1) whose `data` is the seat that last pushed it.
public struct WorldObject: Codable, Sendable, Equatable {
    public var kind: ObjectKind
    public var owner: Int
    public var pos: Vec2
    public var vel: Vec2
    public var life: Double
    public var data: Int
    public var serial: Int

    public init(kind: ObjectKind, owner: Int, pos: Vec2, vel: Vec2 = .zero, life: Double, data: Int = 0, serial: Int = 0) {
        self.kind = kind
        self.owner = owner
        self.pos = pos
        self.vel = vel
        self.life = life
        self.data = data
        self.serial = serial
    }

    public static let boardHalfLength: Double = 30
    public static let tomatoRadius: Double = 12
    public static let tomatoMass: Double = 1
}

/// A loose body a perk asks for (`spawnLoose`).
public struct LooseBody: Codable, Sendable, Equatable {
    public var kind: ObjectKind
    public var owner: Int
    public var pos: Vec2
    public var vel: Vec2
    public var radius: Double
    public var mass: Double
    public var life: Double

    public init(kind: ObjectKind, owner: Int, pos: Vec2, vel: Vec2 = .zero, radius: Double, mass: Double, life: Double) {
        self.kind = kind
        self.owner = owner
        self.pos = pos
        self.vel = vel
        self.radius = radius
        self.mass = mass
        self.life = life
    }
}

/// How the thing under a body's feet changes its movement. Each value multiplies the matching number.
public struct Footing: Hashable, Sendable {
    public var accel = 1.0, friction = 1.0, run = 1.0, jump = 1.0
    public var classes: TerrainClass = []

    public init(accel: Double = 1, friction: Double = 1, run: Double = 1, jump: Double = 1, classes: TerrainClass = []) {
        self.accel = accel
        self.friction = friction
        self.run = run
        self.jump = jump
        self.classes = classes
    }
}

/// A fighter as the room sees it when terrain moves: where it stands and how heavy it is.
public struct Rider: Hashable, Sendable {
    public var seat: Int
    /// Centre of the collision box.
    public var pos: Vec2
    public var half: Vec2
    public var weight: Double
    public var support: SurfaceRef?
    /// The speed the fighter is trying to walk at (stick x times run speed); it pushes loose pieces.
    public var drive: Double

    public init(seat: Int, pos: Vec2, half: Vec2 = PerkDuel.Tuning.bodyHalf, weight: Double = 1,
                support: SurfaceRef? = nil, drive: Double = 0) {
        self.seat = seat
        self.pos = pos
        self.half = half
        self.weight = weight
        self.support = support
        self.drive = drive
    }
}

/// What moving terrain did this call, for the simulation to apply to fighters and to show.
public struct WorldEvents: Sendable, Equatable {
    public struct Launch: Sendable, Equatable {
        public var seat: Int
        /// The velocity the fighter leaves with.
        public var velocity: Vec2
        public var from: SurfaceRef
        public var catapult: Bool
    }

    public var launches: [Launch] = []
    /// Crumbs to drop, where they start.
    public var crumbs: [Vec2] = []
    /// Indices into `MapBuild.dynamic` of pieces that broke.
    public var broken: [Int] = []
    /// Loose pieces that fell off the map.
    public var fell: [Int] = []
    /// Loose pieces that came back at their home.
    public var returned: [Int] = []

    public init() {}

    public mutating func merge(_ other: WorldEvents) {
        launches += other.launches
        crumbs += other.crumbs
        broken += other.broken
        fell += other.fell
        returned += other.returned
    }
}

// MARK: - World

/// The room at one step. Read it to collide; call its mutating methods to move terrain, then copy `dyn`,
/// `patches` and `objects` back into the game state.
public struct World: Sendable {
    typealias T = PerkDuel.Tuning

    public let map: MapBuild
    public var dyn: DynState { didSet { rebuild() } }
    public var patches: [Patch]
    public var objects: [WorldObject] { didSet { rebuild() } }
    public var roundSteps: Int

    struct LiveBox: Sendable { var box: Box; var ref: SurfaceRef; var classes: TerrainClass }
    struct LivePlank: Sendable { var plank: Plank; var ref: SurfaceRef; var classes: TerrainClass; var moves: Bool }
    struct LiveBall: Sendable { var ball: Ball; var ref: SurfaceRef; var classes: TerrainClass }

    private(set) var liveBoxes: [LiveBox] = []
    private(set) var livePlanks: [LivePlank] = []
    private(set) var liveBalls: [LiveBall] = []

    public init(map: MapBuild, dyn: DynState, patches: [Patch], objects: [WorldObject], roundSteps: Int) {
        self.map = map
        self.dyn = dyn.fits(map) ? dyn : DynState(map: map)
        self.patches = patches
        self.objects = objects
        self.roundSteps = roundSteps
        rebuild()
    }

    /// The map at rest, with nothing added.
    public init(map: MapBuild, roundSteps: Int = 0) {
        self.init(map: map, dyn: DynState(map: map), patches: [], objects: [], roundSteps: roundSteps)
    }

    public var roundTime: Double { Double(roundSteps) * T.dt }

    private mutating func rebuild() {
        var boxes: [LiveBox] = []
        boxes.reserveCapacity(map.boxes.count + 2)
        for i in map.boxes.indices { boxes.append(LiveBox(box: map.boxes[i], ref: .box(i), classes: map.boxClasses[i])) }
        var planks: [LivePlank] = []
        planks.reserveCapacity(map.planks.count + 4)
        for i in map.planks.indices {
            planks.append(LivePlank(plank: map.planks[i], ref: .plank(i), classes: map.plankClasses[i], moves: false))
        }
        var balls: [LiveBall] = []
        for i in map.balls.indices { balls.append(LiveBall(ball: map.balls[i], ref: .ball(i), classes: map.ballClasses[i])) }

        for (i, d) in map.dynamic.enumerated() {
            switch d.role {
            case .tippable:
                planks.append(LivePlank(plank: World.tippedPlank(d, angle: dyn.angle[i]), ref: .dynamic(i),
                                        classes: d.classes, moves: true))
            case .crumblyPlank where dyn.hitPoints[i] > 0:
                planks.append(LivePlank(plank: Plank(a: d.home, b: d.end, canDrop: d.canDrop), ref: .dynamic(i),
                                        classes: d.classes, moves: false))
            case .crumblyBox where dyn.hitPoints[i] > 0:
                boxes.append(LiveBox(box: Box(center: d.home, half: d.half), ref: .dynamic(i), classes: d.classes))
            case .looseBall where dyn.looseGone[i] <= 0:
                balls.append(LiveBall(ball: Ball(center: dyn.loosePos[i], radius: d.radius), ref: .dynamic(i), classes: d.classes))
            case .looseBox where dyn.looseGone[i] <= 0:
                boxes.append(LiveBox(box: Box(center: dyn.loosePos[i], half: d.half), ref: .dynamic(i), classes: d.classes))
            default:
                break
            }
        }
        for o in objects where o.life > 0 {
            switch o.kind {
            case .board:
                let h = WorldObject.boardHalfLength
                let a = o.pos - Vec2(h, 0), b = o.pos + Vec2(h, 0)
                planks.append(LivePlank(plank: Plank(a: a, b: b, canDrop: map.groundBelow(a.x, b.x, a.y)),
                                        ref: .object(o.serial), classes: .ledge, moves: false))
            case .perkTomato:
                balls.append(LiveBall(ball: Ball(center: o.pos, radius: WorldObject.tomatoRadius), ref: .loose(o.serial),
                                      classes: .loose))
            default:
                break
            }
        }
        liveBoxes = boxes
        livePlanks = planks
        liveBalls = balls
    }

    static func tippedPlank(_ d: DynamicPiece, angle: Double) -> Plank {
        let dir = Vec2(cos(angle), sin(angle)) * d.halfLength
        return Plank(a: d.home - dir, b: d.home + dir, canDrop: d.canDrop)
    }

    // MARK: Lookups

    /// The plank `ref` names, as it lies now.
    public func plank(_ ref: SurfaceRef?) -> Plank? {
        guard let ref else { return nil }
        return livePlanks.first { $0.ref == ref }?.plank
    }

    /// The box `ref` names, where it is now.
    public func box(_ ref: SurfaceRef?) -> Box? {
        guard let ref else { return nil }
        return liveBoxes.first { $0.ref == ref }?.box
    }

    /// The ball `ref` names, where it is now.
    public func ball(_ ref: SurfaceRef?) -> Ball? {
        guard let ref else { return nil }
        return liveBalls.first { $0.ref == ref }?.ball
    }

    /// True while `ref` names something that is still there.
    public func exists(_ ref: SurfaceRef) -> Bool { plank(ref) != nil || box(ref) != nil || ball(ref) != nil }

    /// Terrain classes of a surface (empty when it is gone).
    public func classes(of ref: SurfaceRef?) -> TerrainClass {
        guard let ref else { return [] }
        if let b = liveBoxes.first(where: { $0.ref == ref }) { return b.classes }
        if let p = livePlanks.first(where: { $0.ref == ref }) { return p.classes }
        if let b = liveBalls.first(where: { $0.ref == ref }) { return b.classes }
        return []
    }

    /// Where a body standing on `ref` at world x `x` is, in the surface's own measure (`Touch.along`).
    public func along(on ref: SurfaceRef, x: Double) -> Double? {
        if let b = box(ref) { return min(max(x - b.min.x, 0), b.width) }
        if let p = plank(ref) { return p.along(x: x) }
        if let b = ball(ref), b.radius > 0 { return asin(min(max((x - b.center.x) / b.radius, -1), 1)) * b.radius }
        return nil
    }

    /// The world point and outward normal at `along` on a surface (where a patch is drawn), nil when it is gone.
    public func point(on ref: SurfaceRef, along: Double) -> (point: Vec2, normal: Vec2)? {
        if let b = box(ref) { return b.outline(at: along) }
        if let p = plank(ref) {
            let d = p.direction
            return (p.point(at: along), Vec2(d.y, -d.x))
        }
        if let b = ball(ref) { return b.surface(at: along) }
        return nil
    }

    /// The velocity a springy surface gives a body that lands on it, nil when it has none of its own.
    public func launch(from ref: SurfaceRef?) -> Vec2? {
        guard let ref else { return nil }
        switch ref {
        case let .box(i) where i < map.boxKinds.count:
            let spec = map.boxKinds[i].spec
            return spec.launch > 0 ? Vec2(0, -spec.launch) : nil
        case let .plank(i) where i < map.plankKinds.count:
            let spec = map.plankKinds[i].spec
            return spec.launch > 0 ? Vec2(map.plankOut[i] * spec.launchOut, -spec.launch) : nil
        default:
            return nil
        }
    }

    /// Velocity of the thing `ref` names (loose pieces only; everything else reports zero).
    public func velocity(of ref: SurfaceRef?) -> Vec2 {
        switch ref {
        case let .dynamic(i)? where i < map.dynamic.count && map.dynamic[i].isLoose: return dyn.looseVel[i]
        case let .loose(serial)?: return objects.first { $0.serial == serial }?.vel ?? .zero
        default: return .zero
        }
    }

    private func bouncyPatch(on ref: SurfaceRef, along: Double) -> Bool {
        patches.contains { $0.life > 0 && $0.traits.contains(.bouncy) && $0.surface == ref && abs($0.x - along) <= $0.halfWidth }
    }

    // MARK: Collision

    /// The solid Box a box-shaped body overlaps most deeply, with the shortest way out.
    public func solidTouch(center: Vec2, half: Vec2) -> Touch? {
        var best: Touch?
        for b in liveBoxes {
            guard let hit = Geometry.boxBox(center: center, half: half, box: b.box) else { continue }
            if best == nil || hit.depth > best!.depth {
                // The point on the face the body leaves by.
                var point = Vec2(min(max(center.x, b.box.min.x), b.box.max.x), min(max(center.y, b.box.min.y), b.box.max.y))
                if hit.normal.y < 0 { point.y = b.box.min.y } else if hit.normal.y > 0 { point.y = b.box.max.y }
                if hit.normal.x < 0 { point.x = b.box.min.x } else if hit.normal.x > 0 { point.x = b.box.max.x }
                best = Touch(point: point, normal: hit.normal, depth: hit.depth, surface: b.ref, classes: b.classes,
                             along: b.box.along(point))
            }
        }
        return best
    }

    /// The Ball a circle overlaps most deeply (fighters use the circle of `Tuning.ballContactRadius`).
    public func ballTouch(center: Vec2, radius: Double) -> Touch? {
        var best: Touch?
        for b in liveBalls {
            guard let hit = Geometry.circleBall(center: center, radius: radius, ball: b.ball) else { continue }
            if best == nil || hit.depth > best!.depth {
                best = Touch(point: hit.point, normal: hit.normal, depth: hit.depth, surface: b.ref, classes: b.classes,
                             along: b.ball.along(normal: hit.normal))
            }
        }
        return best
    }

    /// The first plank a falling body's feet crossed going from `previousFeetY` down to `feet.y`: the feet were at
    /// or above its line and are now at or below it. `halfWidth` lets a body stand with its centre past the end.
    public func plankUnder(feet: Vec2, previousFeetY: Double, halfWidth: Double) -> Touch? {
        var best: Touch?
        for p in livePlanks {
            guard feet.x >= p.plank.a.x - halfWidth, feet.x <= p.plank.b.x + halfWidth else { continue }
            let lineY = p.plank.y(at: feet.x)
            // A plank that moves may have risen a little past the feet since the last step.
            let slack = p.moves ? 4.0 : 0.01
            guard previousFeetY <= lineY + slack, feet.y >= lineY else { continue }
            if best == nil || lineY < best!.point.y {
                let d = p.plank.direction
                best = Touch(point: Vec2(feet.x, lineY), normal: Vec2(d.y, -d.x), depth: feet.y - lineY, surface: p.ref,
                             classes: p.classes, along: p.plank.along(x: feet.x))
            }
        }
        return best
    }

    /// The surface a walking body's feet rest on: the highest Box top or plank line between `up` above and `down`
    /// below the feet. Only the body's `current` support is followed upward (a plate tilting up under it).
    public func groundUnder(feet: Vec2, halfWidth: Double, up: Double, down: Double, current: SurfaceRef?) -> Touch? {
        var best: Touch?
        for b in liveBoxes {
            guard feet.x + halfWidth > b.box.min.x + Geometry.skin, feet.x - halfWidth < b.box.max.x - Geometry.skin else { continue }
            let top = b.box.min.y
            let rise = b.ref == current ? up : 0.01
            guard top >= feet.y - rise, top <= feet.y + down else { continue }
            if best == nil || top < best!.point.y {
                let x = min(max(feet.x, b.box.min.x), b.box.max.x)
                best = Touch(point: Vec2(x, top), normal: Vec2(0, -1), depth: feet.y - top, surface: b.ref,
                             classes: b.classes, along: x - b.box.min.x)
            }
        }
        for p in livePlanks {
            guard feet.x >= p.plank.a.x - halfWidth, feet.x <= p.plank.b.x + halfWidth else { continue }
            let lineY = p.plank.y(at: feet.x)
            let rise = p.ref == current ? up : 0.01
            guard lineY >= feet.y - rise, lineY <= feet.y + down else { continue }
            if best == nil || lineY < best!.point.y {
                let d = p.plank.direction
                best = Touch(point: Vec2(feet.x, lineY), normal: Vec2(d.y, -d.x), depth: feet.y - lineY, surface: p.ref,
                             classes: p.classes, along: p.plank.along(x: feet.x))
            }
        }
        return best
    }

    /// What a pea-sized circle overlaps most deeply: Boxes, planks from either side, Balls. `.springy` is added to
    /// the touch's classes where a bouncy patch covers the point. Pass `previous`, where the circle's centre was
    /// before this move, so a plank (which has no thickness) is hit on the side the circle came from even when
    /// the centre has already crossed it.
    public func circleTouch(center: Vec2, radius: Double, previous: Vec2? = nil) -> Touch? {
        var best: Touch?
        for b in liveBoxes {
            guard let hit = Geometry.circleBox(center: center, radius: radius, box: b.box) else { continue }
            if best == nil || hit.depth > best!.depth {
                best = Touch(point: hit.point, normal: hit.normal, depth: hit.depth, surface: b.ref, classes: b.classes,
                             along: b.box.along(hit.point))
            }
        }
        for p in livePlanks {
            if let previous, let crossing = Collision.segmentIntersection(previous, center, p.plank.a, p.plank.b) {
                // The centre went through the plank this move: it is hit from the side it came from.
                let d = p.plank.direction
                var n = Vec2(d.y, -d.x)
                if (previous - crossing).dot(n) < 0 { n = -n }
                let depth = radius + abs((center - crossing).dot(n))
                if best == nil || depth > best!.depth {
                    best = Touch(point: crossing, normal: n, depth: depth, surface: p.ref, classes: p.classes,
                                 along: p.plank.a.distance(to: crossing))
                }
                continue
            }
            guard let hit = Geometry.circleSegment(center: center, radius: radius, a: p.plank.a, b: p.plank.b) else { continue }
            if best == nil || hit.depth > best!.depth {
                best = Touch(point: hit.point, normal: hit.normal, depth: hit.depth, surface: p.ref, classes: p.classes,
                             along: hit.t * p.plank.length)
            }
        }
        for b in liveBalls {
            guard let hit = Geometry.circleBall(center: center, radius: radius, ball: b.ball) else { continue }
            if best == nil || hit.depth > best!.depth {
                best = Touch(point: hit.point, normal: hit.normal, depth: hit.depth, surface: b.ref, classes: b.classes,
                             along: b.ball.along(normal: hit.normal))
            }
        }
        if var touch = best {
            if !patches.isEmpty, bouncyPatch(on: touch.surface, along: touch.along) { touch.classes.insert(.springy) }
            return touch
        }
        return nil
    }

    /// Pushes a box-shaped body out of every solid Box it overlaps (after a teleport). Check `solidTouch`
    /// afterwards: a body wedged between pieces may still overlap.
    public func resolve(_ p: inout Vec2, half: Vec2) {
        for _ in 0..<6 {
            guard let touch = solidTouch(center: p, half: half) else { return }
            p += touch.normal * (touch.depth + 0.01)
        }
    }

    /// True when a circle of `radius` can travel straight from `a` to `b` without touching terrain.
    public func clearSegment(_ a: Vec2, _ b: Vec2, radius: Double) -> Bool {
        for box in liveBoxes where Geometry.segmentNearBox(a, b, radius: radius, box: box.box) { return false }
        for p in livePlanks where Geometry.segmentNearSegment(a, b, p.plank.a, p.plank.b, radius: radius) { return false }
        for ball in liveBalls where Collision.distanceToSegment(ball.ball.center, a, b) <= ball.ball.radius + radius { return false }
        return true
    }

    // MARK: Footing and hazards

    /// How the surface under a body changes its movement (spec 2.3). `x` is the body's world x. A fighter's own
    /// patches never hurt it; `slipImmune` ignores every kind of slipperiness.
    public func footing(for support: SurfaceRef?, at x: Double, seat: Int, slipImmune: Bool) -> Footing {
        guard let support else { return Footing() }
        var f = Footing(classes: classes(of: support))
        if f.classes.contains(.slippery), !slipImmune {
            f.accel *= T.slipperyAccel
            f.friction *= T.slipperyFriction
        }
        guard !patches.isEmpty, let s = along(on: support, x: x) else { return f }
        for p in patches where p.life > 0 && p.surface == support && abs(p.x - s) <= p.halfWidth {
            if p.owner == seat {
                if p.traits.contains(.bouncy) { f.jump *= T.jellyJump }
                continue
            }
            if !slipImmune {
                if p.traits.contains(.butter) {
                    f.accel *= T.butterAccel
                    f.friction *= T.butterFriction
                } else if p.traits.contains(.slick) {
                    f.accel *= T.slickAccel
                    f.friction *= T.slickFriction
                }
            }
            if p.traits.contains(.sticky) {
                f.run *= p.stacks >= 2 ? T.stickyRunTwo : T.stickyRun
                f.jump *= T.stickyJump
            }
        }
        return f
    }

    /// Indices of the live patches under a body standing on `support` at world x `x`.
    public func patches(under support: SurfaceRef?, at x: Double) -> [Int] {
        guard let support, !patches.isEmpty, let s = along(on: support, x: x) else { return [] }
        return patches.indices.filter { patches[$0].life > 0 && patches[$0].surface == support && abs(patches[$0].x - s) <= patches[$0].halfWidth }
    }

    /// Where hazard `index` is in its cycle now.
    public func hazardState(_ index: Int) -> HazardState {
        guard map.hazards.indices.contains(index) else { return .off }
        return map.hazards[index].state(roundSteps: roundSteps)
    }

    /// Upward acceleration from the map's steam at `p`, here and now.
    public func hazardLift(at p: Vec2) -> Double {
        var lift = 0.0
        for h in map.hazards where h.kind == .steamVent && h.contains(p) && h.state(roundSteps: roundSteps) == .on {
            lift += T.steamLift
        }
        return lift
    }

    /// Damage per second from the map's steam at `p`, here and now.
    public func hazardBurn(at p: Vec2) -> Double {
        var burn = 0.0
        for h in map.hazards where h.kind == .steamVent && h.contains(p) && h.state(roundSteps: roundSteps) == .on {
            burn += T.steamDamage
        }
        return burn
    }

    /// True when a body standing on `support` at world x `x` is on a hob ring that is hot now.
    public func isHot(_ support: SurfaceRef?, at x: Double) -> Bool {
        guard let support else { return false }
        for h in map.hazards where h.kind == .hobRing && x >= h.x0 && x <= h.x1 && h.surfaces.contains(support) {
            if h.state(roundSteps: roundSteps) == .on { return true }
        }
        return false
    }

    // MARK: Patches

    /// Lays a splat. Within `Tuning.patchRefresh` of one of the same owner's on the same surface it refreshes
    /// that one instead. At a cap the owner's oldest goes first (the world's oldest when the owner has none).
    /// Returns the patch's index.
    @discardableResult
    public mutating func addPatch(on surface: SurfaceRef, x: Double, traits: PatchTraits, owner: Int, life: Double) -> Int? {
        guard x.isFinite, life > 0 else { return nil }
        if let i = patches.firstIndex(where: { $0.owner == owner && $0.surface == surface && abs($0.x - x) <= T.patchRefresh }) {
            patches[i].life = max(patches[i].life, life)
            patches[i].traits.formUnion(traits)
            return i
        }
        let mine = patches.indices.filter { patches[$0].owner == owner }
        if mine.count >= T.maxPatchesPerOwner {
            patches.remove(at: mine[0])
        } else if patches.count >= T.maxPatches {
            patches.remove(at: mine.first ?? 0)
        }
        patches.append(Patch(surface: surface, x: x, owner: owner, traits: traits, life: life))
        return patches.count - 1
    }

    /// Ages every patch by `dt` and drops the ones that have dried or whose surface is gone.
    public mutating func agePatches(dt: Double) {
        guard !patches.isEmpty else { return }
        for i in patches.indices { patches[i].life -= dt }
        patches = patches.filter { $0.life > 1e-9 && exists($0.surface) }
    }

    // MARK: Crumbs

    /// Where a crumb at `p` is one step later: it drops until it rests on a Box or a plank.
    public func crumbAfterStep(_ p: Vec2, dt: Double) -> Vec2 {
        let r = T.crumbRadius
        let fall = T.crumbFallSpeed * dt
        let feet = Vec2(p.x, p.y + r)
        if let ground = groundUnder(feet: feet, halfWidth: 0, up: r, down: fall, current: nil) {
            return Vec2(p.x, ground.point.y - r)
        }
        return Vec2(p.x, p.y + fall)
    }

    /// True when a body's box touches a crumb.
    public static func crumbTouches(_ crumb: Vec2, body pos: Vec2, half: Vec2 = PerkDuel.Tuning.bodyHalf) -> Bool {
        Geometry.circleBox(center: crumb, radius: PerkDuel.Tuning.crumbRadius, box: Box(center: pos, half: half)) != nil
    }

    // MARK: Moving terrain

    /// One step of the map's own motion: tippables turn under the weight on them, crumbly planks wear under
    /// feet, loose pieces roll, slide, fall off and come back.
    public mutating func advance(riders: [Rider], dt: Double) -> WorldEvents {
        var events = WorldEvents()
        var d = dyn
        var objs = objects
        var objectsChanged = false

        for (i, piece) in map.dynamic.enumerated() {
            switch piece.role {
            case .tippable:
                if let vent = piece.vent, map.hazards[vent].state(roundSteps: roundSteps) == .on {
                    d.angle[i] = min(T.lidRattle, piece.maxTilt) * sin(2 * .pi * T.lidRattleRate * roundTime)
                    continue
                }
                if d.angularHold[i] > 0 {
                    d.angularHold[i] = max(0, d.angularHold[i] - dt)
                    continue
                }
                var load = 0.0
                for r in riders where r.support == .dynamic(i) {
                    load += r.weight * (r.pos.x - piece.home.x) / piece.halfLength
                }
                for (k, other) in map.dynamic.enumerated() where other.isLoose && d.looseGone[k] <= 0 {
                    if rests(other, at: d.loosePos[k], onTippable: piece, angle: d.angle[i]) {
                        load += other.mass * (d.loosePos[k].x - piece.home.x) / piece.halfLength
                    }
                }
                load = min(max(load, -1), 1)
                let target = load * piece.maxTilt
                let rate = (abs(load) > 1e-9 ? T.tiltRate : T.tiltReturnRate) * dt
                d.angle[i] += min(max(target - d.angle[i], -rate), rate)

            case .crumblyPlank where d.hitPoints[i] > 0:
                guard riders.contains(where: { $0.support == .dynamic(i) }) else { continue }
                d.standTime[i] += dt
                if d.standTime[i] >= T.crumblyStandTime - 1e-9 {
                    d.standTime[i] = 0
                    damage(piece: i, by: 1, in: &d, events: &events)
                }

            case .looseBall, .looseBox:
                if d.looseGone[i] > 0 {
                    d.looseGone[i] -= dt
                    if d.looseGone[i] <= 1e-9 {
                        d.looseGone[i] = 0
                        d.loosePos[i] = piece.home
                        d.looseVel[i] = .zero
                        d.lastPushedBy[i] = -1
                        events.returned.append(i)
                    }
                    continue
                }
                let half = piece.role == .looseBall ? Vec2(piece.radius, piece.radius) : piece.half
                var pos = d.loosePos[i], vel = d.looseVel[i]
                if let pusher = push(&vel, pos: pos, half: half, mass: piece.mass, ref: .dynamic(i),
                                     rollsOut: piece.role == .looseBall, riders: riders, dt: dt) {
                    d.lastPushedBy[i] = pusher
                }
                stepLoose(pos: &pos, vel: &vel, half: half, rolls: piece.role == .looseBall, friction: piece.friction,
                          ignoring: .dynamic(i), dyn: d, dt: dt)
                d.loosePos[i] = pos
                d.looseVel[i] = vel
                if map.hasFallen(pos: pos, half: half) {
                    d.looseGone[i] = T.looseReturn
                    d.looseVel[i] = .zero
                    events.fell.append(i)
                }

            default:
                break
            }
        }

        for k in objs.indices where objs[k].kind == .perkTomato && objs[k].life > 0 {
            let half = Vec2(WorldObject.tomatoRadius, WorldObject.tomatoRadius)
            var pos = objs[k].pos, vel = objs[k].vel
            if let pusher = push(&vel, pos: pos, half: half, mass: WorldObject.tomatoMass, ref: .loose(objs[k].serial),
                                 rollsOut: true, riders: riders, dt: dt) {
                objs[k].data = pusher
            }
            stepLoose(pos: &pos, vel: &vel, half: half, rolls: true, friction: T.rollFriction,
                      ignoring: .loose(objs[k].serial), dyn: d, dt: dt)
            objs[k].pos = pos
            objs[k].vel = vel
            if map.hasFallen(pos: pos, half: half) { objs[k].life = 0 }
            objectsChanged = true
        }

        dyn = d
        if objectsChanged { objects = objs }
        return events
    }

    /// True when loose piece `other` at `pos` sits on tippable `piece` tilted to `angle`.
    private func rests(_ other: DynamicPiece, at pos: Vec2, onTippable piece: DynamicPiece, angle: Double) -> Bool {
        let plank = World.tippedPlank(piece, angle: angle)
        guard pos.x >= plank.a.x, pos.x <= plank.b.x else { return false }
        let bottom = pos.y + (other.role == .looseBall ? other.radius : other.half.y)
        return abs(bottom - plank.y(at: pos.x)) <= 3
    }

    /// Fighters shoving a loose piece, and rolling a ball out from under themselves. Returns the seat that pushed.
    private func push(_ vel: inout Vec2, pos: Vec2, half: Vec2, mass: Double, ref: SurfaceRef, rollsOut: Bool,
                      riders: [Rider], dt: Double) -> Int? {
        var pusher: Int?
        for r in riders {
            if r.support == ref {
                if rollsOut { vel.x += -T.ballRollOut * (r.pos.x - pos.x) / mass * dt }
                continue
            }
            guard abs(r.drive) > 1, (pos.x - r.pos.x) * r.drive > 0 else { continue }
            guard abs(pos.x - r.pos.x) <= half.x + r.half.x + 3, abs(pos.y - r.pos.y) < half.y + r.half.y - 1 else { continue }
            let target = T.loosePushFactor * r.drive
            let gain = T.loosePushAccel / mass * dt
            if target > 0, vel.x < target { vel.x = min(target, vel.x + gain) }
            if target < 0, vel.x > target { vel.x = max(target, vel.x - gain) }
            pusher = r.seat
        }
        return pusher
    }

    /// One step of a loose body: gravity, sub-stepped motion, walls, resting on Box tops and planks, friction and
    /// the roll down a tilted plank. `dyn` is the state being built this step.
    private func stepLoose(pos: inout Vec2, vel: inout Vec2, half: Vec2, rolls: Bool, friction: Double,
                           ignoring own: SurfaceRef, dyn d: DynState, dt: Double) {
        vel.y = min(vel.y + T.looseGravity * dt, T.maxBodySpeed)
        vel.x = min(max(vel.x, -T.maxBodySpeed), T.maxBodySpeed)
        let boxes = liveBoxes.filter { $0.ref != own }
        // Tippables as they lie in the state being built (they may have turned this step).
        var planks: [Plank] = []
        for p in livePlanks {
            if case let .dynamic(i) = p.ref, map.dynamic[i].role == .tippable {
                planks.append(World.tippedPlank(map.dynamic[i], angle: d.angle[i]))
            } else {
                planks.append(p.plank)
            }
        }
        let parts = max(1, Int((max(abs(vel.x), abs(vel.y)) * dt / T.bodySubStep).rounded(.up)))
        let h = dt / Double(parts)
        var rest: Plank?
        var grounded = false
        let startX = pos.x
        for _ in 0..<parts {
            pos.x += vel.x * h
            for b in boxes where b.box.overlaps(center: pos, half: half) {
                pos.x = vel.x > 0 ? b.box.min.x - half.x : b.box.max.x + half.x
                vel.x = -vel.x * T.looseWallBounce
            }
            let before = pos.y + half.y
            pos.y += vel.y * h
            for b in boxes where b.box.overlaps(center: pos, half: half) {
                if vel.y >= 0 {
                    pos.y = b.box.min.y - half.y
                    grounded = true
                } else {
                    pos.y = b.box.max.y + half.y
                }
                vel.y = 0
            }
            if vel.y >= 0 {
                for p in planks where pos.x >= p.a.x && pos.x <= p.b.x {
                    let lineY = p.y(at: pos.x)
                    if before <= lineY + 4, pos.y + half.y >= lineY {
                        pos.y = lineY - half.y
                        vel.y = 0
                        grounded = true
                        rest = p
                    }
                }
            }
        }
        guard grounded else { return }
        if let p = rest {
            let angle = p.angle
            if rolls || abs(angle) > T.slideAngle {
                vel.x += T.looseGravity * sin(angle) * cos(angle) * (rolls ? 1 : T.slideFactor) * dt
            }
        }
        let drag = friction * dt
        if abs(vel.x) <= drag {
            // Too slow to beat friction: it does not creep.
            vel.x = 0
            pos.x = startX
        } else {
            vel.x += vel.x > 0 ? -drag : drag
        }
    }

    /// Takes hit points off a crumbly piece and breaks it at zero.
    private func damage(piece i: Int, by amount: Int, extraCrumbs: Int = 0, in d: inout DynState, events: inout WorldEvents) {
        guard map.dynamic[i].isCrumbly, d.hitPoints[i] > 0, amount > 0 else { return }
        d.hitPoints[i] = max(0, d.hitPoints[i] - amount)
        guard d.hitPoints[i] == 0 else { return }
        let piece = map.dynamic[i]
        events.broken.append(i)
        let count = piece.crumbs + extraCrumbs
        let a = piece.role == .crumblyPlank ? piece.home : Vec2(piece.home.x - piece.half.x, piece.home.y)
        let b = piece.role == .crumblyPlank ? piece.end : Vec2(piece.home.x + piece.half.x, piece.home.y)
        for k in 0..<max(0, count) {
            let t = (Double(k) + 0.5) / Double(count)
            events.crumbs.append(a.lerp(to: b, t) + Vec2(0, -T.crumbRadius))
        }
    }

    /// How far `p` is from dynamic piece `i` as it lies in `d`.
    private func distance(from p: Vec2, toPiece i: Int, in d: DynState) -> Double {
        let piece = map.dynamic[i]
        switch piece.role {
        case .tippable:
            let plank = World.tippedPlank(piece, angle: d.angle[i])
            return Collision.distanceToSegment(p, plank.a, plank.b)
        case .crumblyPlank:
            return Collision.distanceToSegment(p, piece.home, piece.end)
        case .crumblyBox:
            let box = Box(center: piece.home, half: piece.half)
            return (p - Vec2(min(max(p.x, box.min.x), box.max.x), min(max(p.y, box.min.y), box.max.y))).length
        case .looseBall:
            return max(0, p.distance(to: d.loosePos[i]) - piece.radius)
        case .looseBox:
            let box = Box(center: d.loosePos[i], half: piece.half)
            return (p - Vec2(min(max(p.x, box.min.x), box.max.x), min(max(p.y, box.min.y), box.max.y))).length
        }
    }

    /// How fast the spoon throws someone on its far half (spec 6.2).
    public static func catapultSpeed(landingSpeed: Double, landerWeight: Double, theirWeight: Double) -> Double {
        min(PerkDuel.Tuning.catapultMax,
            PerkDuel.Tuning.catapultBase + PerkDuel.Tuning.catapultFactor * landingSpeed * landerWeight / max(theirWeight, 0.1))
    }

    /// Throws everything on the half of tippable `i` away from `side` (+1 = the right half was struck).
    private func throwFarHalf(of i: Int, side: Double, speed: (Double) -> Double, catapult: Bool, skip: Int?,
                              riders: [Rider], in d: inout DynState, events: inout WorldEvents) {
        let piece = map.dynamic[i]
        for r in riders where r.support == .dynamic(i) && r.seat != skip && (r.pos.x - piece.home.x) * side < 0 {
            events.launches.append(.init(seat: r.seat, velocity: Vec2(0, -speed(r.weight)), from: .dynamic(i), catapult: catapult))
        }
        for (k, other) in map.dynamic.enumerated() where other.isLoose && d.looseGone[k] <= 0 {
            guard rests(other, at: d.loosePos[k], onTippable: piece, angle: d.angle[i]),
                  (d.loosePos[k].x - piece.home.x) * side < 0 else { continue }
            d.looseVel[k].y = -speed(other.mass)
        }
    }

    /// The one way anything shakes the map (spec 6.3). Tippables in range snap toward the side the jolt came from
    /// and, at strength 2 or more, throw whoever is on the far half; loose pieces are pushed away; crumbly pieces
    /// lose hit points. A piece is jolted at most once a step.
    public mutating func jolt(at p: Vec2, radius: Double, strength: Double, owner: Int, riders: [Rider] = []) -> WorldEvents {
        var events = WorldEvents()
        guard strength > 0, radius > 0, p.isFinite else { return events }
        var d = dyn
        for (i, piece) in map.dynamic.enumerated() {
            guard d.joltedAt[i] != roundSteps else { continue }
            if piece.isCrumbly && d.hitPoints[i] <= 0 { continue }
            if piece.isLoose && d.looseGone[i] > 0 { continue }
            guard distance(from: p, toPiece: i, in: d) <= radius else { continue }
            d.joltedAt[i] = roundSteps
            switch piece.role {
            case .tippable:
                let side: Double = p.x >= piece.home.x ? 1 : -1
                // The far half is thrown from where it lay before the snap.
                if strength >= 2 {
                    let landing = T.joltLaunch * strength / 2
                    let spoon = piece.kind == .spoonSeesaw
                    throwFarHalf(of: i, side: side, speed: { weight in
                        spoon ? World.catapultSpeed(landingSpeed: landing, landerWeight: 1, theirWeight: weight) : T.joltLaunch
                    }, catapult: spoon, skip: nil, riders: riders, in: &d, events: &events)
                }
                d.angle[i] = side * min(1, strength / 2) * piece.maxTilt
                d.angularHold[i] = T.joltHold
            case .looseBall, .looseBox:
                var away = (d.loosePos[i] - p).normalized
                if away == .zero { away = Vec2(0, -1) }
                d.looseVel[i] += away * (T.joltLooseSpeed * strength / piece.mass)
                d.lastPushedBy[i] = owner
            case .crumblyPlank, .crumblyBox:
                if strength >= 1 { damage(piece: i, by: max(1, Int(strength.rounded(.down))), in: &d, events: &events) }
            }
        }
        var objs = objects
        var changed = false
        for k in objs.indices where objs[k].kind == .perkTomato && objs[k].life > 0 {
            guard max(0, p.distance(to: objs[k].pos) - WorldObject.tomatoRadius) <= radius else { continue }
            var away = (objs[k].pos - p).normalized
            if away == .zero { away = Vec2(0, -1) }
            objs[k].vel += away * (T.joltLooseSpeed * strength / WorldObject.tomatoMass)
            objs[k].data = owner
            changed = true
        }
        dyn = d
        if changed { objects = objs }
        if !events.broken.isEmpty { patches = patches.filter { exists($0.surface) } }
        return events
    }

    /// A pea bounced or splatted on a piece: it jolts that piece only (spec 6.3). A tippable is nudged toward the
    /// side that was hit, a loose piece takes the pea's push, a crumbly piece loses a hit point (`shatter` breaks
    /// it outright and `extraCrumbs` adds to what it drops, for Crumb Catcher). `pushMul` is the shooter's
    /// `Stats.loosePushMul`.
    public mutating func peaJolt(_ touch: Touch, velocity: Vec2, radius: Double, joltMul: Double, owner: Int,
                                 pushMul: Double = 1, shatter: Bool = false, extraCrumbs: Int = 0) -> WorldEvents {
        var events = WorldEvents()
        let strength = T.peaJoltStrength * joltMul
        switch touch.surface {
        case let .dynamic(i) where i < map.dynamic.count:
            let piece = map.dynamic[i]
            var d = dyn
            switch piece.role {
            case .tippable:
                let side: Double = touch.point.x >= piece.home.x ? 1 : -1
                d.angle[i] = min(max(d.angle[i] + side * T.peaTiltNudge * strength, -piece.maxTilt), piece.maxTilt)
            case .looseBall, .looseBox:
                d.looseVel[i] += velocity * (T.loosePeaFactor * (radius / T.shotRadius) * joltMul * pushMul / piece.mass)
                d.lastPushedBy[i] = owner
            case .crumblyPlank, .crumblyBox:
                damage(piece: i, by: shatter ? d.hitPoints[i] : 1, extraCrumbs: shatter ? extraCrumbs : 0, in: &d, events: &events)
            }
            dyn = d
            if !events.broken.isEmpty { patches = patches.filter { exists($0.surface) } }
        case let .loose(serial):
            if let k = objects.firstIndex(where: { $0.serial == serial }) {
                var objs = objects
                objs[k].vel += velocity * (T.loosePeaFactor * (radius / T.shotRadius) * joltMul * pushMul / WorldObject.tomatoMass)
                objs[k].data = owner
                objects = objs
            }
        default:
            break
        }
        return events
    }

    /// A body landed. Landing on one half of the spoon at `Tuning.catapultMinSpeed` or more snaps it down on that
    /// side and throws every body and loose piece on the other half (spec 6.2). Nothing else needs telling:
    /// weight tilts plates by itself in `advance`.
    public mutating func landed(on surface: SurfaceRef?, at x: Double, speed: Double, weight: Double, seat: Int,
                                riders: [Rider]) -> WorldEvents {
        var events = WorldEvents()
        guard case let .dynamic(i)? = surface, i < map.dynamic.count else { return events }
        let piece = map.dynamic[i]
        guard piece.kind == .spoonSeesaw, speed >= T.catapultMinSpeed else { return events }
        var d = dyn
        let side: Double = x >= piece.home.x ? 1 : -1
        throwFarHalf(of: i, side: side, speed: { their in
            World.catapultSpeed(landingSpeed: speed, landerWeight: weight, theirWeight: their)
        }, catapult: true, skip: seat, riders: riders, in: &d, events: &events)
        d.angle[i] = side * piece.maxTilt
        d.angularHold[i] = T.joltHold
        dyn = d
        return events
    }
}
