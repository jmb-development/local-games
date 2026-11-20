import Foundation
import RealtimeKit

// MARK: - Jump graph (spec 9.1)
//
// Places a computer player can stand, and the scripted moves between them. Built from map data at run time by
// running the real `Movement.step` offline from every node with a set of canned input scripts, so it follows
// whatever maps and movement numbers ship. Built once per `(map, mirror)` and cached; a mirrored graph is the
// unmirrored one turned over, so each map is simulated once.
//
// Moving terrain is planned at rest; loose bodies are planned where they start (the bot jumps them when blocked).

/// A jump graph for one map: places to stand and the scripted moves between them.
public struct NavGraph: Sendable {
    /// What kind of move an edge is. Weaker computer players lean on the plain ones (spec 9.4).
    public enum Move: Int, Sendable {
        /// Run along a surface or off its end.
        case walk
        /// A full jump.
        case jump
        /// A full jump and the air jump at the top.
        case airJump
        /// A short hop (jump released at once).
        case hop
        /// Stick down through a plank.
        case drop

        /// Moves every computer player uses freely; the rest cost a weak one more.
        public var isPlain: Bool { self == .walk || self == .jump || self == .drop }
    }

    public struct Edge: Sendable {
        public var to: Int
        /// The inputs to play, one per step. `jumps` and `dodges` count from 0 at the start of the edge: add the
        /// player's own counters when sending.
        public var script: [PerkDuel.DuelInput]
        public var duration: Double
        /// What kind of move the script is (read from the script).
        public var move: Move

        public init(to: Int, script: [PerkDuel.DuelInput], duration: Double) {
            self.to = to
            self.script = script
            self.duration = duration
            move = NavGraph.move(of: script)
        }
    }

    /// Feet positions.
    public let nodes: [Vec2]
    /// Edges out of each node, same order as `nodes`.
    public let edges: [[Edge]]
    /// The surface each node stands on (nil for graphs built by hand).
    public let surfaces: [SurfaceRef?]
    /// How far each node is, along its surface, from an end that drops out of the map (infinity when neither end
    /// does).
    public let dropDistance: [Double]

    public init(nodes: [Vec2], edges: [[Edge]]) {
        self.init(nodes: nodes, edges: edges, surfaces: nodes.map { _ in nil },
                  dropDistance: nodes.map { _ in .infinity })
    }

    init(nodes: [Vec2], edges: [[Edge]], surfaces: [SurfaceRef?], dropDistance: [Double]) {
        self.nodes = nodes
        self.edges = edges
        self.surfaces = surfaces
        self.dropDistance = dropDistance
    }

    /// The graph for a map, cached (safe to call from any thread; the first call for a map builds it).
    public static func cached(_ map: MapID, mirror: Bool, wide: Bool = false) -> NavGraph {
        let key = MapBuild.key(map, mirror, wide)
        if let hit = NavCache.shared.get(key) { return hit }
        let graph: NavGraph
        if mirror {
            let build = MapBuild.cached(map, mirror: true, wide: wide)
            graph = cached(map, mirror: false, wide: wide).mirrored(width: build.size.x)
        } else {
            graph = NavGraph(map: MapBuild.cached(map, mirror: false, wide: wide))
        }
        NavCache.shared.set(key, graph)
        return graph
    }

    /// The node nearest to `p` (straight-line distance).
    public func nearest(to p: Vec2) -> Int? {
        nodes.indices.min { nodes[$0].distanceSquared(to: p) < nodes[$1].distanceSquared(to: p) }
    }

    /// The quickest edges from `from` to `to` by duration; empty when they are the same node, nil when there is
    /// no way.
    public func path(from: Int, to: Int) -> [Edge]? {
        guard nodes.indices.contains(from), nodes.indices.contains(to) else { return nil }
        let tree = search(from: from) { $0.duration }
        return route(tree, to: to)
    }

