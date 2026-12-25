import XCTest
@testable import AppUI

/// The card over the game while this phone finds its host again.
final class ReconnectingCopyTests: XCTestCase {
    func testTheTitleNamesTheGame() {
        XCTAssertEqual(ReconnectingCopy.title(sessionName: "Ava's game", hostName: "Ava"), "Getting back to Ava's game\u{2026}")
        XCTAssertEqual(ReconnectingCopy.title(sessionName: "Game night", hostName: "Ava"), "Getting back to Game night\u{2026}")
        XCTAssertEqual(ReconnectingCopy.title(sessionName: "", hostName: "Ava"), "Getting back to Ava's game\u{2026}")
        XCTAssertEqual(ReconnectingCopy.title(sessionName: nil, hostName: nil), "Getting back to the game\u{2026}")
    }

    func testTheMessageSaysWhatToDoAndWhatTheGameDoes() {
        XCTAssertEqual(ReconnectingCopy.message(hostName: "Ava", isOnSharePlay: false, match: .none), "Stay close to Ava.")
        XCTAssertEqual(ReconnectingCopy.message(hostName: "Ava", isOnSharePlay: false, match: .realtime),
                       "Stay close to Ava. The game waits for you.")
        XCTAssertEqual(ReconnectingCopy.message(hostName: "Ava", isOnSharePlay: false, match: .turnBased),
                       "Stay close to Ava. Your turn waits for you.")
        XCTAssertEqual(ReconnectingCopy.message(hostName: nil, isOnSharePlay: false, match: .none),
                       "Stay close to the device that's hosting.")
        XCTAssertEqual(ReconnectingCopy.message(hostName: "Ava", isOnSharePlay: true, match: .realtime),
                       "Keep KTG open and stay on the call. The game waits for you.")
    }

    func testItSaysWhoHostsIfTheHostIsGone() {
        XCTAssertEqual(ReconnectingCopy.message(hostName: "Ava", isOnSharePlay: false, match: .realtime, standIn: .other("Ben")),
                       "Stay close to Ava. The game waits for you. If Ava is gone, Ben hosts instead.")
        XCTAssertEqual(ReconnectingCopy.message(hostName: "Ava", isOnSharePlay: true, match: .none, standIn: .me),
                       "Keep KTG open and stay on the call. If Ava is gone, you'll host instead.")
        XCTAssertEqual(ReconnectingCopy.message(hostName: nil, isOnSharePlay: false, match: .none, standIn: .other("Ben")),
                       "Stay close to the device that's hosting. If the host is gone, Ben hosts instead.")
    }

    func testTheHostsLeaveDialogSaysWhoHostsNext() {
        XCTAssertEqual(LeaveCopy.leaveButton(standIn: "Ben"), "Leave, Ben hosts")
        XCTAssertEqual(LeaveCopy.message(standIn: "Ben", isPlaying: true, playersLeft: 2),
                       "Ben hosts instead, and the others play on.")
        XCTAssertEqual(LeaveCopy.message(standIn: "Ben", isPlaying: true, playersLeft: 1),
                       "Ben hosts instead. This round ends without you.")
        XCTAssertEqual(LeaveCopy.message(standIn: "Ben", isPlaying: false, playersLeft: 1),
                       "Ben hosts instead. Everyone else stays.")
    }

    /// Nothing says the game "goes on when they're back": a turn-based game goes on meanwhile.
    func testNoCopyClaimsTheGameStopsForATurnBasedDrop() {
        for match in [ReconnectingCopy.Match.none, .realtime, .turnBased] {
            for shareplay in [false, true] {
                let text = ReconnectingCopy.message(hostName: "Ava", isOnSharePlay: shareplay, match: match)
                XCTAssertFalse(text.contains("when they're back"), text)
            }
        }
    }
}
