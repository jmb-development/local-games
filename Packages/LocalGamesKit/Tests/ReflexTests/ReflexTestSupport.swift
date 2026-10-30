import XCTest
import GameCore
@testable import Reflex

typealias Sim = GameSimulator<Reflex>

/// A clock the tests move by hand, so reaction-time labels are deterministic.
final class FakeClock {
    var now: Double = 1_000
}

/// Base class: installs a fake host clock for every test and restores the real one afterwards.
class ReflexTestCase: XCTestCase {
    var clock = FakeClock()
    private var savedClock: (() -> Double)?

    override func setUp() {
        super.setUp()
        savedClock = Reflex.clock
        let c = FakeClock()
        clock = c
        Reflex.clock = { c.now }
    }

    override func tearDown() {
        if let savedClock { Reflex.clock = savedClock }
        super.tearDown()
    }

    /// The first seed whose match opens with `game`.
    func seed(firstGame game: Reflex.MicroGame, players: Int = 3) -> UInt64 {
        for seed in UInt64(1)...5_000 where Reflex.initialState(players: .sample(players), seed: seed).plan[0] == game {
            return seed
        }
        XCTFail("No seed opens with \(game)")
        return 1
    }

    /// A simulator whose first round is `game`, moved past the intro into `.play`.
    /// Green Light is still red and Simon is still showing the sequence unless `live` is true.
    func simInPlay(_ game: Reflex.MicroGame, players: Int = 3, live: Bool = true,
                   file: StaticString = #filePath, line: UInt = #line) throws -> Sim {
        var sim = Sim(playerCount: players, seed: seed(firstGame: game, players: players))
        XCTAssertEqual(sim.state.phase, .intro, file: file, line: line)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.state.phase, .play, file: file, line: line)
        if live && !sim.state.isLive { try sim.fireScheduledTick() }
        if live { XCTAssertTrue(sim.state.isLive, file: file, line: line) }
        return sim
    }

    /// The action that answers the current round correctly (nil for Tap Frenzy, which has no answer).
    func correctAction(_ sim: Sim) -> Reflex.Action? {
        switch sim.state.spec {
        case .greenLight: return .tap
        case let .oddOneOut(grid): return .choose(grid.oddIndex)
        case let .quickMath(problem): return .choose(problem.correctIndex!)
        case let .colourWord(card): return .choose(card.correctIndex!)
        case .tapFrenzy: return nil
        case let .simon(sequence): return .sequence(sequence)
        }
    }

    /// An action that is legal for the round but wrong.
    func wrongAction(_ sim: Sim) -> Reflex.Action? {
        switch sim.state.spec {
        case .greenLight: return nil
        case let .oddOneOut(grid): return .choose((grid.oddIndex + 1) % Reflex.gridCellCount)
        case let .quickMath(problem): return .choose((problem.correctIndex! + 1) % problem.options.count)
        case let .colourWord(card): return .choose((card.correctIndex! + 1) % card.options.count)
        case .tapFrenzy: return nil
        case let .simon(sequence): return .sequence(sequence.map { ($0 + 1) % Reflex.simonPadCount })
        }
    }

    /// Plays the current round from its intro: players answer correctly in `order` (Tap Frenzy: descending
    /// tap counts in that order), then the results timer fires. Players not in `order` do nothing.
    func playRound(_ sim: inout Sim, order: [PlayerID], file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(sim.state.phase, .intro, file: file, line: line)
        try sim.fireScheduledTick()
        if !sim.state.isLive { try sim.fireScheduledTick() }            // green light / Simon show
        XCTAssertTrue(sim.state.isLive, file: file, line: line)
        if let answer = correctAction(sim) {
            for player in order { try sim.send(answer, as: player) }
        } else {
            for (i, player) in order.enumerated() { try sim.send(.tapProgress(60 - i), as: player) }
        }
        if sim.state.phase == .play { try sim.fireScheduledTick() }      // round timer
        XCTAssertEqual(sim.state.phase, .results, file: file, line: line)
        try sim.fireScheduledTick()
    }

    func json<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try GameCoding.encode(value), as: UTF8.self)
    }

    func assertThrows(_ message: String, file: StaticString = #filePath, line: UInt = #line,
                      _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            guard let gameError = error as? GameError else {
                return XCTFail("Expected GameError, got \(error)", file: file, line: line)
            }
            XCTAssertTrue(gameError.message.contains(message),
                          "“\(gameError.message)” does not contain “\(message)”", file: file, line: line)
        }
    }
}
