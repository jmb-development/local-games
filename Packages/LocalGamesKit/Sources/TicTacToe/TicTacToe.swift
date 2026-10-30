import Foundation
import GameCore

/// Reference game. Deliberately tiny so every other game can copy its shape:
/// State / Action / PublicView / PrivateView, a validating reducer, a result, and (in TicTacToeView.swift)
/// a SwiftUI view that reads a `GameViewContext`.
public enum TicTacToe: GameDefinition {
    public enum Mark: String, Codable, Sendable, Hashable { case x = "X", o = "O" }

    public struct State: Codable, Sendable, Hashable {
        public var board: [Mark?]          // 9 cells, row-major
        public var seats: [PlayerID]       // seats[0] is X, seats[1] is O
        public var turn: Int               // index into seats
        public var winner: PlayerID?
        public var isDraw = false
        public var forfeited: PlayerID?
        /// Display names, so headlines never show raw IDs.
        public var names: [PlayerID: String] = [:]
    }

    public enum Action: Codable, Sendable, Hashable {
        case place(Int)
    }

    public struct PublicView: Codable, Sendable, Equatable {
        public var board: [Mark?]
        public var seats: [PlayerID]
        public var currentPlayer: PlayerID?
        public var winner: PlayerID?
        public var isDraw: Bool
        public var winningLine: [Int]?
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        public var mark: Mark?
    }

    public static let info = GameInfo(
        id: "tic-tac-toe",
        title: "Tic-Tac-Toe",
        tagline: "Three in a row. The classic.",
        rules: "Players take turns placing their mark on a 3×3 grid.\n\nThe first to get three in a row — across, down or diagonally — wins. If the grid fills up, it's a draw.",
        symbol: "number",
        categories: [.kids, .board, .party],
        minPlayers: 2, maxPlayers: 2, minimumAge: 4, estimatedMinutes: 2)

    /// How many marks are on the board; changes with every accepted move (the view's pending-move token).
    public static func marksPlaced(_ view: PublicView) -> Int {
        view.board.reduce(0) { $0 + ($1 == nil ? 0 : 1) }
    }

    static let lines: [[Int]] = [[0,1,2],[3,4,5],[6,7,8],[0,3,6],[1,4,7],[2,5,8],[0,4,8],[2,4,6]]

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        let seats = rng.shuffled(players.map(\.id))
        return State(board: Array(repeating: nil, count: 9), seats: seats, turn: 0,
                     names: Dictionary(uniqueKeysWithValues: players.map { ($0.id, $0.name) }))
    }

    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.place(cell), from: player):
            guard result(state) == nil else { throw GameError.gameOver }
            guard let seat = state.seats.firstIndex(of: player) else { throw GameError.unknownPlayer }
            guard seat == state.turn else { throw GameError.notYourTurn }
            guard (0..<9).contains(cell) else { throw GameError("No such cell") }
            guard state.board[cell] == nil else { throw GameError("That square is taken") }

            state.board[cell] = seat == 0 ? .x : .o
            if winningLine(state.board) != nil {
                state.winner = player
                return [.haptic(.success, players: [player])]
            }
            if state.board.allSatisfy({ $0 != nil }) {
                state.isDraw = true
                return []
            }
            state.turn = 1 - state.turn
            return []

        case .tick:
            return []

        case let .playerLeft(player):
            guard state.winner == nil, !state.isDraw, state.seats.contains(player) else { return [] }
            state.forfeited = player
            state.winner = state.seats.first { $0 != player }
            return [.announce("\(state.names[player] ?? player.rawValue) left — game over")]
        }
    }

    static func winningLine(_ board: [Mark?]) -> [Int]? {
        lines.first { line in
            let a = board[line[0]]
            return a != nil && a == board[line[1]] && a == board[line[2]]
        }
    }

    public static func publicView(_ state: State) -> PublicView {
        PublicView(board: state.board, seats: state.seats,
                   currentPlayer: result(state) == nil ? state.seats[state.turn] : nil,
                   winner: state.winner, isDraw: state.isDraw, winningLine: winningLine(state.board))
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        guard let seat = state.seats.firstIndex(of: player) else { return PrivateView(mark: nil) }
        return PrivateView(mark: seat == 0 ? .x : .o)
    }

    public static func result(_ state: State) -> GameResult? {
        if let w = state.winner {
            let name = state.names[w] ?? w.rawValue
            return .winner(w, among: state.seats, headline: state.forfeited == nil ? "\(name) wins!" : "\(name) wins by forfeit")
        }
        if state.isDraw {
            return GameResult(standings: state.seats.map { PlayerStanding(playerID: $0, rank: 1) }, headline: "It's a draw")
        }
        return nil
    }
}
