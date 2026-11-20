import XCTest
@testable import AppUI

/// iPad sizing rules (`ScreenLayout`, `ThumbReach`). Sizes are real windows in points: iPhone 16 Pro 402 × 874,
/// iPad Pro 13-inch 1032 × 1376, iPad Pro 11-inch 834 × 1210, iPad mini 744 × 1133, plus Split View and Stage
/// Manager windows.
final class ScreenLayoutTests: XCTestCase {
    private typealias Size = (width: Double, height: Double)

    private let iPhone: Size = (402, 874)
    private let iPhoneSideways: Size = (874, 402)
    private let pad13: Size = (1032, 1376)
    private let pad13Sideways: Size = (1376, 1032)
    private let pad11Sideways: Size = (1210, 834)
    private let miniSideways: Size = (1133, 744)
    private let splitThird: Size = (320, 1032)      // a third of a 13-inch iPad held sideways
    private let stageWindow: Size = (900, 700)

    private func frame(_ orientation: GameOrientation, _ size: Size, _ device: DeviceKind = .pad) -> Size {
        ScreenLayout.gameFrame(for: orientation, width: size.width, height: size.height, device: device)
    }

    func testPhoneAlwaysGetsTheWholeWindow() {
        for orientation in GameOrientation.allCases {
            for size in [iPhone, iPhoneSideways, pad13] {
                let f = frame(orientation, size, .phone)
                XCTAssertEqual(f.width, size.width)
                XCTAssertEqual(f.height, size.height)
                XCTAssertFalse(ScreenLayout.suggestsTurningSideways(for: orientation, width: size.width,
                                                                    height: size.height, device: .phone))
            }
        }
    }

    func testLandscapeGameFillsAnIPadHeldSideways() {
        for size in [pad13Sideways, pad11Sideways, miniSideways] {
            let f = frame(.landscape, size)
            XCTAssertEqual(f.width, size.width)
            XCTAssertEqual(f.height, size.height, accuracy: 0.5)
            XCTAssertFalse(ScreenLayout.suggestsTurningSideways(for: .landscape, width: size.width,
                                                                height: size.height, device: .pad))
        }
    }

    func testLandscapeGameLetterboxesInAnUprightIPad() {
        let f = frame(.landscape, pad13)
        XCTAssertEqual(f.width, 1032)
        XCTAssertEqual(f.height, 774, accuracy: 0.01)   // 4:3
        XCTAssertTrue(ScreenLayout.suggestsTurningSideways(for: .landscape, width: pad13.width, height: pad13.height,
                                                           device: .pad))
        // A narrow Split View column too: never wider than the window, never taller than 4:3 allows.
        let narrow = frame(.landscape, splitThird)
        XCTAssertEqual(narrow.width, 320)
        XCTAssertEqual(narrow.height, 240, accuracy: 0.01)
    }

    func testPortraitGameKeepsAColumnOnAWideIPad() {
        let f = frame(.portrait, pad13Sideways)
        XCTAssertEqual(f.width, 1032)                    // square at most
        XCTAssertEqual(f.height, 1032)
        let upright = frame(.portrait, pad13)
        XCTAssertEqual(upright.width, 1032)              // an upright iPad is already narrower than tall
        XCTAssertEqual(upright.height, 1376)
        let stage = frame(.portrait, stageWindow)
        XCTAssertEqual(stage.width, 700)
        XCTAssertFalse(ScreenLayout.suggestsTurningSideways(for: .portrait, width: pad13Sideways.width,
                                                            height: pad13Sideways.height, device: .pad))
    }

    func testFramesNeverExceedTheWindow() {
        var sizes: [Size] = []
        for w in stride(from: 300.0, through: 1400, by: 77) {
            for h in stride(from: 300.0, through: 1400, by: 91) { sizes.append((w, h)) }
        }
        for size in sizes {
            for orientation in GameOrientation.allCases {
                let f = frame(orientation, size)
                XCTAssertLessThanOrEqual(f.width, size.width)
                XCTAssertLessThanOrEqual(f.height, size.height)
                XCTAssertGreaterThan(f.width, 0)
                XCTAssertGreaterThan(f.height, 0)
                if orientation == .landscape {
                    XCTAssertGreaterThanOrEqual(f.width / f.height, ScreenLayout.minLandscapeAspect - 1e-9)
                } else {
                    XCTAssertLessThanOrEqual(f.width / f.height, ScreenLayout.maxPortraitAspect + 1e-9)
                }
            }
        }
    }

    func testZeroSizeIsLeftAlone() {
        let f = frame(.landscape, (0, 0))
        XCTAssertEqual(f.width, 0)
        XCTAssertEqual(f.height, 0)
    }

