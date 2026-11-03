import AppUI
import GameCore

/// Splat Pack's light/dark colour pairs for everything that sits on the shell's surfaces rather than on the table:
/// HUD glass, the sticks, the perk cards and the scoreboards. The table itself is fixed colours (`DuelColors`,
/// `TablePaint`), and it is always a light cloth, so anything drawn straight on it uses fixed dark ink.
///
/// Every value holds at least 3:1 against the surfaces it sits on in its mode (checked in `PerkDuelPaletteTests`):
/// light mode is judged on linen, cream cards and oat chips; dark mode on the walnut card, raised and oat surfaces.
enum DuelPalette {
    /// Soap bubble icon on the health chip (pale duck-egg vanishes on light glass).
    static let bubble = ThemeColor(0x2B7480, 0x8CCFD8)
    /// Peas left in the bowl, and the refill bar (leaf green is too pale on light glass).
    static let pea = ThemeColor(0x4A8229, 0x79B54A)
    /// The sticks' rim and dashed inner ring, so the resting rings show on a light cloth through light glass.
    static let stickEdge = ThemeColor(0x7A6C61, 0xBFAF9E)
    /// Legendary perk borders and chip outlines (butter on cream is about 1.7:1; a deep ochre in light mode).
    static let legendary = ThemeColor(0x9A6F0E, 0xEDC25A)
    /// The fixed ink for marks drawn straight on the table (the move stick's direction chevron, the knob rim).
    static let tableInk = KitchenPalette.contact

    /// The contrast a player-colour mark or outline needs on its surface (WCAG non-text).
    static let minimumContrast = 3.0

    /// Light-mode surfaces a HUD or card element can sit on (linen cloth under glass, cards, chips).
    static let lightGrounds: [HexColor] = [KitchenPalette.linen, DesignTokens.Surface.card.light,
                                           DesignTokens.Surface.raised.light, DesignTokens.Surface.oat.light,
                                           KitchenPalette.linen.mixed(with: KitchenPalette.glazes[2], amount: 0.14)]
    /// Dark-mode surfaces (walnut card, raised and oat).
    static let darkGrounds: [HexColor] = [DesignTokens.Surface.card.dark, DesignTokens.Surface.raised.dark,
                                          DesignTokens.Surface.oat.dark]

    /// The lowest contrast `colour` has with any of `grounds`.
    static func worstContrast(_ colour: HexColor, on grounds: [HexColor]) -> Double {
        grounds.map { colour.contrast(with: $0) }.min() ?? 21
    }

    /// `colour` moved toward `target` in small steps until it holds `minimumContrast` on every ground.
    static func readable(_ colour: HexColor, toward target: HexColor, on grounds: [HexColor]) -> HexColor {
        var t = 0.0
        var c = colour
        while worstContrast(c, on: grounds) < minimumContrast && t < 1 {
            t += 0.05
            c = colour.mixed(with: target, amount: t)
        }
        return c
    }

    /// A player's colour for outlines, rings, pips, checkmarks and timers on HUD glass and cards: the deep shade in
    /// light mode (Yellow darkened to ochre), the bright dark-mode shade in dark mode (Purple lifted a little).
    static func playerMark(index: Int) -> ThemeColor { marks[PlayerTint.wrappedIndex(index)] }

    /// Every player's mark, worked out once (the views and the minimap ask for these every frame).
    private static let marks: [ThemeColor] = (0..<PlayerPalette.count).map(makeMark)

    private static func makeMark(_ i: Int) -> ThemeColor {
        let light = readable(HexColor(PlayerTint.deepHex[i]), toward: DesignTokens.Ink.primary.light, on: lightGrounds)
        let dark = readable(HexColor(PlayerTint.brightDarkHex[i]), toward: .white, on: darkGrounds)
        return ThemeColor(light.rgb, dark.rgb)
    }

    /// A player's mark colour for the minimap and other fixed light cloths (the light-mode value in both modes).
    static func playerMarkOnCloth(index: Int) -> HexColor { playerMark(index: index).light }
}

#if os(iOS)
import SwiftUI

extension DuelPalette {
    /// `playerMark(index:)` as a dynamic SwiftUI colour.
    static func playerMarkColor(index: Int) -> Color { playerMark(index: index).color }
}
#endif
