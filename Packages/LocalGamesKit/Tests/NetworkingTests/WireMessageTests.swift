import XCTest
import GameCore
@testable import Networking

final class WireMessageTests: XCTestCase {
    let ava = PlayerInfo(id: PlayerID("ava"), name: "Ava", avatar: "hare.fill", colorIndex: 2)
    let ben = PlayerInfo(id: PlayerID("ben"), name: "Ben", avatar: "tortoise.fill", colorIndex: 1)

    var allCases: [WireMessage] {
        let lobby = LobbyState(sessionName: "Table", hostID: ava.id, players: [ava, ben], selectedGameID: "tic-tac-toe",
                               maxPlayers: 6, isGameInProgress: true)
        let result = GameResult.winner(ava.id, among: [ava.id, ben.id], headline: "Ava wins!")
        return [
            .hello(ava),
            .welcome(lobby),
            .lobby(LobbyState(sessionName: "Empty", hostID: ava.id, players: [ava])),
            .kicked(reason: "Bye"),
            .startGame(gameID: "tic-tac-toe", seed: .max, players: [ava, ben]),
            .initialViews(publicView: Data("{\"a\":1}".utf8), privateView: Data([0, 1, 255]), seq: 7),
            .action(Data("{\"place\":{\"_0\":4}}".utf8), seq: 3),
            .publicView(Data("pub".utf8), seq: 12),
            .privateView(Data(), seq: 13),
            .actionRejected(message: "It's not your turn"),
            .effect(.announce("Hi")),
            .effect(.haptic(.success, players: [ben.id])),
            .effect(.scheduleTick(after: 1.5)),
            .gameOver(result),
            .returnToLobby,
            .ping(42),
            .pong(UInt64.max),
            .goodbye,
            .standIn(HostSnapshot(term: 2, viewSeq: 9, match: .init(gameID: "chess", seed: 4, players: [ava, ben],
                                                                    active: [ben.id], state: Data("{}".utf8),
                                                                    tickDelay: 1.5, tickWaited: 0.5))),
            .takeOver,
            .hostMoved,
        ]
    }

    func testEveryCaseRoundTrips() throws {
        let cases = allCases
        XCTAssertEqual(Set(cases.map(\.kind)).count, 19, "every WireMessage case is covered")
        for message in cases {
            let data = try WireCodec.encode(message)
            XCTAssertEqual(try WireCodec.decode(data), message, "\(message.kind)")
        }
    }

    func testEnvelopeIsVersioned() throws {
        let data = try WireCodec.encode(.ping(1))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["v"] as? Int, WireEnvelope.currentVersion)
        XCTAssertNotNil(json["body"])
    }

    func testVersionMismatchIsDetectedBeforeTheBody() throws {
        let future = Data("{\"v\":99,\"body\":{\"teleport\":{}}}".utf8)
        XCTAssertThrowsError(try WireCodec.decode(future)) { error in
            XCTAssertEqual(error as? WireError, .versionMismatch(remote: 99))
        }
        let old = try GameCoding.encode(WireEnvelope(.ping(1), version: 0))
        XCTAssertThrowsError(try WireCodec.decode(old)) { error in
            XCTAssertEqual(error as? WireError, .versionMismatch(remote: 0))
        }
    }

    func testGarbageThrowsDecodingError() {
        XCTAssertThrowsError(try WireCodec.decode(Data("nonsense".utf8))) { XCTAssertTrue($0 is DecodingError) }
        XCTAssertThrowsError(try WireCodec.decode(Data("{\"v\":\(WireEnvelope.currentVersion),\"body\":{\"nope\":{}}}".utf8))) {
            XCTAssertTrue($0 is DecodingError)
        }
    }

    func testPeerIDCodingAndDisplayName() throws {
        let peer = PeerID("Ava's iPhone#k3f9")
        XCTAssertEqual(peer.displayName, "Ava's iPhone")
        XCTAssertEqual(String(decoding: try GameCoding.encode(peer), as: UTF8.self), "\"Ava's iPhone#k3f9\"")
        XCTAssertEqual(try GameCoding.decode(PeerID.self, from: GameCoding.encode(peer)), peer)
        let made = PeerID.make(displayName: "Ben")
        XCTAssertEqual(made.displayName, "Ben")
        XCTAssertEqual(made.rawValue.count, "Ben#".count + 4)
        XCTAssertNotEqual(PeerID.make(displayName: "Ben", suffixLength: 12), PeerID.make(displayName: "Ben", suffixLength: 12))
        XCTAssertEqual(PeerID("plain").displayName, "plain")
    }
}

final class LobbyStateTests: XCTestCase {
    func testFreeColorIndexPrefersRequestThenMostDistinctFree() {
        var lobby = LobbyState(sessionName: "T", hostID: PlayerID("a"), players: [
            PlayerInfo(id: PlayerID("a"), name: "A", colorIndex: 0),
            PlayerInfo(id: PlayerID("b"), name: "B", colorIndex: 2),
        ])
        XCTAssertEqual(lobby.freeColorIndex(preferred: 5), 5)
        let distinct = PaletteVision.mostDistinctFreeIndex(taken: [0, 2])
        XCTAssertNotNil(distinct)
        XCTAssertFalse([0, 2].contains(distinct!))
        XCTAssertEqual(lobby.freeColorIndex(preferred: 2), distinct)
        XCTAssertEqual(lobby.freeColorIndex(preferred: nil), distinct)
        XCTAssertEqual(lobby.freeColorIndex(preferred: 99), distinct)
        lobby.players = (0..<PlayerPalette.count).map { PlayerInfo(id: PlayerID("\($0)"), name: "P", colorIndex: $0) }
        XCTAssertTrue((0..<PlayerPalette.count).contains(lobby.freeColorIndex(preferred: 3)))
    }

    func testHelpers() {
        let a = PlayerInfo(id: PlayerID("a"), name: "A")
        let lobby = LobbyState(sessionName: "T", hostID: a.id, players: [a], maxPlayers: 1)
        XCTAssertEqual(lobby.host, a)
        XCTAssertTrue(lobby.isFull)
        XCTAssertNil(lobby.player(PlayerID("zz")))
        XCTAssertFalse(lobby.isGameInProgress)
    }
}
