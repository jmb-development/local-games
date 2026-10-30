import XCTest
import GameCore
@testable import MemoryMatch

struct NoMoveAvailable: Error {}

extension GameSimulator where G == MemoryMatch {
    var view: MemoryMatch.PublicView { publicView() }
    var current: PlayerID? { publicView().currentPlayer }

    /// Two face-down cards with the same picture.
    func faceDownPair() -> (Int, Int)? {
        let tiles = state.tiles
        let down = tiles.indices.filter { tiles[$0].matchedBy == nil && !state.faceUp.contains($0) }
        for i in down {
            if let j = down.first(where: { $0 != i && tiles[$0].symbol == tiles[i].symbol }) { return (i, j) }
        }
        return nil
    }

    /// Two face-down cards with different pictures.
    func faceDownMismatch() -> (Int, Int)? {
        let tiles = state.tiles
        let down = tiles.indices.filter { tiles[$0].matchedBy == nil && !state.faceUp.contains($0) }
        for i in down {
            if let j = down.first(where: { tiles[$0].symbol != tiles[i].symbol }) { return (i, j) }
        }
        return nil
    }

    /// Index of a matched tile, if any.
    func matchedIndex() -> Int? { state.tiles.indices.first { state.tiles[$0].matchedBy != nil } }

    /// The current player finds one pair.
    mutating func matchOne() throws {
        guard let p = current, let pair = faceDownPair() else { throw NoMoveAvailable() }
        try send(.flip(pair.0), as: p)
        try send(.flip(pair.1), as: p)
    }

    /// The current player finds `n` pairs in a row.
    mutating func match(_ n: Int) throws {
        for _ in 0..<n { try matchOne() }
    }

    /// The current player flips two different cards; with `fireTick` the flip-back happens and the turn passes.
    mutating func missOne(fireTick: Bool = true) throws {
        guard let p = current, let pair = faceDownMismatch() else { throw NoMoveAvailable() }
        try send(.flip(pair.0), as: p)
        try send(.flip(pair.1), as: p)
        if fireTick { try fireScheduledTick() }
    }

    /// Plays to the end (mixing misses and matches), checking invariants after every step; fires the celebration tick.
    mutating func playToEnd(missEvery: Int = 3) throws {
        var turn = 0
        while !view.isComplete {
            turn += 1
            if turn % missEvery == 0, faceDownMismatch() != nil {
                try missOne()
            } else {
                try matchOne()
            }
            assertNoLeak(self)
            XCTAssertEqual(view.scores.map(\.pairs).reduce(0, +),
                           state.tiles.filter { $0.matchedBy != nil }.count / 2)
            if turn > 500 { XCTFail("game did not finish"); return }
        }
        XCTAssertNil(result, "results wait for the celebration")
        XCTAssertEqual(scheduledTick, MemoryMatch.celebrationDelay)
        try fireScheduledTick()
    }
}

/// Asserts the public view shows no picture of a face-down card, neither per cell nor anywhere in its JSON
/// (`json: false` skips the encoding, for hot fuzz loops).
func assertNoLeak(_ sim: GameSimulator<MemoryMatch>, json checkJSON: Bool = true,
                  file: StaticString = #filePath, line: UInt = #line) {
    let view = sim.publicView()
    let tiles = sim.state.tiles
    XCTAssertEqual(view.cells.count, tiles.count, file: file, line: line)
    for (i, cell) in view.cells.enumerated() {
        let shouldShow = tiles[i].matchedBy != nil || sim.state.faceUp.contains(i)
        XCTAssertEqual(cell.symbol != nil, shouldShow, "cell \(i) leaks or hides its picture", file: file, line: line)
        if shouldShow { XCTAssertEqual(cell.symbol, tiles[i].symbol, file: file, line: line) }
    }
    let visible = Set(tiles.indices.filter { tiles[$0].matchedBy != nil || sim.state.faceUp.contains($0) }.map { tiles[$0].symbol })
    let hidden = Set(tiles.map(\.symbol)).subtracting(visible)
    guard checkJSON else { return }
    guard let data = try? GameCoding.encode(view), let json = String(data: data, encoding: .utf8) else {
        return XCTFail("public view did not encode", file: file, line: line)
    }
    for symbol in hidden {
        XCTAssertFalse(json.contains(symbol), "hidden \(symbol) appears in the public view JSON", file: file, line: line)
    }
    // Positive control: if pictures were escaped (e.g. "\ud83d…") the check above would pass vacuously.
    for symbol in visible {
        XCTAssertTrue(json.contains(symbol), "visible \(symbol) is missing from the JSON", file: file, line: line)
    }
}
