import XCTest
import GameCore
@testable import Networking

/// Which of two phones hosting the same game goes on (`HostClaim`), and who may stand in for the host.
final class HostClaimTests: XCTestCase {
    private func claim(_ firm: Bool, _ term: Int, _ peer: String) -> HostClaim {
        HostClaim(isFirm: firm, term: term, peer: PeerID(peer))
    }

    func testFriendsCountMostThenTheLaterHost() {
        XCTAssertTrue(claim(true, 0, "Ava#1").outranks(claim(false, 3, "Ben#2")), "a host with friends there")
        XCTAssertTrue(claim(true, 1, "Ben#1").outranks(claim(true, 0, "Ava#2")), "the later host")
        XCTAssertTrue(claim(false, 1, "Ben#1").outranks(claim(false, 0, "Ava#2")))
    }

    /// Both phones have to reach the same answer, or neither (or both) would go on hosting.
    func testExactlyOneOfTwoClaimsWins() {
        let claims = [true, false].flatMap { firm in
            [0, 1, 2].flatMap { term in ["Ava#aa", "Ben#bb"].map { claim(firm, term, $0) } }
        }
        for a in claims {
            XCTAssertFalse(a.outranks(a))
            for b in claims where a.peer != b.peer { XCTAssertNotEqual(a.outranks(b), b.outranks(a), "\(a) \(b)") }
        }
        // On a call the same phone goes by "Player" until its hello: the name in front must not matter.
        XCTAssertFalse(claim(true, 1, "Player#aa").outranks(claim(true, 1, "Ava#aa")))
        XCTAssertFalse(claim(true, 1, "Player#aa").outranks(claim(true, 1, "Ava#bb")))
    }

    func testEachGameIsListedOnce() {
        func host(_ peer: String, _ token: String?, _ claim: HostClaim? = nil) -> DiscoveredHost {
            DiscoveredHost(peer: PeerID(peer), sessionName: "g", rejoinToken: token, claim: claim)
        }
        let old = host("Ava#1", "game", claim(false, 0, "Ava#1")), new = host("Ben#2", "game", claim(true, 1, "Ben#2"))
        let other = host("Dee#4", "another"), plain = host("Eli#5", nil), plain2 = host("Fay#6", nil)
        XCTAssertEqual(DiscoveredHost.oncePerGame([old, other, new, plain, plain2]), [other, new, plain, plain2])
        XCTAssertEqual(DiscoveredHost.oncePerGame([old]), [old])
        // A phone that died with friends there still looks best until it doesn't answer.
        let dead = host("Ava#1", "game", claim(true, 0, "Ava#1")), next = host("Ben#2", "game", claim(false, 1, "Ben#2"))
        XCTAssertEqual(DiscoveredHost.oncePerGame([dead, next]), [dead])
        XCTAssertEqual(DiscoveredHost.oncePerGame([dead, next], failures: [dead.claim: 1]), [next])
        XCTAssertEqual(DiscoveredHost.oncePerGame([dead, next], failures: [dead.claim: 1, next.claim: 1]), [dead])
    }

    /// A phone on 1.0 (on a call) can't host a game it didn't start, and isn't asked to follow one.
    @MainActor
    func testAnOlderPhoneIsNeverTheStandInAndIsToldTheGameEnded() async throws {
        let t = Table(clients: 2)
        XCTAssertNil(t.host.standIn, "neither says it can")
        t.host.lobby.gameVersions[t.clients[1].me.id.rawValue]?[HostTakeover.versionKey] = 1
        t.host.chooseStandIn()
        t.host.returnToLobby()
        XCTAssertEqual(t.host.standIn?.id, t.clients[1].me.id)

        var tookOver = false
        t.clients[1].onTakeOver = { _ in tookOver = true }
        XCTAssertTrue(t.host.leaveToStandIn())
        XCTAssertTrue(tookOver)
        XCTAssertEqual(t.clients[0].phase.kind, .disconnected)
        XCTAssertEqual(t.clients[0].endReason, .hostEnded)
    }

    @MainActor
    func testNobodyToStandInMeansNobodyIsLeftHosting() async throws {
        let t = Table(clients: 1)
        XCTAssertNil(t.host.standIn)
        XCTAssertFalse(t.host.leaveToStandIn())
        XCTAssertEqual(t.clients[0].phase.kind, .lobby, "nothing happened yet")
    }
}
