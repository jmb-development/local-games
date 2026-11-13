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

/// How a hand is laid out on the phone: card width, one or two rows, and how far apart the cards sit. Keeps a long
/// hand comfortable on a small phone without scrolling: first the cards shrink a little (never below
/// `minimumWidth`), then, when allowed, the hand splits into two overlapping rows like a hand of cards held in two
/// tiers (the back row shows its top edge with every corner index), and only then does it scroll.
///
///     let plan = CardHandPlan(count: 18, preferredWidth: 62, minimumWidth: 46, availableWidth: 330,
///                             allowsTwoRows: true)
///     plan.rows        // 2
///     plan.position(of: 11)  // row 1, column 2
public struct CardHandPlan: Hashable, Sendable {
    /// Number of cards.
    public private(set) var count: Int
    /// 1 or 2.
    public private(set) var rows: Int
    /// Width of every card.
    public private(set) var cardWidth: CGFloat
    /// Cards in the back (first) row; the front row holds the rest.
    public private(set) var backRowCount: Int
    /// Distance between the leading edges of neighbours in a row.
    public private(set) var step: CGFloat
    /// Width of the widest row.
    public private(set) var contentWidth: CGFloat
    /// True when even this plan is wider than the room and the hand must scroll.
    public private(set) var needsScrolling: Bool

    /// Fraction of each card left showing that still feels comfortable to tap and read.
    public static let comfortableVisibleFraction: CGFloat = 0.42
    /// A single row may shrink to this fraction of the preferred width before two rows are tried.
    public static let singleRowShrink: CGFloat = 0.75
    /// Two rows are only used for hands at least this long.
    public static let twoRowMinimumCount = 10
    /// Two rows never use cards wider than this, so the hand stays short enough for a small phone.
    public static let twoRowMaximumWidth: CGFloat = 62
    /// How much of a back-row card shows above the front row, as a fraction of card height.
    public static let backRowReveal: CGFloat = 0.48

    /// Plans `count` cards. `minimumWidth` is clamped to at most `preferredWidth`; a NaN or negative room counts
    /// as no room.
    public init(count: Int, preferredWidth: CGFloat, minimumWidth: CGFloat, availableWidth: CGFloat,
                allowsTwoRows: Bool = false) {
        let n = Swift.max(0, count)
        let preferred = preferredWidth.isFinite ? Swift.max(16, preferredWidth) : 16
        let minimum = minimumWidth.isFinite ? Swift.min(preferred, Swift.max(16, minimumWidth)) : preferred
        let room = availableWidth.isFinite ? Swift.max(0, availableWidth) : 0
        self.count = n

        /// The widest card (<= cap) for which `k` cards fit in `room` at the comfortable overlap.
        func fitting(_ k: Int, cap: CGFloat) -> CGFloat {
            guard k > 1 else { return cap }
            return Swift.min(cap, (room / (1 + CGFloat(k - 1) * CardHandPlan.comfortableVisibleFraction)).rounded(.down))
        }

        var rows = 1
        var width = preferred
        if n > 1 {
            let single = fitting(n, cap: preferred)
            if single >= Swift.max(minimum, preferred * CardHandPlan.singleRowShrink) {
                width = single
            } else {
                let back = (n + 1) / 2
                let double = fitting(back, cap: Swift.min(preferred, CardHandPlan.twoRowMaximumWidth))
                if allowsTwoRows && n >= CardHandPlan.twoRowMinimumCount && double >= minimum && double > single {
                    rows = 2
                    width = double
                } else {
                    width = Swift.max(minimum, single)
                }
            }
        }
        self.rows = rows
        self.cardWidth = Swift.max(16, width)
        self.backRowCount = rows == 2 ? (n + 1) / 2 : n
        let fan = CardFanLayout(cardWidth: self.cardWidth, count: self.backRowCount, availableWidth: room)
        self.step = fan.step
        self.contentWidth = fan.contentWidth
        self.needsScrolling = fan.needsScrolling
    }

