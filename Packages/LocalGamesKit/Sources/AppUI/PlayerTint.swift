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

    /// The name of the palette colour at `index` (wrapping), or "Colour N" if the palette grew past `names`.
    public static func name(forIndex index: Int) -> String {
        let i = wrappedIndex(index)
        return i < names.count ? names[i] : "Colour \(i + 1)"
    }

    /// Every palette colour, in palette order.
    public static var all: [PlayerTint] { (0..<PlayerPalette.count).map { PlayerTint(index: $0) } }

    /// WCAG relative luminance (0 = black, 1 = white).
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(red) + 0.7152 * lin(green) + 0.0722 * lin(blue)
    }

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

    /// Black or white, whichever reads best on top of the palette colour at `paletteIndex`.
    static func readableText(onPaletteIndex index: Int) -> Color {
        PlayerTint(index: index).prefersDarkText ? .black : .white
    }
}
#endif
