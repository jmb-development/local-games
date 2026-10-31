import XCTest
import GameCore
@testable import Minefield

struct MinefieldTestFailure: Error, CustomStringConvertible {
    var description: String
}

extension GameSimulator where G == Minefield {
    var view: Minefield.PublicView { publicView() }
    var planter: PlayerID { publicView().planter! }
    var current: PlayerID? { publicView().currentSweeper }

    /// The standard test field for a 6x6 board: 7 mines in the top-left corner, treasure bottom-right.
    static let cornerMines = [0, 1, 2, 6, 7, 8, 12]
    static let cornerTreasure = 35

    /// The Planter buries `mines` and the treasure and locks in.
    mutating func plant(_ mines: [Int] = cornerMines, treasure: Int = cornerTreasure) throws {
        try send(.submitPlan(mines: mines, treasure: treasure), as: planter)
    }

    /// A hidden tile that is neither a mine nor the treasure.
    func safeHiddenTile(avoiding: Set<Int> = []) -> Int? {
        (0..<state.board.count).first {
            Minefield.isHidden($0, state) && !state.mines.contains($0) && $0 != state.treasure && !avoiding.contains($0)
        }
    }

    /// A hidden mine.
    func hiddenMine() -> Int? {
        state.mines.sorted().first { Minefield.isHidden($0, state) }
    }

    /// Plays the current round to its end: the current sweeper digs the treasure straight away.
    mutating func finishRoundByTreasure() throws {
        if view.phase == .planting { try send(.fillRandomly, as: planter); try send(.lockIn, as: planter) }
        guard let p = current, let t = state.treasure else { throw MinefieldTestFailure(description: "no sweeper") }
        try send(.dig(t), as: p)
    }

    /// Everyone still here presses Next round.
    mutating func everyoneReady() throws {
        for p in ids where !state.departed.contains(p) && !state.ready.contains(p) && view.phase == .roundOver {
            try send(.ready, as: p)
        }
    }

    /// JSON of the state (sorted keys), to prove a rejected action changed nothing.
    func snapshot() throws -> Data { try GameCoding.encode(state) }

    /// Sends an action that must be rejected, and checks the state is untouched.
    mutating func assertRejected(_ action: Minefield.Action, as player: PlayerID,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let before = try snapshot()
        XCTAssertThrowsError(try send(action, as: player), "\(action) by \(player)", file: file, line: line)
        XCTAssertEqual(try snapshot(), before, "state changed after rejected \(action)", file: file, line: line)
    }

    /// Mines touching `tile`.
    func mineCount(around tile: Int) -> Int {
        state.board.neighbours(of: tile).filter { state.mines.contains($0) }.count
    }
}
