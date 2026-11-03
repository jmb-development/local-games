import Foundation
import GameCore
import RealtimeKit

// MARK: - The tabletop arena

extension PerkDuel {
    /// Table clutter that blocks movement and shots.
    public enum ObstacleKind: Int, Codable, Sendable, Hashable {
        case saltShaker, pepperMill, mug, cerealBox, butterDish, juiceCarton, napkinHolder, sugarBowl
        /// A Cutting Board perk's board (a table object, never in a layout).
        case cuttingBoard

        public var name: String {
            switch self {
            case .saltShaker: return "Salt shaker"
            case .pepperMill: return "Pepper mill"
            case .mug: return "Mug"
            case .cerealBox: return "Cereal box"
            case .butterDish: return "Butter dish"
            case .juiceCarton: return "Juice carton"
            case .napkinHolder: return "Napkin holder"
            case .sugarBowl: return "Sugar bowl"
            case .cuttingBoard: return "Cutting board"
            }
        }
    }

    /// One piece of clutter: a circle (`radius` > 0), a capsule (`radius` > 0 and `axis` ≠ 0: the segment
    /// `center ± axis`, thickened by `radius`) or an axis-aligned box (`half` > 0).
    public struct Obstacle: Hashable, Sendable {
        public var kind: ObstacleKind
        public var center: Vec2
        /// Circle radius, or 0 for a box.
        public var radius: Double
        /// Box half-size, or `.zero` for a circle.
        public var half: Vec2
        /// Half the capsule's segment (zero for circles and boxes).
        public var axis: Vec2 = .zero

        public var isCircle: Bool { radius > 0 }
        public var isCapsule: Bool { radius > 0 && axis != .zero }
        public var box: AABB { AABB(center: center, halfSize: half) }

        static func circle(_ kind: ObstacleKind, _ x: Double, _ y: Double, _ r: Double) -> Obstacle {
            Obstacle(kind: kind, center: Vec2(x, y), radius: r, half: .zero)
        }

        static func rect(_ kind: ObstacleKind, _ x: Double, _ y: Double, _ hw: Double, _ hh: Double) -> Obstacle {
            Obstacle(kind: kind, center: Vec2(x, y), radius: 0, half: Vec2(hw, hh))
        }

        /// The same obstacle mirrored through the centre of a `width` × `height` table.
        func pointReflected(width: Double, height: Double) -> Obstacle {
            var o = self
            o.center = Vec2(width - center.x, height - center.y)
            return o
        }

        /// The same obstacle mirrored left-right on a table `width` wide.
        func horizontallyFlipped(width: Double) -> Obstacle {
            var o = self
            o.center = Vec2(width - center.x, center.y)
            return o
        }

        /// The same obstacle with its position (not its size) scaled from the table's corner: a bigger table
        /// spreads the same clutter further apart.
        func spread(_ factor: Double) -> Obstacle {
            var o = self
            o.center = center * factor
            return o
        }

        /// Overlap with a circle; the normal points from the obstacle toward the circle.
        public func contact(center c: Vec2, radius r: Double) -> Contact? {
            if isCapsule {
                let near = Collision.closestPointOnSegment(c, center - axis, center + axis).point
                return Collision.circleCircle(near, radius, c, r)
            }
            if isCircle { return Collision.circleCircle(center, radius, c, r) }
            let b = box
            let closest = b.clamp(c)
            let d = c - closest
            let dsq = d.lengthSquared
            if dsq > 0 {
                guard dsq <= r * r else { return nil }
                let len = dsq.squareRoot()
                return Contact(normal: d / len, depth: r - len, point: closest)
            }
            // The centre is inside the box: push out along the shallowest side.
            let left = c.x - b.min.x, right = b.max.x - c.x, top = c.y - b.min.y, bottom = b.max.y - c.y
            let m = min(left, right, top, bottom)
            if m == left { return Contact(normal: Vec2(-1, 0), depth: left + r, point: Vec2(b.min.x, c.y)) }
            if m == right { return Contact(normal: Vec2(1, 0), depth: right + r, point: Vec2(b.max.x, c.y)) }
            if m == top { return Contact(normal: Vec2(0, -1), depth: top + r, point: Vec2(c.x, b.min.y)) }
            return Contact(normal: Vec2(0, 1), depth: bottom + r, point: Vec2(c.x, b.max.y))
        }

