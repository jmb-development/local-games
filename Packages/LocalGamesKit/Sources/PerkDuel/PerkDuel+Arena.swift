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
        case plateStack, glass, cakeStand, teapot, toastRack, jamJar, picnicBasket, flask, jug, giftBox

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
            case .plateStack: return "Stack of plates"
            case .glass: return "Glass"
            case .cakeStand: return "Cake stand"
            case .teapot: return "Teapot"
            case .toastRack: return "Toast rack"
            case .jamJar: return "Jam jar"
            case .picnicBasket: return "Picnic basket"
            case .flask: return "Flask"
            case .jug: return "Jug"
            case .giftBox: return "Present"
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

    /// The three tables a match moves between, one per round (see `Arena.layouts`).
    public enum TableTheme: Int, CaseIterable, Sendable {
        case breakfast, picnic, party

        public var name: String {
            switch self {
            case .breakfast: return "Breakfast table"
            case .picnic: return "Picnic blanket"
            case .party: return "Birthday party"
            }
        }
    }

    /// The table: a wide, landscape rectangle, bigger than the screen (the camera follows your own figure), with
    /// one of a few clutter layouts per round. Its size is fixed for a match and grows with the number of players
    /// the match started with: 840 x 480 for two, 10% bigger each way for three, 20% for four. The clutter and the
    /// start corners spread out with it (pieces keep their size); the figures, peas and their speeds don't change.
    /// Host and phones derive it from the starting count (`State.startedWith`, `PublicView.tableSeats`) and the
    /// layout number, so it never drifts mid-match and nothing new goes on the wire.
    public struct Arena: Hashable, Sendable {
        /// The two-player table.
        public static let baseWidth: Double = 840
        public static let baseHeight: Double = 480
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

        /// Start spots in seat order for a round: opposite corners first, so a duel starts far apart (each pair
        /// mirrors through the centre, and a left-right mirror swaps the pairs, so every layout is fair).
        public var spawns: [Vec2] { Self.baseSpawns.map { $0 * spread } }
        static let baseSpawns: [Vec2] = [Vec2(90, 100), Vec2(750, 380), Vec2(750, 100), Vec2(90, 380)]

        /// Layout number with no clutter at all (tests only; never chosen in play).
        static let bareLayout = -1

        /// Arrangements per table theme.
        public static let arrangements = 2

        /// Each layout lists half of its clutter; the rest is the same pieces mirrored through the centre, so
        /// every layout is fair from opposite corners. Pieces exactly at the centre are not doubled. Layout `n`
        /// is theme `n / arrangements`. Every piece leaves a gap of at least two big figures or none at all, and
        /// keeps clear of the start corners.
        static let halfLayouts: [[Obstacle]] = [
            // Breakfast table A: a cereal box in the middle, mugs, a toast rack, plate stacks.
            [.rect(.cerealBox, 420, 240, 20, 44), .circle(.mug, 250, 140, 18), .rect(.toastRack, 240, 340, 32, 12),
             .circle(.plateStack, 420, 80, 24), .circle(.saltShaker, 330, 250, 9), .circle(.jamJar, 140, 240, 13)],
            // Breakfast table B: the butter dish across the middle, a teapot, a juice carton.
            [.rect(.butterDish, 420, 240, 42, 16), .circle(.teapot, 290, 150, 22), .rect(.cerealBox, 200, 300, 16, 36),
             .rect(.juiceCarton, 570, 90, 15, 15), .circle(.mug, 420, 380, 17), .circle(.pepperMill, 110, 220, 11)],
            // Picnic blanket A: the basket in the middle, a flask, plates, glasses.
            [.rect(.picnicBasket, 420, 240, 46, 28), .circle(.flask, 260, 120, 14), .circle(.plateStack, 270, 340, 24),
             .circle(.glass, 150, 250, 11), .rect(.napkinHolder, 420, 80, 30, 8), .circle(.jug, 560, 250, 18)],
            // Picnic blanket B: a stack of plates in the middle, two baskets, a jug.
            [.circle(.plateStack, 420, 240, 28), .rect(.picnicBasket, 270, 170, 40, 24), .circle(.flask, 420, 100, 14),
             .circle(.glass, 180, 320, 11), .circle(.jug, 570, 110, 18), .rect(.napkinHolder, 130, 200, 8, 28)],
            // Birthday party A: the cake on its stand in the middle, presents, cups, plates.
            [.circle(.cakeStand, 420, 240, 48), .rect(.giftBox, 250, 130, 24, 24), .circle(.glass, 290, 330, 11),
             .rect(.giftBox, 150, 300, 16, 16), .circle(.plateStack, 420, 70, 22), .circle(.glass, 210, 220, 11)],
            // Birthday party B: a present in the middle, two cakes, cups and plates.
            [.rect(.giftBox, 420, 240, 30, 30), .circle(.cakeStand, 250, 250, 40), .circle(.glass, 420, 110, 11),
             .circle(.glass, 330, 370, 11), .circle(.plateStack, 160, 140, 22), .rect(.giftBox, 560, 60, 18, 18)],
        ]

        public static var layoutCount: Int { halfLayouts.count }

        /// The table theme of a layout number (wrapped).
        public static func theme(layout: Int) -> TableTheme {
            let i = ((layout % layoutCount) + layoutCount) % layoutCount
            return TableTheme(rawValue: i / arrangements) ?? .breakfast
        }

        /// The layout number for a theme and arrangement.
        public static func layout(theme: TableTheme, arrangement: Int) -> Int {
            theme.rawValue * arrangements + ((arrangement % arrangements) + arrangements) % arrangements
        }

        /// The layout for round `round` of a match whose first table is theme `firstTheme` (a seeded roll): each
        /// round moves on to the next table, so a match visits all three. `arrangement` picks within the table.
        public static func layout(round: Int, firstTheme: Int, arrangement: Int) -> Int {
            let count = TableTheme.allCases.count
            let theme = TableTheme(rawValue: (((firstTheme + max(round, 1) - 1) % count) + count) % count) ?? .breakfast
            return layout(theme: theme, arrangement: arrangement)
        }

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
            if layout == Self.bareLayout { return [] }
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
