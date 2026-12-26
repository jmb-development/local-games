import XCTest
import GameCore
@testable import PartyBoard

typealias PB = PartyBoard

/// A host for tests: the state plus helpers that drive the reducer like the 20 Hz host does. State surgery is
/// allowed (`state` is settable), which `GameSimulator` doesn't offer.
struct Table {
    var state: PB.State
    var effects: [GameEffect] = []
    let players: [PlayerInfo]

    init(players: Int = 3, seed: UInt64 = 1) {
        self.players = .sample(players)
        state = PB.initialState(players: self.players, seed: seed)
        // Turns go in seat order here, and the first one is up.
        state.seats = self.players.map(\.id)
        state.active = state.seats
        advance(until: { $0.phase == .roll })
    }

    var ids: [PlayerID] { players.map(\.id) }
    subscript(i: Int) -> PlayerID { players[i].id }
    var view: PB.PublicView { PB.publicView(state) }
    func privateView(_ p: PlayerID) -> PB.PrivateView { PB.privateView(state, for: p) }
    var result: GameResult? { PB.result(state) }
    var isOver: Bool { result != nil }

    mutating func send(_ action: PB.Action, as player: PlayerID) throws {
        effects += try PB.reduce(&state, .action(action, from: player))
    }

    mutating func tick(_ dt: Double = 0.05) {
        effects += (try? PB.reduce(&state, .tick(elapsed: dt))) ?? []
    }

    mutating func leave(_ player: PlayerID) {
        effects += (try? PB.reduce(&state, .playerLeft(player))) ?? []
    }

    /// Ticks the clock forward in 0.05 s steps.
    mutating func advance(_ seconds: Double) {
        var t = 0.0
        while t < seconds - 1e-9 && !isOver {
            tick()
            t += 0.05
        }
    }

    /// Ticks until `condition` holds or `limit` seconds pass. Returns whether it held.
    @discardableResult
    mutating func advance(until condition: (PB.State) -> Bool, limit: Double = 120) -> Bool {
        var t = 0.0
        while !condition(state) && t < limit && !isOver {
            tick()
            t += 0.05
        }
        return condition(state)
    }

    /// Rolls for whoever's turn it is and plays the move through (the first way at forks, the first rival in duels,
    /// nothing bought) until the turn ends. Returns who moved.
    @discardableResult
    mutating func playTurn() throws -> PlayerID {
        let who = try XCTUnwrap(state.turn)
        XCTAssertEqual(state.phase, .roll)
        try send(.roll, as: who)
        func settled(_ s: PB.State) -> Bool { s.turn != who || s.phase == .ask }
        advance(until: settled)
        while state.turn == who, let ask = state.ask {
            try send(.pick(ask.canSkip ? nil : 0, ask: ask.seq), as: who)
            advance(until: settled)
        }
        return who
    }

    /// Plays turns until the minigame intro.
    mutating func playToMinigame() throws {
        var n = 0
        while state.phase != .miniIntro, n < 20, !isOver {
            n += 1
            try playTurn()
        }
    }

    /// Jumps straight into a minigame's play phase (bypassing the bag), with the current active players.
    mutating func forceMinigame(_ kind: MinigameKind) {
        state.turn = nil
        state.miniSeq += 1
        state.mini = MiniState(kind: kind, players: state.active, rng: &state.rng)
        PB.startMinigamePlay(&state)
    }

    /// Sends `player` off from `space` with exactly `steps` to go, as if they had just rolled them.
    mutating func move(_ player: PlayerID, from space: Int, steps: Int) {
        state.turn = player
        state.racers[player]?.space = space
        state.meets = []
        state.arrived = false
        state.stepsLeft = steps
        effects += PB.carryOn(&state)
    }

    /// Ticks until the piece has stopped for something: a choice, an event or the next turn.
    mutating func settle() { advance(until: { $0.phase != .moving }) }

    /// Puts `player` down on `space` at the end of their move and resolves the landing.
    mutating func land(_ player: PlayerID, on space: Int) {
        state.turn = player
        state.racers[player]?.space = space
        state.racers[player]?.side = nil
        state.stepsLeft = 0
        effects += PB.land(&state)
    }

    /// Answers the choice showing.
    mutating func pick(_ index: Int?, as player: PlayerID) throws {
        try send(.pick(index, ask: XCTUnwrap(state.ask).seq), as: player)
    }

    /// The first space of a kind on this map (off the risky parts unless asked).
    func space(_ kind: BoardMap.Kind, risky: Bool = false) -> Int {
        state.map.spaces.first { $0.kind == kind && $0.isRisky == risky }!.id
    }

    /// A note's title and lines as `viewer`'s phone shows them.
    func phrased(_ note: PB.Note?, for viewer: PlayerID?) -> (title: String, lines: [String]) {
        guard let note else { return ("", []) }
        return note.phrased(for: viewer) { id in players.first { $0.id == id }?.name }
    }

    func title(of note: PB.Note?, for viewer: PlayerID?) -> String { phrased(note, for: viewer).title }

    /// The current minigame as a concrete type.
    func game<T>(_ type: T.Type) -> T? { state.mini?.game as? T }
}
