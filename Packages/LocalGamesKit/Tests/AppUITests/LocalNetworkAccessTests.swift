import XCTest
@testable import AppUI

/// The Local Network pre-prompt is shown once, and a denied permission gets the big card at once.
final class LocalNetworkAccessTests: XCTestCase {
    func testPrimerShowsOnceAndIsRemembered() throws {
        let suite = "LocalNetworkAccessTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(LocalNetworkPrimer.isNeeded(in: defaults), "a fresh install sees it before the first Host or Join")
        XCTAssertFalse(LocalNetworkPrimer.hasBeenShown(in: defaults))
        LocalNetworkPrimer.markShown(in: defaults)
        XCTAssertFalse(LocalNetworkPrimer.isNeeded(in: defaults))
        XCTAssertTrue(defaults.bool(forKey: LocalNetworkPrimer.key))
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertTrue(LocalNetworkPrimer.hasBeenShown(in: reopened), "remembered across launches")
    }

    func testDeniedAccessShowsTheBigCardAtOnce() {
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: true, discoveryError: nil, quietLongEnough: false), .denied)
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: false, discoveryError: "Couldn't search", quietLongEnough: false),
                       .denied, "a discovery failure is almost always the permission")
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: true, discoveryError: nil, quietLongEnough: true), .denied)
    }

    func testQuietCardOnlyAfterTheDelay() {
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: false, discoveryError: nil, quietLongEnough: false), .none)
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: false, discoveryError: nil, quietLongEnough: true), .quiet)
    }

    func testHelpComesSoonerThanBefore() {
        XCTAssertLessThan(LocalNetworkHelp.joinQuietDelay, 10, "the join screen used to wait 10 s")
        XCTAssertLessThan(LocalNetworkHelp.hostQuietDelay, 20, "the host's lobby used to wait 20 s")
        XCTAssertGreaterThan(LocalNetworkHelp.joinQuietDelay, 2, "long enough for a nearby host to show up")
    }

    func testCopyIsPlainForKidsAndGrownUps() {
        for text in [LocalNetworkHelp.deniedTitle, LocalNetworkHelp.deniedMessage] {
            XCTAssertTrue(text.unicodeScalars.allSatisfy(\.isASCII), "no emoji: \(text)")
            XCTAssertLessThan(text.count, 90, "short enough to read aloud: \(text)")
        }
        XCTAssertTrue(LocalNetworkHelp.deniedMessage.contains("Settings"))
        XCTAssertTrue(LocalNetworkHelp.deniedMessage.contains("Local Network"))
    }
}
