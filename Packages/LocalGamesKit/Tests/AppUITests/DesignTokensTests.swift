import XCTest
import GameCore
@testable import AppUI

/// The Warm Kitchen token values and their contrast / colour-vision guarantees (docs/ART_DIRECTION.md).
final class DesignTokensTests: XCTestCase {
    // MARK: Chrome

    func testChromeCirclesAreSmallButKeepFullHitTargets() {
        // Leave / menu / How to play: a quiet 30-32 pt circle inside a 44 pt tap target.
        XCTAssertTrue((30...32).contains(AppTheme.HUD.chromeButtonSize))
        XCTAssertGreaterThanOrEqual(AppTheme.HUD.hitTarget, 44)
        XCTAssertLessThan(AppTheme.HUD.chromeButtonSize, AppTheme.HUD.hitTarget)
    }

    // MARK: Hex colours

    func testHexColourComponentsAndMaths() {
        let c = HexColor(0xF6EFE3)
        XCTAssertEqual(c.hexString, "#F6EFE3")
        XCTAssertEqual(HexColor(red: c.red, green: c.green, blue: c.blue), c)
        XCTAssertEqual(HexColor(0x000000).contrast(with: .white), 21, accuracy: 0.01)
        XCTAssertEqual(c.mixed(with: c, amount: 0.7), c)
        XCTAssertEqual(HexColor(0x000000).mixed(with: .white, amount: 1), .white)
        // Haze: nothing before 60% of the far distance, at most 35% toward the wall.
        let tomato = KitchenPalette.tomato
        XCTAssertEqual(tomato.tinted(towardHorizon: 0.5), tomato)
        XCTAssertEqual(tomato.tinted(towardHorizon: 1.0), tomato.mixed(with: KitchenPalette.wall, amount: 0.35))
        XCTAssertEqual(tomato.tinted(towardHorizon: 3), tomato.tinted(towardHorizon: 1))
    }

    // MARK: Shell contrast

    func testTextMeetsContrastOnEverySurface() {
        let surfaces = [DesignTokens.Surface.base, DesignTokens.Surface.card, DesignTokens.Surface.raised, DesignTokens.Surface.oat]
        for dark in [false, true] {
            for high in [false, true] {
                for s in surfaces {
                    let bg = s.resolved(dark: dark, highContrast: high)
                    let primary = DesignTokens.Ink.primary.resolved(dark: dark, highContrast: high)
                    let secondary = DesignTokens.Ink.secondary.resolved(dark: dark, highContrast: high)
                    XCTAssertGreaterThanOrEqual(primary.contrast(with: bg), 4.5, "primary on \(bg.hexString)")
                    XCTAssertGreaterThanOrEqual(secondary.contrast(with: bg), 4.5, "secondary on \(bg.hexString)")
                }
            }
        }
        // The spec's quoted ratios.
        XCTAssertEqual(DesignTokens.Ink.primary.light.contrast(with: DesignTokens.Surface.base.light), 13.7, accuracy: 0.1)
        XCTAssertEqual(DesignTokens.Ink.primary.dark.contrast(with: DesignTokens.Surface.base.dark), 15.2, accuracy: 0.1)
        // Captions only: tertiary still reaches 3:1 on the base.
        XCTAssertGreaterThanOrEqual(DesignTokens.Ink.tertiary.light.contrast(with: DesignTokens.Surface.base.light), 3)
        XCTAssertGreaterThanOrEqual(DesignTokens.Ink.tertiary.dark.contrast(with: DesignTokens.Surface.base.dark), 3)
    }

    func testIncreaseContrastOverrides() {
        XCTAssertEqual(DesignTokens.Ink.secondary.resolved(dark: false, highContrast: true), DesignTokens.Ink.primary.light)
        XCTAssertEqual(DesignTokens.Ink.secondary.resolved(dark: true, highContrast: true), DesignTokens.Ink.primary.dark)
        XCTAssertEqual(DesignTokens.Line.hairline.resolved(dark: false, highContrast: true), DesignTokens.Ink.tertiary.light)
        XCTAssertEqual(DesignTokens.Surface.base.resolved(dark: false, highContrast: true), DesignTokens.Surface.base.light)
    }

