#if canImport(CryptoKit)
import XCTest
import GameCore
@testable import Networking

/// The direct link's encryption: two phones that swapped hellos understand each other, and nobody else does.
final class DirectLinkSecurityTests: XCTestCase {
    private let move = DirectFrame(.data, Data("b2-b4, and a secret".utf8))

    private func pair() throws -> (client: DirectSecureChannel, host: DirectSecureChannel) {
        let client = DirectHandshake(peer: PeerID("Ben#1")), host = DirectHandshake(peer: PeerID("Ava#1"))
        return (try client.channel(as: .client, theirs: host.hello), try host.channel(as: .host, theirs: client.hello))
    }

    func testBothSidesUnderstandEachOther() throws {
        var (client, host) = try pair()
        for i in 0..<300 {   // past one byte of frame counter
            let up = DirectFrame(.data, Data("up \(i)".utf8)), down = DirectFrame(.data, Data("down \(i)".utf8))
            XCTAssertEqual(try host.open(client.seal(up)), up)
            XCTAssertEqual(try client.open(host.seal(down)), down)
        }
        XCTAssertEqual(try host.open(client.seal(DirectFrame(.bye))), DirectFrame(.bye), "an empty frame too")
    }

    func testNothingReadableIsSent() throws {
        var (client, _) = try pair()
        let first = try client.seal(move), second = try client.seal(move)
        XCTAssertNil(first.payload.range(of: Data("secret".utf8)))
        XCTAssertNotEqual(first.payload, second.payload, "the same message never looks the same twice")
        XCTAssertEqual(first.payload.count, move.payload.count + DirectSecureChannel.overhead)
    }

    func testAChangedRepeatedOrMovedFrameIsRefused() throws {
        var (client, host) = try pair()
        var changed = try client.seal(move)
        changed.payload[changed.payload.startIndex] ^= 1
        XCTAssertThrowsError(try host.open(changed))

        (client, host) = try pair()
        XCTAssertThrowsError(try host.open(DirectFrame(.bye, client.seal(move).payload)), "another kind")

        (client, host) = try pair()
        let sealed = try client.seal(move)
        _ = try host.open(sealed)
        XCTAssertThrowsError(try host.open(sealed), "repeated")

        (client, host) = try pair()
        _ = try client.seal(move)
        XCTAssertThrowsError(try host.open(client.seal(move)), "one is missing before it")

        (client, host) = try pair()
        XCTAssertThrowsError(try client.open(client.seal(move)), "sent back to its sender")
        XCTAssertThrowsError(try host.open(move), "never encrypted")
        XCTAssertThrowsError(try host.open(DirectFrame(.bye)), "too short")
    }

    func testAnotherLinkCannotReadIt() throws {
        var (client, _) = try pair()
        var (_, stranger) = try pair()
        XCTAssertThrowsError(try stranger.open(client.seal(move)))
    }

    func testAChangedHelloLeadsNowhere() throws {
        let client = DirectHandshake(peer: PeerID("Ben#1")), host = DirectHandshake(peer: PeerID("Ava#1"))
        let sent = try XCTUnwrap(DirectHello(client.hello))
        let renamed = DirectHello(peer: PeerID("Bob#1"), key: sent.key).frame   // the name changed on the way
        var c = try client.channel(as: .client, theirs: host.hello), h = try host.channel(as: .host, theirs: renamed)
        XCTAssertThrowsError(try h.open(c.seal(move)))
        XCTAssertThrowsError(try host.channel(as: .host, theirs: move), "not a hello")
    }
}
#endif
