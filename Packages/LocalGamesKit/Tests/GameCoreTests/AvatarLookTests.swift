import XCTest
@testable import GameCore

final class AvatarLookTests: XCTestCase {
    func testWireFormatIsACompactArrayInPartOrder() throws {
        let look = AvatarLook(head: 1, skin: 3, eyes: 0, mouth: 2, hair: 4, hairColor: 1, extra: 0, shirt: 5)
        let json = String(decoding: try JSONEncoder().encode(look), as: UTF8.self)
        // The body parts (build, height, brows, facial hair) were added at the end: an older build reads the first
        // eight and ignores the rest.
        XCTAssertEqual(json, "[1,3,0,2,4,1,0,5,0,0,0,0]")
        XCTAssertEqual(try JSONDecoder().decode(AvatarLook.self, from: Data(json.utf8)), look)
        let body = AvatarLook(head: 1, build: 2, height: 1, brows: 3, facialHair: 2)
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(body), as: UTF8.self), "[1,0,0,0,0,0,0,0,2,1,3,2]")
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

    func testDecodingIsForgiving() throws {
        // Short (an older build), long (a newer build), out of range and wrong types all still load.
        let short = try JSONDecoder().decode(AvatarLook.self, from: Data("[2,1]".utf8))
        XCTAssertEqual(short, AvatarLook(head: 2, skin: 1))
        let long = try JSONDecoder().decode(AvatarLook.self, from: Data("[0,0,0,0,0,0,0,0,0,0,0,0,9,9,9]".utf8))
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

    func testBotsLookTheSameWhateverTheirID() {
        let a = PlayerInfo(id: PlayerID("bot-1"), name: "Gizmo", isBot: true)
        let b = PlayerInfo(id: PlayerID("bot-77"), name: "Gizmo", isBot: true)
        XCTAssertEqual(a.displayLook, b.displayLook)
    }
}

private extension AvatarLook {
    var firstEight: [Int] { [head, skin, eyes, mouth, hair, hairColor, extra, shirt] }
}