    func testAccentLabelsReadInBothModes() {
        let accents = [DesignTokens.Accent.terracotta, DesignTokens.Accent.sage, DesignTokens.Accent.butter,
                       DesignTokens.Accent.duckEgg, DesignTokens.Accent.tomato]
        for accent in accents {
            for fill in [accent.light, accent.dark] {
                let label = DesignTokens.label(on: fill)
                XCTAssertGreaterThanOrEqual(label.contrast(with: fill), 4.5, "label on \(fill.hexString)")
            }
        }
        // Terracotta: white label in light mode, ink in dark mode.
        XCTAssertEqual(DesignTokens.label(on: DesignTokens.Accent.terracotta.light), .white)
        XCTAssertEqual(DesignTokens.label(on: DesignTokens.Accent.terracotta.dark), DesignTokens.Ink.primary.light)
        // Butter and duck-egg always take ink.
        XCTAssertTrue(DesignTokens.prefersInkLabel(on: DesignTokens.Accent.butter.light))
        XCTAssertTrue(DesignTokens.prefersInkLabel(on: DesignTokens.Accent.duckEgg.light))
    }

    // MARK: Scales

    func testSpacingRadiusAndElevationScales() {
        XCTAssertEqual([AppTheme.Spacing.xxs, AppTheme.Spacing.xs, AppTheme.Spacing.s, AppTheme.Spacing.m,
                        AppTheme.Spacing.l, AppTheme.Spacing.xl, AppTheme.Spacing.xxl, AppTheme.Spacing.xxxl],
                       [4, 8, 12, 16, 20, 24, 32, 48])
        XCTAssertEqual(AppTheme.Spacing.gutter, 16)
        XCTAssertEqual([AppTheme.Radius.tiny, AppTheme.Radius.small, AppTheme.Radius.tile, AppTheme.Radius.card,
                        AppTheme.Radius.sheet], [6, 12, 18, 24, 32])
        XCTAssertEqual(AppTheme.Elevation.resting.layers.count, 2)
        XCTAssertEqual(AppTheme.Elevation.lifted.layers, [AppTheme.ShadowLayer(opacity: 0.16, radius: 20, y: 12)])
        XCTAssertEqual(AppTheme.Elevation.contact.layers, [AppTheme.ShadowLayer(opacity: 0.18, radius: 3, y: 2)])
        XCTAssertEqual(AppTheme.Motion.pressScale, 0.96)
        XCTAssertLessThanOrEqual(AppTheme.Motion.reducedDuration, 0.2)
        XCTAssertGreaterThanOrEqual(AppTheme.TabletopCamera.elevation.lowerBound, AppTheme.TabletopCamera.minimumElevation)
    }

    // MARK: Kitchen palette

    func testWorldsHaveNoPureWhiteOrBlack() {
        let world: [HexColor] = [KitchenPalette.linen, KitchenPalette.ginghamBlue, KitchenPalette.ginghamRed,
                                 KitchenPalette.woodLight, KitchenPalette.woodDark, KitchenPalette.woodRaw,
                                 KitchenPalette.ceramic, KitchenPalette.steel, KitchenPalette.steelBrushed,
                                 KitchenPalette.stoneware, KitchenPalette.terracottaPot, KitchenPalette.wall,
                                 KitchenPalette.wallZenith, KitchenPalette.chalk, KitchenPalette.contact,
                                 KitchenPalette.tomato, KitchenPalette.leaf, KitchenPalette.butter, KitchenPalette.crust,
                                 KitchenPalette.cookie, KitchenPalette.syrup, KitchenPalette.chocolate, KitchenPalette.rubber,
                                 KitchenPalette.castIron, KitchenPalette.felt, KitchenPalette.glass, KitchenPalette.skin]
            + KitchenPalette.glazes
        for c in world {
            XCTAssertNotEqual(c.rgb, 0xFFFFFF, c.hexString)
            XCTAssertNotEqual(c.rgb, 0x000000, c.hexString)
        }
        XCTAssertEqual(KitchenPalette.glazes.count, 4)
    }

