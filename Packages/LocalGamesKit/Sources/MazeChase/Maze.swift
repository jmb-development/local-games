import Foundation
import GameCore

extension MazeChase {
    /// The four ways something can move through the maze. Raw values are the classic arcade tie-break order
    /// (up, left, down, right) and the compact wire encoding.
    public enum Direction: Int, Codable, Sendable, Hashable, CaseIterable {
        case up = 0, left = 1, down = 2, right = 3

        /// Column step (+1 = right).
        public var dx: Int {
            switch self {
            case .left: return -1
            case .right: return 1
            case .up, .down: return 0
            }
        }

        /// Row step (+1 = down, like SwiftUI).
        public var dy: Int {
            switch self {
            case .up: return -1
            case .down: return 1
            case .left, .right: return 0
            }
        }

        public var opposite: Direction {
            switch self {
            case .up: return .down
            case .down: return .up
            case .left: return .right
            case .right: return .left
            }
        }

        /// Screen angle in radians (RealtimeKit convention: 0 = right, positive = clockwise on a y-down screen).
        public var angle: Double {
            switch self {
            case .right: return 0
            case .down: return Double.pi / 2
            case .left: return Double.pi
            case .up: return -Double.pi / 2
            }
        }

        public var isHorizontal: Bool { dy == 0 }
    }

    /// A grid square: column (x) and row (y), both 0-based from the top-left.
    public struct Cell: Hashable, Codable, Sendable, CustomStringConvertible {
        public var col: Int
        public var row: Int

        public init(_ col: Int, _ row: Int) {
            self.col = col
            self.row = row
        }

        public var description: String { "(\(col), \(row))" }
    }

    /// What a grid square is made of. Pellets live on `.path` squares.
    public enum TileKind: Sendable, Hashable {
        /// A drawn wall.
        case wall
        /// Outside the maze: impassable and not drawn.
        case void
        /// A corridor anyone can use (pellets, the start square and the tunnel are corridors too).
        case path
        /// The ghost-house door: only ghosts going in or out may cross it.
        case door
        /// Inside the ghost house.
        case pen
    }

    public enum MazeError: Error, Equatable, CustomStringConvertible {
        case empty
        case raggedRows(row: Int)
        case unknownCharacter(Character, row: Int, col: Int)
        case missingPlayerStart
        case badGhostHouse(String)

        public var description: String {
            switch self {
            case .empty: return "The maze has no rows"
            case let .raggedRows(row): return "Row \(row) has a different width"
            case let .unknownCharacter(ch, row, col): return "Unknown maze character '\(ch)' at row \(row), column \(col)"
            case .missingPlayerStart: return "The maze needs exactly one 'P'"
            case let .badGhostHouse(why): return "Bad ghost house: \(why)"
            }
        }
    }

    /// A parsed maze: tiles, pellet positions, the player start, the ghost house and the wrap-around tunnel.
    ///
    /// ASCII legend:
    /// `#` wall · ` ` (space) outside the maze · `.` pellet · `o` power pellet · `_` empty corridor ·
    /// `P` player start · `-` ghost-house door · `=` inside the ghost house.
    /// A row whose first and last squares are both corridors is a tunnel: walking off one side wraps to the other.
    public struct Maze: Sendable {
        public let width: Int
        public let height: Int
        /// Row-major tiles (`row * width + col`).
        public let tiles: [TileKind]
        /// Small pellets, row-major. A pellet's index here is its bit in `PublicView.pellets`.
        public let pellets: [Cell]
        /// Power pellets, row-major. A power pellet's index here is what `PublicView.powers` lists.
        public let powerPellets: [Cell]
        public let playerStart: Cell
        public let door: Cell
        /// The corridor square just outside the door: ghosts leave from here and eaten ghosts return here.
        public let ghostExit: Cell
        /// The ghost-house square right below the door.
        public let penCenter: Cell
        public let penCells: [Cell]
        /// Rows that wrap around horizontally.
        public let tunnelRows: [Int]
        /// The narrow tunnel corridors at the edges (ghosts slow down here).
        public let tunnelCells: Set<Cell>
        private let pelletIndexByTile: [Int]
        private let powerIndexByTile: [Int]
        /// Steps from each tile to `ghostExit` through corridors (`Int.max` if unreachable). Eaten ghosts follow it home.
        private let homeDistanceByTile: [Int]

