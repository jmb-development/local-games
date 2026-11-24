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
        let team = AvatarLook.lineup(seed: "pinned", count: 3, match: nil)
        // Every part before the hands exactly as recorded (adding the hands, from a stream of their own, changed
        // nobody's look), and the hands recorded when they came in.
        let encoded = team.map { l in AvatarLook.Part.allCases.filter { $0 != .bats && $0 != .throwing }.map { l[$0] } }
        XCTAssertEqual(encoded, Self.pinned, "\(encoded)")
        XCTAssertEqual(team.map { [$0.bats, $0.throwing] }, Self.pinnedHands, "\(team.map { [$0.bats, $0.throwing] })")
    }
    static let pinnedHands: [[Int]] = [[1, 0], [0, 1], [1, 0]]

    /// A team's generated players bat left three in ten and throw left one in four (dealt from decks, so a team
    /// always has its lefties), the same on every phone for the same seed and match.
    func testATeamHasItsLefties() {
        var bats = 0, throwing = 0, players = 0
        for seed in seeds {
            let team = AvatarLook.lineup(seed: seed, count: 8)
            XCTAssertEqual(team.map(\.bats), AvatarLook.lineup(seed: seed, count: 8).map(\.bats), seed)
            XCTAssertEqual(team.map(\.throwing), AvatarLook.lineup(seed: seed, count: 8).map(\.throwing), seed)
            XCTAssertEqual(AvatarLook.lineup(seed: seed, count: 8, match: 42),
                           AvatarLook.lineup(seed: seed, count: 8, match: 42), "both phones, one match")
            // Eight from a ten-card deck: one to three lefties at bat; a four-card deck: one or two throwing.
            let left = team.filter(\.batsLeft).count, arms = team.filter(\.throwsLeft).count
            XCTAssertTrue((1...3).contains(left), "\(seed): \(left) bat left")
            XCTAssertTrue((1...2).contains(arms), "\(seed): \(arms) throw left")
            bats += left
            throwing += arms
            players += team.count
        }
        XCTAssertEqual(Double(bats) / Double(players), 0.3, accuracy: 0.04)
        XCTAssertEqual(Double(throwing) / Double(players), 0.25, accuracy: 0.03)
    }
    /// Re-recorded when the cut and kit parts came in (more hair colours, extras and cuts in the decks, a team's
    /// socks).
    static let pinned: [[Int]] = [[1, 6, 1, 1, 5, 3, 1, 8, 0, 0, 3, 0, 3, 1, 3, 0, 0],
                                  [3, 1, 0, 3, 6, 8, 7, 2, 1, 0, 2, 0, 1, 3, 3, 2, 1],
                                  [0, 7, 2, 0, 2, 11, 0, 3, 2, 2, 0, 1, 2, 4, 3, 1, 0]]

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

    /// The match mixes into the seed: the same friends get new teammates each match, the same on every phone in
    /// it (the same match seed gives the same people), and outside a match (no seed) the people of before.
    func testEachMatchBringsNewTeammates() {
        let a = AvatarLook.lineup(seed: "kickabout-0-p1,p2", count: 9, match: 41)
        XCTAssertEqual(a, AvatarLook.lineup(seed: "kickabout-0-p1,p2", count: 9, match: 41))
        XCTAssertNotEqual(a, AvatarLook.lineup(seed: "kickabout-0-p1,p2", count: 9, match: 42))
        XCTAssertNotEqual(a, AvatarLook.lineup(seed: "kickabout-0-p1,p2", count: 9, match: nil))
        // Across matches a team is new people, not a shuffle of the same ones.
        let next = AvatarLook.lineup(seed: "kickabout-0-p1,p2", count: 9, match: 42)
        XCTAssertLessThan(Set(a).intersection(Set(next)).count, 2)
        // The match being played is the default.
        AvatarLook.currentMatch = 41
        defer { AvatarLook.currentMatch = nil }
        XCTAssertEqual(AvatarLook.lineup(seed: "kickabout-0-p1,p2", count: 9), a)
    }

    /// The generated players of a team wear one pair of socks (a kit); teams and matches differ.
    func testATeamWearsOneKitOfSocks() {
        var kits = Set<Int>()
        for (i, seed) in seeds.enumerated() {
            let team = AvatarLook.lineup(seed: seed, count: 9, match: UInt64(i))
            XCTAssertEqual(Set(team.map(\.socks)).count, 1, seed)
            kits.insert(team[0].socks)
        }
        XCTAssertEqual(kits.count, AvatarLook.socksNames.count, "every kit of socks comes up")
    }

    /// The cuts, the undershirts, the shoes, the shapes and the added hair colours and extras all come up, and a
    /// nine-a-side team mixes them (a team is not nine of the same cut and shoes).
    func testTheKitAndCutsAreSpread() {
        let all = seeds.flatMap { AvatarLook.lineup(seed: $0, count: 9) }
        for part: AvatarLook.Part in [.cut, .undershirt, .shoes, .shape, .hairColor] {
            XCTAssertEqual(Set(all.map { $0[part] }).count, part.count, "\(part)")
        }
        XCTAssertEqual(Set(all.map(\.extra)), [0, 1, 2, 3, 4, 6, 7, 8], "every extra but the crown")
        XCTAssertTrue(all.contains { $0.facialHair == 4 })
        for seed in seeds {
            let team = AvatarLook.lineup(seed: seed, count: 9)
            XCTAssertGreaterThanOrEqual(Set(team.map(\.cutIndex)).count, 3, seed)
            XCTAssertGreaterThanOrEqual(Set(team.map(\.shoes)).count, 5, seed)
            XCTAssertGreaterThanOrEqual(Set(team.map { $0.hair * 10 + $0.cutIndex }).count, 7, "distinct haircuts")
        }
    }
}
