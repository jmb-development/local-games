import XCTest
import AppUI
import GameCore
@testable import PerkDuel

/// Splat Pack's light/dark colours hold WCAG contrast on the surfaces they sit on in both modes.
final class PerkDuelPaletteTests: XCTestCase {
    private let pairs: [(String, ThemeColor)] = [("bubble", DuelPalette.bubble), ("pea", DuelPalette.pea),
                                                 ("stickEdge", DuelPalette.stickEdge),
                                                 ("legendary", DuelPalette.legendary)]

    func testHUDAndCardColoursHoldThreeToOneInBothModes() {
        for (name, pair) in pairs {
            XCTAssertGreaterThanOrEqual(DuelPalette.worstContrast(pair.light, on: DuelPalette.lightGrounds), 3,
                                        "\(name) light")
            XCTAssertGreaterThanOrEqual(DuelPalette.worstContrast(pair.dark, on: DuelPalette.darkGrounds), 3,
                                        "\(name) dark")
        }
    }

    func testEveryPlayerMarkHoldsThreeToOneInBothModes() {
        for i in 0..<PlayerPalette.count {
            let mark = DuelPalette.playerMark(index: i)
            XCTAssertGreaterThanOrEqual(DuelPalette.worstContrast(mark.light, on: DuelPalette.lightGrounds), 3,
                                        "player \(i) light")
            XCTAssertGreaterThanOrEqual(DuelPalette.worstContrast(mark.dark, on: DuelPalette.darkGrounds), 3,
                                        "player \(i) dark")
        }
    }

    func testPlayerMarksStayTheirOwnColourWhenTheyAlreadyRead() {
        // Only colours that fail are moved: Red's deep shade is used as it is in light mode, Yellow is darkened.
        XCTAssertEqual(DuelPalette.playerMark(index: 0).light, HexColor(PlayerTint.deepHex[0]))
        XCTAssertNotEqual(DuelPalette.playerMark(index: 3).light, HexColor(PlayerTint.deepHex[3]))
        XCTAssertEqual(DuelPalette.playerMark(index: 3).dark, HexColor(PlayerTint.brightDarkHex[3]))
    }

    func testShellInkUsedForTextAndEmptyPipsReads() {
        // Text: 4.5:1; hollow pips and spent peas use secondary ink as a non-text mark (3:1).
        for ground in DuelPalette.lightGrounds {
            XCTAssertGreaterThanOrEqual(DesignTokens.Ink.primary.light.contrast(with: ground), 4.5)
            XCTAssertGreaterThanOrEqual(DesignTokens.Ink.secondary.light.contrast(with: ground), 4.5)
        }
        for ground in DuelPalette.darkGrounds {
            XCTAssertGreaterThanOrEqual(DesignTokens.Ink.primary.dark.contrast(with: ground), 4.5)
            XCTAssertGreaterThanOrEqual(DesignTokens.Ink.secondary.dark.contrast(with: ground), 4.5)
        }
        // The table is always a light cloth: the chevron and knob rim ink reads on every cloth.
        XCTAssertGreaterThanOrEqual(DuelPalette.worstContrast(DuelPalette.tableInk, on: Array(DuelPalette.lightGrounds)), 4.5)
    }
}
