import Foundation
import GameCore

/// What the dug tiles prove about the hidden ones, from the public view alone (exactly what a sweeper sees).
///
/// - A safe tile's number counts the mines among its 8 neighbours; dug-up mines count toward it.
/// - A sparkling tile has the treasure among its hidden neighbours; a plain one does not.
/// - The treasure never shares a tile with a mine.
///
/// Deduction: single-number rules (all mines accounted for, or every hidden neighbour must be a mine), the subset
/// rule between two numbers, the global mine count, and "the only treasure candidate is safe". What is left gets
/// an estimated mine chance (the average density of the numbers it touches, or the density of the unexplored rest).
public struct MinefieldSolver: Sendable {
    public let columns: Int
    public let rows: Int
    /// Hidden tiles that are certainly safe.
    public private(set) var safe: Set<Int> = []
    /// Hidden tiles that are certainly mines.
    public private(set) var mines: Set<Int> = []
    /// Estimated chance that each hidden tile is a mine (0 for `safe`, 1 for `mines`).
    public private(set) var mineChance: [Int: Double] = [:]
    /// Hidden tiles that may hold the treasure.
    public private(set) var treasureCandidates: Set<Int> = []
    /// Estimated chance that each hidden tile holds the treasure (sums to 1 over the candidates).
    public private(set) var treasureChance: [Int: Double] = [:]
    /// Mines still buried somewhere under hidden tiles.
    public let minesLeft: Int

    private let board: Minefield.Board

    public init(_ view: Minefield.PublicView) {
        columns = view.columns
        rows = view.rows
        board = Minefield.Board(columns: view.columns, rows: view.rows, mines: view.mineCount, lives: 0)
        let tiles = view.tiles
        let hidden = Set(tiles.indices.filter { tiles[$0].isHidden })
        let dugMines = tiles.indices.filter { tiles[$0].isMine }.count
        minesLeft = max(0, view.mineCount - dugMines)
        solve(tiles: tiles, hidden: hidden)
    }

    private struct Constraint: Hashable {
        var cells: Set<Int>
        var need: Int
    }

    private mutating func solve(tiles: [Minefield.Tile], hidden: Set<Int>) {
        guard tiles.count == board.count else { return }
        // Numbers: hidden neighbours and how many of them are mines.
        var constraints: [Constraint] = []
        var candidates = hidden
        for i in tiles.indices {
            guard case let .safe(count, sparkle) = tiles[i] else { continue }
            let around = board.neighbours(of: i)
            let cells = Set(around.filter { hidden.contains($0) })
            let dug = around.filter { tiles[$0].isMine }.count
            if !cells.isEmpty { constraints.append(Constraint(cells: cells, need: max(0, count - dug))) }
            if sparkle {
                candidates.formIntersection(cells)
            } else {
                candidates.subtract(cells)
            }
        }
        if candidates.isEmpty { candidates = hidden }

        // Deduce until nothing changes.
        var changed = true
        var rounds = 0
        while changed && rounds < 64 {
            changed = false
            rounds += 1
            var reduced: [Constraint] = []
            for c in constraints {
                let cells = c.cells.subtracting(safe).subtracting(mines)
                let need = c.need - c.cells.intersection(mines).count
                guard !cells.isEmpty else { continue }
                if need <= 0 {
                    changed = changed || !cells.isSubset(of: safe)
                    safe.formUnion(cells)
                } else if need >= cells.count {
                    changed = changed || !cells.isSubset(of: mines)
                    mines.formUnion(cells)
                } else {
                    reduced.append(Constraint(cells: cells, need: need))
                }
            }
            // Subset rule: if A's cells sit inside B's, B minus A holds the difference.
            if !changed {
                let unique = Array(Set(reduced))
                outer: for a in unique {
                    for b in unique where a != b && a.cells.count < b.cells.count && a.cells.isSubset(of: b.cells) {
                        let rest = b.cells.subtracting(a.cells)
                        let need = b.need - a.need
                        if need <= 0 {
                            safe.formUnion(rest)
                            changed = true
                        } else if need >= rest.count {
                            mines.formUnion(rest)
                            changed = true
                        }
                        if changed { break outer }
                    }
                }
            }
            // Treasure: never a mine; a lone candidate is a safe tile.
            candidates.subtract(mines)
            if candidates.count == 1, let only = candidates.first, !safe.contains(only) {
                safe.insert(only)
                changed = true
            }
            // Global count.
            let unknown = hidden.subtracting(safe).subtracting(mines)
            let left = minesLeft - mines.count
            if !unknown.isEmpty {
                if left <= 0 {
                    safe.formUnion(unknown)
                    changed = true
                } else if left >= unknown.count {
                    mines.formUnion(unknown)
                    changed = true
                }
            }
            constraints = reduced
        }
        if candidates.isEmpty { candidates = hidden.subtracting(mines) }
        treasureCandidates = candidates

        // Chances for what is still unknown.
        let unknown = hidden.subtracting(safe).subtracting(mines)
        var sums: [Int: (total: Double, n: Int)] = [:]
        for c in constraints {
            let cells = c.cells.intersection(unknown)
            let need = c.need - c.cells.intersection(mines).count
            guard !cells.isEmpty else { continue }
            let ratio = min(1, max(0, Double(need) / Double(cells.count)))
            for t in cells { sums[t, default: (0, 0)].total += ratio; sums[t, default: (0, 0)].n += 1 }
        }
        let frontier = Set(sums.keys)
        let frontierExpected = frontier.reduce(0.0) { $0 + sums[$1]!.total / Double(sums[$1]!.n) }
        let rest = unknown.subtracting(frontier)
        let leftOver = max(0, Double(minesLeft - mines.count) - frontierExpected)
        let restDensity = rest.isEmpty ? 0 : min(1, leftOver / Double(rest.count))
        for t in hidden {
            if safe.contains(t) { mineChance[t] = 0 }
            else if mines.contains(t) { mineChance[t] = 1 }
            else if let s = sums[t] { mineChance[t] = s.total / Double(s.n) }
            else { mineChance[t] = restDensity }
        }
        let weights = candidates.map { ($0, 1 - (mineChance[$0] ?? 0)) }
        let total = weights.reduce(0) { $0 + $1.1 }
        for (t, w) in weights { treasureChance[t] = total > 0 ? w / total : 1 / Double(max(1, candidates.count)) }
    }

    /// How evenly digging `tile` would split the treasure candidates (1 = right down the middle, 0 = tells
    /// nothing): a dug tile sparkles exactly when the treasure is one of its neighbours.
    public func split(by tile: Int) -> Double {
        let n = treasureCandidates.subtracting([tile]).count
        guard n > 1 else { return 0 }
        let k = board.neighbours(of: tile).filter { treasureCandidates.contains($0) }.count
        return 2 * Double(min(k, n - k)) / Double(n)
    }
}
