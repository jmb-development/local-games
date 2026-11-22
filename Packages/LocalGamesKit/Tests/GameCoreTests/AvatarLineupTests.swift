import XCTest
@testable import GameCore

/// The generated teammates (`AvatarLook.lineup`): the same on every phone from the same seed, and diverse on
/// purpose (every skin tone, every build and height pairing, most hair styles, no two near the same).
final class AvatarLineupTests: XCTestCase {
    private let seeds = (0..<200).map { "spoonball-team\($0 % 2)-player-\($0)" }

    func testTheSameSeedMakesTheSameTeam() {
        for seed in seeds.prefix(20) {
            XCTAssertEqual(AvatarLook.lineup(seed: seed, count: 9), AvatarLook.lineup(seed: seed, count: 9))
        }
        XCTAssertNotEqual(AvatarLook.lineup(seed: "a", count: 9), AvatarLook.lineup(seed: "b", count: 9))
        // A shorter team is the first of the longer one (a slot keeps its person however many are asked for).
        XCTAssertEqual(AvatarLook.lineup(seed: "a", count: 4), Array(AvatarLook.lineup(seed: "a", count: 9).prefix(4)))
        XCTAssertEqual(AvatarLook.lineup(seed: "a", count: 0), [])
    }

    /// Recorded, so a change to the generator (which would change every team's people on one phone and not the
    /// other, across builds) is deliberate.
    func testTheGeneratorIsPinned() {
        let team = AvatarLook.lineup(seed: "pinned", count: 3)
        let encoded = team.map { l in AvatarLook.Part.allCases.map { l[$0] } }
        XCTAssertEqual(encoded, Self.pinned, "\(encoded)")
    }
    static let pinned: [[Int]] = [[3, 5, 1, 0, 3, 2, 0, 6, 2, 2, 0, 0], [2, 6, 4, 0, 6, 3, 0, 5, 1, 0, 3, 2],
                                  [0, 4, 3, 1, 1, 6, 3, 4, 0, 0, 1, 3]]

    /// A nine-a-side team shows every skin tone, all nine build and height pairings, at least six hair styles
    /// and five hair colours, no hats (they would hide the hair) and no crown or shades.
    func testANineASideTeamIsSpreadOnPurpose() {
        for seed in seeds {
            let team = AvatarLook.lineup(seed: seed, count: 9)
            XCTAssertEqual(Set(team.map(\.skin)).count, AvatarLook.skinCount, seed)
            XCTAssertEqual(Set(team.map { $0.build * 10 + $0.height }).count, 9, seed)
            XCTAssertGreaterThanOrEqual(Set(team.map(\.hair)).count, 6, seed)
            XCTAssertGreaterThanOrEqual(Set(team.map(\.hairColor)).count, 5, seed)
            XCTAssertGreaterThanOrEqual(Set(team.map(\.head)).count, 3, seed)
            for look in team {
                XCTAssertFalse([7, 8].contains(look.hair), "no hats")
                XCTAssertNotEqual(look.extra, 5, "no crowns")
                XCTAssertNotEqual(look.eyes, 5, "no shades")
            }
        }
    }

    /// No two teammates are near-clones: every pair differs in at least `lineupDifference` of the parts that show
    /// in a team kit, and none is that close to the team's own players (`avoiding`).
    func testNoTwoTeammatesLookAlike() {
        for seed in seeds {
            let own = [AvatarLook.seeded(seed), AvatarLook.seeded(seed + "x")]
            let team = AvatarLook.lineup(seed: seed, count: 9, avoiding: own)
            for i in team.indices {
                for j in team.indices where j > i {
                    XCTAssertGreaterThanOrEqual(team[i].difference(from: team[j]), AvatarLook.lineupDifference, seed)
                }
                for o in own {
                    XCTAssertGreaterThanOrEqual(team[i].difference(from: o), AvatarLook.lineupDifference, seed)
                }
            }
        }
    }

    /// Across many teams every option of the body parts comes up, and a good share of players wear glasses,
    /// brows or facial hair (so a team is people, not a pattern).
    func testEveryOptionComesUp() {
        let all = seeds.flatMap { AvatarLook.lineup(seed: $0, count: 9) }
        for part: AvatarLook.Part in [.skin, .head, .build, .height, .brows, .facialHair] {
            XCTAssertEqual(Set(all.map { $0[part] }).count, part.count, "\(part)")
        }
        let glasses = all.filter { $0.extra == 1 }.count, beards = all.filter { $0.facialHair > 0 }.count
        XCTAssertGreaterThan(Double(glasses) / Double(all.count), 0.08)
        XCTAssertGreaterThan(Double(beards) / Double(all.count), 0.15)
    }
}
