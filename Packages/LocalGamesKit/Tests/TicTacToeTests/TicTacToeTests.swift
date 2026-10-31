import XCTest
import GameCore
@testable import TicTacToe

final class TicTacToeTests: XCTestCase {
    func testXWinsTopRow() throws {
        var sim = GameSimulator<TicTacToe>(playerCount: 2, seed: 7)
        let x = sim.publicView().seats[0], o = sim.publicView().seats[1]
        try sim.send(.place(0), as: x)
        try sim.send(.place(3), as: o)
        try sim.send(.place(1), as: x)
        try sim.send(.place(4), as: o)
        XCTAssertNil(sim.result)
        try sim.send(.place(2), as: x)
        XCTAssertEqual(sim.result?.winners, [x])
        XCTAssertEqual(sim.publicView().winningLine, [0, 1, 2])
        XCTAssertThrowsError(try sim.send(.place(5), as: o))
    }

    func testRejectsOutOfTurnAndTakenCells() throws {
        var sim = GameSimulator<TicTacToe>(playerCount: 2)
        let x = sim.publicView().seats[0], o = sim.publicView().seats[1]
        XCTAssertThrowsError(try sim.send(.place(0), as: o))
        try sim.send(.place(0), as: x)
        XCTAssertThrowsError(try sim.send(.place(0), as: o))
        XCTAssertThrowsError(try sim.send(.place(9), as: o))
        XCTAssertEqual(sim.publicView().currentPlayer, o)
    }

    func testMarksPlacedChangesWithEveryMove() throws {
        var sim = GameSimulator<TicTacToe>(playerCount: 2, seed: 3)
        let x = sim.publicView().seats[0], o = sim.publicView().seats[1]
        XCTAssertEqual(TicTacToe.marksPlaced(sim.publicView()), 0)
        try sim.send(.place(4), as: x)
        XCTAssertEqual(TicTacToe.marksPlaced(sim.publicView()), 1)
        try sim.send(.place(0), as: o)
        XCTAssertEqual(TicTacToe.marksPlaced(sim.publicView()), 2)
    }

    func testDraw() throws {
        var sim = GameSimulator<TicTacToe>(playerCount: 2, seed: 3)
        let x = sim.publicView().seats[0], o = sim.publicView().seats[1]
        // X O X / X O O / O X X  -> no winner
        let moves: [(Int, PlayerID)] = [(0, x), (1, o), (2, x), (4, o), (3, x), (5, o), (7, x), (6, o), (8, x)]
        for (cell, p) in moves { try sim.send(.place(cell), as: p) }
        XCTAssertTrue(sim.publicView().isDraw)
        XCTAssertEqual(sim.result?.standings.map(\.rank), [1, 1])
    }

    func testForfeitOnLeave() throws {
        var sim = GameSimulator<TicTacToe>(playerCount: 2)
        let x = sim.publicView().seats[0], o = sim.publicView().seats[1]
        try sim.playerLeft(x)
        XCTAssertEqual(sim.result?.winners, [o])
    }

    func testPrivateViewAndCodable() throws {
        let sim = GameSimulator<TicTacToe>(playerCount: 2)
        let x = sim.publicView().seats[0]
        XCTAssertEqual(sim.privateView(for: x).mark, .x)
        XCTAssertEqual(sim.privateView(for: PlayerID("nobody")).mark, nil)
        _ = try sim.codableRoundTrip()
    }

    func testStatusText() throws {
        var sim = GameSimulator<TicTacToe>(playerCount: 2, seed: 7)
        let x = sim.publicView().seats[0], o = sim.publicView().seats[1]
        let name: (PlayerID) -> String = { $0 == x ? "Dad" : "Robo" }
        XCTAssertEqual(TicTacToe.statusText(sim.publicView(), me: x, name: name), "Your turn — tap a square")
        XCTAssertEqual(TicTacToe.statusText(sim.publicView(), me: o, name: name), "Dad's turn")
        try sim.send(.place(0), as: x)
        XCTAssertEqual(TicTacToe.statusText(sim.publicView(), me: x, name: name, isComputer: { $0 == o }),
                       "Robo is thinking…")
        try sim.send(.place(3), as: o)
        try sim.send(.place(1), as: x)
        try sim.send(.place(4), as: o)
        try sim.send(.place(2), as: x)
        XCTAssertEqual(TicTacToe.statusText(sim.publicView(), me: x, name: name), "You win!")
        XCTAssertEqual(TicTacToe.statusText(sim.publicView(), me: o, name: name), "Dad wins")
    }
}
