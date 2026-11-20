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
        XCTAssertEqual(RaceSetupLayout.garageWidth(inside: 702), 320.54, accuracy: 1e-9)
        XCTAssertEqual(RaceSetupLayout.garageWidth(inside: 635), 290)
        XCTAssertEqual(RaceSetupLayout.stackedOffset(inside: 370), 0)
        XCTAssertEqual(RaceSetupLayout.stackedOffset(inside: 408), 0)
    }

    func testIPadVoteColumnIsReadableAndCentred() {
        // iPad Pro 13-inch held sideways: 1376 - 32.
        let inside = 1344.0
        XCTAssertEqual(RaceSetupLayout.voteWidth(inside: inside), 640)
        XCTAssertEqual(RaceSetupLayout.garageWidth(inside: inside), 340)
        XCTAssertEqual(RaceSetupLayout.sideBySideOffset(inside: inside), 172)
        // Far from the corner circles, so the header lines up with the cards.
        XCTAssertEqual(RaceSetupLayout.headerLeading(clearance: clearance, offset: 172), 0)

        // iPad mini held sideways (1133 - 32): centred by 50.5, so the header keeps the rest of its inset.
        XCTAssertEqual(RaceSetupLayout.sideBySideOffset(inside: 1101), 50.5)
        XCTAssertEqual(RaceSetupLayout.headerLeading(clearance: clearance, offset: 50.5), 37.5)

        // A Stage Manager window just wider than the cap needs: nothing to centre.
        XCTAssertEqual(RaceSetupLayout.sideBySideOffset(inside: 868), 0)
        XCTAssertEqual(RaceSetupLayout.voteWidth(inside: 868), 508)

        // Stacked in a wide space (never on a phone): the column is capped and centred too.
        XCTAssertEqual(RaceSetupLayout.stackedOffset(inside: 900), 130)
    }
}