    /// Every node that can be reached from `from` (including itself).
    public func reachable(from: Int) -> Set<Int> {
        guard nodes.indices.contains(from) else { return [] }
        var seen: Set<Int> = [from]
        var stack = [from]
        while let n = stack.popLast() {
            for e in edges[n] where !seen.contains(e.to) {
                seen.insert(e.to)
                stack.append(e.to)
            }
        }
        return seen
    }

    // MARK: Search

    /// Shortest-path tree from `from` with any edge cost (Dijkstra; about 100 nodes, so the plain O(n²) form).
    struct Tree {
        var cost: [Double]
        /// For each reached node: the node before it and the index of the edge used.
        var via: [(node: Int, edge: Int)?]
    }

    func search(from: Int, cost: (Edge) -> Double) -> Tree {
        let n = nodes.count
        var dist = [Double](repeating: .infinity, count: n)
        var via = [(node: Int, edge: Int)?](repeating: nil, count: n)
        var done = [Bool](repeating: false, count: n)
        guard nodes.indices.contains(from) else { return Tree(cost: dist, via: via) }
        dist[from] = 0
        for _ in 0..<n {
            var u = -1
            var best = Double.infinity
            for k in 0..<n where !done[k] && dist[k] < best {
                best = dist[k]
                u = k
            }
            guard u >= 0 else { break }
            done[u] = true
            for (k, e) in edges[u].enumerated() {
                let c = cost(e)
                guard c.isFinite, c >= 0 else { continue }
                let d = best + c
                if d < dist[e.to] {
                    dist[e.to] = d
                    via[e.to] = (u, k)
                }
            }
        }
        return Tree(cost: dist, via: via)
    }

    func route(_ tree: Tree, to: Int) -> [Edge]? {
        steps(tree, to: to)?.map(\.edge)
    }

    /// One leg of a route: the node it starts from and the edge to play.
    struct Step: Sendable {
        var from: Int
        var edge: Edge
    }

    /// The legs from the tree's root to `to`, in order; nil when `to` was not reached.
    func steps(_ tree: Tree, to: Int) -> [Step]? {
        guard tree.cost.indices.contains(to), tree.cost[to].isFinite else { return nil }
        var out: [Step] = []
        var n = to
        var guardSteps = nodes.count + 1
        while let step = tree.via[n], guardSteps > 0 {
            out.append(Step(from: step.node, edge: edges[step.node][step.edge]))
            n = step.node
            guardSteps -= 1
        }
        return out.reversed()
    }

    /// The node a body with its feet at `feet` is standing on or very near: same height, closest along. Falls
    /// back to the nearest node by straight line.
    func standing(at feet: Vec2) -> Int? {
        var best: (Int, Double)?
        for (k, p) in nodes.enumerated() where abs(p.y - feet.y) <= 10 {
            let d = abs(p.x - feet.x)
            if d <= 30, best == nil || d < best!.1 { best = (k, d) }
        }
        return best?.0 ?? nearest(to: feet)
    }

    // MARK: Building

    static let spacing = 40.0
    static let endInset = 6.0
    static let mergeDistance = 8.0
    static let catchX = 10.0, catchY = 6.0
    static let maxSteps = 80
    static let settleSteps = 4

    static func move(of script: [PerkDuel.DuelInput]) -> Move {
        var jumps = 0
        var down = false
        var released = false
        for (k, s) in script.enumerated() {
            jumps = max(jumps, s.jumps)
            if s.my > PerkDuel.Tuning.stickDown { down = true }
            if s.jumps > 0, !s.jumpHeld, k <= 2 { released = true }
        }
        if jumps >= 2 { return .airJump }
        if jumps == 1 { return released ? .hop : .jump }
        return down ? .drop : .walk
    }

    /// One canned script: what kind, and how hard the stick is pushed sideways.
    struct Script {
        var kind: Move
        var mx: Double
    }

