import XCTest
@testable import PartyBoard

/// What every Placemat Party map has to get right, whatever its kitchen looks like.
final class BoardMapTests: XCTestCase {
    private let maps = [BoardMap.counter]

    func testEverySpaceCanBeReachedAndLeft() {
        for map in maps {
            XCTAssertEqual(map.spaces.map(\.id), Array(map.spaces.indices), map.id)
            XCTAssertEqual(map.spaces.filter { $0.kind == .start }.map(\.id), [0], map.id)
            for space in map.spaces {
                XCTAssertTrue((1...2).contains(space.exits.count), "\(map.id) \(space.id) has \(space.exits.count) ways on")
                XCTAssertNotNil(map.hops(from: 0, to: space.id), "\(map.id) \(space.id) can't be reached")
                XCTAssertNotNil(map.hops(from: space.id, to: 0), "\(map.id) \(space.id) is a dead end")
            }
        }
    }

    /// Two people on neighbouring spaces, and the spaces' own pieces, never stand in each other.
    func testSpacesStandClearOfEachOther() {
        for map in maps {
            for a in map.spaces {
                for b in map.spaces where b.id > a.id {
                    let d = a.position - b.position
                    XCTAssertGreaterThan((d * d).sum().squareRoot(), 8, "\(map.id): \(a.id) and \(b.id)")
                }
            }
        }
    }

    /// Wherever the golden spoon goes there is somewhere else for it to move to, and a choice of way to think about.
    func testTheGoldenSpoonMovesAndForksMatter() {
        for map in maps {
            XCTAssertGreaterThanOrEqual(Set(map.spoonStops.map(\.space)).count, 4, map.id)
            let forks = map.spaces.filter(\.isFork)
            XCTAssertGreaterThanOrEqual(forks.count, 2, map.id)
            for fork in forks {
                // For some spoon, the two ways are not the same length.
                XCTAssertTrue(map.spoonStops.contains { stop in
                    let ways = fork.exits.compactMap { map.hops(from: fork.id, by: $0, to: stop.space) }
                    return Set(ways).count == 2
                }, "\(map.id): the fork at \(fork.id) never matters")
            }
            XCTAssertFalse(map.shops.isEmpty, map.id)
            XCTAssertFalse(map.thieves.isEmpty, map.id)
            // Something for the map's trick to wash away.
            XCTAssertTrue(map.spaces.contains(where: \.isRisky), map.id)
            XCTAssertTrue(map.spaces.contains { $0.kind == .trick }, map.id)
        }
    }

    func testHopsCountTheShortestWay() {
        let map = BoardMap.counter
        XCTAssertEqual(map.hops(from: 0, to: 1), 1)
        XCTAssertEqual(map.hops(from: 9, to: 16), 7)
        let short = map[9].exits[1]
        XCTAssertEqual(map.hops(from: 9, by: short, to: 18), 4)
        // Standing on it already, the next time round.
        XCTAssertGreaterThan(map.hops(from: 5, to: 5) ?? 0, 5)
    }

    func testEveryWayAtAForkHasASign() {
        for map in BoardMap.all {
            for space in map.spaces where space.isFork {
                for exit in space.exits { XCTAssertNotNil(map.signs[exit.to], "\(map.id): \(space.id) to \(exit.to)") }
            }
        }
    }
}
