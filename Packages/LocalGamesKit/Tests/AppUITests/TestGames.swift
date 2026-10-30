import Foundation
import GameCore

/// Solo-capable counting game: first to 3 bumps wins.
enum BumpGame: GameUI {
    struct State: Codable, Sendable { var players: [PlayerID]; var counts: [Int] }
    enum Action: Codable, Sendable { case bump }
    struct PublicView: Codable, Equatable, Sendable { var counts: [Int] }
    struct PrivateView: Codable, Equatable, Sendable { var mine: Int }

    static let info = GameInfo(id: "bump", title: "Bump", tagline: "Count to three", rules: "Bump.\n\nWin.",
                               symbol: "star.fill", categories: [.party, .kids], minPlayers: 1, maxPlayers: 4,
                               minimumAge: 4, estimatedMinutes: 1)

    static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        State(players: players.map(\.id), counts: Array(repeating: 0, count: players.count))
    }

    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        guard case let .action(.bump, from: p) = input else { return [] }
        guard result(state) == nil else { throw GameError.gameOver }
        guard let i = state.players.firstIndex(of: p) else { throw GameError.unknownPlayer }
        state.counts[i] += 1
        return []
    }

    static func publicView(_ state: State) -> PublicView { PublicView(counts: state.counts) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        PrivateView(mine: state.players.firstIndex(of: player).map { state.counts[$0] } ?? 0)
    }

    static func result(_ state: State) -> GameResult? {
        guard state.counts.contains(where: { $0 >= 3 }) else { return nil }
        var scores: [PlayerID: Int] = [:]
        for (i, p) in state.players.enumerated() { scores[p] = state.counts[i] }
        return .ranked(byScore: scores)
    }
}

/// Exactly-two-player game used for catalog and solo-rejection tests.
enum DuelGame: GameUI {
    typealias State = BumpGame.State
    typealias Action = BumpGame.Action
    typealias PublicView = BumpGame.PublicView
    typealias PrivateView = BumpGame.PrivateView

    static let info = GameInfo(id: "duel", title: "Duel", tagline: "Two players", rules: "Duel.",
                               symbol: "star.fill", categories: [.cards], minPlayers: 2, maxPlayers: 2)

    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { BumpGame.initialState(players: players, seed: seed) }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] { try BumpGame.reduce(&state, input) }
    static func publicView(_ state: State) -> PublicView { BumpGame.publicView(state) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { BumpGame.privateView(state, for: player) }
    static func result(_ state: State) -> GameResult? { BumpGame.result(state) }
}

func info(_ id: String, min: Int, max: Int, categories: [GameCategory]) -> GameInfo {
    GameInfo(id: id, title: id.capitalized, tagline: "", rules: "", symbol: "star.fill", categories: categories,
             minPlayers: min, maxPlayers: max)
}

/// Deterministic generator for profile tests.
struct SeededRNG: RandomNumberGenerator {
    var rng: GameRNG
    init(_ seed: UInt64) { rng = GameRNG(seed: seed) }
    mutating func next() -> UInt64 { rng.next() }
}
