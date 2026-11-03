import Foundation
import GameCore

/// A player's colour from `PlayerPalette` as plain RGB, so colour logic is testable without SwiftUI.
/// On iOS use `Color(player:)` / `Color(paletteIndex:)`, which are built from this.
public struct PlayerTint: Hashable, Sendable {
    /// Red, 0...1.
    public let red: Double
    /// Green, 0...1.
    public let green: Double
    /// Blue, 0...1.
    public let blue: Double

    /// The palette colour at `index`, wrapping out-of-range (including negative) indices.
    public init(index: Int) {
        let c = PlayerPalette.colors[Self.wrappedIndex(index)]
        red = c.r
        green = c.g
        blue = c.b
    }

    /// The colour the lobby assigned to `player`.
    public init(player: PlayerInfo) { self.init(index: player.colorIndex) }

    /// `index` folded into `0..<PlayerPalette.count`.
    public static func wrappedIndex(_ index: Int) -> Int {
        let n = PlayerPalette.count
        return ((index % n) + n) % n
    }

    /// Human names for the palette colours, for accessibility labels ("Red", "Blue", …).
    public static let names = ["Red", "Blue", "Green", "Yellow", "Purple", "Orange", "Teal", "Pink"]

    /// The name of the palette colour at `index` (wrapping), or "Color N" if the palette grew past `names`.
    public static func name(forIndex index: Int) -> String {
        let i = wrappedIndex(index)
        return i < names.count ? names[i] : "Color \(i + 1)"
    }

    /// Every palette colour, in palette order.
    public static var all: [PlayerTint] { (0..<PlayerPalette.count).map { PlayerTint(index: $0) } }

    /// WCAG relative luminance (0 = black, 1 = white).
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(red) + 0.7152 * lin(green) + 0.0722 * lin(blue)
    }

    /// Creates a tint from raw RGB, 0...1.
    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Which version of a player's colour to use.
    public enum Shade: Sendable, CaseIterable {
        /// Avatars, 3D paint, rings, minimap dots (light mode; 3D always uses this).
        case bright
        /// The bright colour for dark-mode shell screens (a little lighter, so it holds up on warm browns).
        case brightDark
        /// Filled controls: buttons, selected chips, turn banners, the "you" outline. White label except Yellow.
        case deep
    }

    /// Deep fills, palette order (docs/ART_DIRECTION.md 2c).
    public static let deepHex: [UInt32] = [0xC0352F, 0x2F62C4, 0x2B7A43, 0xD9A520, 0x653399, 0xB9561A, 0x12808C, 0xC23C80]
    /// Bright colours for dark mode, palette order.
    public static let brightDarkHex: [UInt32] = [0xEC5650, 0x6FA0F2, 0x45A862, 0xF9C33A, 0x7E4CC6, 0xF58540, 0x5FD6E3, 0xF07AB8]

    /// The palette colour at `index` (wrapping) in `shade`.
    public init(index: Int, shade: Shade) {
        let i = Self.wrappedIndex(index)
        switch shade {
        case .bright: self.init(index: i)
        case .brightDark: self.init(hex: Self.brightDarkHex[i % Self.brightDarkHex.count])
        case .deep: self.init(hex: Self.deepHex[i % Self.deepHex.count])
        }
    }

    /// A tint from 0xRRGGBB.
    public init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// The deep version of the palette colour at `index`, for filling a control (a button, a selected chip, a turn
    /// banner) so its label stays readable: white on every deep colour except Yellow, which takes ink.
    /// Avatars keep the bright palette colours.
    public init(buttonIndex index: Int) { self.init(index: index, shade: .deep) }

    /// SF Symbols that mark each palette colour with a shape, so colour is never the only cue: circle, square,
    /// triangle, diamond, star, hexagon, seal, heart. Shown at 9-12 pt bottom-trailing on avatars, in strips,
    /// scoreboards, results rows and 3D name badges; minimap dots are drawn as the shape.
    public static let markSymbols = ["circle.fill", "square.fill", "triangle.fill", "diamond.fill", "star.fill",
                                     "hexagon.fill", "seal.fill", "heart.fill"]

    /// The shape mark for the palette colour at `index` (wrapping).
    public static func markSymbol(forIndex index: Int) -> String {
        markSymbols[wrappedIndex(index) % markSymbols.count]
    }

    /// The colour as `HexColor`.
    public var hex: HexColor { HexColor(red: red, green: green, blue: blue) }

    /// The free palette index easiest to tell apart from `taken` under colour-blind simulation (see
    /// `PaletteVision.mostDistinctFreeIndex(taken:)`); nil when all are taken.
    public static func mostDistinctFreeIndex(taken: Set<Int>) -> Int? { PaletteVision.mostDistinctFreeIndex(taken: taken) }

    /// WCAG relative luminance of an sRGB colour given as *linear* components.
    public static func luminance(linearRed r: Double, linearGreen g: Double, linearBlue b: Double) -> Double {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// Relative luminance above which a filled control takes black text instead of white.
    /// With the Warm Kitchen palette only Yellow (bright and deep) and bright Teal cross it.
    public static let darkLabelThreshold = 0.36

    /// True when a control filled with a colour of this luminance should use black text.
    public static func prefersDarkLabel(luminance: Double) -> Bool { luminance > darkLabelThreshold }

    /// True when a control filled with this colour should use black text (yellow, bright teal).
    public var prefersDarkLabel: Bool { Self.prefersDarkLabel(luminance: luminance) }

    /// True when black text reads better than white on this colour (e.g. yellow).
    public var prefersDarkText: Bool {
        // Contrast against black vs. against white.
        let onBlack = (luminance + 0.05) / 0.05
        let onWhite = 1.05 / (luminance + 0.05)
        return onBlack > onWhite
    }
}

