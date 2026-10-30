#if canImport(SwiftUI)
import SwiftUI

public extension Suit {
    /// Ink colour for the suit: deep red for ♦/♥, near-black for ♣/♠. Cards are always white, so these colours do
    /// not change in dark mode.
    var color: Color {
        isRed ? Color(red: 0.80, green: 0.08, blue: 0.14) : Color(red: 0.08, green: 0.08, blue: 0.10)
    }
}

/// A playing card drawn with SwiftUI shapes and text only (no image assets).
///
/// Face up: a white rounded card with rank + suit in the top-left and (rotated) bottom-right corners, and a big
/// suit symbol (or the face letter for J/Q/K) in the centre. Face down: `CardBackView`.
///
///     CardView(card: Card(rank: .ace, suit: .spades), size: .large)
///     CardView(card: card, faceUp: false, size: .small)
public struct CardView: View {
    /// The card to draw.
    public let card: Card
    /// When false the card back is drawn instead.
    public let faceUp: Bool
    /// Size and metrics.
    public let size: CardSize

    /// Creates a card view.
    public init(card: Card, faceUp: Bool = true, size: CardSize = .medium) {
        self.card = card
        self.faceUp = faceUp
        self.size = size
    }

    public var body: some View {
        Group {
            if faceUp {
                CardFaceView(card: card, size: size)
            } else {
                CardBackView(size: size)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(faceUp ? card.name : "Face-down card"))
    }
}

/// The face-up drawing of a card (used by `CardView`).
struct CardFaceView: View {
    let card: Card
    let size: CardSize

    private var outline: RoundedRectangle {
        RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            outline.fill(Color.white)
            centerMark
            cornerIndex
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            cornerIndex
                .rotationEffect(.degrees(180))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .foregroundStyle(card.suit.color)
        .frame(width: size.width, height: size.height)
        .overlay {
            outline.strokeBorder(Color.black.opacity(0.18), lineWidth: size.borderWidth)
        }
        .shadow(color: Color.black.opacity(0.18), radius: size.width * 0.03, x: 0, y: size.width * 0.015)
    }

    /// Rank above suit, as printed in a card's corner.
    private var cornerIndex: some View {
        VStack(spacing: 0) {
            Text(card.rank.short)
                .font(.system(size: size.cornerFontSize, weight: .bold, design: .rounded))
            Text(card.suit.textSymbol)
                .font(.system(size: size.cornerSuitFontSize))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(width: size.cornerColumnWidth)
        .padding(.leading, size.cornerPadding * 0.5)
        .padding(.top, size.cornerPadding)
    }

    /// Big suit symbol, or face letter + suit for J/Q/K.
    @ViewBuilder
    private var centerMark: some View {
        if card.rank.isFace {
            VStack(spacing: 0) {
                Text(card.rank.short)
                    .font(.system(size: size.centerFontSize * 0.95, weight: .heavy, design: .serif))
                Text(card.suit.textSymbol)
                    .font(.system(size: size.centerFontSize * 0.55))
            }
        } else if card.rank == .ace {
            Text(card.suit.textSymbol)
                .font(.system(size: size.centerFontSize * 1.25))
        } else {
            Text(card.suit.textSymbol)
                .font(.system(size: size.centerFontSize))
        }
    }
}

/// A plain white card with no markings (the face-up cards under the top of a discard pile).
struct CardBlankView: View {
    let size: CardSize

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        outline
            .fill(Color.white)
            .overlay {
                outline.strokeBorder(Color.black.opacity(0.18), lineWidth: size.borderWidth)
            }
            .frame(width: size.width, height: size.height)
    }
}

#if DEBUG
#Preview("Cards") {
    VStack(spacing: 16) {
        HStack {
            CardView(card: Card(rank: .ace, suit: .spades), size: .large)
            CardView(card: Card(rank: .queen, suit: .hearts), size: .large)
            CardView(card: Card(rank: .ten, suit: .diamonds), faceUp: false, size: .large)
        }
        HStack {
            ForEach(Rank.allCases, id: \.self) { rank in
                CardView(card: Card(rank: rank, suit: .clubs), size: .small)
            }
        }
        CardFanView(cards: Card.all.prefix(13).map { $0 }, selected: [Card.all[3]]) { _ in }
        HStack(spacing: 24) {
            CardPileView(count: 30, top: nil)
            CardPileView(count: 7, top: Card(rank: .eight, suit: .hearts))
            CardPileView(count: 0, top: nil)
        }
    }
    .padding()
    .background(Color(red: 0.05, green: 0.35, blue: 0.2))
}
#endif
#endif
