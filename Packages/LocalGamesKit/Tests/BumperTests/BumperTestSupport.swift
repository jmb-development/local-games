import XCTest
import GameCore
import RealtimeKit
@testable import Bumper

extension GameSimulator where G == Bumper {
    /// One 1/30 s tick.
    mutating func step(_ count: Int = 1) throws {
        for _ in 0..<count { try tick(Bumper.dt) }
    }

    /// Runs the countdown out (the first round's or a later one's).
    mutating func skipCountdown() throws {
        while state.phase == .countdown { try step() }
    }

    /// Runs the round-over card out.
    mutating func skipRoundOver() throws {
        while state.phase == .roundOver { try step() }
    }

    func puck(_ id: PlayerID) -> Bumper.Puck { state.pucks.first { $0.id == id }! }

    /// Pushes `id`'s stick (numbered with an increasing seq kept per test).
    mutating func stick(_ x: Double, _ y: Double, dash: Int = 0, seq: Int, as id: PlayerID) throws {
        try send(.input(x: x, y: y, dash: dash, seq: seq), as: id)
    }
}

/// A bare fighting state with pucks placed by hand (for physics tests).
func fightState(players: Int = 2, positions: [Vec2]) -> Bumper.State {
    var s = Bumper.initialState(players: .sample(players), seed: 1)
    s.phase = .fight
    s.phaseSteps = 0
    s.butter = Vec2(10_000, 10_000)   // out of the way
    s.nextPickupAt = .max
    for (i, p) in positions.enumerated() where i < s.pucks.count {
        s.pucks[i].position = p
        s.pucks[i].velocity = .zero
    }
    return s
}

extension Bumper {
    /// A fight step with the pan hot (the cold start over) and still whole.
    static let hotStep = coldSteps + coldFadeSteps
}

/// Steps a state directly, collecting effects.
@discardableResult
func simulate(_ s: inout Bumper.State, steps: Int) -> [GameEffect] {
    var effects: [GameEffect] = []
    for _ in 0..<steps {
        BumperSimulation.step(&s, effects: &effects)
        if s.phase == .finished { break }
    }
    return effects
}

func announcements(_ effects: [GameEffect]) -> [String] {
    effects.compactMap { if case let .announce(text) = $0 { return text } else { return nil } }
}
