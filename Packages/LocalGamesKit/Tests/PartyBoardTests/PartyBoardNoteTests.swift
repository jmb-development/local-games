import XCTest
import GameCore
@testable import PartyBoard

/// Notes read right on every phone.
final class PartyBoardNoteTests: XCTestCase {
    func testADuelReadsRightOnEveryPhone() throws {
        var t = Table(players: 3, seed: 5)
        let (a, b, c) = (t[0], t[1], t[2])
        let (an, bn) = (t.players[0].name, t.players[1].name)
        t.land(a, on: t.space(.duel))
        try t.pick(0, as: a)
        let names = { (id: PlayerID) in t.players.first { $0.id == id }?.name }
        XCTAssertEqual(t.view.happening(for: a, name: names).title, "Wait for it...")
        XCTAssertEqual(t.view.happening(for: c, name: names).title, "\(an) and \(bn) are duelling")
        t.advance(until: { $0.clock >= ($0.duel?.goAt ?? .infinity) }, limit: 5)
        XCTAssertEqual(t.view.happening(for: b, name: names).title, "Tap!")
        t.advance(0.6)
        try t.send(.draw(310), as: a)
        try t.send(.draw(450), as: b)
        let note = try XCTUnwrap(t.view.note)
        XCTAssertEqual(t.title(of: note, for: a), "You tapped in 0.31 s, \(bn) in 0.45 s")
        XCTAssertEqual(t.title(of: note, for: b), "\(an) tapped in 0.31 s, you in 0.45 s")
        let watcher = t.phrased(note, for: c)
        for line in watcher.lines + [watcher.title] {
            XCTAssertFalse(line.lowercased().contains("you"), "a bystander is never addressed: \(line)")
        }
    }

    func testWhoseReadsRight() {
        let names = [PlayerID("a"): "Ada", PlayerID("b"): "Ben"]
        func read(_ viewer: String?) -> String {
            PB.phrase("{A} stepped in {b's} jam trap", actor: PlayerID("a"), other: PlayerID("b"),
                      viewer: viewer.map { PlayerID($0) }) { names[$0] }
        }
        XCTAssertEqual(read("a"), "You stepped in Ben's jam trap")
        XCTAssertEqual(read("b"), "Ada stepped in your jam trap")
        XCTAssertEqual(read("c"), "Ada stepped in Ben's jam trap")
    }

    func testUnknownPlayersNeverShowRawIDs() {
        let text = PB.phrase("{A} rolled 3, {b} rolled 5", actor: PlayerID("zz-123"), other: PlayerID("yy-456"),
                             viewer: nil, name: { _ in nil })
        XCTAssertEqual(text, "A player rolled 3, a player rolled 5")
    }

    func testResultCountsGoldenSpoonsWithInformativeDetails() throws {
        var t = Table(players: 2)
        t.state.racers[t[0]]?.spoons = 2
        t.state.racers[t[0]]?.minigameWins = 3
        PB.finish(&t.state, reason: .completed)
        let result = try XCTUnwrap(t.result)
        XCTAssertEqual(result.scoreUnit, PB.spoonUnit)
        let top = try XCTUnwrap(result.standings.first)
        XCTAssertEqual(top.playerID, t[0])
        XCTAssertEqual(top.detail, "\(PB.startingCrumbs) crumbs, 3 minigames won")
    }
}

/// Whole matches, so in the slow tier (`scripts/test.sh`).
final class PartyBoardNoteSoakTests: XCTestCase {
    /// Everything said in a lot of matches: no template left over, no raw ids, no "You's", and short enough to read
    /// while it shows.
    @MainActor func testEverythingSaidInAMatchReads() async throws {
        var said: [PB.Moment: String] = [:]
        for seed in 1...8 as ClosedRange<UInt64> {
            let arena = BotArena<PartyBoard>(skills: [.expert, .medium, .hard, .easy], seed: seed)
            var last = 0
            while arena.result == nil, arena.now < 3600 {
                arena.advance(by: 0.05)
                guard let note = arena.state.note, note.seq != last else { continue }
                last = note.seq
                for viewer in arena.ids.map(Optional.some) + [nil] {
                    let read = note.phrased(for: viewer) { arena.state.names[$0] }
                    for line in [read.title] + read.lines {
                        XCTAssertFalse(line.contains("{") || line.contains("}"), line)
                        XCTAssertFalse(line.contains("You's") || line.contains("you's"), line)
                        XCTAssertLessThanOrEqual(line.count, 60, line)
                        for id in arena.ids { XCTAssertFalse(line.contains(id.rawValue), line) }
                    }
                    said[note.moment] = read.title + " | " + read.lines.joined(separator: " | ")
                }
            }
        }
        for (moment, text) in said.sorted(by: { $0.key.rawValue < $1.key.rawValue }) { print("\(moment): \(text)") }
        let rare: Set<PB.Moment> = [.spoonTheft, .blocked]
        XCTAssertTrue(Set(said.keys).union(rare).isSuperset(of: PB.Moment.allCases), "never seen: \(Set(PB.Moment.allCases).subtracting(said.keys))")
    }
}
