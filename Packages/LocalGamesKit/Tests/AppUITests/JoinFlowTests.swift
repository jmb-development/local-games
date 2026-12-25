import XCTest
import Networking
@testable import AppUI

final class JoinFlowTests: XCTestCase {
    let ava = DiscoveredHost(peer: PeerID("Ava#aaaa"), sessionName: "Ava's game")
    let ben = DiscoveredHost(peer: PeerID("Ben#bbbb"), sessionName: "ben's table")

    func testHappyPath() {
        var flow = JoinFlow()
        XCTAssertEqual(flow.status, .browsing)
        XCTAssertNil(flow.host)
        XCTAssertTrue(flow.begin(ava))
        XCTAssertTrue(flow.isConnecting)
        XCTAssertFalse(flow.begin(ben), "a second tap while connecting is ignored")
        XCTAssertNil(flow.connected(to: ben.peer), "another peer connecting is not our host")
        XCTAssertEqual(flow.connected(to: ava.peer), ava)
        XCTAssertEqual(flow.status, .joined(ava))
        XCTAssertFalse(flow.begin(ben))
    }

    func testFailureAndRetry() {
        var flow = JoinFlow()
        XCTAssertNil(flow.retry())
        flow.fail("ignored while browsing")
        XCTAssertEqual(flow.status, .browsing)
        flow.begin(ava)
        flow.fail("Timed out")
        XCTAssertEqual(flow.failureMessage, "Timed out")
        XCTAssertEqual(flow.host, ava)
        XCTAssertEqual(flow.retry(), ava)
        let before = DiscoveredHost(peer: PeerID("Ava#1"), sessionName: "g", rejoinToken: "t")
        let after = DiscoveredHost(peer: PeerID("Ben#1"), sessionName: "g", rejoinToken: "t")
        var moved = JoinFlow()
        moved.begin(before)
        moved.fail("No answer")
        XCTAssertEqual(moved.retry(listed: [ava, after]), after, "the phone that hosts that game now")
        XCTAssertTrue(flow.isConnecting)
        flow.fail("Again")
        XCTAssertTrue(flow.begin(ben), "after a failure another host can be chosen")
        XCTAssertEqual(flow.host, ben)
        flow.cancel()
        XCTAssertEqual(flow.status, .browsing)
    }

    func testSortedHosts() {
        let c = DiscoveredHost(peer: PeerID("Zed#1"), sessionName: "Ava's game")
        XCTAssertEqual(JoinFlow.sorted([ben, c, ava]), [ava, c, ben])
    }
}
