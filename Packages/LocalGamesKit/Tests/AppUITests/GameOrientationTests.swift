import XCTest
@testable import AppUI

final class GameOrientationTests: XCTestCase {
    func testOutsideAMatchIsAlwaysPortrait() {
        for declared in [nil, GameOrientation.portrait, .landscape] {
            XCTAssertEqual(GameOrientation.resolved(declared: declared, isPlaying: false), .portrait)
        }
    }

    func testAMatchUsesTheDeclarationAndDefaultsToPortrait() {
        XCTAssertEqual(GameOrientation.resolved(declared: nil, isPlaying: true), .portrait)
        XCTAssertEqual(GameOrientation.resolved(declared: .landscape, isPlaying: true), .landscape)
        XCTAssertEqual(GameOrientation.resolved(declared: .portrait, isPlaying: true), .portrait)
    }

    func testSiblingsLaterDeclarationWinsAndSilenceKeepsTheEarlierOne() {
        XCTAssertEqual(GameOrientation.combine(nil, .landscape), .landscape)
        XCTAssertEqual(GameOrientation.combine(.landscape, nil), .landscape)
        XCTAssertEqual(GameOrientation.combine(.landscape, .portrait), .portrait)
        XCTAssertNil(GameOrientation.combine(nil, nil))
    }

    func testMatchesScreenShape() {
        XCTAssertTrue(GameOrientation.landscape.matches(width: 852, height: 393))
        XCTAssertFalse(GameOrientation.landscape.matches(width: 393, height: 852))
        XCTAssertTrue(GameOrientation.portrait.matches(width: 393, height: 852))
        XCTAssertFalse(GameOrientation.portrait.matches(width: 852, height: 393))
    }
}
