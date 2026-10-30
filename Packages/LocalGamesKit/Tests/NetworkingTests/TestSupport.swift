import XCTest
import GameCore
import TicTacToe
@testable import Networking

/// A tiny 1–4 player test game: bump your counter to 3 to win. Extra actions exercise every effect kind.
enum TallyGame: GameDefinition {
    struct State: Codable, Sendable {
        var players: [PlayerID]
        var counts: [Int]
        var ticks = 0
        var lastElapsed: Double = 0
        var left: [PlayerID] = []
    }

    enum Action: Codable, Sendable {
        case bump, fail, announce(String), buzz([PlayerID]), schedule(Double)
    }

    struct PublicView: Codable, Equatable, Sendable {
        var counts: [Int]
        var ticks: Int
        var lastElapsed: Double
        var left: [PlayerID]
    }

    struct PrivateView: Codable, Equatable, Sendable {
        var myCount: Int
    }

    static let target = 3
    static let info = GameInfo(id: "tally", title: "Tally", tagline: "Count to three", rules: "Bump.", symbol: "star.fill",
                               categories: [.party], minPlayers: 1, maxPlayers: 4)

    static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        State(players: players.map(\.id), counts: Array(repeating: 0, count: players.count))
    }

    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            guard result(state) == nil else { throw GameError.gameOver }
            guard let seat = state.players.firstIndex(of: player) else { throw GameError.unknownPlayer }
            switch action {
            case .bump:
                state.counts[seat] += 1
                return []
            case .fail:
                throw GameError("nope")
            case let .announce(text):
                return [.announce(text)]
            case let .buzz(players):
                return [.haptic(.medium, players: players)]
            case let .schedule(delay):
                return [.scheduleTick(after: delay)]
            }
        case let .tick(elapsed):
            state.ticks += 1
            state.lastElapsed = elapsed
            return []
        case let .playerLeft(player):
            state.left.append(player)
            return []
        }
    }

    static func publicView(_ state: State) -> PublicView {
        PublicView(counts: state.counts, ticks: state.ticks, lastElapsed: state.lastElapsed, left: state.left)
    }

    static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        PrivateView(myCount: state.players.firstIndex(of: player).map { state.counts[$0] } ?? 0)
    }

    static func result(_ state: State) -> GameResult? {
        guard state.counts.contains(where: { $0 >= target }) else { return nil }
        var scores: [PlayerID: Int] = [:]
        for (i, p) in state.players.enumerated() { scores[p] = state.counts[i] }
        return .ranked(byScore: scores)
    }
}

/// Real-time flavour of `TallyGame`: ticks at 50 Hz and sends views unreliably.
enum FastTally: GameDefinition {
    typealias State = TallyGame.State
    typealias Action = TallyGame.Action
    typealias PublicView = TallyGame.PublicView
    typealias PrivateView = TallyGame.PrivateView

    static let info = GameInfo(id: "fast-tally", title: "Fast Tally", tagline: "Quick!", rules: "Bump fast.", symbol: "star.fill",
                               categories: [.realtime], minPlayers: 1, maxPlayers: 4,
                               tickRate: 50, sendsViewsUnreliably: true)
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { TallyGame.initialState(players: players, seed: seed) }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] { try TallyGame.reduce(&state, input) }
    static func publicView(_ state: State) -> PublicView { TallyGame.publicView(state) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { TallyGame.privateView(state, for: player) }
    static func result(_ state: State) -> GameResult? { TallyGame.result(state) }
}

/// `FastTally` that opts in to unreliable action delivery, like Racing.
enum LossyTally: GameDefinition {
    typealias State = TallyGame.State
    typealias Action = TallyGame.Action
    typealias PublicView = TallyGame.PublicView
    typealias PrivateView = TallyGame.PrivateView

    static let info = GameInfo(id: "lossy-tally", title: "Lossy Tally", tagline: "Quick!", rules: "Bump fast.", symbol: "star.fill",
                               categories: [.realtime], minPlayers: 1, maxPlayers: 4,
                               tickRate: 50, sendsViewsUnreliably: true, sendsActionsUnreliably: true)
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { TallyGame.initialState(players: players, seed: seed) }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] { try TallyGame.reduce(&state, input) }
    static func publicView(_ state: State) -> PublicView { TallyGame.publicView(state) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { TallyGame.privateView(state, for: player) }
    static func result(_ state: State) -> GameResult? { TallyGame.result(state) }
}

/// Protocol-style game: nothing happens unless every client's `autoActions` acknowledge each round.
enum AckGame: GameDefinition {
    struct State: Codable, Sendable {
        var players: [PlayerID]
        var round = 0
        var acked: [PlayerID] = []
    }
    enum Action: Codable, Sendable { case ack(round: Int) }
    struct PublicView: Codable, Equatable, Sendable { var round: Int; var acked: [PlayerID] }
    struct PrivateView: Codable, Equatable, Sendable {}
    struct LocalState: Sendable { var lastAcked = -1 }

