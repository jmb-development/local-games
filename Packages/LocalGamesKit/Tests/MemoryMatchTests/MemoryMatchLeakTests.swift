import XCTest
import GameCore
@testable import MemoryMatch

/// Hidden information and payload size.
final class MemoryMatchLeakTests: XCTestCase {

    // MARK: - Hidden information

    /// The strongest form of "no leak": two deals that differ only in where the face-down pictures are produce
    /// byte-identical public views, at every step of real games.
    func testPublicViewDependsOnlyOnVisibleCards() throws {
        for (players, seed) in [(1, 71), (2, 72), (4, 73), (6, 74)] as [(Int, UInt64)] {
            var sim = GameSimulator<MemoryMatch>(playerCount: players, seed: seed)
            var checked = 0
            var turn = 0
            while sim.result == nil {
                try assertHiddenCardsDoNotMatter(sim)
                checked += 1
                turn += 1
                if sim.state.pendingFlipBack || sim.view.isComplete {
                    try sim.fireScheduledTick()
                } else if let p = sim.current {
                    // Alternate a miss, a single flip, and a match so every visible combination is covered.
                    if turn % 3 == 0, let (a, _) = sim.faceDownMismatch(), sim.state.faceUp.isEmpty {
                        try sim.send(.flip(a), as: p)
                    } else if let up = sim.state.faceUp.first {
                        let other = sim.state.tiles.indices.first {
                            $0 != up && sim.state.tiles[$0].matchedBy == nil && sim.state.tiles[$0].symbol != sim.state.tiles[up].symbol
                        }
                        let partner = sim.state.tiles.indices.first { $0 != up && sim.state.tiles[$0].symbol == sim.state.tiles[up].symbol }
                        try sim.send(.flip(turn % 2 == 0 ? (other ?? partner!) : partner!), as: p)
                    } else {
                        try sim.matchOne()
                    }
                }
                if turn > 400 { return XCTFail("game did not finish") }
            }
            XCTAssertGreaterThan(checked, 10)
        }
    }

    /// Nobody has secrets in Memory Match: every player's private view is the same empty object, so A's private
    /// view can never carry B's. Checked at every phase, including after hidden cards are rearranged.
    func testPrivateViewNeverCarriesAnotherPlayersSecrets() throws {
        for phase in MemoryMatchFuzzTests.Phase.allCases {
            let sim = try MemoryMatchFuzzTests.sim(at: phase, players: 4, seed: 75)
            let scrambled = Self.scrambleHiddenCards(sim.state)
            let empty = Data("{}".utf8)
            for player in sim.ids + [PlayerID("stranger")] {
                XCTAssertEqual(try GameCoding.encode(MemoryMatch.privateView(sim.state, for: player)), empty, "\(phase)")
                XCTAssertEqual(MemoryMatch.privateView(scrambled, for: player), MemoryMatch.privateView(sim.state, for: sim[0]))
            }
        }
    }

    func testThemeIconAndEventsNeverNameAHiddenPicture() throws {
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 76)
        try sim.missOne(fireTick: false)
        XCTAssertNil(sim.view.lastEvent?.symbol, "a miss names no picture")
        try sim.fireScheduledTick()
        try sim.matchOne()
        let event = try XCTUnwrap(sim.view.lastEvent)
        XCTAssertEqual(event.kind, .match)
        let shown = Set(sim.view.cells.compactMap(\.symbol))
        XCTAssertTrue(shown.contains(event.symbol ?? "-"), "a match event only names a picture that is on show")
        XCTAssertFalse(sim.state.tiles.map(\.symbol).contains(sim.view.themeSymbol))
    }

    // MARK: - Payload size and cost

    func testWorstCaseViewStaysSmall() throws {
        // On-device IDs look like "player-k3f9x2m7q8wd"; give everyone a long name too (names are not in the view).
        let players = (0..<6).map { i in
            PlayerInfo(id: PlayerID("player-\(String(repeating: "x", count: 11))\(i)"),
                       name: "A Very Long Player Name \(i)", avatar: "hare.fill", colorIndex: i)
        }
        var sim = GameSimulator<MemoryMatch>(players: players, seed: 77)
        let fresh = try GameCoding.encode(sim.view).count
        var largest = fresh
        while !sim.view.isComplete {
            if let p = sim.current {
                if sim.state.faceUp.isEmpty, let (a, b) = sim.faceDownMismatch(), sim.view.moves % 4 == 3 {
                    try sim.send(.flip(a), as: p)
                    try sim.send(.flip(b), as: p)
                    largest = max(largest, try GameCoding.encode(sim.view).count)
                    try sim.fireScheduledTick()
                } else {
                    try sim.matchOne()
                }
            }
            largest = max(largest, try GameCoding.encode(sim.view).count)
        }
        XCTAssertLessThan(fresh, 1_200, "30 face-down cards: \(fresh) bytes")
        XCTAssertLessThan(largest, 3_000, "a fully found 30-card board with 6 long IDs: \(largest) bytes")
        XCTAssertEqual(try GameCoding.encode(MemoryMatch.privateView(sim.state, for: players[0].id)).count, 2)
    }

    func testUnchangedStateEncodesToTheSameBytes() throws {
        // The host resends a view only when its bytes change, so a stale tick must not produce new bytes.
        var sim = GameSimulator<MemoryMatch>(playerCount: 3, seed: 78)
        let p = try XCTUnwrap(sim.current)
        try sim.send(.flip(0), as: p)
        let before = try GameCoding.encode(sim.view)
        try sim.tick(1.2)
        XCTAssertEqual(try GameCoding.encode(sim.view), before)
    }

    // MARK: - Helpers

    /// Asserts that rearranging the face-down pictures changes neither the public view nor its bytes.
    private func assertHiddenCardsDoNotMatter(_ sim: GameSimulator<MemoryMatch>, line: UInt = #line) throws {
        let scrambled = Self.scrambleHiddenCards(sim.state)
        let hidden = sim.state.tiles.indices.filter { sim.state.tiles[$0].matchedBy == nil && !sim.state.faceUp.contains($0) }
        let pictures = Set(hidden.map { sim.state.tiles[$0].symbol })
        if pictures.count > 1 {
            XCTAssertNotEqual(scrambled.tiles, sim.state.tiles, "the scramble must actually move pictures", line: line)
        }
        XCTAssertEqual(MemoryMatch.publicView(scrambled), sim.view, line: line)
        XCTAssertEqual(try GameCoding.encode(MemoryMatch.publicView(scrambled)), try GameCoding.encode(sim.view), line: line)
    }

    /// `state` with the pictures of every face-down, unfound card rotated one place (still two of each).
    static func scrambleHiddenCards(_ state: MemoryMatch.State) -> MemoryMatch.State {
        var copy = state
        let hidden = state.tiles.indices.filter { state.tiles[$0].matchedBy == nil && !state.faceUp.contains($0) }
        guard hidden.count > 1 else { return copy }
        for (k, index) in hidden.enumerated() {
            copy.tiles[index].symbol = state.tiles[hidden[(k + 1) % hidden.count]].symbol
        }
        return copy
    }
}
