import XCTest
import GameCore
@testable import Networking

/// The direct link's bytes: frames cut out of a TCP stream, the hello, what a host advertises, and the retry numbers.
final class DirectLinkWireTests: XCTestCase {
    private let ava = PeerID("Ava#1234")
    private let key = Data(repeating: 7, count: DirectHello.keySize)

    // MARK: Frames

    func testFramesSurviveAnySplitOfTheStream() throws {
        let frames = [DirectHello(peer: ava, key: key).frame, DirectFrame(.data, Data("hi".utf8)), DirectFrame(.data),
                      DirectFrame(.data, Data((0..<300).map { UInt8($0 % 256) })), DirectFrame(.bye)]
        let stream = frames.reduce(into: Data()) { $0.append($1.encoded) }
        for piece in [1, 2, 3, 5, 64, stream.count] {
            var reader = DirectFrameReader()
            var out: [DirectFrame] = []
            var rest = stream[...]
            while !rest.isEmpty {
                out += try reader.append(rest.prefix(piece))   // a slice, whose indices don't start at zero
                rest = rest.dropFirst(piece)
            }
            XCTAssertEqual(out, frames, "in pieces of \(piece)")
            XCTAssertEqual(reader.pendingBytes, 0)
        }
    }

    func testAHalfArrivedFrameWaitsForTheRest() throws {
        var reader = DirectFrameReader()
        let whole = DirectFrame(.data, Data("pancake".utf8)).encoded
        XCTAssertEqual(try reader.append(whole.dropLast()), [])
        XCTAssertEqual(reader.pendingBytes, whole.count - 1)
        XCTAssertEqual(try reader.append(whole.suffix(1)), [DirectFrame(.data, Data("pancake".utf8))])
    }

    func testAStreamThatIsNotOursIsRefused() {
        var reader = DirectFrameReader()
        XCTAssertThrowsError(try reader.append(Data("GET / HTTP/1.1".utf8))) {
            XCTAssertEqual($0 as? DirectFrameError, .unknownKind(UInt8(ascii: "G")))
        }
        var huge = DirectFrameReader()   // refused from the header alone, before anything is buffered for it
        XCTAssertThrowsError(try huge.append(Data([DirectFrameKind.data.rawValue, 0xFF, 0xFF, 0xFF, 0xFF]))) {
            XCTAssertEqual($0 as? DirectFrameError, .tooLarge(0xFFFF_FFFF))
        }
    }

    // MARK: Hello

    func testHelloNamesThePhoneAndCarriesItsKey() throws {
        let hello = try XCTUnwrap(DirectHello(DirectHello(peer: ava, key: key).frame))
        XCTAssertEqual(hello.peerID, ava)
        XCTAssertEqual(hello.key, key)
    }

    func testAHelloThisBuildCannotUseIsRefused() {
        XCTAssertNil(DirectHello(DirectHello(peer: ava, key: key, version: DirectHello.currentVersion + 1).frame), "newer")
        XCTAssertNil(DirectHello(DirectFrame(.hello, Data(#"{"version":1,"peer":"Ava#1234"}"#.utf8))),
                     "the unencrypted test builds")
        XCTAssertNil(DirectHello(DirectHello(peer: ava, key: key.dropLast()).frame), "a key of the wrong size")
        XCTAssertNil(DirectHello(DirectHello(peer: PeerID(""), key: key).frame), "nobody")
        XCTAssertNil(DirectHello(DirectFrame(.data, DirectHello(peer: ava, key: key).frame.payload)), "not a hello")
        XCTAssertNil(DirectHello(DirectFrame(.hello, Data("?".utf8))), "garbage")
    }

    // MARK: Advertising

    func testAHostIsReadBackFromWhatItAdvertises() {
        let txt = DirectAdvert.txt(peer: ava, sessionName: "Ava's game", rejoinToken: "abc")
        XCTAssertEqual(DirectAdvert.host(txt: txt),
                       DiscoveredHost(peer: ava, sessionName: "Ava's game", rejoinToken: "abc"))
        XCTAssertNil(DirectAdvert.host(txt: txt, local: ava), "a phone never lists its own game")
        XCTAssertNil(DirectAdvert.host(txt: ["name": "A printer"]), "another app")
        for claim in [HostClaim(isFirm: true, term: 12, peer: ava), HostClaim(isFirm: false, term: 0, peer: ava)] {
            let txt = DirectAdvert.txt(peer: ava, sessionName: "g", rejoinToken: "abc", claim: claim)
            XCTAssertEqual(DirectAdvert.host(txt: txt)?.claim, claim)
        }
        XCTAssertEqual(DirectAdvert.host(txt: txt.merging(["claim": "x+"]) { $1 })?.claim,
                       HostClaim(isFirm: false, term: 0, peer: ava), "an unreadable claim is the lowest one")
    }

    // MARK: Retries

    func testJoiningTriesThreeTimesWithGrowingPauses() {
        let policy = InviteRetryPolicy.standard
        let pauses = (1...policy.maxAttempts).map { policy.delay(afterFailedAttempt: $0) }
        XCTAssertEqual(pauses.count, 3)
        XCTAssertNil(pauses[2], "out of attempts")
        XCTAssertLessThan(pauses[0] ?? 9, pauses[1] ?? 0)
        XCTAssertNil(policy.delay(afterFailedAttempt: 0))
        XCTAssertNil(InviteRetryPolicy(maxAttempts: 0).delay(afterFailedAttempt: 1), "always one attempt, never a loop")
    }

    /// A listener or browser that iOS shut comes back quickly, and keeps being tried without hammering the radio.
    func testAFailedRadioIsRestartedSoonAndThenSteadily() {
        let pauses = (1...40).map(DirectLinkService.discoveryRestartDelay(afterFailures:))
        XCTAssertLessThanOrEqual(pauses[0], 1)
        XCTAssertEqual(pauses, pauses.sorted())
        XCTAssertLessThanOrEqual(pauses[39], 5, "far inside the time a dropped seat is held")
    }
}
