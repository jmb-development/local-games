#if os(iOS)
// UI guard convention (ARCHITECTURE.md): views compile only for iOS, so `swift build`/`swift test` on Linux and
// macOS build just the card logic.
import SwiftUI

// Cards are drawn entirely with SwiftUI shapes and Text: no image assets. Card faces stay white with dark
// ink in both light and dark mode, like real cards.

enum CardPalette {
    static let red = Color(red: 0.82, green: 0.11, blue: 0.16)
    static let black = Color(red: 0.11, green: 0.12, blue: 0.15)
    static let edge = Color.black.opacity(0.16)
    static let shadow = Color.black.opacity(0.2)
}

/// SwiftUI colour for suits.
public extension Suit {
    /// Ink colour for this suit on a white card face: red for hearts/diamonds, near-black otherwise.
    var color: Color { isRed ? CardPalette.red : CardPalette.black }
}

extension Suit {
    /// The glyph with a text-presentation selector so it never renders as a colour emoji.
    var textGlyph: String { symbol + "\u{FE0E}" }
}

/// A playing card, face up or face down.
///
///     CardView(card: Card(.queen, .hearts))
///     CardView(card: card, faceUp: false, size: .small)
public struct CardView: View {
    /// The card shown when face up.
    public let card: Card
    /// When false the patterned `CardBackView` is shown instead.
    public let faceUp: Bool
    /// Size and font metrics.
    public let size: CardSize

    /// Creates a card view. Defaults: face up, `.medium`.
    public init(card: Card, faceUp: Bool = true, size: CardSize = .medium) {
        self.card = card
        self.faceUp = faceUp
        self.size = size
    }

    /// The view content.
    public var body: some View {
        Group {
            if faceUp {
                CardFaceView(card: card, size: size)
            } else {
                CardBackView(size: size)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(faceUp ? card.name : "Face-down card")
    }
}

/// The face of a card: white rounded rectangle, rank + suit index in the corners, big suit (or framed
/// letter for J/Q/K) in the centre.
struct CardFaceView: View {
    let card: Card
    let size: CardSize

    private var ink: Color { card.suit.color }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        ZStack {
            shape.fill(Color.white)
            centre
            cornerIndex
                .padding(.top, size.inset)
                .padding(.leading, size.inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if size.showsBottomIndex {
                cornerIndex
                    .rotationEffect(.degrees(180))
                    .padding(.bottom, size.inset)
                    .padding(.trailing, size.inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay { shape.strokeBorder(CardPalette.edge, lineWidth: 1) }
        .shadow(color: CardPalette.shadow, radius: size.width * 0.04, x: 0, y: size.width * 0.02)
    }

    private var cornerIndex: some View {
        VStack(spacing: -size.indexFontSize * 0.2) {
            Text(card.rank.short)
                .font(.system(size: size.indexFontSize, weight: .bold, design: .rounded))
                .tracking(card.rank == .ten ? -size.indexFontSize * 0.08 : 0)
            Text(card.suit.textGlyph)
                .font(.system(size: size.indexFontSize * 0.85))
        }
        .foregroundStyle(ink)
        .fixedSize()
    }

    @ViewBuilder
    private var centre: some View {
        if card.rank.isFace {
            let panel = RoundedRectangle(cornerRadius: size.cornerRadius * 0.6, style: .continuous)
            VStack(spacing: 0) {
                Text(card.rank.short)
                    .font(.system(size: size.centerFontSize * 0.85, weight: .heavy, design: .serif))
                Text(card.suit.textGlyph)
                    .font(.system(size: size.centerFontSize * 0.5))
            }
            .foregroundStyle(ink)
            .frame(width: size.width * 0.5, height: size.height * 0.56)
            .background(ink.opacity(0.08), in: panel)
            .overlay { panel.strokeBorder(ink.opacity(0.45), lineWidth: 1) }
        } else {
            Text(card.suit.textGlyph)
                .font(.system(size: card.rank == .ace ? size.centerFontSize * 1.3 : size.centerFontSize))
                .foregroundStyle(ink)
        }
    }
}

/// The back of a card: a white border around a tinted panel with a diagonal lattice pattern and a centre
/// emblem, drawn with shapes only.
public struct CardBackView: View {
    /// Size metrics.
    public let size: CardSize
    /// Panel colour.
    public let tint: Color

    /// Creates a card back. The default tint is a deep card-table blue.
    public init(size: CardSize = .medium, tint: Color = Color(red: 0.16, green: 0.33, blue: 0.78)) {
        self.size = size
        self.tint = tint
    }

    /// The view content.
    public var body: some View {
        let outer = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        let border = Swift.max(2, size.width * 0.06)
        let inner = RoundedRectangle(cornerRadius: Swift.max(2, size.cornerRadius - border * 0.5), style: .continuous)
        let spacing = Swift.max(4, size.width * 0.1)
        ZStack {
            outer.fill(Color.white)
            ZStack {
                inner.fill(tint.gradient)
                DiagonalStripes(spacing: spacing, ascending: true)
                    .stroke(Color.white.opacity(0.2), lineWidth: spacing * 0.28)
                DiagonalStripes(spacing: spacing, ascending: false)
                    .stroke(Color.white.opacity(0.2), lineWidth: spacing * 0.28)
                emblem
            }
            .clipShape(inner)
            .overlay { inner.strokeBorder(Color.white.opacity(0.45), lineWidth: 1) }
            .padding(border)
        }
        .frame(width: size.width, height: size.height)
        .overlay { outer.strokeBorder(CardPalette.edge, lineWidth: 1) }
        .shadow(color: CardPalette.shadow, radius: size.width * 0.04, x: 0, y: size.width * 0.02)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Face-down card")
    }

    private var emblem: some View {
        Circle()
            .fill(Color.white)
            .frame(width: size.width * 0.36, height: size.width * 0.36)
            .overlay {
                Text(Suit.spades.textGlyph)
                    .font(.system(size: size.width * 0.22))
                    .foregroundStyle(tint)
            }
            .shadow(color: Color.black.opacity(0.2), radius: 1, x: 0, y: 1)
    }
}

/// An empty, dashed card outline marking where a card will go (e.g. unrevealed community cards, an empty
/// discard pile). Optional caption in the middle.
public struct CardSlotView: View {
    /// Size metrics.
    public let size: CardSize
    /// Optional caption, e.g. "Discard".
    public let label: String?

    /// Creates an empty slot.
    public init(size: CardSize = .medium, label: String? = nil) {
        self.size = size
        self.label = label
    }

    /// The view content.
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        ZStack {
            shape.fill(Color.secondary.opacity(0.08))
            shape.strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            if let label {
                Text(label)
                    .font(.system(size: Swift.max(9, size.indexFontSize * 0.7), weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(4)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? "Empty card slot")
    }
}

/// Parallel diagonal lines across a rectangle, used for the card-back lattice.
struct DiagonalStripes: Shape {
    var spacing: CGFloat
    var ascending: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = Swift.max(spacing, 2)
        var x = rect.minX - rect.height
        while x <= rect.maxX {
            if ascending {
                path.move(to: CGPoint(x: x, y: rect.maxY))
                path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            } else {
                path.move(to: CGPoint(x: x, y: rect.minY))
                path.addLine(to: CGPoint(x: x + rect.height, y: rect.maxY))
            }
            x += step
        }
        return path
    }
}
#endif
