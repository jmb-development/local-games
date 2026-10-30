import XCTest
@testable import GameCore

/// A game whose first phase is timed: it needs a tick before any player acts.
enum KickoffGame: GameDefinition {
    struct State: Codable, Sendable { var started = false; var players: [PlayerID] }
    enum Action: Codable, Sendable { case noop }
    struct PublicView: Codable, Equatable, Sendable { var started: Bool }
    struct PrivateView: Codable, Equatable, Sendable {}

    static let info = GameInfo(id: "kickoff", title: "Kickoff", tagline: "", rules: "r", symbol: "star.fill",
                               categories: [.party], minPlayers: 1, maxPlayers: 4)
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { State(players: players.map(\.id)) }
    static func initialEffects(_ state: State) -> [GameEffect] { [.scheduleTick(after: 0.05)] }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        if case .tick = input { state.started = true }
        return []
    }
    static func publicView(_ state: State) -> PublicView { PublicView(started: state.started) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { PrivateView() }
    static func result(_ state: State) -> GameResult? { nil }
}

final class InitialEffectsTests: XCTestCase {
    func testDefaultIsEmpty() {
        let sim = GameSimulator<TicTacToeLike>(playerCount: 2)
        XCTAssertNil(sim.scheduledTick)
        XCTAssertTrue(sim.effects.isEmpty)
    }

    func testSimulatorHonoursInitialEffects() throws {
        var sim = GameSimulator<KickoffGame>(playerCount: 2)
        XCTAssertEqual(sim.scheduledTick, 0.05)
        XCTAssertFalse(sim.publicView().started)
        try sim.fireScheduledTick()
        XCTAssertTrue(sim.publicView().started)
    }

    @MainActor
    func testHostRuntimeExposesInitialEffects() async {
        let host = AnyGame(KickoffGameUI.self).makeHostRuntime(players: .sample(1), seed: 1)
        XCTAssertEqual(host.initialEffects(), [.scheduleTick(after: 0.05)])
    }
}

/// Minimal game with no initial effects, to check the default.
enum TicTacToeLike: GameDefinition {
    struct State: Codable, Sendable {}
    enum Action: Codable, Sendable { case noop }
    struct PublicView: Codable, Equatable, Sendable {}
    struct PrivateView: Codable, Equatable, Sendable {}
    static let info = GameInfo(id: "x", title: "X", tagline: "", rules: "r", symbol: "star.fill", categories: [.party], minPlayers: 1, maxPlayers: 2)
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { State() }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] { [] }
    static func publicView(_ state: State) -> PublicView { PublicView() }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { PrivateView() }
    static func result(_ state: State) -> GameResult? { nil }
}

enum KickoffGameUI: GameUI {
    typealias State = KickoffGame.State
    typealias Action = KickoffGame.Action
    typealias PublicView = KickoffGame.PublicView
    typealias PrivateView = KickoffGame.PrivateView
    static var info: GameInfo { KickoffGame.info }
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { KickoffGame.initialState(players: players, seed: seed) }
    static func initialEffects(_ state: State) -> [GameEffect] { KickoffGame.initialEffects(state) }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] { try KickoffGame.reduce(&state, input) }
    static func publicView(_ state: State) -> PublicView { KickoffGame.publicView(state) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { KickoffGame.privateView(state, for: player) }
    static func result(_ state: State) -> GameResult? { nil }
    #if os(iOS)
    @MainActor static func makeView(_ context: GameViewContext<KickoffGameUI>) -> some View { Text("kickoff") }
    #endif
}
