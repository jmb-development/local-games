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

    /// A deeper version of the palette colour at `index`, for filling a control (a button, a selected chip, a
    /// turn banner) so white text stays readable on it. Green, teal, orange and pink get darker; yellow gets a deeper
    /// gold that still takes dark text. Other colours are unchanged. Avatars keep the bright palette colours.
    public init(buttonIndex index: Int) {
        switch Self.wrappedIndex(index) {
        case 2: self.init(red: 0.13, green: 0.60, blue: 0.33) // green
        case 3: self.init(red: 0.88, green: 0.64, blue: 0.02) // yellow (deeper gold, still dark text)
        case 5: self.init(red: 0.80, green: 0.38, blue: 0.05) // orange
        case 6: self.init(red: 0.05, green: 0.55, blue: 0.47) // teal
        case 7: self.init(red: 0.85, green: 0.30, blue: 0.58) // pink
        default: self.init(index: index)
        }
    }

    /// WCAG relative luminance of an sRGB colour given as *linear* components.
    public static func luminance(linearRed r: Double, linearGreen g: Double, linearBlue b: Double) -> Double {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// Relative luminance above which a filled control takes black text instead of white.
    /// Sits between the brightest colour that reads well with white (pink, about 0.33) and the darkest one that
    /// needs black (teal, about 0.39), so yellow, green and teal never carry white text.
    public static let darkLabelThreshold = 0.36

    /// True when a control filled with a colour of this luminance should use black text.
    public static func prefersDarkLabel(luminance: Double) -> Bool { luminance > darkLabelThreshold }

    /// True when a control filled with this colour should use black text (yellow, green, teal).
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

    /// Black or white, whichever reads best as text on a control filled with `tint`, resolved for `environment`
    /// (so asset and dynamic colours work). Uses `PlayerTint.prefersDarkLabel(luminance:)`.
    static func readableLabel(on tint: Color, in environment: EnvironmentValues) -> Color {
        let r = tint.resolve(in: environment)
        let lum = PlayerTint.luminance(linearRed: Double(r.linearRed), linearGreen: Double(r.linearGreen),
                                       linearBlue: Double(r.linearBlue))
        return PlayerTint.prefersDarkLabel(luminance: lum) ? .black : .white
    }

    /// Black or white label for a control filled with `Color(buttonPaletteIndex: index)`; the same rule as
    /// `.readableLabel(on:)`, for places that need a plain `Color`.
    static func readableLabel(onButtonPaletteIndex index: Int) -> Color {
        PlayerTint(buttonIndex: index).prefersDarkLabel ? .black : .white
    }

    /// Black or white, whichever reads best on top of the bright palette colour at `paletteIndex`.
    /// For avatars and glyphs only. Text on a filled control (button, chip, badge) uses `.readableLabel(on:)`
    /// with a `Color(buttonPaletteIndex:)` fill, so one rule decides every control label.
    static func readableText(onPaletteIndex index: Int) -> Color {
        PlayerTint(index: index).prefersDarkText ? .black : .white
    }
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
        guard let tint else { return .primary }
        return Color.readableLabel(on: tint, in: environment)
    }
}

public extension ShapeStyle where Self == ReadableLabel {
    /// Black or white text for a control filled with `tint` (`.primary` when `tint` is nil).
    static func readableLabel(on tint: Color?) -> ReadableLabel { ReadableLabel(on: tint) }
}
#endif
