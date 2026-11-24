import XCTest
@testable import GameCore

final class AvatarLookTests: XCTestCase {
    func testWireFormatIsACompactArrayInPartOrder() throws {
        let look = AvatarLook(head: 1, skin: 3, eyes: 0, mouth: 2, hair: 4, hairColor: 1, extra: 0, shirt: 5)
        let json = String(decoding: try JSONEncoder().encode(look), as: UTF8.self)
        // The body parts (build, height, brows, facial hair), then the cut and the kit (undershirt, socks, shoes,
        // shape) were added at the end: an older build reads the parts it knows and ignores the rest.
        XCTAssertEqual(json, "[1,3,0,2,4,1,0,5,0,0,0,0,0,0,0,0,0,0,0]")
        XCTAssertEqual(try JSONDecoder().decode(AvatarLook.self, from: Data(json.utf8)), look)
        let body = AvatarLook(head: 1, build: 2, height: 1, brows: 3, facialHair: 2)
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(body), as: UTF8.self),
                       "[1,0,0,0,0,0,0,0,2,1,3,2,0,0,0,0,0,0,0]")
        let kit = AvatarLook(hair: 3, cut: 1, undershirt: 2, socks: 5, shoes: 3, shape: 1)
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(kit), as: UTF8.self),
                       "[0,0,0,0,3,0,0,0,0,0,0,0,1,2,5,3,1,0,0]")
        XCTAssertEqual(try JSONDecoder().decode(AvatarLook.self, from: JSONEncoder().encode(kit)), kit)
    }

    /// What an older build (eight parts) sends still loads, as the look it drew: average build, middle height, no
    /// brows or facial hair.
    func testAnOlderBuildsLookLoadsWithTheBodyItAlwaysHad() throws {
        let old = try JSONDecoder().decode(AvatarLook.self, from: Data("[1,3,0,2,4,1,0,5]".utf8))
        XCTAssertEqual(old, AvatarLook(head: 1, skin: 3, eyes: 0, mouth: 2, hair: 4, hairColor: 1, extra: 0, shirt: 5))
        XCTAssertEqual([old.build, old.height, old.brows, old.facialHair], [0, 0, 0, 0])
        XCTAssertEqual(AvatarLook.buildNames[0], "Average")
        XCTAssertEqual(AvatarLook.heightNames[0], "Middle")
    }

    /// Adding the body parts kept every seeded look's face, hair and shirt (bots and players without a look keep
    /// the character they had): the first eight parts are drawn as before. Recorded before the body parts.
    func testSeededLooksKeptTheirFaces() {
        let recorded: [String: [Int]] = ["player-123": [2, 7, 3, 4, 5, 5, 1, 3], "Gizmo": [2, 5, 5, 4, 6, 1, 4, 6],
                                         "b": [1, 2, 3, 1, 7, 7, 0, 5], "p7": [0, 5, 1, 4, 3, 1, 0, 1]]
        for (seed, parts) in recorded { XCTAssertEqual(AvatarLook.seeded(seed).firstEight, parts, seed) }
    }

    /// What a build before the cut and kit parts sends (twelve parts) loads as the look it drew: the style's own
    /// cut, bare forearms, no socks, black shoes, a straight body.
    func testAnOlderBuildsLookLoadsWithTheKitItAlwaysHad() throws {
        let old = try JSONDecoder().decode(AvatarLook.self, from: Data("[1,3,0,2,4,1,0,5,2,1,3,2]".utf8))
        XCTAssertEqual([old.cut, old.undershirt, old.socks, old.shoes, old.shape], [0, 0, 0, 0, 0])
        XCTAssertEqual(old.cutIndex, 0)
        XCTAssertEqual(AvatarLook.undershirtNames[0], "None")
        XCTAssertEqual(AvatarLook.socksNames[0], "None")
        XCTAssertEqual(AvatarLook.shoesNames[0], "Black")
        XCTAssertEqual(AvatarLook.shapeNames[0], "Straight")
    }

    /// Options added to the end of a part's list (hair colours, extras, facial hair) wrap round on an older build
    /// (it knows `legacyCount` of them), and every hair style names its cuts, the first the style itself.
    func testAddedOptionsAndCuts() {
        XCTAssertEqual(AvatarLook.Part.hairColor.count, 12)
        XCTAssertEqual(AvatarLook.Part.hairColor.legacyCount, 8)
        XCTAssertEqual(AvatarLook.Part.extra.legacyCount, 6)
        XCTAssertEqual(AvatarLook.Part.facialHair.legacyCount, 4)
        XCTAssertEqual(AvatarLook.Part.eyes.legacyCount, 6)
        XCTAssertEqual(Array(AvatarLook.eyesNames.prefix(6)), ["Dots", "Happy", "Sleepy", "Wide", "Wink", "Shades"])
        for part in AvatarLook.Part.allCases { XCTAssertLessThanOrEqual(part.legacyCount, part.count) }
        for hair in 0..<AvatarLook.hairNames.count {
            let cuts = AvatarLook.cutNames(hair: hair)
            XCTAssertFalse(cuts.isEmpty)
            XCTAssertLessThanOrEqual(cuts.count, AvatarLook.cutCount)
            for cut in 0..<AvatarLook.cutCount {
                let look = AvatarLook(hair: hair, cut: cut)
                XCTAssertEqual(look.cutIndex, cut % cuts.count)
            }
        }
        XCTAssertEqual(AvatarLook.cutNames(hair: 3), ["Long", "Ponytail", "Braids", "Bob"])
        // The looks' own cap and beanie show short hair, so they take its cuts.
        XCTAssertEqual(AvatarLook.cutNames(hair: 7), AvatarLook.cutNames(hair: 1))
    }

    /// Random looks reach the new parts, and a seeded one is the same every time.
    func testRandomLooksUseTheKit() {
        var rng = SeededAvatarRNG(seed: "kit")
        let looks = (0..<400).map { _ in AvatarLook.random(using: &rng) }
        for part: AvatarLook.Part in [.cut, .undershirt, .socks, .shoes, .shape] {
            XCTAssertEqual(Set(looks.map { $0[part] }).count, part.count, "\(part)")
        }
        XCTAssertEqual(AvatarLook.seeded("Gizmo"), AvatarLook.seeded("Gizmo"))
    }

    func testDecodingIsForgiving() throws {
        // Short (an older build), long (a newer build), out of range and wrong types all still load.
        let short = try JSONDecoder().decode(AvatarLook.self, from: Data("[2,1]".utf8))
        XCTAssertEqual(short, AvatarLook(head: 2, skin: 1))
        let long = try JSONDecoder().decode(AvatarLook.self,
                                            from: Data("[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,9,9,9]".utf8))
        XCTAssertEqual(long, AvatarLook())
        let wild = try JSONDecoder().decode(AvatarLook.self, from: Data("[99,-1,\"x\",3,3,3,3,3]".utf8))
        XCTAssertEqual(wild.head, 99 % AvatarLook.Part.head.count)
        XCTAssertEqual(wild.skin, AvatarLook.skinCount - 1)
        XCTAssertEqual(wild.eyes, 0)
        for part in AvatarLook.Part.allCases {
            XCTAssertTrue((0..<part.count).contains(wild[part]), "\(part)")
        }
    }

    func testSeededLooksAreStableAndVaried() {
        XCTAssertEqual(AvatarLook.seeded("player-123"), AvatarLook.seeded("player-123"))
        let looks = Set((0..<50).map { AvatarLook.seeded("p\($0)") })
        XCTAssertGreaterThan(looks.count, 45)
    }

    func testPlayerInfoCarriesTheLookAndStaysCompatible() throws {
        let look = AvatarLook(head: 2, hair: 3, shirt: 7)
        let info = PlayerInfo(id: PlayerID("a"), name: "Ava", avatar: "hare.fill", colorIndex: 1, look: look)
        let decoded = try JSONDecoder().decode(PlayerInfo.self, from: JSONEncoder().encode(info))
        XCTAssertEqual(decoded.look, look)
        XCTAssertEqual(decoded.displayLook, look)

        // An older build's player (no look) still decodes, and gets a stable generated look.
        let old = Data(#"{"id":"b","name":"Ben","avatar":"cat.fill","colorIndex":2}"#.utf8)
        let ben = try JSONDecoder().decode(PlayerInfo.self, from: old)
        XCTAssertNil(ben.look)
        XCTAssertEqual(ben.displayLook, AvatarLook.seeded("b"))

        // A malformed look must not drop the player.
        let bad = Data(#"{"id":"c","name":"Cleo","avatar":"cat.fill","colorIndex":2,"look":"nope"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(PlayerInfo.self, from: bad).look)

        // A player without a look encodes exactly as before.
        let plain = PlayerInfo(id: PlayerID("d"), name: "Dev", avatar: "dog.fill", colorIndex: 3)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("look"))
    }

    /// The hands (`bats`, `throwing`) were added at the end: a look round-trips with them, a look from a build
    /// before them (seventeen parts, or eight) loads right-handed, out-of-range values wrap, and an older build
    /// (which knows seventeen parts) reads the look it always drew and ignores the hands.
    func testTheHandsRoundTripAndOlderLooksAreRightHanded() throws {
        let lefty = AvatarLook(hair: 2, shape: 1, bats: 1, throwing: 1)
        let json = String(decoding: try JSONEncoder().encode(lefty), as: UTF8.self)
        XCTAssertEqual(json, "[0,0,0,0,2,0,0,0,0,0,0,0,0,0,0,0,1,1,1]")
        let back = try JSONDecoder().decode(AvatarLook.self, from: Data(json.utf8))
        XCTAssertEqual(back, lefty)
        XCTAssertTrue(back.batsLeft)
        XCTAssertTrue(back.throwsLeft)
        let switched = AvatarLook(bats: 1)
        XCTAssertTrue(switched.batsLeft)
        XCTAssertFalse(switched.throwsLeft)
        for old in ["[1,3,0,2,4,1,0,5,2,1,3,2,1,2,5,3,1]", "[1,3,0,2,4,1,0,5]"] {
            let look = try JSONDecoder().decode(AvatarLook.self, from: Data(old.utf8))
            XCTAssertEqual([look.bats, look.throwing], [0, 0], old)
            XCTAssertFalse(look.batsLeft)
            XCTAssertFalse(look.throwsLeft)
        }
        XCTAssertEqual(AvatarLook.handNames, ["Right", "Left"])
        let wrapped = try JSONDecoder().decode(AvatarLook.self,
                                               from: Data("[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,3,-1]".utf8))
        XCTAssertEqual([wrapped.bats, wrapped.throwing], [1, 1])
        // What a newer build sends with more parts still loads.
        let newer = try JSONDecoder().decode(AvatarLook.self,
                                             from: Data("[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1,0,4,4]".utf8))
        XCTAssertTrue(newer.batsLeft)
    }

    /// Random looks (computer players' seeded ones among them) bat left about three times in ten and throw left
    /// about a quarter of the time, and the hands are drawn after every other part, so a seeded look keeps
    /// everything else it had.
    func testRandomLooksHaveARealisticShareOfLefties() {
        var bats = 0, throwing = 0
        let n = 4000
        for i in 0..<n {
            let look = AvatarLook.seeded("bot-\(i)")
            if look.batsLeft { bats += 1 }
            if look.throwsLeft { throwing += 1 }
        }
        XCTAssertEqual(Double(bats) / Double(n), 0.3, accuracy: 0.04)
        XCTAssertEqual(Double(throwing) / Double(n), 0.25, accuracy: 0.04)
    }

    func testBotsLookTheSameWhateverTheirID() {
        let a = PlayerInfo(id: PlayerID("bot-1"), name: "Gizmo", isBot: true)
        let b = PlayerInfo(id: PlayerID("bot-77"), name: "Gizmo", isBot: true)
        XCTAssertEqual(a.displayLook, b.displayLook)
    }
}

private extension AvatarLook {
    var firstEight: [Int] { [head, skin, eyes, mouth, hair, hairColor, extra, shirt] }
}
