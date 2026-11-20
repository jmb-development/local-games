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
                       "Keep KTG open and stay on the FaceTime call. The game waits for you.")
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