    static let rounds = 3
    static let info = GameInfo(id: "ack", title: "Ack", tagline: "", rules: "", symbol: "star.fill",
                               categories: [.party], minPlayers: 1, maxPlayers: 4)

    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { State(players: players.map(\.id)) }

    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(.ack(round), from: player):
            guard state.round < rounds else { throw GameError.gameOver }
            guard round == state.round else { throw GameError("Wrong round") }
            guard state.players.contains(player), !state.acked.contains(player) else { throw GameError("Already acked") }
            state.acked.append(player)
            if Set(state.acked) == Set(state.players) {
                state.round += 1
                state.acked = []
            }
            return []
        case .tick:
            return []
        case let .playerLeft(player):
            state.players.removeAll { $0 == player }
            return []
        }
    }

    static func publicView(_ state: State) -> PublicView { PublicView(round: state.round, acked: state.acked) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { PrivateView() }
    static func result(_ state: State) -> GameResult? {
        state.round >= rounds
            ? GameResult(standings: state.players.map { PlayerStanding(playerID: $0, rank: 1) }, headline: "All rounds acknowledged")
            : nil
    }
    static func makeLocalState(me: PlayerID, players: [PlayerInfo]) -> LocalState { LocalState() }
    static func autoActions(local: inout LocalState, me: PlayerID, publicView: PublicView,
                            privateView: PrivateView) -> [Action] {
        guard publicView.round < rounds, publicView.round > local.lastAcked else { return [] }
        local.lastAcked = publicView.round
        return [.ack(round: publicView.round)]
    }
}

/// A 2-player game that never ends on its own when someone leaves (so the host must end it).
enum StubbornDuel: GameDefinition {
    typealias State = TallyGame.State
    typealias Action = TallyGame.Action
    typealias PublicView = TallyGame.PublicView
    typealias PrivateView = TallyGame.PrivateView

    static let info = GameInfo(id: "duel", title: "Duel", tagline: "", rules: "", symbol: "star.fill",
                               categories: [.party], minPlayers: 2, maxPlayers: 2)
    static func initialState(players: [PlayerInfo], seed: UInt64) -> State { TallyGame.initialState(players: players, seed: seed) }
    static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] { try TallyGame.reduce(&state, input) }
    static func publicView(_ state: State) -> PublicView { TallyGame.publicView(state) }
    static func privateView(_ state: State, for player: PlayerID) -> PrivateView { TallyGame.privateView(state, for: player) }
    static func result(_ state: State) -> GameResult? { TallyGame.result(state) }
}

#if os(iOS)
import SwiftUI
extension AckGame: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<AckGame>) -> some View { Text("Ack") }
}
extension StubbornDuel: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<StubbornDuel>) -> some View { Text("Duel") }
}
extension TallyGame: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<TallyGame>) -> some View { Text("Tally") }
}
extension FastTally: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<FastTally>) -> some View { Text("Fast Tally") }
}
extension LossyTally: GameUI {
    @MainActor static func makeView(_ context: GameViewContext<LossyTally>) -> some View { Text("Lossy Tally") }
}
#else
extension AckGame: GameUI {}
extension StubbornDuel: GameUI {}
extension TallyGame: GameUI {}
extension FastTally: GameUI {}
extension LossyTally: GameUI {}
#endif

let allTestGames: [AnyGame] = [AnyGame(TicTacToe.self), AnyGame(TallyGame.self), AnyGame(FastTally.self)]

/// Players that all ask for colour 0, so the host has to spread them out.
func testPlayers(_ n: Int) -> [PlayerInfo] {
    [PlayerInfo].sample(n).map { var p = $0; p.colorIndex = 0; return p }
}

/// A host plus `clients` clients on one in-memory network. Sessions are created in order (host first).
@MainActor
struct Table {
    let network: InMemoryNetwork
    let host: HostSession
    let clients: [ClientSession]
    let players: [PlayerInfo]

    /// `reconnectGrace` applies to the host and every client. It is 0 by default (a dropped link ends things at
    /// once, as most tests expect); reconnect tests pass a real grace.
    init(clients count: Int, games: [AnyGame] = allTestGames, options: InMemoryNetwork.Options = .init(),
         reconnectGrace: TimeInterval = 0) {
        let net = InMemoryNetwork(peerCount: count + 1, options: options)
        let people = testPlayers(count + 1)
        network = net
        players = people
        host = HostSession(transport: net[0], me: people[0], sessionName: "Test table", games: games,
                           reconnectGrace: reconnectGrace)
        clients = (0..<count).map { i in
            ClientSession(transport: net[i + 1], me: people[i + 1], games: games, reconnectGrace: reconnectGrace)
        }
    }

    /// Every session, host first.
    var sessions: [any PlaySession] { [host] + clients.map { $0 as any PlaySession } }

    /// The typed runtime of every session that is playing, host first.
    func contexts<G: GameDefinition>(_ type: G.Type) -> [GameViewContext<G>] {
        sessions.compactMap { $0.phase.runtime as? GameViewContext<G> }
    }
}

/// Lets main-actor tasks run without sleeping.
@MainActor
func drain(_ rounds: Int = 20) async {
    for _ in 0..<rounds { await Task.yield() }
}

/// Polls `condition` every few milliseconds until true or `timeout` passes.
@MainActor
func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .milliseconds(Int(timeout * 1000)))
    while !condition() {
        if ContinuousClock.now > deadline { return false }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return true
}

/// Sends a raw wire message from a bare transport (used to impersonate peers).
@MainActor
func sendRaw(_ message: WireMessage, from transport: any Transport, to peer: PeerID, mode: SendMode = .reliable) throws {
    try transport.send(WireCodec.encode(message), to: [peer], mode: mode)
}

/// Decodes every wire message in a transport's recorded event log that came from `peer`.
@MainActor
func messages(in transport: InMemoryTransport, from peer: PeerID? = nil) -> [WireMessage] {
    transport.eventLog.compactMap { event in
        guard case let .message(data, from) = event, peer == nil || from == peer else { return nil }
        return try? WireCodec.decode(data)
    }
}