    /// Row (0 = back) and column of the card at `index`.
    public func position(of index: Int) -> (row: Int, column: Int) {
        if rows == 2 && index >= backRowCount { return (1, index - backRowCount) }
        return (0, index)
    }

    /// Number of cards in `row`.
    public func count(inRow row: Int) -> Int {
        guard rows == 2 else { return row == 0 ? count : 0 }
        return row == 0 ? backRowCount : count - backRowCount
    }

    /// Leading x of the card at `index`. A shorter front row is centred under the back row.
    public func x(of index: Int) -> CGFloat {
        let p = position(of: index)
        let inRow = count(inRow: p.row)
        let rowWidth = inRow > 0 ? cardWidth + step * CGFloat(inRow - 1) : 0
        return (contentWidth - rowWidth) / 2 + step * CGFloat(p.column)
    }

    /// Height of one card.
    public var cardHeight: CGFloat { CardSize(width: cardWidth).height }

    /// How far the front row sits below the back row (0 for one row).
    public var rowOffset: CGFloat { rows == 2 ? (cardHeight * CardHandPlan.backRowReveal).rounded() : 0 }

    /// Height of the cards alone (no lift or arc).
    public var contentHeight: CGFloat { count == 0 ? 0 : cardHeight + rowOffset }
}

/// The gentle curve of a hand held in the fingers: cards toward the ends tilt outward and sit a little lower.
/// Pure maths so it can be tested; `CardFanView` applies it.
public enum CardFanArc {
    /// The outermost card's tilt in degrees, at most.
    public static let maxAngle: Double = 5
    /// Tilt added per card from the middle, so a short hand only curves a little.
    public static let anglePerCard: Double = 1.6
    /// How far the outermost card drops, as a fraction of card height.
    public static let maxDropFraction: CGFloat = 0.05

    /// Tilt (degrees) and drop (points) of card `column` of `count` in a row of cards `cardHeight` tall.
    public static func pose(column: Int, count: Int, cardHeight: CGFloat) -> (angle: Double, drop: CGFloat) {
        guard count > 1, column >= 0, column < count else { return (0, 0) }
        let half = Double(count - 1) / 2
        let t = (Double(column) - half) / half                    // -1 ... 1
        let edge = Swift.min(maxAngle, anglePerCard * half)
        let drop = CGFloat(t * t) * cardHeight * maxDropFraction * CGFloat(edge / maxAngle)
        return (t * edge, drop)
    }

    /// The most a row of `count` cards drops at its ends (room to reserve under the hand).
    public static func maxDrop(count: Int, cardHeight: CGFloat) -> CGFloat {
        pose(column: 0, count: count, cardHeight: cardHeight).drop
    }
}

/// Where each card of a messy pile lies: a small, repeatable twist and nudge per position in the pile, so the
/// same pile always looks the same and a card keeps its angle as more cards land on it.
public enum CardPileScatter {
    /// Largest twist of a card in the pile, in degrees.
    public static let maxAngle: Double = 9
    /// Largest nudge from the centre, as a fraction of card width.
    public static let maxNudge: CGFloat = 0.06

    /// Twist (degrees) and nudge (points) of the card that is number `position` from the bottom (1 = first card).
    public static func pose(position: Int, cardWidth: CGFloat) -> (angle: Double, dx: CGFloat, dy: CGFloat) {
        // A small integer hash: deterministic, well spread, no randomness source needed.
        var h = UInt64(truncatingIfNeeded: position &* 2_654_435_761) ^ 0x9E37_79B9_7F4A_7C15
        h ^= h >> 33; h = h &* 0xFF51_AFD7_ED55_8CCD; h ^= h >> 33
        func unit(_ shift: UInt64) -> Double { Double((h >> shift) & 0xFFFF) / 65535 * 2 - 1 }  // -1 ... 1
        let nudge = cardWidth * maxNudge
        return (unit(0) * maxAngle, CGFloat(unit(16)) * nudge, CGFloat(unit(32)) * nudge * 0.7)
    }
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