    func testGlazesNeverMatchAPlayerColour() {
        for glaze in KitchenPalette.glazes {
            for i in 0..<PlayerPalette.count {
                let player = PlayerTint(index: i)
                XCTAssertGreaterThan(PaletteVision.deltaE((glaze.red, glaze.green, glaze.blue),
                                                          (player.red, player.green, player.blue)), 10,
                                     "glaze \(glaze.hexString) vs \(PlayerTint.name(forIndex: i))")
            }
        }
    }

    // MARK: Teams

    func testTeamPairs() {
        XCTAssertEqual(TeamColor.kickabout.map(\.bright), [HexColor(0x34BFCB), HexColor(0xF9BD1F)])
        XCTAssertEqual(TeamColor.spoonBall.map(\.bright), [HexColor(0xDB3B36), HexColor(0x7BCB6E)])
        XCTAssertEqual(TeamColor.basil, HexColor(0x7BCB6E))
        // Exactly one side of each pair carries the cream band.
        XCTAssertEqual(TeamColor.kickabout.filter(\.hasCreamBand).map(\.name), ["Mustard"])
        XCTAssertEqual(TeamColor.spoonBall.filter(\.hasCreamBand).map(\.name), ["Basils"])
        for team in TeamColor.kickabout + TeamColor.spoonBall {
            XCTAssertGreaterThanOrEqual(team.label.contrast(with: team.deep), 3, team.name)
        }
        // The two sides' brights stay apart under every simulated deficiency; their deeps (bases, team rings and
        // figure trims) for red-blind eyes too, and in lightness alone (a grey photo, a dim screen).
        func rgb(_ c: HexColor) -> PaletteVision.RGB { (c.red, c.green, c.blue) }
        for pair in [TeamColor.kickabout, TeamColor.spoonBall] {
            let a = pair[0], b = pair[1]
            XCTAssertGreaterThan(PaletteVision.worstCaseDeltaE(rgb(a.bright), rgb(b.bright)), 20, a.name)
            XCTAssertGreaterThanOrEqual(PaletteVision.deltaE(rgb(a.deep), rgb(b.deep), as: .protanopia), 25, a.name)
            XCTAssertGreaterThanOrEqual(a.deep.contrast(with: b.deep), 1.5, a.name)
        }
    }

    /// Spoon Ball's action discs are painted in the player's team control colour with a white symbol and word, and
    /// the team marks sit in that colour on a chalk disc: both at 4.5:1 or better. The Basils' control green is
    /// darker than their deep (which stays apart from the Tomatoes' deep in lightness, `testTeamPairs`).
    func testSpoonBallTeamControlsCarryWhiteLabels() {
        for team in TeamColor.spoonBall {
            XCTAssertEqual(team.controlLabel, .white, team.name)
            XCTAssertGreaterThanOrEqual(HexColor.white.contrast(with: team.control), 4.5, team.name)
            XCTAssertGreaterThanOrEqual(KitchenPalette.chalk.contrast(with: team.control), 4.5, team.name)
            XCTAssertLessThanOrEqual(team.control.luminance, team.deep.luminance, team.name)
        }
        XCTAssertEqual(TeamColor.spoonBall.map(\.deep), [HexColor(0xC0352F), HexColor(0x4E9A43)])
        XCTAssertEqual(TeamColor.kickabout.map(\.control), TeamColor.kickabout.map(\.deep))
    }
}

