import Foundation
import GameCore

extension Minefield {
    /// The field: its size and how many mines the Planter buries. Bigger tables get a bigger field.
    public struct Board: Codable, Sendable, Hashable {
        public var columns: Int
        public var rows: Int
        public var mines: Int
        /// Lives each sweeper starts a round with.
        public var lives: Int

        public init(columns: Int, rows: Int, mines: Int, lives: Int) {
            self.columns = columns
            self.rows = rows
            self.mines = mines
            self.lives = lives
        }

        public var count: Int { columns * rows }

        /// 2 players: 6x6, 7 mines, a lone sweeper with 3 lives. 3-4 players: 7x7, 10 mines. 5-6: 8x8, 13 mines.
        public static func forPlayers(_ n: Int) -> Board {
            switch n {
            case ...2: return Board(columns: 6, rows: 6, mines: 7, lives: 3)
            case 3...4: return Board(columns: 7, rows: 7, mines: 10, lives: 2)
            default: return Board(columns: 8, rows: 8, mines: 13, lives: 2)
            }
        }

        public func contains(_ tile: Int) -> Bool { tile >= 0 && tile < count }
        public func row(of tile: Int) -> Int { tile / columns }
        public func column(of tile: Int) -> Int { tile % columns }

        /// The up-to-8 tiles touching `tile` (diagonals included), in row-major order.
        public func neighbours(of tile: Int) -> [Int] {
            guard contains(tile) else { return [] }
            let r = row(of: tile), c = column(of: tile)
            var result: [Int] = []
            result.reserveCapacity(8)
            for dr in -1...1 {
                for dc in -1...1 where dr != 0 || dc != 0 {
                    let rr = r + dr, cc = c + dc
                    if rr >= 0, rr < rows, cc >= 0, cc < columns { result.append(rr * columns + cc) }
                }
            }
            return result
        }

        /// Chebyshev (king-move) distance between two tiles.
        public func distance(_ a: Int, _ b: Int) -> Int {
            max(abs(row(of: a) - row(of: b)), abs(column(of: a) - column(of: b)))
        }
    }

    /// One tile as the table sees it. Encoded as a single small integer so a whole field stays a few hundred
    /// bytes on the wire: -1 hidden, 0...8 a safe count (+16 when it sparkles), 100/101 a mine dug up / shown at
    /// the end of the round, 200/201 the treasure found / shown at the end of the round.
    public enum Tile: Codable, Sendable, Hashable {
        case hidden
        /// A dug, safe tile: how many mines touch it, and whether the treasure touches it.
        case safe(count: Int, sparkle: Bool)
        /// A mine: dug up by a sweeper, or (`exposed`) shown when the round ends.
        case mine(exposed: Bool)
        /// The treasure: found, or (`exposed`) shown when the round ends without a finder.
        case treasure(exposed: Bool)

        public var code: Int {
            switch self {
            case .hidden: return -1
            case let .safe(count, sparkle): return min(8, max(0, count)) + (sparkle ? 16 : 0)
            case let .mine(exposed): return exposed ? 101 : 100
            case let .treasure(exposed): return exposed ? 201 : 200
            }
        }

        public init(code: Int) {
            switch code {
            case 0...8: self = .safe(count: code, sparkle: false)
            case 16...24: self = .safe(count: code - 16, sparkle: true)
            case 100: self = .mine(exposed: false)
            case 101: self = .mine(exposed: true)
            case 200: self = .treasure(exposed: false)
            case 201: self = .treasure(exposed: true)
            default: self = .hidden
            }
        }

        public init(from decoder: Decoder) throws {
            self.init(code: try decoder.singleValueContainer().decode(Int.self))
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(code)
        }

        /// Still hidden: may be dug.
        public var isHidden: Bool { self == .hidden }

        /// The mine count of a dug safe tile.
        public var count: Int? {
            if case let .safe(count, _) = self { return count }
            return nil
        }

        public var sparkles: Bool {
            if case let .safe(_, sparkle) = self { return sparkle }
            return false
        }

        public var isMine: Bool {
            if case .mine = self { return true }
            return false
        }

        public var isTreasure: Bool {
            if case .treasure = self { return true }
            return false
        }
    }
}
