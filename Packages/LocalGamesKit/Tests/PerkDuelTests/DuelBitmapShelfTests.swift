import XCTest
@testable import PerkDuel

/// When the arena's big bitmaps are kept and when they are let go.
final class DuelBitmapShelfTests: XCTestCase {
    private final class Arena {}
    private typealias Shelf = DuelBitmapShelf<String, Int>

    private func build(_ key: String, on shelf: inout Shelf) -> Bool {
        guard shelf.want(key, keeping: { $0 == key }) else { return false }
        shelf.finish(key, 1)
        return true
    }

    /// Round after round only the current map is kept, and the last one goes with the arena.
    func testTheLastMapGoesWithTheArena() {
        var shelf = Shelf()
        let arena = Arena()
        shelf.appeared(ObjectIdentifier(arena))
        XCTAssertTrue(build("hob", on: &shelf))
        XCTAssertFalse(build("hob", on: &shelf), "built once")
        XCTAssertTrue(build("sink", on: &shelf))
        XCTAssertEqual(Set(shelf.built.keys), ["sink"])
        shelf.disappeared(ObjectIdentifier(arena))
        XCTAssertTrue(shelf.built.isEmpty)
        // Back on screen: built again.
        shelf.appeared(ObjectIdentifier(arena))
        XCTAssertTrue(build("sink", on: &shelf))
        XCTAssertEqual(Set(shelf.built.keys), ["sink"])
    }

    /// A rematch's arena keeps its map whichever comes first, its appearing or the old arena's leaving.
    func testARematchKeepsItsMap() {
        for newFirst in [true, false] {
            var shelf = Shelf()
            let old = Arena(), new = Arena()
            shelf.appeared(ObjectIdentifier(old))
            XCTAssertTrue(build("hob", on: &shelf))
            if newFirst {
                shelf.appeared(ObjectIdentifier(new))
                XCTAssertTrue(build("sink", on: &shelf))
                shelf.disappeared(ObjectIdentifier(old))
            } else {
                shelf.disappeared(ObjectIdentifier(old))
                shelf.appeared(ObjectIdentifier(new))
                XCTAssertTrue(build("sink", on: &shelf))
            }
            XCTAssertEqual(Set(shelf.built.keys), ["sink"], "new first \(newFirst)")
        }
    }

    /// A build still running when the arena leaves is thrown away when it ends, unless a new arena wants it by then.
    func testABuildThatOutlivesItsArena() {
        for wantedAgain in [true, false] {
            var shelf = Shelf()
            let arena = Arena(), next = Arena()
            shelf.appeared(ObjectIdentifier(arena))
            XCTAssertTrue(shelf.want("hob", keeping: { _ in true }))
            shelf.disappeared(ObjectIdentifier(arena))
            if wantedAgain {
                shelf.appeared(ObjectIdentifier(next))
                XCTAssertFalse(shelf.want("hob", keeping: { _ in true }), "already on its way")
            }
            shelf.finish("hob", 1)
            XCTAssertEqual(shelf.built["hob"] != nil, wantedAgain)
            XCTAssertTrue(shelf.building.isEmpty)
        }
    }
}
