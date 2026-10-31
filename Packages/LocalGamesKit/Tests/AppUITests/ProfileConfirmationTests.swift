import XCTest
@testable import AppUI

final class ProfileConfirmationTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "ProfileConfirmationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testFreshInstallStillSeesWelcome() {
        let defaults = freshDefaults()
        ProfileConfirmation.adoptExistingProfile(hasStoredProfile: false, in: defaults)
        XCTAssertFalse(ProfileConfirmation.isConfirmed(in: defaults))
        // Second launch: the profile now exists but the welcome was never closed, so it still shows.
        ProfileConfirmation.adoptExistingProfile(hasStoredProfile: true, in: defaults)
        XCTAssertFalse(ProfileConfirmation.isConfirmed(in: defaults))
    }

    func testUpgradeWithAProfileSkipsWelcome() {
        let defaults = freshDefaults()
        ProfileConfirmation.adoptExistingProfile(hasStoredProfile: true, in: defaults)
        XCTAssertTrue(ProfileConfirmation.isConfirmed(in: defaults))
    }

    func testMarkConfirmedSticks() {
        let defaults = freshDefaults()
        ProfileConfirmation.adoptExistingProfile(hasStoredProfile: false, in: defaults)
        ProfileConfirmation.markConfirmed(in: defaults)
        ProfileConfirmation.adoptExistingProfile(hasStoredProfile: false, in: defaults)
        XCTAssertTrue(ProfileConfirmation.isConfirmed(in: defaults))
    }
}