        /// Parses an ASCII maze (see the legend above).
        public init(rows: [String]) throws {
            guard let first = rows.first, !first.isEmpty else { throw MazeError.empty }
            let width = first.count
            let height = rows.count
            var tiles: [TileKind] = []
            tiles.reserveCapacity(width * height)
            var pellets: [Cell] = [], powers: [Cell] = [], pens: [Cell] = [], doors: [Cell] = []
            var starts: [Cell] = []
            for (r, line) in rows.enumerated() {
                guard line.count == width else { throw MazeError.raggedRows(row: r) }
                for (c, ch) in line.enumerated() {
                    let cell = Cell(c, r)
                    switch ch {
                    case "#": tiles.append(.wall)
                    case " ": tiles.append(.void)
                    case ".": tiles.append(.path); pellets.append(cell)
                    case "o": tiles.append(.path); powers.append(cell)
                    case "_": tiles.append(.path)
                    case "P": tiles.append(.path); starts.append(cell)
                    case "-": tiles.append(.door); doors.append(cell)
                    case "=": tiles.append(.pen); pens.append(cell)
                    default: throw MazeError.unknownCharacter(ch, row: r, col: c)
                    }
                }
            }
            guard starts.count == 1, let start = starts.first else { throw MazeError.missingPlayerStart }
            guard doors.count == 1, let door = doors.first else { throw MazeError.badGhostHouse("needs exactly one door '-'") }
            let exit = Cell(door.col, door.row - 1)
            let center = Cell(door.col, door.row + 1)
            func kind(_ c: Cell) -> TileKind {
                guard c.row >= 0, c.row < height, c.col >= 0, c.col < width else { return .void }
                return tiles[c.row * width + c.col]
            }
            guard kind(exit) == .path else { throw MazeError.badGhostHouse("the square above the door must be a corridor") }
            guard kind(center) == .pen, kind(Cell(center.col - 1, center.row)) == .pen,
                  kind(Cell(center.col + 1, center.row)) == .pen else {
                throw MazeError.badGhostHouse("needs three '=' squares in a row right below the door")
            }

            self.width = width
            self.height = height
            self.tiles = tiles
            self.pellets = pellets
            self.powerPellets = powers
            self.playerStart = start
            self.door = door
            self.ghostExit = exit
            self.penCenter = center
            self.penCells = pens

            var tunnelRows: [Int] = []
            var tunnelCells = Set<Cell>()
            for r in 0..<height where kind(Cell(0, r)) == .path && kind(Cell(width - 1, r)) == .path {
                tunnelRows.append(r)
                // The narrow part at each edge: corridor squares with no corridor above or below.
                func narrow(_ c: Int) -> Bool {
                    kind(Cell(c, r)) == .path && kind(Cell(c, r - 1)) != .path && kind(Cell(c, r + 1)) != .path
                }
                var c = 0
                while c < width, narrow(c) { tunnelCells.insert(Cell(c, r)); c += 1 }
                c = width - 1
                while c >= 0, narrow(c) { tunnelCells.insert(Cell(c, r)); c -= 1 }
            }
            self.tunnelRows = tunnelRows
            self.tunnelCells = tunnelCells

            var pelletIndex = Array(repeating: -1, count: width * height)
            for (i, p) in pellets.enumerated() { pelletIndex[p.row * width + p.col] = i }
            var powerIndex = Array(repeating: -1, count: width * height)
            for (i, p) in powers.enumerated() { powerIndex[p.row * width + p.col] = i }
            self.pelletIndexByTile = pelletIndex
            self.powerIndexByTile = powerIndex

            // Breadth-first distances to the ghost exit, walking corridors (and the tunnel).
            func step(_ cell: Cell, _ dir: Direction) -> Cell? {
                var c = cell.col + dir.dx
                let r = cell.row + dir.dy
                guard r >= 0, r < height else { return nil }
                if c < 0 || c >= width {
                    guard tunnelRows.contains(r) else { return nil }
                    c = (c + width) % width
                }
                return Cell(c, r)
            }
            var distance = Array(repeating: Int.max, count: width * height)
            distance[exit.row * width + exit.col] = 0
            var queue = [exit]
            var head = 0
            while head < queue.count {
                let cell = queue[head]
                head += 1
                let d = distance[cell.row * width + cell.col]
                for dir in Direction.allCases {
                    guard let next = step(cell, dir), kind(next) == .path else { continue }
                    let i = next.row * width + next.col
                    if distance[i] == Int.max {
                        distance[i] = d + 1
                        queue.append(next)
                    }
                }
            }
            self.homeDistanceByTile = distance
        }

        // MARK: Queries

        public func contains(_ cell: Cell) -> Bool {
            cell.row >= 0 && cell.row < height && cell.col >= 0 && cell.col < width
        }

        /// The tile at `cell`; squares outside the grid count as `.void`.
        public func kind(at cell: Cell) -> TileKind {
            contains(cell) ? tiles[cell.row * width + cell.col] : .void
        }

