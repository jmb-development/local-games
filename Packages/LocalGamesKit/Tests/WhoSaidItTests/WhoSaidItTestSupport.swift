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

    /// Everyone picks a writer for every card they didn't write and haven't picked for yet: the right one when `correct` says so, otherwise
    /// the first other player still in who didn't write it. Ends the guessing phase.
    mutating func guessAll(correct: (PlayerID, WhoSaidIt.Answer) -> Bool = { _, _ in true }) throws {
        guard state.phase == .guessing else { return }
        let answers = state.answers
        for p in state.active {
            for card in answers where state.phase == .guessing && !card.authors.contains(p)
                && state.guesses[p]?[card.id] == nil {
                try send(.guess(answer: card.id, writer: pick(for: card, by: p, correct: correct(p, card))), as: p)
            }
        }
    }

    /// The writer `guesser` picks for `card`: a writer when `correct`, else someone still in who didn't write it.
    func pick(for card: WhoSaidIt.Answer, by guesser: PlayerID, correct: Bool) -> PlayerID {
        let writer = card.authors.first { state.active.contains($0) } ?? card.author
        if correct { return writer }
        return state.active.first { $0 != guesser && !card.authors.contains($0) } ?? writer
    }

    /// Only `writers` answer; everyone else skips.
    mutating func answerOnly(_ writers: [PlayerID]) throws {
        for p in state.active where state.phase == .writing {
            if writers.contains(p) { try send(.submit("Answer from \(p.rawValue)"), as: p) } else { try send(.pass, as: p) }
        }
    }

    /// Answers (if writing), guesses every card, then taps Next through every reveal: ends at the round summary
    /// (or the end of the match).
    mutating func playRound() throws {
        if state.phase == .writing { try answerAll() }
        try guessAll()
        while state.phase == .reveal { try readyAll() }
    }

    mutating func readyAll() throws {
        let phase = state.phase
        for p in state.active where state.phase == phase && (phase == .reveal || phase == .roundEnd) {
            try send(.ready, as: p)
        }
    }

    /// The final scores are up (no result yet, and one on its way); then the results come.
    mutating func seeFinalScores(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(state.phase, .gameOver, file: file, line: line)
        XCTAssertNil(result, "results wait for the final scores", file: file, line: line)
        XCTAssertEqual(scheduledTick, WhoSaidIt.Timing.finalScores, file: file, line: line)
        try fireScheduledTick()
        XCTAssertNotNil(result, file: file, line: line)
    }

    /// Plays the whole match, results included, with everyone acting promptly and guessing right.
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
        try seeFinalScores()
    }

    /// The writer of the answer being revealed.
    var currentAuthor: PlayerID? {
        guard state.phase == .reveal, state.answers.indices.contains(state.answerIndex) else { return nil }
        return state.answers[state.answerIndex].author
    }
}

/// Asserts that `action` from `player` is rejected and leaves the state untouched.
extension GameSimulator where G == WhoSaidIt {
    /// The card `player` wrote this round.
    func card(by player: PlayerID) -> WhoSaidIt.Answer? { state.answers.first { $0.authors.contains(player) } }
}

func assertRejected(_ sim: inout Sim, _ action: WhoSaidIt.Action, as player: PlayerID,
                    file: StaticString = #filePath, line: UInt = #line) {
    let before = sim.state
    XCTAssertThrowsError(try sim.send(action, as: player), file: file, line: line) { error in
        XCTAssertTrue(error is GameError, "\(error)", file: file, line: line)
    }
    XCTAssertEqual(sim.state, before, "state changed after a rejected \(action)", file: file, line: line)
}
