import XCTest
import GameCore
import RealtimeKit
@testable import MazeChase

typealias MC = MazeChase
typealias Cell = MazeChase.Cell

let hostTick = 1.0 / 30

/// A fresh single-player state, already past "READY!", optionally without ghosts so movement tests are not
/// interrupted by a ghost catching the player.
func playingState(seed: UInt64 = 1, ghosts: Bool = true) -> MC.State {
    var s = MC.initialState(players: .sample(1), seed: seed)
    s.phase = .playing
    s.phaseTime = 0
    if !ghosts { s.ghosts.removeAll() }
    return s
}

/// Delivers host ticks of `step` seconds until `seconds` have passed; returns every effect.
@discardableResult
func tickFor(_ state: inout MC.State, seconds: Double, step: Double = hostTick) throws -> [GameEffect] {
    var effects: [GameEffect] = []
    var t = 0.0
    while t < seconds - 1e-9 {
        effects += try MC.reduce(&state, .tick(elapsed: step))
        t += step
    }
    return effects
}

/// Ticks until `condition` holds (or `limit` seconds pass); returns whether it did.
@discardableResult
func tickUntil(_ state: inout MC.State, until condition: (MC.State) -> Bool, limit: Double,
         step: Double = 1.0 / 60) throws -> Bool {
    var t = 0.0
    while t < limit {
        if condition(state) { return true }
        _ = try MC.reduce(&state, .tick(elapsed: step))
        t += step
    }
    return condition(state)
}

func encoded<T: Encodable>(_ value: T) throws -> Data { try GameCoding.encode(value) }

extension MC.State {
    var playerCell: Cell { MC.Maze.classic.cell(x: pac.x, y: pac.y) }

    mutating func placePac(_ cell: Cell, moving dir: MC.Direction?) {
        pac.x = Double(cell.col)
        pac.y = Double(cell.row)
        pac.dir = dir
        if let dir { pac.facing = dir }
        pac.queued = nil
    }

    func ghost(_ kind: MC.GhostKind) -> MC.Ghost? { ghosts.first { $0.kind == kind } }

    mutating func setGhost(_ kind: MC.GhostKind, _ update: (inout MC.Ghost) -> Void) {
        guard let i = ghosts.firstIndex(where: { $0.kind == kind }) else { return }
        update(&ghosts[i])
    }
}

extension Array where Element == GameEffect {
    var announcements: [String] {
        compactMap { if case let .announce(text) = $0 { return text } else { return nil } }
    }

    var haptics: [HapticKind] {
        compactMap { if case let .haptic(kind, _) = $0 { return kind } else { return nil } }
    }
}