/// Player palette values, shades, marks and colour-blind-aware assignment.
final class PlayerTintTests: XCTestCase {
    func testPaletteValuesMatchTheArtDirection() {
        let bright: [UInt32] = [0xDB3B36, 0x3F78DB, 0x3A9A55, 0xF9BD1F, 0x653399, 0xEE7424, 0x4FCDDC, 0xEB64AA]
        XCTAssertEqual(PlayerTint.all.map(\.hex.rgb), bright)
        XCTAssertEqual(PlayerTint.names, ["Red", "Blue", "Green", "Yellow", "Purple", "Orange", "Teal", "Pink"])
        XCTAssertEqual((0..<8).map { PlayerTint(buttonIndex: $0).hex.rgb }, PlayerTint.deepHex)
        XCTAssertEqual((0..<8).map { PlayerTint(index: $0, shade: .brightDark).hex.rgb }, PlayerTint.brightDarkHex)
        XCTAssertEqual(PlayerTint(index: 9, shade: .deep), PlayerTint(index: 1, shade: .deep), "wraps")
    }

    func testDeepFillsCarryReadableLabels() {
        for i in 0..<PlayerPalette.count {
            let t = PlayerTint(buttonIndex: i)
            let label = t.prefersDarkLabel ? DesignTokens.Ink.primary.light : HexColor.white
            XCTAssertGreaterThanOrEqual(label.contrast(with: t.hex), 4.5, PlayerTint.name(forIndex: i))
        }
    }

    func testMarkSymbols() {
        XCTAssertEqual((0..<8).map { PlayerTint.markSymbol(forIndex: $0) },
                       ["circle.fill", "square.fill", "triangle.fill", "diamond.fill", "star.fill", "hexagon.fill",
                        "seal.fill", "heart.fill"])
        XCTAssertEqual(Set(PlayerTint.markSymbols).count, PlayerPalette.count)
        XCTAssertEqual(PlayerTint.markSymbol(forIndex: -1), "heart.fill")
    }

    func testPaletteSeparatesUnderColourBlindness() {
        func closest(_ d: PaletteVision.Deficiency) -> Double {
            var best = Double.infinity
            for i in 0..<PlayerPalette.count {
                for j in (i + 1)..<PlayerPalette.count {
                    best = min(best, PaletteVision.deltaE(PlayerPalette.colors[i], PlayerPalette.colors[j], as: d))
                }
            }
            return best
        }
        XCTAssertGreaterThanOrEqual(closest(.deuteranopia), 18)
        XCTAssertGreaterThanOrEqual(closest(.protanopia), 19)
        XCTAssertGreaterThanOrEqual(closest(.tritanopia), 14.5)
    }

    func testFirstFourPicksStayFarApart() {
        func picks(from start: Int?) -> [Int] {
            var taken: Set<Int> = start.map { [$0] } ?? []
            var order = start.map { [$0] } ?? []
            while let next = PaletteVision.mostDistinctFreeIndex(taken: taken) {
                XCTAssertFalse(taken.contains(next))
                taken.insert(next)
                order.append(next)
            }
            return order
        }
        // From an empty lobby, and from each host colour that can lead a well-separated four.
        for start in [nil, 0, 3, 4, 6] as [Int?] {
            let order = picks(from: start)
            XCTAssertEqual(Set(order), Set(0..<PlayerPalette.count), "every colour is handed out once")
            let four = Array(order.prefix(4))
            for a in 0..<4 {
                for b in (a + 1)..<4 {
                    for d in PaletteVision.Deficiency.allCases {
                        XCTAssertGreaterThanOrEqual(
                            PaletteVision.deltaE(PlayerPalette.colors[four[a]], PlayerPalette.colors[four[b]], as: d), 35,
                            "start \(String(describing: start)): \(four[a]) vs \(four[b]) under \(d)")
                    }
                }
            }
        }
        XCTAssertEqual(picks(from: nil).prefix(4), [0, 4, 6, 3])
        XCTAssertNil(PaletteVision.mostDistinctFreeIndex(taken: Set(0..<PlayerPalette.count)))
        XCTAssertEqual(PlayerTint.mostDistinctFreeIndex(taken: []), 0)
    }
}
