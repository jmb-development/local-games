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

        /// The same obstacle mirrored through the arena's centre.
        var pointReflected: Obstacle {
            var o = self
            o.center = Vec2(Arena.width - center.x, Arena.height - center.y)
            return o
        }

        /// The same obstacle mirrored left-right.
        var horizontallyFlipped: Obstacle {
            var o = self
            o.center = Vec2(Arena.width - center.x, center.y)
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

    /// The table: a fixed-size rectangle with one of a few clutter layouts per round.
    public enum Arena {
        public static let width: Double = 320
        public static let height: Double = 400
        public static var center: Vec2 { Vec2(width / 2, height / 2) }
        public static var bounds: AABB { AABB(min: .zero, max: Vec2(width, height)) }

        /// Start spots in seat order for a round: opposite corners first, so a duel starts far apart.
        public static let spawns: [Vec2] = [Vec2(48, 56), Vec2(272, 344), Vec2(272, 56), Vec2(48, 344)]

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

        private static let built: [[Obstacle]] = halfLayouts.map { half in
            var all: [Obstacle] = []
            for o in half {
                all.append(o)
                if o.center.distance(to: center) > 0.5 { all.append(o.pointReflected) }
            }
            return all
        }

        private static let builtFlipped: [[Obstacle]] = built.map { $0.map(\.horizontallyFlipped) }

        /// The clutter for a layout number (wrapped) and mirror flag.
        public static func obstacles(layout: Int, mirror: Bool) -> [Obstacle] {
            let i = ((layout % built.count) + built.count) % built.count
            return mirror ? builtFlipped[i] : built[i]
        }

        /// The deepest overlap of a circle with any obstacle or the table edge (normal points back into free space).
        public static func contact(center c: Vec2, radius r: Double, obstacles: [Obstacle]) -> Contact? {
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
        public static func resolve(_ p: inout Vec2, radius r: Double, obstacles: [Obstacle]) {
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
        public static func isBlocked(_ p: Vec2, radius r: Double, obstacles: [Obstacle]) -> Bool {
            if p.x < r || p.y < r || p.x > width - r || p.y > height - r { return true }
            return obstacles.contains { $0.contact(center: p, radius: r) != nil }
        }

        // MARK: Safe zone

        /// Radius of the safe circle `seconds` into a round.
        public static func zoneRadius(atRoundTime seconds: Double) -> Double {
            let full = (width * width + height * height).squareRoot() / 2 + 8
            let t = (seconds - Tuning.zoneStart) / (Tuning.zoneEnd - Tuning.zoneStart)
            if t <= 0 { return full }
            if t >= 1 { return Tuning.zoneMinRadius }
            return full + (Tuning.zoneMinRadius - full) * t
        }
    }
}
