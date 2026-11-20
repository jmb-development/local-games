import Foundation

// Shell screen size rules that need the measured width (Home's side margins and grid), kept platform-independent so
// they are unit-tested on Linux. On a phone every rule here is the identity: the phone is narrower than the column.

public extension ScreenLayout {
    /// The extra side margin that centres a column of at most `maxWidth` in a screen `width` wide: zero on a phone
    /// (narrower than the column), half the spare width on an iPad. Home adds it to its usual gutters, so the
    /// header, grid and Host / Join bar sit in the readable column while the scenery and the sideways-scrolling rows
    /// (Featured, category chips) still run to the window's edges.
    static func columnInset(width: Double, maxWidth: Double = readableWidth) -> Double {
        guard width > maxWidth else { return 0 }
        return (width - maxWidth) / 2
    }

    /// The width of the readable column in a screen `width` wide: the whole width on a phone, at most `maxWidth`.
    static func columnWidth(width: Double, maxWidth: Double = readableWidth) -> Double {
        max(0, min(width, maxWidth))
    }
}
