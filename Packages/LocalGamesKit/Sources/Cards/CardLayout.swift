import Foundation

/// Size and drawing metrics for a card. Use the presets `.small`, `.medium`, `.large`, or `CardSize(width:)`
/// for any other width; every metric scales with the width. Lives outside SwiftUI so it can be tested on Linux.
public struct CardSize: Hashable, Sendable {
    /// Card height ÷ width (poker-size cards are 2.5 × 3.5 inches).
    public static let aspectRatio: CGFloat = 1.4

    /// 44 × 62 pt — opponents' hands, trick piles, compact tables.
    public static let small = CardSize(width: 44)
    /// 64 × 90 pt — the default; a player's hand on a phone.
    public static let medium = CardSize(width: 64)
    /// 96 × 134 pt — focus cards (e.g. the discard pile top, showdown).
    public static let large = CardSize(width: 96)

    /// Card width in points.
    public let width: CGFloat
    /// Card height in points (`width × aspectRatio`, rounded).
    public let height: CGFloat
    /// Corner radius of the card outline.
    public let cornerRadius: CGFloat
    /// Font size of the rank in the corner index.
    public let cornerFontSize: CGFloat
    /// Font size of the suit symbol under the corner rank.
    public let cornerSuitFontSize: CGFloat
    /// Width reserved for the corner index column (fits "10").
    public let cornerColumnWidth: CGFloat
    /// Inset of the corner index from the card edge.
    public let cornerPadding: CGFloat
    /// Font size of the big centre suit / face letter.
    public let centerFontSize: CGFloat
    /// Outline stroke width.
    public let borderWidth: CGFloat

    /// Metrics for a card `width` points wide (clamped to at least 16).
    public init(width: CGFloat) {
        let w = max(width, 16)
        self.width = w
        self.height = (w * CardSize.aspectRatio).rounded()
        self.cornerRadius = (w * 0.1).rounded()
        self.cornerFontSize = (w * 0.24).rounded()
        self.cornerSuitFontSize = (w * 0.2).rounded()
        self.cornerColumnWidth = (w * 0.3).rounded()
        self.cornerPadding = max((w * 0.06).rounded(), 2)
        self.centerFontSize = (w * 0.46).rounded()
        self.borderWidth = w >= 80 ? 1.5 : 1
    }
}

/// Pure layout maths for `CardFanView` (kept platform-independent so it is unit-tested on Linux).
public enum CardFanLayout {
    /// Horizontal spacing between neighbouring cards in a fan; negative values overlap.
    ///
    /// Cards spread to fill `availableWidth` but never show more than `maxVisibleFraction` of a card (so a hand
    /// always looks like a fan) nor less than `minVisibleFraction` (so the corner index stays readable). When even
    /// the minimum does not fit, the fan becomes wider than `availableWidth` and the view scrolls.
    public static func spacing(count: Int, cardWidth: CGFloat, availableWidth: CGFloat,
                               minVisibleFraction: CGFloat = 0.36, maxVisibleFraction: CGFloat = 0.82) -> CGFloat {
        guard count > 1, cardWidth > 0 else { return 0 }
        let ideal = (availableWidth - cardWidth) / CGFloat(count - 1) - cardWidth
        let tightest = -cardWidth * (1 - minVisibleFraction)
        let loosest = -cardWidth * (1 - maxVisibleFraction)
        return min(loosest, max(tightest, ideal))
    }

    /// Total width of `count` cards laid out with `spacing`.
    public static func totalWidth(count: Int, cardWidth: CGFloat, spacing: CGFloat) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * cardWidth + CGFloat(count - 1) * spacing
    }
}

/// Pure layout maths for `CardPileView`.
public enum CardPileLayout {
    /// Most cards ever drawn underneath the top card of a pile.
    public static let maxLayers = 4

    /// How many cards to draw underneath the top card to suggest a pile of `count` cards
    /// (0 for 0–1 cards, growing slowly up to `maxLayers`).
    public static func layerCount(for count: Int) -> Int {
        switch count {
        case ..<2: return 0
        case 2...5: return 1
        case 6...15: return 2
        case 16...30: return 3
        default: return maxLayers
        }
    }

    /// Offset (down and right) between stacked layers for a card size.
    public static func layerOffset(for size: CardSize) -> CGFloat {
        max((size.width * 0.03).rounded(), 1)
    }
}