    static let scripts: [Script] = {
        var out: [Script] = [Script(kind: .walk, mx: 1), Script(kind: .walk, mx: -1)]
        for mx in [1.0, -1.0, 0.6, -0.6, 0.3, -0.3, 0] { out.append(Script(kind: .jump, mx: mx)) }
        for mx in [1.0, -1.0, 0.6, -0.6, 0.3, -0.3, 0] { out.append(Script(kind: .airJump, mx: mx)) }
        for mx in [1.0, -1.0, 0.5, -0.5] { out.append(Script(kind: .hop, mx: mx)) }
        for mx in [0.0, 0.6, -0.6] { out.append(Script(kind: .drop, mx: mx)) }
        return out
    }()

    /// Builds the graph by simulation (spec 9.1).
    public init(map: MapBuild) {
        let world = World(map: map)
        let params = MoveParams()
        let dt = PerkDuel.Tuning.dt

        // Nodes: every `spacing` along each standable surface and both ends, kept when a body really stands there.
        var nodes: [Vec2] = []
        var surfaces: [SurfaceRef?] = []
        var drops: [Double] = []
        var starts: [Body] = []
        for s in map.standables where !s.classes.contains(.springy) {
            let lo = min(s.a.x, s.b.x), hi = max(s.a.x, s.b.x)
            let left = s.a.x <= s.b.x ? s.a : s.b, right = s.a.x <= s.b.x ? s.b : s.a
            func surfaceY(_ x: Double) -> Double {
                hi - lo < 1e-6 ? left.y : left.y + (right.y - left.y) * (x - lo) / (hi - lo)
            }
            let inset = min(NavGraph.endInset, (hi - lo) / 2)
            let a = lo + inset, b = hi - inset
            let parts = b - a < 1 ? 0 : max(1, Int(((b - a) / NavGraph.spacing).rounded(.up)))
            // An end is deadly when nothing lies below the stretch just past it.
            let deadlyLeft = !map.groundBelow(lo - 30, lo, surfaceY(lo))
            let deadlyRight = !map.groundBelow(hi, hi + 30, surfaceY(hi))
            for k in 0...parts {
                let x = parts == 0 ? (a + b) / 2 : a + (b - a) * Double(k) / Double(parts)
                guard x >= 0, x <= map.size.x else { continue }     // outside the room (a wall's top)
                let feet = Vec2(x, surfaceY(x))
                guard let body = NavGraph.settle(feet: feet, params: params, world: world, dt: dt) else { continue }
                let settled = body.feet(half: params.half)
                if nodes.contains(where: { $0.distance(to: settled) < NavGraph.mergeDistance }) { continue }
                nodes.append(settled)
                surfaces.append(body.support ?? s.surface)
                var drop = Double.infinity
                if deadlyLeft { drop = min(drop, x - lo) }
                if deadlyRight { drop = min(drop, hi - x) }
                drops.append(drop)
                starts.append(body)
            }
        }

        // Edges: run each script from each node; a script that comes to rest on another node is an edge.
        var edges: [[Edge]] = Array(repeating: [], count: nodes.count)
        for i in nodes.indices {
            var best: [Int: Edge] = [:]
            for script in NavGraph.scripts {
                guard let edge = NavGraph.simulate(from: i, start: starts[i], script: script, nodes: nodes, map: map,
                                                   world: world, params: params, dt: dt) else { continue }
                if let old = best[edge.to], old.duration <= edge.duration { continue }
                best[edge.to] = edge
            }
            edges[i] = best.keys.sorted().map { best[$0]! }
        }
        self.init(nodes: nodes, edges: edges, surfaces: surfaces, dropDistance: drops)
    }

    /// A body put down with its feet at `feet` and left alone for a few steps; nil when it does not stay there
    /// (inside a piece, on nothing, sliding off).
    static func settle(feet: Vec2, params: MoveParams, world: World, dt: Double) -> Body? {
        var body = Body(feet: feet, half: params.half)
        body.grounded = true
        body.airJumpsLeft = params.airJumps
        body.rollCharges = params.rollCharges
        for _ in 0..<settleSteps {
            _ = Movement.step(&body, input: .idle, params: params, world: world, dt: dt)
        }
        guard body.grounded, body.feet(half: params.half).distance(to: feet) < 3, body.vel.length < 30,
              world.solidTouch(center: body.pos - Vec2(0, 1), half: params.half) == nil,
              world.ballTouch(center: body.pos + PerkDuel.Tuning.ballContactOffset - Vec2(0, 2),
                              radius: PerkDuel.Tuning.ballContactRadius) == nil else { return nil }
        return body
    }