    func testBigScreens() {
        XCTAssertFalse(ScreenLayout.isBig(width: iPhone.width, height: iPhone.height))
        XCTAssertFalse(ScreenLayout.isBig(width: 440, height: 956))         // the biggest iPhone
        XCTAssertFalse(ScreenLayout.isBig(width: splitThird.width, height: splitThird.height))
        XCTAssertTrue(ScreenLayout.isBig(width: pad13.width, height: pad13.height))
        XCTAssertTrue(ScreenLayout.isBig(width: miniSideways.width, height: miniSideways.height))
    }

    func testThumbReachIsZeroOnPhones() {
        for size in [iPhone, iPhoneSideways, (956.0, 440.0), splitThird] {
            XCTAssertEqual(ThumbReach.sideInset(width: size.0, height: size.1), 0)
            XCTAssertEqual(ThumbReach.bottomInset(width: size.0, height: size.1), 0)
        }
    }

    func testThumbReachOnIPads() {
        // 13-inch sideways: 3% of 1376 = 41 pt in from each side, 6% of 1032 = 62 pt up.
        XCTAssertEqual(ThumbReach.sideInset(width: 1376, height: 1032), 41.28, accuracy: 0.01)
        XCTAssertEqual(ThumbReach.bottomInset(width: 1376, height: 1032), 61.92, accuracy: 0.01)
        // The mini letterboxed upright (744 × 558 frame) is not big: phone-like corners.
        XCTAssertEqual(ThumbReach.sideInset(width: 744, height: 558), 0)
        // Clamped between 20 and 48 pt from the sides, 24 and 64 pt from the bottom.
        XCTAssertEqual(ThumbReach.sideInset(width: 3000, height: 2000), 48)
        XCTAssertEqual(ThumbReach.bottomInset(width: 3000, height: 2000), 64)
        XCTAssertEqual(ThumbReach.sideInset(width: 600, height: 600), 20)
        XCTAssertEqual(ThumbReach.bottomInset(width: 600, height: 600), 36)
    }

    func testHomeColumns() {
        XCTAssertEqual(ScreenLayout.homeColumns(contentWidth: 370, accessibilityText: false), 2)
        XCTAssertEqual(ScreenLayout.homeColumns(contentWidth: ScreenLayout.readableWidth, accessibilityText: false), 3)
        XCTAssertEqual(ScreenLayout.homeColumns(contentWidth: ScreenLayout.readableWidth, accessibilityText: true), 1)
    }

    func testTurnHintOnlyWhenUprightWithRoomForThePill() {
        // An upright 13-inch: a 602 pt band (1376 - 774), the iPad is upright: show it.
        XCTAssertTrue(ScreenLayout.showsTurnHint(for: .landscape, width: 1032, height: 1376, device: .pad,
                                                 interfaceIsPortrait: true))
        // The same window shape in a sideways iPad (multitasking): turning would not help.
        XCTAssertFalse(ScreenLayout.showsTurnHint(for: .landscape, width: 1032, height: 1376, device: .pad,
                                                  interfaceIsPortrait: false))
        // A Stage Manager window 900 x 700: a 25 pt band, too thin for the pill.
        XCTAssertFalse(ScreenLayout.showsTurnHint(for: .landscape, width: 900, height: 700, device: .pad,
                                                  interfaceIsPortrait: true))
        // Portrait games and phones never.
        XCTAssertFalse(ScreenLayout.showsTurnHint(for: .portrait, width: 1032, height: 1376, device: .pad,
                                                  interfaceIsPortrait: true))
        XCTAssertFalse(ScreenLayout.showsTurnHint(for: .landscape, width: 402, height: 874, device: .phone,
                                                  interfaceIsPortrait: true))
    }

    func testTooSmallToPlay() {
        // A landscape game in a 320 pt Split View column: 320 x 240.
        XCTAssertTrue(ScreenLayout.isTooSmallToPlay(for: .landscape, width: 320, height: 1032, device: .pad))
        // A portrait game there is fine (320 wide, phone-like).
        XCTAssertFalse(ScreenLayout.isTooSmallToPlay(for: .portrait, width: 320, height: 1032, device: .pad))
        XCTAssertFalse(ScreenLayout.isTooSmallToPlay(for: .landscape, width: 1376, height: 1032, device: .pad))
        XCTAssertFalse(ScreenLayout.isTooSmallToPlay(for: .landscape, width: 1032, height: 1376, device: .pad))
        // Never on a phone, even the smallest (an SE in Display Zoom held sideways).
        XCTAssertFalse(ScreenLayout.isTooSmallToPlay(for: .landscape, width: 568, height: 320, device: .phone))
        // Not measured yet.
        XCTAssertFalse(ScreenLayout.isTooSmallToPlay(for: .landscape, width: 0, height: 0, device: .pad))
    }
}
