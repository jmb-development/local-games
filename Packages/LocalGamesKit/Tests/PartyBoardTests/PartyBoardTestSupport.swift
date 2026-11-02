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

    /// Rolls for whoever's turn it is and plays the move through (forks take option 0, standoffs pick the
    /// first rival) until the turn ends. Returns who moved.
    @discardableResult
    mutating func playTurn() throws -> PlayerID {
        let who = try XCTUnwrap(state.turn)
        XCTAssertEqual(state.phase, .roll)
        try send(.roll, as: who)
        func settled(_ s: PB.State) -> Bool { s.turn != who || s.phase == .fork || s.phase == .duel }
        advance(until: settled)
        while state.turn == who, state.phase == .fork || state.phase == .duel {
            if state.phase == .fork {
                try send(.path(0), as: who)
            } else if let rival = state.active.first(where: { $0 != who }) {
                try send(.duel(rival), as: who)
            }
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

    /// Puts `player` on `space` at the start of their roll, with a fixed die by searching for an rng seed is
    /// awkward, so tests move with `walk` directly instead.
    mutating func move(_ player: PlayerID, from space: Int, steps: Int, firstStep: Int? = nil) {
        state.turn = player
        state.racers[player]?.space = space
        state.turnLines = []
        PB.walk(&state, steps: steps, firstStep: firstStep)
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