        /// True when the segment `a`–`b`, thickened by `inflate`, touches this obstacle.
        public func blocks(_ a: Vec2, _ b: Vec2, inflate: Double) -> Bool {
            if isCapsule {
                let p = center - axis, q = center + axis
                if Collision.segmentIntersection(a, b, p, q) != nil { return true }
                let d = min(Collision.distanceToSegment(a, p, q), Collision.distanceToSegment(b, p, q),
                            Collision.distanceToSegment(p, a, b), Collision.distanceToSegment(q, a, b))
                return d <= radius + inflate
            }
            if isCircle { return Collision.distanceToSegment(center, a, b) <= radius + inflate }
            let box = self.box.expanded(by: inflate)
            if box.contains(a) || box.contains(b) { return true }
            // Slab test.
            var tMin = 0.0, tMax = 1.0
            let d = b - a
            for (p, dp, lo, hi) in [(a.x, d.x, box.min.x, box.max.x), (a.y, d.y, box.min.y, box.max.y)] {
                if abs(dp) < 1e-12 {
                    if p < lo || p > hi { return false }
                } else {
                    var t1 = (lo - p) / dp, t2 = (hi - p) / dp
                    if t1 > t2 { swap(&t1, &t2) }
                    tMin = max(tMin, t1)
                    tMax = min(tMax, t2)
                    if tMin > tMax { return false }
                }
            }
            return true
        }
    }

    /// The table: a rectangle with one of a few clutter layouts per round. Its size is fixed for a match and
    /// grows with the number of players the match started with, so four figures have room to move: 320 × 400
    /// for two, 10% bigger each way for three, 20% for four. The clutter and the start corners spread out with
    /// it (pieces keep their size); the figures, peas and their speeds don't change. Host and phones derive it
    /// from the starting count (`State.startedWith`, `PublicView.tableSeats`), so it never drifts mid-match.
    public struct Arena: Hashable, Sendable {
        /// The two-player table.
        public static let baseWidth: Double = 320
        public static let baseHeight: Double = 400
        /// The two-player table (also the size for one player in tests).
        public static let standard = Arena(players: 2)

        /// How much bigger each way the table is for `players` starting players.
        public static func spread(players: Int) -> Double {
            switch players {
            case ..<3: return 1
            case 3: return 1.1
            default: return 1.2
            }
        }

        /// Players the match started with (what sizes the table).
        public let players: Int
        /// Size relative to the two-player table, each way.
        public let spread: Double
        public let width: Double
        public let height: Double

        public init(players: Int) {
            self.players = players
            spread = Self.spread(players: players)
            width = Self.baseWidth * spread
            height = Self.baseHeight * spread
        }

        public var center: Vec2 { Vec2(width / 2, height / 2) }
        public var bounds: AABB { AABB(min: .zero, max: Vec2(width, height)) }

        /// Start spots in seat order for a round: opposite corners first, so a duel starts far apart.
        public var spawns: [Vec2] { Self.baseSpawns.map { $0 * spread } }
        static let baseSpawns: [Vec2] = [Vec2(48, 56), Vec2(272, 344), Vec2(272, 56), Vec2(48, 344)]

        /// Each layout lists half of its clutter; the rest is the same pieces mirrored through the centre, so
        /// every layout is fair from opposite corners. Pieces exactly at the centre are not doubled.
        static let halfLayouts: [[Obstacle]] = [
            // Breakfast
            [.rect(.cerealBox, 160, 200, 18, 36), .circle(.mug, 80, 150, 18), .circle(.saltShaker, 235, 112, 9)],
            // Dinner
            [.rect(.butterDish, 160, 200, 40, 14), .circle(.pepperMill, 100, 112, 11), .rect(.juiceCarton, 240, 150, 14, 14)],
            // Tea time
            [.circle(.mug, 108, 200, 20), .circle(.sugarBowl, 160, 118, 14)],
            // Picnic
            [.rect(.napkinHolder, 100, 172, 8, 30), .circle(.saltShaker, 200, 92, 9), .circle(.pepperMill, 160, 200, 11)],
            // Cluttered
            [.rect(.cerealBox, 90, 122, 30, 14), .circle(.mug, 230, 152, 16), .circle(.saltShaker, 160, 200, 10)],
        ]

