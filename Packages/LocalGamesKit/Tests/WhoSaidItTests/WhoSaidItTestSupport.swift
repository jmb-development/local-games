import XCTest
import GameCore
@testable import WhoSaidIt

typealias Sim = GameSimulator<WhoSaidIt>

extension GameSimulator where G == WhoSaidIt {
    var active: [PlayerID] { state.active }

    /// Everyone still playing votes for `pack`.
    mutating func voteAll(_ pack: WhoSaidIt.Pack) throws {
        for p in state.active where state.phase == .packVote { try send(.votePack(pack), as: p) }
    }

    /// Everyone still playing answers (text names the author so tests can tell answers apart).
    mutating func answerAll(except skipped: Set<PlayerID> = []) throws {
        for p in state.active where state.phase == .writing && !skipped.contains(p) {
            try send(.submit("Answer from \(p.rawValue)"), as: p)
        }
    }

    /// Everyone guesses: right when `correct` says so, otherwise the first other player who isn't the writer.
    mutating func guessAll(correct: (PlayerID) -> Bool = { _ in true }) throws {
        guard state.phase == .guessing else { return }
        let author = state.answers[state.answerIndex].author
        for p in state.active where state.phase == .guessing {
            let wrong = state.active.first { $0 != p && $0 != author } ?? author
            let target = p == author ? (state.active.first { $0 != p })! : (correct(p) ? author : wrong)
            try send(.guess(target), as: p)
        }
    }

    mutating func readyAll() throws {
        let phase = state.phase
        for p in state.active where state.phase == phase && (phase == .reveal || phase == .roundEnd) {
            try send(.ready, as: p)
        }
    }

    /// Plays the whole match with everyone acting promptly and guessing right.
    mutating func playToEnd(pack: WhoSaidIt.Pack = .catchUp, maxSteps: Int = 500) throws {
        var steps = 0
        while state.phase != .gameOver && steps < maxSteps {
            steps += 1
            switch state.phase {
            case .packVote: try voteAll(pack)
            case .writing: try answerAll()
            case .guessing: try guessAll()
            case .reveal, .roundEnd: try readyAll()
            case .gameOver: break
            }
        }
    }

    /// The writer of the answer on screen.
    var currentAuthor: PlayerID? {
        guard state.phase == .guessing || state.phase == .reveal, state.answers.indices.contains(state.answerIndex)
        else { return nil }
        return state.answers[state.answerIndex].author
    }
}

/// Asserts that `action` from `player` is rejected and leaves the state untouched.
func assertRejected(_ sim: inout Sim, _ action: WhoSaidIt.Action, as player: PlayerID,
                    file: StaticString = #filePath, line: UInt = #line) {
    let before = sim.state
    XCTAssertThrowsError(try sim.send(action, as: player), file: file, line: line) { error in
        XCTAssertTrue(error is GameError, "\(error)", file: file, line: line)
    }
    XCTAssertEqual(sim.state, before, "state changed after a rejected \(action)", file: file, line: line)
}