    static func simulate(from i: Int, start: Body, script: Script, nodes: [Vec2], map: MapBuild, world: World,
                         params: MoveParams, dt: Double) -> Edge? {
        var body = start
        var inputs: [PerkDuel.DuelInput] = []
        var airborne = false
        var airJumped = false
        var settling = 0
        let origin = nodes[i]
        let side: Double = script.mx > 0 ? 1 : (script.mx < 0 ? -1 : 0)

        func caught(_ feet: Vec2) -> Int? {
            var best: (Int, Double)?
            for (k, p) in nodes.enumerated() where k != i {
                let dx = abs(p.x - feet.x), dy = abs(p.y - feet.y)
                guard dx <= catchX, dy <= catchY else { continue }
                if best == nil || dx < best!.1 { best = (k, dx) }
            }
            return best?.0
        }

        for step in 0..<maxSteps {
            var input = PerkDuel.DuelInput()
            if airborne && body.grounded {
                // Landed off target: keep walking the same way a little to reach a node.
                input.mx = side
                input.jumps = airJumped ? 2 : (script.kind == .walk || script.kind == .drop ? 0 : 1)
            } else {
                switch script.kind {
                case .walk:
                    input.mx = script.mx
                case .jump, .hop, .airJump:
                    input.mx = script.mx
                    input.jumps = 1
                    input.jumpHeld = script.kind != .hop || step == 0
                    if script.kind == .airJump, airJumped || (airborne && body.vel.y > -60) {
                        input.jumps = 2
                        airJumped = true
                    }
                case .drop:
                    input.my = step < 6 ? 1 : 0
                    input.mx = step >= 3 ? script.mx : 0
                }
            }
            _ = Movement.step(&body, input: input, params: params, world: world, dt: dt)
            inputs.append(input)
            if map.hasFallen(pos: body.pos, half: params.half) { return nil }
            if !body.grounded {
                airborne = true
                continue
            }
            let feet = body.feet(half: params.half)
            if script.kind == .walk || airborne {
                if let j = caught(feet), script.kind != .walk || airborne || abs(feet.x - origin.x) >= 16 {
                    return Edge(to: j, script: inputs, duration: Double(inputs.count) * dt)
                }
                if airborne {
                    settling += 1
                    if settling > 10 || side == 0 { return nil }
                }
            } else if step >= 4 {
                return nil      // the jump or drop never left the ground
            }
        }
        return nil
    }

    /// The same graph for the map turned over left to right.
    func mirrored(width: Double) -> NavGraph {
        let flipped = edges.map { list in
            list.map { e -> Edge in
                Edge(to: e.to, script: e.script.map { s in
                    var m = s
                    m.mx = -s.mx
                    m.ax = -s.ax
                    return m
                }, duration: e.duration)
            }
        }
        return NavGraph(nodes: nodes.map { Vec2(width - $0.x, $0.y) }, edges: flipped, surfaces: surfaces,
                        dropDistance: dropDistance)
    }
}

/// Built graphs, by map and mirror. Builds happen outside the lock, so a reader never waits on one.
private final class NavCache: @unchecked Sendable {
    static let shared = NavCache()
    private let lock = NSLock()
    private var table: [Int: NavGraph] = [:]

    func get(_ key: Int) -> NavGraph? {
        lock.lock()
        defer { lock.unlock() }
        return table[key]
    }

    func set(_ key: Int, _ graph: NavGraph) {
        lock.lock()
        defer { lock.unlock() }
        if table[key] == nil { table[key] = graph }
    }
}
