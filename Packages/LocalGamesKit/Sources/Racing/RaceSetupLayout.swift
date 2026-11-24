import Foundation
import AppUI

/// Widths for the pre-race setup screen (`RaceSetupView`), kept free of SwiftUI so they are tested on Linux.
///
/// Held sideways the screen is the vote column, a gap, then the garage panel. On a phone the vote column takes all
/// the width the garage leaves (at most 956 - 32 - 20 - 340 = 564 on the widest phone), so nothing here changes it.
/// On an iPad the vote column stops at `ScreenLayout.readableWidth` and the pair sits centred, so the cup cards and
/// the track grid stay a readable column instead of running across a 1366 pt screen. Stacked (upright), the column
/// keeps to the same width.
enum RaceSetupLayout {
    /// The gap between the vote column and the garage panel (`AppTheme.Spacing.l`).
    static let columnGap: Double = 20
    /// The garage panel's narrowest and widest.
    static let minGarageWidth: Double = 290
    static let maxGarageWidth: Double = 340
    /// The garage's widest on a big screen (an iPad), where its part chips wrap onto rows instead of scrolling
    /// sideways: three or four chips a row, so every part shows at once.
    static let maxBigGarageWidth: Double = 480
    /// The widest the vote column (and the stacked layout) gets.
    static let maxVoteWidth: Double = ScreenLayout.readableWidth

    /// The garage column's width beside the vote column, from the width inside the side margins. `big` (an iPad)
    /// allows a wider garage; a phone is never big, so phones keep 290 to 340.
    static func garageWidth(inside width: Double, big: Bool = false) -> Double {
        if big { return min(maxBigGarageWidth, max(minGarageWidth, (width - columnGap) * 0.42)) }
        return min(maxGarageWidth, max(minGarageWidth, (width - columnGap) * 0.47))
    }

    /// The vote column's width beside the garage, from the width inside the side margins.
    static func voteWidth(inside width: Double, big: Bool = false) -> Double {
        max(0, min(maxVoteWidth, width - columnGap - garageWidth(inside: width, big: big)))
    }

    /// How far the side-by-side pair (vote column, gap, garage) sits in from each edge of the width inside the side
    /// margins once it is centred: 0 whenever the vote column is not capped (every phone).
    static func sideBySideOffset(inside width: Double, big: Bool = false) -> Double {
        let used = voteWidth(inside: width, big: big) + columnGap + garageWidth(inside: width, big: big)
        return max(0, (width - used) / 2)
    }

    /// How far the stacked column sits in from each edge of the width inside the side margins (0 on every phone).
    static func stackedOffset(inside width: Double) -> Double {
        max(0, (width - maxVoteWidth) / 2)
    }

    /// The header row's leading inset: `clearance` keeps it clear of the Leave and menu circles in the top-leading
    /// corner, less however far a centred column already sits in from that edge (`offset`).
    static func headerLeading(clearance: Double, offset: Double) -> Double {
        max(0, clearance - max(0, offset))
    }
}
