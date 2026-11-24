import XCTest
@testable import Racing

/// The pre-race setup screen's widths (`RaceSetupLayout`): every phone keeps the layout it always had, an iPad gets
/// a readable vote column centred with the garage beside it. Widths are inside the 16 pt side margins.
final class RaceSetupLayoutTests: XCTestCase {
    /// 88: the header's inset that clears the Leave and menu circles (92 - 16 + 12).
    private let clearance = 88.0

    func testPhonesKeepTheWholeWidthAndTheHeaderInset() {
        // 852 x 393 (safe 734 wide), 667 x 375, the widest phone's whole 956, and a stacked 402 pt phone.
        for inside in [702.0, 635, 924] {
            let garage = RaceSetupLayout.garageWidth(inside: inside)
            XCTAssertEqual(RaceSetupLayout.voteWidth(inside: inside), inside - 20 - garage, accuracy: 1e-9)
            XCTAssertLessThan(RaceSetupLayout.voteWidth(inside: inside), RaceSetupLayout.maxVoteWidth)
            XCTAssertEqual(RaceSetupLayout.sideBySideOffset(inside: inside), 0)
            XCTAssertEqual(RaceSetupLayout.headerLeading(clearance: clearance,
                                                         offset: RaceSetupLayout.sideBySideOffset(inside: inside)),
                           clearance)
        }
        // The garage stays within a phone's range.
        for inside in [702.0, 635, 924] {
            XCTAssertGreaterThanOrEqual(RaceSetupLayout.garageWidth(inside: inside), RaceSetupLayout.minGarageWidth)
            XCTAssertLessThanOrEqual(RaceSetupLayout.garageWidth(inside: inside), RaceSetupLayout.maxGarageWidth)
        }
        XCTAssertEqual(RaceSetupLayout.stackedOffset(inside: 370), 0)
        XCTAssertEqual(RaceSetupLayout.stackedOffset(inside: 408), 0)
    }

    func testIPadPairIsCentredInBoundsWithAWiderGarage() {
        // iPads held sideways (inside the 16 pt margins): 13-inch, 11-inch, mini, and a Stage Manager window.
        for inside in [1344.0, 1162, 1101, 868] {
            let vote = RaceSetupLayout.voteWidth(inside: inside, big: true)
            let garage = RaceSetupLayout.garageWidth(inside: inside, big: true)
            let offset = RaceSetupLayout.sideBySideOffset(inside: inside, big: true)
            // In bounds and centred: the two columns, the gap and two equal margins fill the width.
            XCTAssertEqual(vote + 20 + garage + 2 * offset, inside, accuracy: 1e-9, "inside \(inside)")
            XCTAssertLessThanOrEqual(vote, RaceSetupLayout.maxVoteWidth)
            // Two cup cards side by side stay readable, and the garage is at least as wide as a phone's.
            XCTAssertGreaterThanOrEqual(vote, 440, "inside \(inside)")
            XCTAssertGreaterThanOrEqual(garage, RaceSetupLayout.garageWidth(inside: inside))
            XCTAssertLessThanOrEqual(garage, RaceSetupLayout.maxBigGarageWidth)
            // The header never ends up closer to the corner circles than on a phone.
            XCTAssertGreaterThanOrEqual(RaceSetupLayout.headerLeading(clearance: clearance, offset: offset) + offset,
                                        clearance)
        }
        // On the big iPads the garage gets its full width, so its chips wrap three or four a row.
        XCTAssertEqual(RaceSetupLayout.garageWidth(inside: 1344, big: true), RaceSetupLayout.maxBigGarageWidth)

        // Stacked in a wide space (never on a phone): the column is capped and centred.
        XCTAssertEqual(RaceSetupLayout.stackedOffset(inside: 900) * 2 + RaceSetupLayout.maxVoteWidth, 900)
    }
}
