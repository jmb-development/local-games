import XCTest
import GameCore
@testable import Werewolf

typealias Role = Werewolf.Role
typealias Sim = GameSimulator<Werewolf>

extension GameSimulator where G == Werewolf {
    func role(_ id: PlayerID) -> Werewolf.Role { state.roles[id]! }
    /// Living players in seat order.
    var living: [PlayerID] { Werewolf.living(state) }
    func ids(_ role: Werewolf.Role) -> [PlayerID] { ids.filter { state.roles[$0] == role } }
    func living(_ role: Werewolf.Role) -> [PlayerID] { living.filter { state.roles[$0] == role } }
    var wolves: [PlayerID] { ids(.werewolf) }
    var villagers: [PlayerID] { ids(.villager) }
    var seer: PlayerID? { ids(.seer).first }
    var doctor: PlayerID? { ids(.doctor).first }
    var phase: Werewolf.Phase { state.phase }
    var host: PlayerID { state.hostID }

    /// Everyone alive taps "Got it" → night 1.
    mutating func readyAll() throws {
        for p in living where state.phase == .roleReveal { try send(.ready, as: p) }
    }

    /// Every living player who hasn't yet submits a night pick (`pick` returns nil for "nobody"), in seat order.
    mutating func night(_ pick: (PlayerID, Werewolf.Role) -> PlayerID? = { _, _ in nil }) throws {
        precondition(state.phase == .night)
        let roles = state.roles
        for p in living where state.phase == .night && state.nightPicks[p] == nil {
            try send(.pick(pick(p, roles[p]!)), as: p)
        }
    }

    /// Every living player who hasn't yet votes (`vote` returns nil to skip), in seat order.
    mutating func voteAll(_ vote: (PlayerID) -> PlayerID?) throws {
        precondition(state.phase == .voting)
        for p in living where state.phase == .voting && state.votes[p] == nil { try send(.vote(vote(p)), as: p) }
    }

    /// Skips the dawn/discussion timers up to the vote.
    mutating func toVoting() throws {
        if state.phase == .dawn { try fireScheduledTick() }
        if state.phase == .discussion { try send(.endDiscussion, as: state.hostID) }
    }

    /// Fires scheduled ticks until the phase changes (or the game ends).
    mutating func timeOut() throws {
        let serial = state.phaseSerial
        var guardCount = 0
        while state.phaseSerial == serial && state.winner == nil && guardCount < 10 {
            try fireScheduledTick()
            guardCount += 1
        }
    }

    /// A living non-wolf other than `excluding`.
    func livingVillageMember(excluding: Set<PlayerID> = []) -> PlayerID? {
        living.first { role($0) != .werewolf && !excluding.contains($0) }
    }

    /// JSON of the current public view, as text.
    func publicJSON() throws -> String {
        String(decoding: try GameCoding.encode(publicView()), as: UTF8.self)
    }

    /// Encoded state (to prove a rejected action changed nothing).
    func stateData() throws -> Data { try GameCoding.encode(state) }
}

/// Asserts that `body` throws a `GameError` whose message contains `fragment`.
func XCTAssertGameError(_ body: @autoclosure () throws -> Void, _ fragment: String,
                        file: StaticString = #filePath, line: UInt = #line) {
    do {
        try body()
        XCTFail("Expected an error containing \"\(fragment)\"", file: file, line: line)
    } catch let error as GameError {
        XCTAssertTrue(error.message.contains(fragment), "\"\(error.message)\" does not contain \"\(fragment)\"",
                      file: file, line: line)
    } catch {
        XCTFail("Unexpected error \(error)", file: file, line: line)
    }
}