        public static var layoutCount: Int { halfLayouts.count }

        public static let layoutNames = ["Breakfast", "Dinner", "Tea Time", "Picnic", "Cluttered"]

        /// Every layout in full on the two-player table.
        private static let baseBuilt: [[Obstacle]] = halfLayouts.map { half in
            let middle = Vec2(baseWidth / 2, baseHeight / 2)
            var all: [Obstacle] = []
            for o in half {
                all.append(o)
                if o.center.distance(to: middle) > 0.5 { all.append(o.pointReflected(width: baseWidth, height: baseHeight)) }
            }
            return all
        }

        /// Layouts (plain, mirrored) for each table size, built once.
        private static let builtBySpread: [Double: (plain: [[Obstacle]], flipped: [[Obstacle]])] = {
            var out: [Double: (plain: [[Obstacle]], flipped: [[Obstacle]])] = [:]
            for players in 2...4 {
                let a = Arena(players: players)
                out[a.spread] = a.buildLayouts()
            }
            return out
        }()

        private func buildLayouts() -> (plain: [[Obstacle]], flipped: [[Obstacle]]) {
            let plain = Self.baseBuilt.map { $0.map { $0.spread(spread) } }
            return (plain, plain.map { $0.map { $0.horizontallyFlipped(width: width) } })
        }

        /// The clutter for a layout number (wrapped) and mirror flag.
        public func obstacles(layout: Int, mirror: Bool) -> [Obstacle] {
            let built = Self.builtBySpread[spread] ?? buildLayouts()
            let i = ((layout % built.plain.count) + built.plain.count) % built.plain.count
            return mirror ? built.flipped[i] : built.plain[i]
        }

        /// The deepest overlap of a circle with any obstacle or the table edge (normal points back into free space).
        public func contact(center c: Vec2, radius r: Double, obstacles: [Obstacle]) -> Contact? {
            var best: Contact?
            for o in obstacles {
                if let k = o.contact(center: c, radius: r), k.depth > (best?.depth ?? -1) { best = k }
            }
            let edges: [(Double, Vec2, Vec2)] = [
                (r - c.x, Vec2(1, 0), Vec2(0, c.y)), (c.x + r - width, Vec2(-1, 0), Vec2(width, c.y)),
                (r - c.y, Vec2(0, 1), Vec2(c.x, 0)), (c.y + r - height, Vec2(0, -1), Vec2(c.x, height)),
            ]
            for (depth, normal, point) in edges where depth >= 0 && depth > (best?.depth ?? -1) {
                best = Contact(normal: normal, depth: depth, point: point)
            }
            return best
        }

        /// Pushes a circle out of the clutter and back onto the table.
        public func resolve(_ p: inout Vec2, radius r: Double, obstacles: [Obstacle]) {
            for _ in 0..<3 {
                var moved = false
                for o in obstacles {
                    if let k = o.contact(center: p, radius: r), k.depth > 0 {
                        p += k.normal * k.depth
                        moved = true
                    }
                }
                p = Vec2(min(max(p.x, r), width - r), min(max(p.y, r), height - r))
                if !moved { break }
            }
        }

        /// True when nothing blocks a shot of radius `inflate` from `a` to `b`.
        public static func clearLine(_ a: Vec2, _ b: Vec2, inflate: Double = 0, obstacles: [Obstacle]) -> Bool {
            !obstacles.contains { $0.blocks(a, b, inflate: inflate) }
        }

        /// True when a circle overlaps clutter or hangs off the table.
        public func isBlocked(_ p: Vec2, radius r: Double, obstacles: [Obstacle]) -> Bool {
            if p.x < r || p.y < r || p.x > width - r || p.y > height - r { return true }
            return obstacles.contains { $0.contact(center: p, radius: r) != nil }
        }

        // MARK: Safe zone

        /// Radius of the safe circle `seconds` into a round (its smallest size grows with the table too).
        public func zoneRadius(atRoundTime seconds: Double) -> Double {
            let full = (width * width + height * height).squareRoot() / 2 + 8
            let smallest = Tuning.zoneMinRadius * spread
            let t = (seconds - Tuning.zoneStart) / (Tuning.zoneEnd - Tuning.zoneStart)
            if t <= 0 { return full }
            if t >= 1 { return smallest }
            return full + (smallest - full) * t
        }
    }
}
