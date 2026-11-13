#if os(iOS)
// UI guard convention (ARCHITECTURE.md): views compile only for iOS, so `swift build`/`swift test` on Linux and
// macOS build just the card logic.
import SwiftUI

// Cards are drawn entirely with SwiftUI shapes and Text: no image assets. Card faces are cream card stock with
// warm ink in both light and dark mode, like real cards (docs/ART_DIRECTION.md 9, "Card games").

/// The Warm Kitchen card colours. Cards cannot import AppUI (AppUI depends on Cards), so these repeat the token
/// values: keep them in step with `KitchenPalette` and `DesignTokens`.
enum CardPalette {
    /// `KitchenPalette.cardStock` #FFFDF8.
    static let face = Color(red: 1.0, green: 0.992, blue: 0.973)
    /// `DesignTokens.Accent.tomato` (light) #B83B2E: hearts and diamonds.
    static let red = Color(red: 0.722, green: 0.231, blue: 0.180)
    /// `DesignTokens.Ink.primary` (light) #2B211C: spades and clubs.
    static let black = Color(red: 0.169, green: 0.129, blue: 0.110)
    /// `DesignTokens.Line.hairline` (light) #E0D2BE, a touch deeper so a card's edge shows on a cream table.
    static let edge = Color(red: 0.788, green: 0.722, blue: 0.631)
    /// `DesignTokens.shadowWarm` #5A3A22 at the contact elevation's 0.18: never a black shadow.
    static let shadow = Color(red: 0.353, green: 0.227, blue: 0.133).opacity(0.18)
    /// `DesignTokens.Accent.terracotta` (light) #B9503A: the default card back.
    static let back = Color(red: 0.725, green: 0.314, blue: 0.227)
    /// `DesignTokens.shadowWarm` #5A3A22 at full strength, for shadows of other weights (lifted, contact).
    static let warm = Color(red: 0.353, green: 0.227, blue: 0.133)
}

/// Card motion, repeating `AppTheme.Motion` (Cards cannot import AppUI): keep the numbers in step with
/// `DesignTokens` (`setDownSpring` 0.42 / 0.74, entrance stagger 40 ms capped at 6, reduced 0.2 s).
enum CardMotion {
    /// A card dealt, played or set on a pile: a soft settle with one small overshoot.
    static let setDown = Animation.spring(response: 0.42, dampingFraction: 0.74)
    /// The Reduce Motion replacement: a short cross-fade timing.
    static let reduced = Animation.easeInOut(duration: 0.2)
    /// Gap between cards arriving together.
    static let stagger: Double = 0.04
    /// Arrivals after this many share the last delay.
    static let staggerCap = 6

    static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

/// A card that turns over around its vertical axis when `isFaceUp` changes: it turns edge-on, swaps sides, and
/// settles face up with the set-down spring, lifting slightly as it turns. `delay` staggers a row of cards.
/// Under Reduce Motion it cross-fades instead.
///
///     CardFlipView(card: card, isFaceUp: revealed, size: .medium, delay: Double(i) * 0.18)
public struct CardFlipView: View {
    /// The card on the face side.
    public let card: Card
    /// Which side should be showing.
    public let isFaceUp: Bool
    /// Size metrics.
    public let size: CardSize
    /// Seconds to wait before turning.
    public let delay: Double
    /// Back colour (nil: the default terracotta).
    public let backTint: Color?

    @State private var showsFace: Bool
    @State private var angle: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Creates the card. It starts on the side `isFaceUp` gives and turns whenever that changes.
    public init(card: Card, isFaceUp: Bool, size: CardSize = .medium, delay: Double = 0, backTint: Color? = nil) {
        self.card = card
        self.isFaceUp = isFaceUp
        self.size = size
        self.delay = delay
        self.backTint = backTint
        _showsFace = State(initialValue: isFaceUp)
    }

    /// The view content.
    public var body: some View {
        // Edge-on (|angle| near 90) the card is lifted a little toward the viewer, like a card picked up to turn.
        let lift = 1 + 0.06 * Swift.min(1, abs(angle) / 90)
        Group {
            if showsFace {
                CardView(card: card, size: size)
            } else if let backTint {
                CardBackView(size: size, tint: backTint)
            } else {
                CardBackView(size: size)
            }
        }
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
        .scaleEffect(lift)
        .onChange(of: isFaceUp) { _, faceUp in turn(to: faceUp) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsFace ? card.name : "Face-down card")
    }

    private func turn(to faceUp: Bool) {
        guard faceUp != showsFace else { return }
        if reduceMotion {
            withAnimation(CardMotion.reduced.delay(delay)) { showsFace = faceUp }
            return
        }
        withAnimation(.easeIn(duration: 0.16).delay(delay)) {
            angle = 90
        } completion: {
            withTransaction(Transaction(animation: nil)) {
                showsFace = faceUp
                angle = -90
            }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) { angle = 0 }
        }
    }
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
            shape.fill(CardPalette.face)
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
        .shadow(color: CardPalette.shadow, radius: Swift.min(3, size.width * 0.05), x: 0, y: Swift.min(2, size.width * 0.035))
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

/// The back of a card: a cream card-stock border around a printed panel with a fine diagonal lattice and a
/// centre emblem, drawn with shapes only.
public struct CardBackView: View {
    /// Size metrics.
    public let size: CardSize
    /// Panel colour.
    public let tint: Color

    /// Creates a card back. The default tint is the app's terracotta, printed flat like ink on card stock.
    /// (The default repeats `CardPalette.back`: a public default argument can't name an internal constant.)
    public init(size: CardSize = .medium, tint: Color = Color(red: 0.725, green: 0.314, blue: 0.227)) {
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
            outer.fill(CardPalette.face)
            ZStack {
                inner.fill(tint)
                DiagonalStripes(spacing: spacing, ascending: true)
                    .stroke(CardPalette.face.opacity(0.22), lineWidth: spacing * 0.24)
                DiagonalStripes(spacing: spacing, ascending: false)
                    .stroke(CardPalette.face.opacity(0.22), lineWidth: spacing * 0.24)
                emblem
            }
            .clipShape(inner)
            .overlay { inner.strokeBorder(CardPalette.face.opacity(0.5), lineWidth: 1) }
            .padding(border)
        }
        .frame(width: size.width, height: size.height)
        .overlay { outer.strokeBorder(CardPalette.edge, lineWidth: 1) }
        .shadow(color: CardPalette.shadow, radius: Swift.min(3, size.width * 0.05), x: 0, y: Swift.min(2, size.width * 0.035))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Face-down card")
    }

    private var emblem: some View {
        Circle()
            .fill(CardPalette.face)
            .frame(width: size.width * 0.36, height: size.width * 0.36)
            .overlay {
                Text(Suit.spades.textGlyph)
                    .font(.system(size: size.width * 0.22))
                    .foregroundStyle(tint)
            }
            .shadow(color: CardPalette.shadow, radius: 1, x: 0, y: 1)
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
