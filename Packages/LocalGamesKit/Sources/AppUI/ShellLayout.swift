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

    /// Home's column on a big screen: wider than the text column (`readableWidth`), because Home is a page of
    /// cards, not of text. A 640 pt column on a 1376 pt iPad left two empty bands wider than the content.
    static let homeWidth: Double = 1000

    /// The widest Home's Host / Join bar gets: two big buttons, each still a comfortable size on an iPad.
    static let homeBarWidth: Double = sheetWidth

    /// True when Home lays out for a big screen (an iPad): Featured as a grid in the column and the Players filter
    /// beside the category chips. Phones (at most 440 pt wide in the portrait shell) keep the sideways Featured row
    /// and the Players button in the toolbar.
    static func homeIsWide(width: Double) -> Bool {
        width >= bigShortSide
    }

    /// How many Featured cards sit side by side on Home for a content width, or 0 for the phone's sideways row.
    /// On a big screen the six featured cards are a grid that lines up with the column on both sides: three across
    /// from 720 pt (two rows), two across in a narrower big window. At accessibility text sizes, two across only
    /// in a wide column; otherwise the sideways row, whose cards are wide enough for the big text.
    static func featuredColumns(contentWidth: Double, accessibilityText: Bool) -> Int {
        guard contentWidth >= bigShortSide else { return 0 }
        if accessibilityText { return contentWidth >= 900 ? 2 : 0 }
        return contentWidth >= 720 ? 3 : 2
    }
}
