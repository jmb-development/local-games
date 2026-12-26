import XCTest
import GameCore
import GameCatalog
import Chess
import MemoryMatch
import WhoSaidIt
@testable import AppUI
@testable import Networking

/// A finished match stays up for a moment (Chess's final position, Who Said It?'s final scores, Memory Match's
/// cleared board) before the results. Someone who leaves then doesn't change who won: whole phones, so what the
/// host itself does when too few are left (`HostSession.playerLeftMatch`) is part of it.
@MainActor
final class LeavingOverTheEndTests: XCTestCase {
    private var room: FakeRadioRoom!

    private func table(_ names: [String], game: String) throws -> [FakePhone] {
        room = FakeRadioRoom()
        let clock = ManualBotClock()
        let phones = names.map { FakePhone($0, in: room, clock: clock) }
        phones[0].hostGame(game)
        for phone in phones.dropFirst() { XCTAssertTrue(phone.join(), "\(phone.name) joins") }
        let host = try XCTUnwrap(phones[0].host)
        XCTAssertTrue(host.startGame(seed: 7), host.startBlockedReason ?? "")
        room.settle()
        for phone in phones { XCTAssertTrue(phone.isPlaying, "\(phone.name) plays") }
        return phones
    }

    private func context<G: GameDefinition>(_ phone: FakePhone, _ game: G.Type) throws -> GameViewContext<G> {
        try XCTUnwrap(phone.session?.phase.runtime as? GameViewContext<G>, phone.name)
    }

    /// Leaves on purpose; a host hands the game to the stand-in.
    private func leave(_ phone: FakePhone) {
        if phone.host != nil { phone.model.leaveToStandIn() } else { phone.model.leaveSession() }
        room.settle()
    }

    private func result(_ phone: FakePhone) -> GameResult? {
        guard case let .gameOver(_, result)? = phone.session?.phase else { return nil }
        return result
    }

    // MARK: Chess

    /// Ends a game between two phones by `end`, then the winner's or the loser's phone leaves (for a draw: White's or
    /// Black's), as host or as guest. Returns the phone that stayed and the winner the board shows.
    private func leaveAfterChess(leaverPlaysWhite: Bool, leaverHosts: Bool,
                                 _ end: (_ white: GameViewContext<Chess>, _ black: GameViewContext<Chess>) -> Void)
        throws -> (stayed: FakePhone, white: PlayerID, black: PlayerID) {
        let phones = try table(["Ava", "Ben"], game: "chess")
        // Who plays White is drawn: start again until it is the phone this case needs.
        let host = try XCTUnwrap(phones[0].host)
        let wantsWhite = leaverPlaysWhite == leaverHosts ? phones[0].id : phones[1].id
        var seed: UInt64 = 1
        while try context(phones[0], Chess.self).publicView.seats[0] != wantsWhite {
            host.returnToLobby()
            room.settle()
            XCTAssertTrue(host.startGame(seed: seed))
            room.settle()
            seed += 1
        }
        let seats = try context(phones[0], Chess.self).publicView.seats
        let white = try XCTUnwrap(phones.first { $0.id == seats[0] }), black = try XCTUnwrap(phones.first { $0.id == seats[1] })
        end(try context(white, Chess.self), try context(black, Chess.self))
        for phone in phones {
            XCTAssertTrue(phone.isPlaying, "the final position is still up")
            XCTAssertNotNil(try context(phone, Chess.self).publicView.outcome)
        }
        let leaver = leaverHosts ? phones[0] : phones[1], stayed = leaverHosts ? phones[1] : phones[0]
        XCTAssertEqual(leaver.id == white.id, leaverPlaysWhite)
        leave(leaver)
        XCTAssertNotNil(stayed.host)
        return (stayed, white.id, black.id)
    }

    private func forEveryLeaver(_ body: (_ playsWhite: Bool, _ hosts: Bool, _ what: String) throws -> Void) rethrows {
        for playsWhite in [true, false] {
            for hosts in [true, false] {
                try body(playsWhite, hosts, "\(playsWhite ? "White" : "Black") leaves as \(hosts ? "host" : "guest")")
            }
        }
    }

    func testLeavingAfterCheckmateDoesntChangeWhoWon() async throws {
        try forEveryLeaver { playsWhite, hosts, what in
            let (stayed, _, black) = try leaveAfterChess(leaverPlaysWhite: playsWhite, leaverHosts: hosts) { white, black in
                for (uci, player) in [("f2f3", white), ("e7e5", black), ("g2g4", white), ("d8h4", black)] {
                    player.send(.move(Move(uci: uci)!))
                    room.settle()
                }
            }
            XCTAssertEqual(result(stayed)?.winners, [black], what)
            XCTAssertTrue(result(stayed)?.headline.hasSuffix("wins by checkmate") ?? false, what)
        }
    }

