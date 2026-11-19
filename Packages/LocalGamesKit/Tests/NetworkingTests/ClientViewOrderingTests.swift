import XCTest
import GameCore
import TicTacToe
@testable import Networking

/// Drives a `ClientSession` from a hand-written fake host to check view sequencing.
@MainActor
final class ClientViewOrderingTests: XCTestCase {
    func testStaleAndOutOfOrderViewsAreDropped() async throws {
        let net = InMemoryNetwork(peerCount: 2)
        let fakeHost = net[0]
        fakeHost.recordsEvents = true
        fakeHost.start()
        let people = testPlayers(2)
        let client = ClientSession(transport: net[1], me: people[1], games: allTestGames)
        let clientPeer = net[1].localPeer
        guard case let .hello(info, _)? = messages(in: fakeHost).first else { return XCTFail("expected hello") }
        XCTAssertEqual(info.id, people[1].id)

        let lobby = LobbyState(sessionName: "Fake", hostID: people[0].id, players: people)
        try sendRaw(.welcome(lobby), from: fakeHost, to: clientPeer)
        XCTAssertTrue(client.hasJoined)

        let runtime = HostRuntime<TicTacToe>(players: people, seed: 1)
        try sendRaw(.startGame(gameID: "tic-tac-toe", seed: 1, players: people), from: fakeHost, to: clientPeer)
        XCTAssertEqual(client.phase, .starting)
        try sendRaw(.initialViews(publicView: runtime.publicViewData(),
                                  privateView: runtime.privateViewData(for: people[1].id), seq: 10),
                    from: fakeHost, to: clientPeer)
        let ctx = try XCTUnwrap(client.phase.runtime as? GameViewContext<TicTacToe>)
        let baseline = ctx.updateCount

        func view(_ cell: Int) throws -> Data {
            var pv = TicTacToe.publicView(runtime.state)
            pv.board[cell] = .x
            return try GameCoding.encode(pv)
        }
        try sendRaw(.publicView(view(4), seq: 9), from: fakeHost, to: clientPeer, mode: .unreliable)
        XCTAssertNil(ctx.publicView.board[4], "older than the initial views")
        try sendRaw(.publicView(view(4), seq: 12), from: fakeHost, to: clientPeer, mode: .unreliable)
        XCTAssertEqual(ctx.publicView.board[4], .x)
        try sendRaw(.publicView(view(0), seq: 11), from: fakeHost, to: clientPeer, mode: .unreliable)
        XCTAssertNil(ctx.publicView.board[0], "out of order: dropped")
        XCTAssertEqual(ctx.updateCount, baseline + 1)
        try sendRaw(.privateView(Data("{\"mark\":\"O\"}".utf8), seq: 11), from: fakeHost, to: clientPeer)
        XCTAssertEqual(ctx.updateCount, baseline + 2, "private views are sequenced separately")
        try sendRaw(.privateView(Data("{}".utf8), seq: 11), from: fakeHost, to: clientPeer)
        XCTAssertEqual(ctx.privateView.mark, .o)

        // Actions carry an increasing seq.
        ctx.send(.place(1))
        ctx.send(.place(2))
        let seqs = messages(in: fakeHost).compactMap { msg -> Int? in
            if case let .action(_, seq) = msg { return seq }
            return nil
        }
        XCTAssertEqual(seqs, [1, 2])

        // Views from the old match are ignored once it is over; garbage views don't crash.
        try sendRaw(.publicView(Data("junk".utf8), seq: 50), from: fakeHost, to: clientPeer)
        XCTAssertEqual(client.phase.kind, .playing)
        try sendRaw(.gameOver(GameResult(standings: [], headline: "Done")), from: fakeHost, to: clientPeer)
        XCTAssertEqual(client.phase.result?.headline, "Done")
        try sendRaw(.publicView(view(8), seq: 60), from: fakeHost, to: clientPeer)
        XCTAssertNil(ctx.publicView.board[8])
        ctx.send(.place(3))
        XCTAssertEqual(messages(in: fakeHost).filter { if case .action = $0 { return true } else { return false } }.count, 2,
                       "a finished runtime can't send")
        try sendRaw(.returnToLobby, from: fakeHost, to: clientPeer)
        XCTAssertEqual(client.phase, .lobby)
        try sendRaw(.initialViews(publicView: Data(), privateView: Data(), seq: 99), from: fakeHost, to: clientPeer)
        XCTAssertEqual(client.phase, .lobby, "initialViews without startGame is ignored")
    }
}
