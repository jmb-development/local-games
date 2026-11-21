import XCTest
import Networking
@testable import AppUI

final class GameCurtainTests: XCTestCase {
    private func reason(_ phase: SessionPhase.Kind, revealed: Bool = false, returning: Bool = false,
                        landscape: Bool = false) -> GameCurtain.Reason? {
        GameCurtain.reason(phase: phase, gameRevealed: revealed, returningToPortrait: returning,
                           landscapeApplied: landscape)
    }

    func testStartingStaysUpUntilTheGameIsRevealed() {
        XCTAssertEqual(reason(.starting), .starting)
        XCTAssertEqual(reason(.playing), .starting)
        XCTAssertNil(reason(.playing, revealed: true))
    }

    func testAMatchEndingInLandscapeCoversTheNextScreenUntilPortrait() {
        XCTAssertEqual(reason(.gameOver, landscape: true), .leaving)
        XCTAssertEqual(reason(.lobby, landscape: true), .leaving)
        XCTAssertNil(reason(.gameOver))
        XCTAssertNil(reason(.lobby))
    }

    func testLeavingWinsOverEverything() {
        for phase in [SessionPhase.Kind.lobby, .starting, .playing, .gameOver, .disconnected] {
            XCTAssertEqual(reason(phase, revealed: true, returning: true), .leaving)
        }
    }

    func testDisconnectedIsNeverHiddenOnItsOwn() {
        XCTAssertNil(reason(.disconnected, landscape: true))
    }

    func testRevealWaitsLongerAfterARotation() {
        XCTAssertGreaterThan(GameCurtain.revealDelay(afterRotation: true), GameCurtain.revealDelay(afterRotation: false))
        XCTAssertLessThan(GameCurtain.rotationRetry, GameCurtain.rotationTimeout)
    }
}