    func testLeavingAfterResigningOrADrawDoesntWinIt() async throws {
        try forEveryLeaver { playsWhite, hosts, what in
            let resigned = try leaveAfterChess(leaverPlaysWhite: playsWhite, leaverHosts: hosts) { white, _ in
                white.send(.resign)
                room.settle()
            }
            XCTAssertEqual(result(resigned.stayed)?.winners, [resigned.black], what)

            let drawn = try leaveAfterChess(leaverPlaysWhite: playsWhite, leaverHosts: hosts) { white, black in
                white.send(.offerDraw)
                room.settle()
                black.send(.acceptDraw)
                room.settle()
            }
            XCTAssertEqual(result(drawn.stayed)?.headline, "Draw agreed", what)
            XCTAssertEqual(Set(result(drawn.stayed)?.winners ?? []), [drawn.white, drawn.black], what)
        }
    }

    // MARK: Who Said It?

    /// Cam wins, then everyone but one phone leaves over the final scores.
    func testLeavingOverTheFinalScoresKeepsTheWinner() async throws {
        for stays in 0..<2 {
            let phones = try table(["Ava", "Ben", "Cam"], game: "who-said-it")
            let (ava, ben, cam) = (phones[0], phones[1], phones[2])
            func everyone(_ action: (FakePhone) -> WhoSaidIt.Action) throws {
                for phone in phones {
                    try context(phone, WhoSaidIt.self).send(action(phone))
                    room.settle()
                }
            }
            func view() throws -> WhoSaidIt.PublicView { try context(ava, WhoSaidIt.self).publicView }
            try everyone { _ in .votePack(.family) }
            // Ava and Ben write; Cam knows who wrote both, and they each get the other's wrong.
            try everyone { $0.id == cam.id ? .pass : .submit($0.name) }
            for card in try view().cards {
                for phone in phones where phone.name != card.text {
                    let writer = card.text == ava.name ? ava.id : ben.id
                    try context(phone, WhoSaidIt.self).send(.guess(answer: card.id, writer: phone.id == cam.id ? writer : cam.id))
                    room.settle()
                }
            }
            for _ in 0..<40 where try view().phase != .gameOver {
                let writing = try view().phase == .writing
                try everyone { _ in writing ? .pass : .ready }
            }
            XCTAssertEqual(try view().phase, .gameOver)
            for phone in phones { XCTAssertTrue(phone.isPlaying, "the final scores are still up") }

            for phone in phones where phone.id != phones[stays].id { leave(phone) }
            XCTAssertEqual(result(phones[stays])?.winners, [cam.id], "\(phones[stays].name) stays")
            XCTAssertFalse(result(phones[stays])?.headline.contains("left") ?? true)
        }
    }

    // MARK: Memory Match

    /// Whoever clears the board wins, whoever leaves over it.
    func testLeavingOverTheClearedBoardKeepsTheWinner() async throws {
        for hostLeaves in [true, false] {
            for winnerLeaves in [true, false] {
                let phones = try table(["Ava", "Ben"], game: "memory-match")
                let host = try XCTUnwrap(phones[0].host)
                let leaver = phones[hostLeaves ? 0 : 1], stayed = phones[hostLeaves ? 1 : 0]
                let winner = winnerLeaves ? leaver : stayed
                func view() throws -> MemoryMatch.PublicView { try context(phones[0], MemoryMatch.self).publicView }
                func tiles() throws -> [MemoryMatch.Tile] {
                    try JSONDecoder().decode(MemoryMatch.State.self, from: try XCTUnwrap(host.debugStateData())).tiles
                }
                func flip(_ phone: FakePhone, where second: (MemoryMatch.Tile, MemoryMatch.Tile) -> Bool) throws {
                    let tiles = try tiles()
                    let a = try XCTUnwrap(tiles.indices.first { tiles[$0].matchedBy == nil })
                    let b = try XCTUnwrap(tiles.indices.first { $0 != a && tiles[$0].matchedBy == nil && second(tiles[a], tiles[$0]) })
                    for card in [a, b] {
                        try context(phone, MemoryMatch.self).send(.flip(card))
                        room.settle()
                    }
                }
                if try view().currentPlayer != winner.id {   // a miss gives the winner the turn
                    try flip(winnerLeaves ? stayed : leaver) { $0.symbol != $1.symbol }
                    host.debugFireScheduledTick()
                    room.settle()
                }
                for _ in 0..<20 where try !view().isComplete { try flip(winner) { $0.symbol == $1.symbol } }
                XCTAssertTrue(try view().isComplete)
                XCTAssertTrue(stayed.isPlaying, "the cleared board is still up")

                leave(leaver)
                // One player can go on with Memory Match, so the celebration may play out first.
                try XCTUnwrap(stayed.host).debugFireScheduledTick()
                room.settle()
                let what = "\(winnerLeaves ? "winner" : "loser") leaves as \(hostLeaves ? "host" : "guest")"
                XCTAssertEqual(result(stayed)?.winners, [winner.id], what)
                XCTAssertTrue(result(stayed)?.headline.hasSuffix("wins with 8 pairs!") ?? false, what)
            }
        }
    }
}
