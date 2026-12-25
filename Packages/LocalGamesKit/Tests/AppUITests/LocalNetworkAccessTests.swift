import XCTest
import Networking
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

    func testTheBigCardFollowsOnlyTheProbesVerdict() {
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: true, quietLongEnough: false), .denied)
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: true, quietLongEnough: true), .denied)
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: false, quietLongEnough: false), .none)

        // A host's transport reports it couldn't advertise while iOS's prompt is still up on a fresh install: the
        // verdict (and so the card) waits until the app is active again and the failure has lasted.
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var access = LocalNetworkAccess()
        access.appResignedActive()                       // the prompt is up
        access.receive(.discoveryDidNotStart, at: t0)
        access.update(at: t0.addingTimeInterval(30))
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: access.isDenied, quietLongEnough: false), .none,
                       "no denied card while the prompt is up")
        // Allow: the probe starts over when the app is active; the fresh browser finds the host's own game.
        access.restart()
        access.appBecameActive(at: t0.addingTimeInterval(31))
        access.receive(.found, at: t0.addingTimeInterval(31.5))
        access.update(at: t0.addingTimeInterval(60))
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: access.isDenied, quietLongEnough: false), .none,
                       "never shown, and nothing left over")
        XCTAssertTrue(LocalNetworkAccess.shouldRestartDiscovery(from: .unknown, to: access.verdict, hasDiscoveryError: true),
                      "the transport's stale error is cleared by restarting discovery")
    }

    func testDiscoveryRestartsOnlyWhenAccessComesBack() {
        XCTAssertTrue(LocalNetworkAccess.shouldRestartDiscovery(from: .denied, to: .allowed, hasDiscoveryError: false))
        XCTAssertTrue(LocalNetworkAccess.shouldRestartDiscovery(from: .unknown, to: .allowed, hasDiscoveryError: true))
        XCTAssertFalse(LocalNetworkAccess.shouldRestartDiscovery(from: .unknown, to: .allowed, hasDiscoveryError: false),
                       "a normal start needs no second start")
        XCTAssertFalse(LocalNetworkAccess.shouldRestartDiscovery(from: .allowed, to: .allowed, hasDiscoveryError: true))
        XCTAssertFalse(LocalNetworkAccess.shouldRestartDiscovery(from: .unknown, to: .denied, hasDiscoveryError: true))
    }

    /// The advertiser fails after access already works: the verdict won't change, so nothing else would restart
    /// discovery. The first error restarts it; one that comes straight back counts as a denial instead of looping.
    func testADiscoveryErrorAfterAccessWorksRestartsDiscoveryOnce() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var access = LocalNetworkAccess()
        access.receive(.found, at: t0)
        XCTAssertEqual(access.verdict, .allowed)
        for problem in [DiscoveryProblem.localNetworkDenied, .radio] {
            XCTAssertEqual(LocalNetworkAccess.response(to: problem, verdict: access.verdict, alreadyRestarted: false),
                           .restartDiscovery)
        }
        XCTAssertFalse(LocalNetworkAccess.shouldRestartDiscovery(from: .allowed, to: .allowed, hasDiscoveryError: true),
                       "the verdict path alone never would")
        XCTAssertEqual(LocalNetworkAccess.response(to: .localNetworkDenied, verdict: .allowed, alreadyRestarted: true),
                       .countAsDenial, "it failed again right after the restart")
        XCTAssertEqual(LocalNetworkAccess.response(to: .localNetworkDenied, verdict: .unknown, alreadyRestarted: false),
                       .countAsDenial, "before access is known it may be the prompt")
        XCTAssertEqual(LocalNetworkAccess.response(to: .localNetworkDenied, verdict: .denied, alreadyRestarted: false),
                       .countAsDenial)
    }

    /// With Wi-Fi off the radio reports trouble too, but Settings can't fix that: a grown-up is never sent there for it.
    func testWiFiOffIsNeverShownAsADenial() {
        for verdict in [LocalNetworkAccess.Verdict.unknown, .denied, .allowed] {
            XCTAssertEqual(LocalNetworkAccess.response(to: .radio, verdict: verdict, alreadyRestarted: true),
                           .leaveToTheRadio)
        }
        XCTAssertEqual(LocalNetworkAccess.response(to: .radio, verdict: .unknown, alreadyRestarted: false),
                       .leaveToTheRadio)
    }

    func testQuietCardOnlyAfterTheDelay() {
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: false, quietLongEnough: false), .none)
        XCTAssertEqual(LocalNetworkHelp.card(isDenied: false, quietLongEnough: true), .quiet)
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

    // MARK: - Detecting a denied permission

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let denied = LocalNetworkAccess.Signal.waiting(dnsError: LocalNetworkAccess.policyDeniedCode)

    func testPolicyDeniedIsTheDNSServiceCode() {
        XCTAssertEqual(LocalNetworkAccess.policyDeniedCode, -65570, "kDNSServiceErr_PolicyDenied")
    }

    func testARunningBrowserMeansAllowedOnlyOnceItHolds() {
        var access = LocalNetworkAccess()
        XCTAssertEqual(access.verdict, .unknown)
        access.receive(.ready, at: t0)
        XCTAssertEqual(access.verdict, .unknown, "ready can come just before policy denied")
        XCTAssertEqual(access.nextCheck, t0.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        access.update(at: t0.addingTimeInterval(LocalNetworkAccess.confirmDelay - 0.1))
        XCTAssertEqual(access.verdict, .unknown)
        access.update(at: t0.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        XCTAssertEqual(access.verdict, .allowed)
        XCTAssertFalse(access.isDenied)
        XCTAssertNil(access.nextCheck)
    }

    func testReadyThenPolicyDeniedIsADenial() {
        var access = LocalNetworkAccess()
        access.receive(.ready, at: t0)
        access.receive(denied, at: t0.addingTimeInterval(0.3))
        access.update(at: t0.addingTimeInterval(2.1))
        XCTAssertNotEqual(access.verdict, .allowed, "the ready before the denial meant nothing")
        access.update(at: t0.addingTimeInterval(0.3 + LocalNetworkAccess.confirmDelay))
        XCTAssertTrue(access.isDenied)
    }

    func testAFoundPhoneMeansAllowedAtOnce() {
        var access = LocalNetworkAccess()
        access.receive(.found, at: t0)
        XCTAssertEqual(access.verdict, .allowed)
        XCTAssertNil(access.nextCheck)
    }

    func testReadyBehindThePromptDoesNotCount() {
        var access = LocalNetworkAccess()
        access.appResignedActive()
        access.receive(.ready, at: t0)
        access.update(at: t0.addingTimeInterval(30))
        XCTAssertEqual(access.verdict, .unknown, "nobody has answered the prompt yet")
        let back = t0.addingTimeInterval(31)
        access.appBecameActive(at: back)
        access.update(at: back.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        XCTAssertEqual(access.verdict, .allowed, "still running with the app active: allowed")
    }

    func testDenialCountsOnlyAfterItLastsWithTheAppActive() {
        var access = LocalNetworkAccess()
        access.receive(denied, at: t0)
        XCTAssertFalse(access.isDenied, "not at once: the prompt may be about to show")
        XCTAssertEqual(access.nextCheck, t0.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        access.update(at: t0.addingTimeInterval(LocalNetworkAccess.confirmDelay - 0.1))
        XCTAssertFalse(access.isDenied)
        access.update(at: t0.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        XCTAssertTrue(access.isDenied)
        XCTAssertNil(access.nextCheck)
        access.receive(.failed(dnsError: LocalNetworkAccess.policyDeniedCode), at: t0.addingTimeInterval(5))
        XCTAssertTrue(access.isDenied, "failed with the same code is the same answer")
    }

    func testNoFalseAlarmWhileThePromptIsUp() {
        var access = LocalNetworkAccess()
        access.receive(denied, at: t0)
        access.appResignedActive()            // iOS's prompt appears: the app is inactive
        XCTAssertNil(access.nextCheck)
        access.update(at: t0.addingTimeInterval(60))
        XCTAssertFalse(access.isDenied, "nobody has answered yet")
        access.receive(denied, at: t0.addingTimeInterval(61))
        access.update(at: t0.addingTimeInterval(90))
        XCTAssertFalse(access.isDenied, "still nothing while the prompt is up")
    }

    func testTappingAllowNeverShowsTheScreen() {
        var access = LocalNetworkAccess()
        access.receive(denied, at: t0)
        access.appResignedActive()
        // Allow: the app is active again and the probe starts a fresh check, whose browser runs.
        access.restart()
        access.appBecameActive(at: t0.addingTimeInterval(4))
        access.receive(.ready, at: t0.addingTimeInterval(4.2))
        access.update(at: t0.addingTimeInterval(10))
        XCTAssertFalse(access.isDenied, "the old signal doesn't count after a fresh start")
        XCTAssertEqual(access.verdict, .allowed)
    }

    func testTappingDontAllowShowsTheScreenOnceBackInTheApp() {
        var access = LocalNetworkAccess()
        access.receive(denied, at: t0)
        access.appResignedActive()
        access.restart()
        let back = t0.addingTimeInterval(5)
        access.appBecameActive(at: back)
        access.receive(denied, at: back.addingTimeInterval(0.1))
        access.update(at: back.addingTimeInterval(0.1 + LocalNetworkAccess.confirmDelay))
        XCTAssertTrue(access.isDenied)
    }

    func testADenialStillReportedWhenTheAppComesBackCountsFromThen() {
        var access = LocalNetworkAccess()
        access.receive(denied, at: t0)
        access.appResignedActive()
        let back = t0.addingTimeInterval(30)
        access.appBecameActive(at: back)      // no restart: the same browser, still reporting denied
        XCTAssertEqual(access.nextCheck, back.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        access.update(at: back.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        XCTAssertTrue(access.isDenied)
    }

    func testOtherErrorsSayNothingAboutPermission() {
        var access = LocalNetworkAccess()
        access.receive(.waiting(dnsError: -65563), at: t0)   // kDNSServiceErr_ServiceNotRunning
        access.receive(.failed(dnsError: nil), at: t0)
        access.receive(.waiting(dnsError: nil), at: t0)
        access.update(at: t0.addingTimeInterval(60))
        XCTAssertEqual(access.verdict, .unknown)
        XCTAssertNil(access.nextCheck)
    }

    func testMultipeerFailingToStartFollowsTheSameTwoSecondRule() {
        var access = LocalNetworkAccess()
        access.receive(.discoveryDidNotStart, at: t0)
        XCTAssertFalse(access.isDenied, "not at once")
        access.update(at: t0.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        XCTAssertTrue(access.isDenied, "MultipeerConnectivity couldn't advertise or browse, with the app active")

        var behindPrompt = LocalNetworkAccess()
        behindPrompt.appResignedActive()
        behindPrompt.receive(.discoveryDidNotStart, at: t0)
        behindPrompt.update(at: t0.addingTimeInterval(30))
        XCTAssertFalse(behindPrompt.isDenied, "the prompt is up")
        let back = t0.addingTimeInterval(31)
        behindPrompt.appBecameActive(at: back)
        XCTAssertFalse(behindPrompt.isDenied, "counts from coming back, not before")
        behindPrompt.update(at: back.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        XCTAssertTrue(behindPrompt.isDenied)
    }

    func testBackFromSettingsWithAccessOnDismissesTheScreen() {
        var access = LocalNetworkAccess()
        access.receive(denied, at: t0)
        access.update(at: t0.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        XCTAssertTrue(access.isDenied)
        access.appResignedActive()            // off to Settings
        XCTAssertTrue(access.isDenied, "the screen stays up meanwhile")
        access.restart()
        access.appBecameActive(at: t0.addingTimeInterval(40))
        XCTAssertTrue(access.isDenied, "no flicker before the fresh check answers")
        access.receive(.ready, at: t0.addingTimeInterval(40.3))
        XCTAssertTrue(access.isDenied, "still up until the running browser holds")
        access.update(at: t0.addingTimeInterval(40.3 + LocalNetworkAccess.confirmDelay))
        XCTAssertFalse(access.isDenied, "access works: the screen goes away")
    }

    func testBackFromSettingsWithAccessStillOffKeepsTheScreen() {
        var access = LocalNetworkAccess()
        access.receive(denied, at: t0)
        access.update(at: t0.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        access.appResignedActive()
        access.restart()
        access.appBecameActive(at: t0.addingTimeInterval(40))
        access.receive(denied, at: t0.addingTimeInterval(40.2))
        access.update(at: t0.addingTimeInterval(60))
        XCTAssertTrue(access.isDenied)
    }

    func testFindingAPhoneClearsADenial() {
        var access = LocalNetworkAccess()
        access.receive(.discoveryDidNotStart, at: t0)
        access.update(at: t0.addingTimeInterval(LocalNetworkAccess.confirmDelay))
        XCTAssertTrue(access.isDenied)
        access.receive(.found, at: t0.addingTimeInterval(3))
        XCTAssertEqual(access.verdict, .allowed)
    }

    func testDeniedScreenStepsAreExactAndPlain() throws {
        let steps = LocalNetworkHelp.deniedSteps(appName: "KTG")
        XCTAssertEqual(steps, ["Open Settings.", "Tap Apps, then KTG.", "Turn on Local Network."],
                       "apps live under Settings > Apps since iOS 18")
        let other = LocalNetworkHelp.deniedOtherWay(appName: "KTG")
        XCTAssertEqual(other, "Or go to Settings > Privacy & Security > Local Network and turn on KTG.")
        XCTAssertEqual(LocalNetworkHelp.deniedTitle, "This device isn't allowed to find nearby devices")
        for text in steps + [other] { XCTAssertTrue(text.unicodeScalars.allSatisfy(\.isASCII), text) }
        XCTAssertEqual(LocalNetworkHelp.appName(in: Bundle(for: Self.self)), "KTG", "falls back when unnamed")
    }
}
