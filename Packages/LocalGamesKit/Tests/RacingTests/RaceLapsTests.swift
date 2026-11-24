import XCTest
import GameCore
@testable import Racing

/// Laps per race: enough that a quick driver races for about `Racing.raceSeconds` on any track.
final class RaceLapsTests: XCTestCase {
    func testShortTracksGetMoreLapsAndEveryRaceIsAboutAMinuteAndAHalf() {
        XCTAssertEqual(Racing.laps(lapLength: 4500), 5)
        XCTAssertEqual(Racing.laps(lapLength: 5800), 4)
        XCTAssertEqual(Racing.laps(lapLength: 6700), 3)
        XCTAssertEqual(Racing.laps(lapLength: 1000), 5, "never more than 5")
        XCTAssertEqual(Racing.laps(lapLength: 20000), 3, "never fewer than 3")
        XCTAssertEqual(Racing.laps(lapLength: .nan), 3)
        XCTAssertEqual(Racing.laps(lapLength: 0), 3)
        var ids: [RaceTrackID] = (0..<RaceTracks.count).map { .classic($0) }
        ids += (1...20).map { .generated(seed: UInt32($0) &* 2_654_435_761) }
        for id in ids {
            let length = RaceCourse.course(for: RaceCircuit.local(id)).track.length
            let laps = Racing.laps(lapLength: length)
            let seconds = Double(laps) * length / Racing.lapPace
            // The shortest classic (Picnic Blanket) is capped at 5 laps, so it runs a little short.
            XCTAssertTrue((74...104).contains(seconds), "\(id): \(laps) laps of \(Int(length)) is \(Int(seconds)) s")
        }
    }

    func testTheRaceSetsItsLapsAndTheViewAndFinishFollowThem() throws {
        let players = (0..<2).map { PlayerInfo(id: PlayerID("p\($0)"), name: "P\($0)", colorIndex: $0) }
        var s = Racing.initialState(players: players, seed: 5)
        Racing.startRace(&s, on: .classic(0))   // Setting Up, a 5,650 lap
        XCTAssertEqual(s.laps, 4)
        XCTAssertEqual(Racing.publicView(s).laps, 4)
        // A circuit raced over a different number of laps (every classic slot is a 4-lap scene now; the generated
        // circuits vary).
        let other = try XCTUnwrap((1...40).lazy.map { RaceTrackID.generated(seed: UInt32($0) &* 2_654_435_761) }
            .map { ($0, Racing.laps(lapLength: RaceCourse.course(for: RaceCircuit.local($0)).track.length)) }
            .first { $0.1 != 4 })
        Racing.startRace(&s, on: other.0)
        XCTAssertEqual(s.laps, other.1)
        XCTAssertEqual(Racing.publicView(s).laps, other.1)
    }
}
