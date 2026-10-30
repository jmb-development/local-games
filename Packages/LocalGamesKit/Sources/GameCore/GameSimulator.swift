import Foundation

/// In-memory host + N clients with no networking. Use it in game tests:
///
///     var sim = GameSimulator<CrazyEights>(playerCount: 3, seed: 1)
///     try sim.send(.play(card), as: sim.players[0].id)
///     XCTAssertEqual(sim.publicView().discardTop, card)
///
/// It runs `autoActions` for every client after every input, just like real clients would, so protocol-style
/// games (mental poker) advance automatically.
public struct GameSimulator<G: GameDefinition> {
    public private(set) var state: G.State
    public let players: [PlayerInfo]
    public private(set) var locals: [PlayerID: G.LocalState]
    /// Every effect ever emitted, in order.
    public private(set) var effects: [GameEffect] = []
    /// The pending `.scheduleTick` delay, if any.
    public private(set) var scheduledTick: TimeInterval?
    /// Players that have left (their auto actions are no longer run).
    public private(set) var departed: Set<PlayerID> = []

    public init(players: [PlayerInfo], seed: UInt64 = 42) {
        self.players = players
        self.state = G.initialState(players: players, seed: seed)
        self.locals = Dictionary(uniqueKeysWithValues: players.map { ($0.id, G.makeLocalState(me: $0.id, players: players)) })
        let initial = G.initialEffects(state)
        effects += initial
        for e in initial {
            if case let .scheduleTick(after) = e { scheduledTick = after }
        }
        runAutoActionsUntilQuiescent()
    }

    public init(playerCount: Int, seed: UInt64 = 42) {
        self.init(players: .sample(playerCount), seed: seed)
    }

    public var ids: [PlayerID] { players.map(\.id) }
    public subscript(index: Int) -> PlayerID { players[index].id }

    public func publicView() -> G.PublicView { G.publicView(state) }
    public func privateView(for player: PlayerID) -> G.PrivateView { G.privateView(state, for: player) }
    public func localState(for player: PlayerID) -> G.LocalState { locals[player]! }
    public var result: GameResult? { G.result(state) }
    public var isOver: Bool { result != nil }

    /// Send an action as a player; throws if the reducer rejects it. Then runs auto actions for everyone.
    public mutating func send(_ action: G.Action, as player: PlayerID) throws {
        try apply(.action(action, from: player))
        runAutoActionsUntilQuiescent()
    }

    public mutating func tick(_ elapsed: TimeInterval) throws {
        scheduledTick = nil
        try apply(.tick(elapsed: elapsed))
        runAutoActionsUntilQuiescent()
    }

    /// Fire the pending scheduled tick (if any), as the host would after the delay elapsed.
    public mutating func fireScheduledTick() throws {
        guard let delay = scheduledTick else { return }
        try tick(delay)
    }

    public mutating func playerLeft(_ player: PlayerID) throws {
        departed.insert(player)
        try apply(.playerLeft(player))
        runAutoActionsUntilQuiescent()
    }

    private mutating func apply(_ input: GameInput<G.Action>) throws {
        let new = try G.reduce(&state, input)
        effects += new
        for e in new {
            if case let .scheduleTick(after) = e { scheduledTick = after }
        }
    }

    /// Round-robin: ask each live client for auto actions and apply them, until a full round produces nothing.
    public mutating func runAutoActionsUntilQuiescent(maxRounds: Int = 64) {
        for _ in 0..<maxRounds {
            var any = false
            for p in players where !departed.contains(p.id) {
                var local = locals[p.id]!
                let actions = G.autoActions(local: &local, me: p.id, publicView: G.publicView(state),
                                            privateView: G.privateView(state, for: p.id))
                locals[p.id] = local
                for a in actions {
                    any = true
                    // Auto actions that fail are dropped, like a real client whose action was rejected.
                    try? apply(.action(a, from: p.id))
                }
            }
            if !any { return }
        }
    }

    /// Round-trips the state through JSON to prove it is fully Codable.
    public func codableRoundTrip() throws -> G.State {
        try GameCoding.decode(G.State.self, from: GameCoding.encode(state))
    }
}
