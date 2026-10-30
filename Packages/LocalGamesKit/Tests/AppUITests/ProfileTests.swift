import XCTest
import GameCore
@testable import AppUI

@MainActor
final class ProfileTests: XCTestCase {
    func testInMemoryStoreRoundTrip() async {
        let store = InMemoryProfileStore()
        XCTAssertNil(store.load())
        let p = PlayerProfile(id: PlayerID("player-abc"), name: "Ava", avatar: "🦊", favoriteColorIndex: 3)
        store.save(p)
        XCTAssertEqual(store.load(), p)
        XCTAssertEqual(store.saveCount, 1)
    }

    func testUserDefaultsStoreRoundTrip() async throws {
        let suite = "AppUITests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsProfileStore(defaults: defaults, key: "profile")
        XCTAssertNil(store.load())
        let p = PlayerProfile(id: PlayerID("player-xyz"), name: "Ben", avatar: "🐼", favoriteColorIndex: 1)
        store.save(p)
        XCTAssertEqual(UserDefaultsProfileStore(defaults: defaults, key: "profile").load(), p)
        // Garbage under the key reads as "no profile" rather than crashing.
        defaults.set(Data("nope".utf8), forKey: "profile")
        XCTAssertNil(store.load())
    }

    func testLoadOrCreateGeneratesOnceAndKeepsTheID() async {
        let store = InMemoryProfileStore()
        let first = store.loadOrCreate()
        XCTAssertEqual(store.saveCount, 1)
        let second = store.loadOrCreate()
        XCTAssertEqual(first, second)
        XCTAssertEqual(store.saveCount, 1, "an already-clean profile is not re-saved")
        XCTAssertTrue(first.id.rawValue.hasPrefix("player-"))
    }

    func testLoadOrCreateRepairsAStoredProfile() async {
        let store = InMemoryProfileStore(profile: PlayerProfile(id: PlayerID("player-1"), name: "   ",
                                                                avatar: "abc", favoriteColorIndex: 99))
        let p = store.loadOrCreate()
        XCTAssertEqual(p.id, PlayerID("player-1"), "repair never changes identity")
        XCTAssertTrue(AvatarCatalog.defaultNames.contains(p.name))
        XCTAssertTrue(AvatarCatalog.emoji.contains(p.avatar))
        XCTAssertTrue((0..<PlayerPalette.count).contains(p.favoriteColorIndex))
        XCTAssertEqual(store.profile, p)
    }

    func testDefaultGenerationIsDeterministicAndValid() async {
        var a = SeededRNG(7), b = SeededRNG(7)
        let pa = PlayerProfile.makeDefault(using: &a), pb = PlayerProfile.makeDefault(using: &b)
        XCTAssertEqual(pa, pb)
        XCTAssertEqual(pa.id.rawValue.count, "player-".count + 12)
        var rng = SeededRNG(1)
        let ids = Set((0..<200).map { _ in PlayerProfile.newPlayerID(using: &rng) })
        XCTAssertEqual(ids.count, 200)
        for _ in 0..<50 {
            let p = PlayerProfile.makeDefault(using: &rng)
            XCTAssertEqual(p, p.sanitized())
        }
    }

    func testCatalogsAreValid() async {
        XCTAssertGreaterThanOrEqual(AvatarCatalog.emoji.count, 40)
        XCTAssertEqual(Set(AvatarCatalog.emoji).count, AvatarCatalog.emoji.count, "no duplicate avatars")
        for e in AvatarCatalog.emoji { XCTAssertTrue(PlayerProfile.isValidAvatar(e), "\(e) should be a valid avatar") }
        XCTAssertGreaterThanOrEqual(AvatarCatalog.defaultNames.count, 20)
        for n in AvatarCatalog.defaultNames {
            XCTAssertLessThanOrEqual(n.count, PlayerProfile.maxNameLength)
            XCTAssertEqual(PlayerProfile.sanitizedName(n), n)
        }
    }

    func testNameSanitizing() async {
        XCTAssertEqual(PlayerProfile.sanitizedName("  Ava  "), "Ava")
        XCTAssertEqual(PlayerProfile.sanitizedName("Ava\n  Smith"), "Ava Smith")
        XCTAssertNil(PlayerProfile.sanitizedName(" \n\t "))
        XCTAssertEqual(PlayerProfile.sanitizedName(String(repeating: "x", count: 50))?.count, PlayerProfile.maxNameLength)
        XCTAssertEqual(PlayerProfile.sanitizedName("Abcdefghijklmnopqrs tuv"), "Abcdefghijklmnopqrs", "no trailing space after cutting")
    }

    func testAvatarValidation() async {
        XCTAssertTrue(PlayerProfile.isValidAvatar("🦊"))
        XCTAssertTrue(PlayerProfile.isValidAvatar("❤️"))
        XCTAssertTrue(PlayerProfile.isValidAvatar("👩‍🚀"), "ZWJ sequences are one character")
        XCTAssertFalse(PlayerProfile.isValidAvatar(""))
        XCTAssertFalse(PlayerProfile.isValidAvatar("A"))
        XCTAssertFalse(PlayerProfile.isValidAvatar("1"), "digits are technically emoji but render as text")
        XCTAssertFalse(PlayerProfile.isValidAvatar("🦊🐼"))
    }

    func testPlayerInfoAndSessionName() async {
        let p = PlayerProfile(id: PlayerID("player-q"), name: "Cleo", avatar: "🐸", favoriteColorIndex: 4)
        XCTAssertEqual(p.playerInfo, PlayerInfo(id: PlayerID("player-q"), name: "Cleo", avatar: "🐸", colorIndex: 4))
        XCTAssertEqual(p.defaultSessionName, "Cleo's game")
    }

    func testProfileCodableRoundTrip() async throws {
        let p = PlayerProfile(id: PlayerID("player-z"), name: "Dev", avatar: "🦁", favoriteColorIndex: 2)
        XCTAssertEqual(try JSONDecoder().decode(PlayerProfile.self, from: JSONEncoder().encode(p)), p)
    }
}
