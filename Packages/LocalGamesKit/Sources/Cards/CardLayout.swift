import Foundation

/// Size and typography metrics for drawing a card. Platform-neutral (plain `CGFloat`s) so layouts can be
/// unit-tested on Linux; `CardView`, `CardBackView`, `CardFanView` and `CardPileView` take one.
///
/// Use the presets (`.small`, `.medium`, `.large`) or derive a custom size with `CardSize(width:)`.
/// Cards keep the standard poker aspect ratio of 5:7.
public struct CardSize: Hashable, Sendable {
    /// Card width in points.
    public var width: CGFloat
    /// Card height in points (`width × 1.4`).
    public var height: CGFloat
    /// Corner radius of the card outline.
    public var cornerRadius: CGFloat
    /// Point size of the rank in the corner index.
    public var indexFontSize: CGFloat
    /// Point size of the big centre suit.
    public var centerFontSize: CGFloat
    /// Distance from the card edge to the corner index.
    public var inset: CGFloat
    /// Whether the rotated bottom-right corner index is drawn (off for small cards, where it would crowd).
    public var showsBottomIndex: Bool

    /// Height ÷ width for every card.
    public static let aspectRatio: CGFloat = 1.4

    /// Derives every metric from the card width. Widths below 16 pt, and non-finite widths (NaN or infinity,
    /// e.g. from a degenerate geometry pass), fall back to 16 pt.
    public init(width: CGFloat) {
        let w = width.isFinite ? Swift.max(width, 16) : 16
        self.width = w
        self.height = (w * CardSize.aspectRatio).rounded()
        self.cornerRadius = (w * 0.1).rounded()
        self.indexFontSize = Swift.max(9, (w * 0.25).rounded())
        self.centerFontSize = (w * 0.46).rounded()
        self.inset = Swift.max(2, (w * 0.07).rounded())
        self.showsBottomIndex = w >= 56
    }

    /// 40 × 56 pt — opponents' cards, compact piles, player strips.
    public static let small = CardSize(width: 40)
    /// 62 × 87 pt — the local player's hand.
    public static let medium = CardSize(width: 62)
    /// 92 × 129 pt — table centre (community cards, current trick, discard pile).
    public static let large = CardSize(width: 92)
}

/// Horizontal layout for a fanned hand: overlapping cards that shrink their overlap to fit the available width,
/// down to a minimum that still shows each card's corner index, after which the fan scrolls.
public struct CardFanLayout: Hashable, Sendable {
    /// Width of one card.
    public var cardWidth: CGFloat
    /// Number of cards in the fan.
    public var count: Int
    /// Width the fan may occupy before it has to scroll.
    public var availableWidth: CGFloat
    /// Distance between the leading edges of neighbouring cards.
    public private(set) var step: CGFloat
    /// Total width of the fan.
    public private(set) var contentWidth: CGFloat

    /// Fraction of each card left visible when there is plenty of room.
    public static let preferredVisibleFraction: CGFloat = 0.62
    /// Smallest fraction left visible (enough for the corner index) before the fan scrolls instead.
    public static let minimumVisibleFraction: CGFloat = 0.36

    /// Computes the fan for `count` cards of `cardWidth` in `availableWidth`. A negative or non-finite card
    /// width is treated as 0 and a NaN available width as 0, so the results are always finite.
    public init(cardWidth: CGFloat, count: Int, availableWidth: CGFloat) {
        let cardWidth = cardWidth.isFinite ? Swift.max(cardWidth, 0) : 0
        let availableWidth = availableWidth.isNaN ? 0 : availableWidth
        self.cardWidth = cardWidth
        self.count = Swift.max(0, count)
        self.availableWidth = availableWidth
        let preferred = cardWidth * CardFanLayout.preferredVisibleFraction
        let minimum = cardWidth * CardFanLayout.minimumVisibleFraction
        if self.count <= 1 {
            step = preferred
            contentWidth = self.count == 0 ? 0 : cardWidth
        } else {
            let fit = (availableWidth - cardWidth) / CGFloat(self.count - 1)
            step = Swift.min(preferred, Swift.max(minimum, fit))
            contentWidth = cardWidth + step * CGFloat(self.count - 1)
        }
    }

    /// HStack spacing that produces `step` (negative: cards overlap).
    public var spacing: CGFloat { step - cardWidth }

    /// True when the fan is wider than the available width and must scroll.
    public var needsScrolling: Bool { contentWidth > availableWidth + 0.5 }

    /// Leading x position of the card at `index`.
    public func offset(at index: Int) -> CGFloat { CGFloat(index) * step }
}

extension CardFanLayout {
    /// Unique, stable `ForEach` identities for a fan's cards: each card's `id` ("AS"), with "#2", "#3"…
    /// appended to repeated copies (multi-deck games such as Cheat or Crazy Eights with many players), so
    /// SwiftUI never sees a duplicate ID. A hand of unique cards gets exactly its cards' IDs.
    static func identities(for cards: [Card]) -> [String] {
        var seen: [Card: Int] = [:]
        return cards.map { card in
            let n = seen[card, default: 0] + 1
            seen[card] = n
            return n == 1 ? card.id : "\(card.id)#\(n)"
        }
    }
}
