import XCTest
import GameCore
import Cards
@testable import Cheat

/// A hand-built table for precise scenarios: players p1…pN (Ava, Ben, Cleo, …) with exactly the given hands.
/// Drives `Cheat.reduce` directly, recording effects like the simulator does.
struct RiggedTable {
    var state: Cheat.State
    var effects: [GameEffect] = []

    init(hands: [String], turn: Int = 0, rank: Rank = .ace, pile: String = "") {
        let players = [PlayerInfo].sample(hands.count)
        var s = Cheat.initialState(players: players, seed: 1)
        s.hands = Dictionary(uniqueKeysWithValues: zip(players.map(\.id), hands.map { Card.list($0)! }))
        s.turn = players[turn].id
        s.rank = rank
        s.pile = Card.list(pile)!
        state = s
    }

    subscript(i: Int) -> PlayerID { state.seats[i] }
    var view: Cheat.PublicView { Cheat.publicView(state) }
    func priv(_ i: Int) -> Cheat.PrivateView { Cheat.privateView(state, for: self[i]) }
    func hand(_ i: Int) -> [Card] { priv(i).hand }
    var result: GameResult? { Cheat.result(state) }
    var lastEffects: [GameEffect] = []

    mutating func apply(_ input: GameInput<Cheat.Action>) throws {
        let new = try Cheat.reduce(&state, input)
        lastEffects = new
        effects += new
    }

    mutating func play(_ codes: String, as i: Int) throws { try apply(.action(.play(Card.list(codes)!), from: self[i])) }
    mutating func call(as i: Int) throws { try apply(.action(.callCheat, from: self[i])) }
    mutating func tick(_ elapsed: TimeInterval = 6) throws { try apply(.tick(elapsed: elapsed)) }
    mutating func leave(_ i: Int) throws { try apply(.playerLeft(self[i])) }

    /// Asserts `body` throws a `GameError` and leaves the state untouched.
    func assertRejected(_ body: (inout RiggedTable) throws -> Void, file: StaticString = #filePath,
                                 line: UInt = #line) {
        let before = state
        var copy = self
        XCTAssertThrowsError(try body(&copy), file: file, line: line) { error in
            XCTAssertTrue(error is GameError, "expected GameError, got \(error)", file: file, line: line)
        }
        XCTAssertEqual(copy.state, before, "state changed by a rejected action", file: file, line: line)
    }
}

extension GameSimulator where G == Cheat {
    var view: Cheat.PublicView { publicView() }
    func hand(_ p: PlayerID) -> [Card] { privateView(for: p).hand }
    var current: PlayerID { publicView().currentPlayer! }
    var totalCards: Int { publicView().seats.reduce(0) { $0 + $1.cards } + publicView().pileCount }
}

/// The JSON of a public view, for leak checks.
func publicJSON(_ view: Cheat.PublicView) throws -> String {
    String(decoding: try GameCoding.encode(view), as: UTF8.self)
}

/// Fails if the public view mentions any card other than the ones legitimately face up (a showdown's revealed cards).
func assertNoHiddenCards(_ view: Cheat.PublicView, file: StaticString = #filePath, line: UInt = #line) throws {
    let data = try GameCoding.encode(view)
    let faceUp = Set(view.phase.showdown?.revealed ?? [])
    for card in cardsMentioned(in: data) where !faceUp.contains(card) {
        XCTFail("public view leaks \(card.code): \(String(decoding: data, as: UTF8.self))", file: file, line: line)
    }
}

/// Plays a whole game with simple bots: honest when possible (up to 4 of the rank), otherwise a one-card bluff;
/// opponents call when they can prove a lie, and sometimes on a hunch. Checks invariants at every step.
/// `onStep` runs before every input with the current simulator (for extra per-step checks).
func playFullGame(players: Int, seed: UInt64, maxSteps: Int = 20_000,
                  onStep: (GameSimulator<Cheat>) throws -> Void = { _ in }) throws -> GameSimulator<Cheat> {
    var sim = GameSimulator<Cheat>(playerCount: players, seed: seed)
    var rng = GameRNG(seed: seed &+ 1_000)
    var steps = 0
    while sim.result == nil && steps < maxSteps {
        steps += 1
        try onStep(sim)
        let view = sim.view
        XCTAssertEqual(sim.totalCards, 52, "cards must be conserved")
        try assertNoHiddenCards(view)
        switch view.phase {
        case .playing:
            let p = view.currentPlayer!
            XCTAssertTrue(sim.privateView(for: p).isMyPlay)
            let hand = sim.hand(p)
            XCTAssertFalse(hand.isEmpty, "a player with no cards should already have won")
            let honest = hand.cards(of: view.currentRank)
            let cards = honest.isEmpty ? [hand[rng.int(in: 0...(hand.count - 1))]] : Array(honest.prefix(4))
            try sim.send(.play(cards), as: p)
            XCTAssertEqual(sim.scheduledTick, 6)
        case .challengeWindow:
            let last = view.lastPlay!
            var caller: PlayerID?
            for seat in view.seats where seat.id != last.player {
                XCTAssertTrue(sim.privateView(for: seat.id).canCall)
                let held = sim.hand(seat.id).count(of: last.rank)
                if held + last.count > 4 || rng.int(in: 0...99) < 8 {
                    caller = seat.id
                    break
                }
            }
            XCTAssertFalse(sim.privateView(for: last.player).canCall)
            if let caller {
                try sim.send(.callCheat, as: caller)
            } else {
                try sim.fireScheduledTick()
            }
        case .showdown:
            XCTAssertEqual(sim.scheduledTick, 3)
            try sim.fireScheduledTick()
        case .finished:
            XCTFail("finished without a result")
            return sim
        }
    }
    return sim
}