        /// True for corridors (where the player and roaming ghosts may go).
        public func isCorridor(_ cell: Cell?) -> Bool {
            guard let cell else { return false }
            return kind(at: cell) == .path
        }

        /// The square one step from `cell` in `dir`, wrapping through tunnel rows; `nil` off the edge of the grid.
        public func neighbor(of cell: Cell, _ dir: Direction) -> Cell? {
            var c = cell.col + dir.dx
            let r = cell.row + dir.dy
            guard r >= 0, r < height else { return nil }
            if c < 0 || c >= width {
                guard tunnelRows.contains(r) else { return nil }
                c = (c + width) % width
            }
            return Cell(c, r)
        }

        /// The square containing a continuous position (in cell units, integer = square centre), wrapped horizontally.
        public func cell(x: Double, y: Double) -> Cell {
            let c = Int(x.rounded())
            let r = Int(y.rounded())
            let col = ((c % width) + width) % width
            return Cell(col, min(max(r, 0), height - 1))
        }

        public func pelletIndex(at cell: Cell) -> Int? {
            guard contains(cell) else { return nil }
            let i = pelletIndexByTile[cell.row * width + cell.col]
            return i >= 0 ? i : nil
        }

        public func powerIndex(at cell: Cell) -> Int? {
            guard contains(cell) else { return nil }
            let i = powerIndexByTile[cell.row * width + cell.col]
            return i >= 0 ? i : nil
        }

        /// Corridor steps from `cell` to the ghost exit (`Int.max` when unreachable or not a corridor).
        public func homeDistance(from cell: Cell) -> Int {
            contains(cell) ? homeDistanceByTile[cell.row * width + cell.col] : Int.max
        }

        /// Wraps a horizontal position into `[-0.5, width - 0.5)` so tunnel travel stays continuous.
        public func wrapX(_ x: Double) -> Double {
            let w = Double(width)
            var v = x
            if v < -0.5 { v += w }
            if v >= w - 0.5 { v -= w }
            return v
        }

        /// Horizontal offset from `a` to `b` the short way round (through the tunnel when that is shorter).
        public func wrappedDX(from a: Double, to b: Double) -> Double {
            let w = Double(width)
            var dx = b - a
            if dx > w / 2 { dx -= w }
            if dx < -w / 2 { dx += w }
            return dx
        }

        // MARK: The game's maze

        /// The maze every game uses: 19 × 21, four power pellets, a ghost house in the middle and a tunnel on row 9.
        public static let classicRows: [String] = [
            "###################",
            "#........#........#",
            "#o##.###.#.###.##o#",
            "#.................#",
            "#.##.#.#####.#.##.#",
            "#....#...#...#....#",
            "####.###_#_###.####",
            "   #.#_______#.#   ",
            "####.#_##-##_#.####",
            "____.__#===#__.____",
            "####.#_#####_#.####",
            "   #.#_______#.#   ",
            "####.#_#####_#.####",
            "#........#........#",
            "#.##.###.#.###.##.#",
            "#o.#.....P.....#.o#",
            "##.#.#.#####.#.#.##",
            "#....#...#...#....#",
            "#.######.#.######.#",
            "#.................#",
            "###################",
        ]

        // The rows above are checked by the tests, so a parse failure here is a programming error.
        // swiftlint:disable:next force_try
        public static let classic: Maze = try! Maze(rows: classicRows)
    }

    /// Compact hex encoding of the remaining pellets: pellet `i` is bit `3 - i % 4` of hex digit `i / 4`.
    public enum PelletBits {
        private static let digits = Array("0123456789abcdef")

        public static func hex(_ bits: [Bool]) -> String {
            var out = ""
            out.reserveCapacity((bits.count + 3) / 4)
            var i = 0
            while i < bits.count {
                var v = 0
                for k in 0..<4 where i + k < bits.count && bits[i + k] { v |= 8 >> k }
                out.append(digits[v])
                i += 4
            }
            return out
        }

        /// Decodes `count` flags; missing or malformed digits read as "eaten".
        public static func bits(fromHex hex: String, count: Int) -> [Bool] {
            var out = Array(repeating: false, count: max(0, count))
            for (d, ch) in hex.enumerated() {
                guard let v = ch.hexDigitValue else { continue }
                for k in 0..<4 {
                    let i = d * 4 + k
                    guard i < out.count else { break }
                    out[i] = v & (8 >> k) != 0
                }
            }
            return out
        }

        /// How many pellets the hex string says are left.
        public static func count(inHex hex: String) -> Int {
            hex.reduce(0) { $0 + ($1.hexDigitValue?.nonzeroBitCount ?? 0) }
        }
    }
}