#if os(iOS)
import SwiftUI

public extension Color {
    /// The colour of a palette entry (wrapping out-of-range indices).
    init(paletteIndex: Int) {
        let t = PlayerTint(index: paletteIndex)
        self.init(red: t.red, green: t.green, blue: t.blue)
    }

    /// The colour the lobby assigned to `player`.
    init(player: PlayerInfo) { self.init(paletteIndex: player.colorIndex) }

    /// The deeper palette colour for filling a control (see `PlayerTint(buttonIndex:)`).
    init(buttonPaletteIndex index: Int) {
        let t = PlayerTint(buttonIndex: index)
        self.init(red: t.red, green: t.green, blue: t.blue)
    }

    /// A palette colour in a fixed shade (does not follow dark mode).
    init(paletteIndex index: Int, shade: PlayerTint.Shade) {
        let t = PlayerTint(index: index, shade: shade)
        self.init(red: t.red, green: t.green, blue: t.blue)
    }

    /// The bright palette colour that follows the colour scheme: `.bright` in light mode, `.brightDark` in dark
    /// mode. For avatars, rings and marks in the SwiftUI shell. 3D scenes and their textures keep
    /// `Color(paletteIndex:)` (3D never goes dark).
    init(adaptivePaletteIndex index: Int) {
        let light = PlayerTint(index: index, shade: .bright), dark = PlayerTint(index: index, shade: .brightDark)
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark.uiColor : light.uiColor })
    }

    /// Ink or white, whichever reads best as text on a control filled with `tint`, resolved for `environment`
    /// (so asset and dynamic colours work). Uses `PlayerTint.prefersDarkLabel(luminance:)`.
    static func readableLabel(on tint: Color, in environment: EnvironmentValues) -> Color {
        let r = tint.resolve(in: environment)
        let lum = PlayerTint.luminance(linearRed: Double(r.linearRed), linearGreen: Double(r.linearGreen),
                                       linearBlue: Double(r.linearBlue))
        return PlayerTint.prefersDarkLabel(luminance: lum) ? AppTheme.Ink.onFill : .white
    }

    /// Ink or white label for a control filled with `Color(buttonPaletteIndex: index)`; the same rule as
    /// `.readableLabel(on:)`, for places that need a plain `Color`.
    static func readableLabel(onButtonPaletteIndex index: Int) -> Color {
        PlayerTint(buttonIndex: index).prefersDarkLabel ? AppTheme.Ink.onFill : .white
    }

    /// Ink or white, whichever reads best on top of the bright palette colour at `paletteIndex`.
    /// For avatars and glyphs only. Text on a filled control (button, chip, badge) uses `.readableLabel(on:)`
    /// with a `Color(buttonPaletteIndex:)` fill, so one rule decides every control label.
    static func readableText(onPaletteIndex index: Int) -> Color {
        PlayerTint(index: index).prefersDarkText ? AppTheme.Ink.onFill : .white
    }
}

public extension PlayerTint {
    /// The tint as a UIKit colour (for RealityKit and dynamic providers).
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
}

/// A label colour for text on a tinted control: black or white, picked from the tint's luminance when the view
/// renders. With no tint it is the primary label colour, so one modifier covers both the on and off states.
///
///     .foregroundStyle(.readableLabel(on: isOn ? tint : nil))
public struct ReadableLabel: ShapeStyle {
    /// The control's fill, or `nil` for an untinted control.
    public var tint: Color?

    /// Creates the style.
    public init(on tint: Color?) { self.tint = tint }

    /// Resolves to black, white or `.primary`.
    public func resolve(in environment: EnvironmentValues) -> Color {
        guard let tint else { return AppTheme.Ink.primary }
        return Color.readableLabel(on: tint, in: environment)
    }
}

public extension ShapeStyle where Self == ReadableLabel {
    /// Ink or white text for a control filled with `tint` (`.primary` when `tint` is nil).
    static func readableLabel(on tint: Color?) -> ReadableLabel { ReadableLabel(on: tint) }
}
#endif
