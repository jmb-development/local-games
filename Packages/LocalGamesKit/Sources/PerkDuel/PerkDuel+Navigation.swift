import Foundation
import RealtimeKit

// MARK: - Coarse navigation over the table

extension PerkDuel {
    /// A coarse grid over the table marking where a figure of `radius` can stand, with a breadth-first distance
    /// field for finding a way round clutter. Bots use it when a rival is out of sight behind a basket or a cake;
    /// tests use it to prove every table's open space is connected. Plain Swift, deterministic.
    public struct NavGrid: Sendable, Equatable {
        public let cell: Double
        public let columns: Int
        public let rows: Int
        /// Row-major: true where a figure's centre can stand.
        public let open: [Bool]

        public init(arena: Arena, obstacles: [Obstacle], radius: Double, cell: Double = 20) {
            self.cell = cell
            columns = max(1, Int((arena.width / cell).rounded(.down)))
            rows = max(1, Int((arena.height / cell).rounded(.down)))
            var open = [Bool](repeating: false, count: columns * rows)
            let cw = arena.width / Double(columns), ch = arena.height / Double(rows)
            for r in 0..<rows {
                for c in 0..<columns {
                    let p = Vec2((Double(c) + 0.5) * cw, (Double(r) + 0.5) * ch)
                    open[r * columns + c] = !arena.isBlocked(p, radius: radius, obstacles: obstacles)
                }
            }
            self.open = open
            cellSize = Vec2(cw, ch)
        }

        /// The real size of a cell (the table divides into whole cells).
        public let cellSize: Vec2

        public func index(of p: Vec2) -> Int {
            let c = min(max(Int(p.x / cellSize.x), 0), columns - 1)
            let r = min(max(Int(p.y / cellSize.y), 0), rows - 1)
            return r * columns + c
        }

        public func center(of index: Int) -> Vec2 {
            Vec2((Double(index % columns) + 0.5) * cellSize.x, (Double(index / columns) + 0.5) * cellSize.y)
        }

        /// The open cell nearest `p` (its own cell when open).
        public func nearestOpen(to p: Vec2) -> Int? {
            let i = index(of: p)
            if open[i] { return i }
            var best: (Int, Double)?
            for k in open.indices where open[k] {
                let d = center(of: k).distanceSquared(to: p)
                if best == nil || d < best!.1 { best = (k, d) }
            }
            return best?.0
        }

        /// Steps (8-way) from every cell to the open cell nearest `goal`; -1 where it can't be reached.
        public func distances(to goal: Vec2) -> [Int] {
            var dist = [Int](repeating: -1, count: open.count)
            guard let start = nearestOpen(to: goal) else { return dist }
            dist[start] = 0
            var queue = [start]
            var head = 0
            while head < queue.count {
                let i = queue[head]
                head += 1
                let c = i % columns, r = i / columns
                for dr in -1...1 {
                    for dc in -1...1 where dr != 0 || dc != 0 {
                        let nc = c + dc, nr = r + dr
                        guard nc >= 0, nc < columns, nr >= 0, nr < rows else { continue }
                        let j = nr * columns + nc
                        guard open[j], dist[j] < 0 else { continue }
                        // No cutting corners past a blocked cell.
                        if dr != 0 && dc != 0 && (!open[r * columns + nc] || !open[nr * columns + c]) { continue }
                        dist[j] = dist[i] + 1
                        queue.append(j)
                    }
                }
            }
            return dist
        }

        /// A unit direction from `from` toward the next cell on a shortest way to `goal` (nil when there is no
        /// way, or `from` is already in the goal's cell).
        public func step(from: Vec2, toward goal: Vec2) -> Vec2? {
            let dist = distances(to: goal)
            guard let here = nearestOpen(to: from), dist[here] > 0 else { return nil }
            let c = here % columns, r = here / columns
            var best: (Int, Double)?
            for dr in -1...1 {
                for dc in -1...1 where dr != 0 || dc != 0 {
                    let nc = c + dc, nr = r + dr
                    guard nc >= 0, nc < columns, nr >= 0, nr < rows else { continue }
                    let j = nr * columns + nc
                    guard dist[j] >= 0, dist[j] < dist[here] else { continue }
                    if dr != 0 && dc != 0 && (!open[r * columns + nc] || !open[nr * columns + c]) { continue }
                    let d = center(of: j).distanceSquared(to: goal)
                    if best == nil || dist[j] < dist[best!.0] || dist[j] == dist[best!.0] && d < best!.1 { best = (j, d) }
                }
            }
            guard let next = best?.0 else { return nil }
            let d = center(of: next) - from
            return d.lengthSquared > 1e-9 ? d.normalized : nil
        }

        /// Open cells that can reach `goal`.
        public func reachableCount(from goal: Vec2) -> Int { distances(to: goal).filter { $0 >= 0 }.count }

        public var openCount: Int { open.filter { $0 }.count }
    }
}
