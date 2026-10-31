#if os(iOS)
import SwiftUI

/// A hand laid out as overlapping cards. The overlap tightens to fit the available width (see
/// `CardFanLayout`) and the fan scrolls horizontally once even the tightest overlap does not fit (only then is
/// it wrapped in a scroll view, which would otherwise delay every tap's pressed state).
/// Selected cards lift up; disabled cards are dimmed and not tappable. Plays a selection haptic when
/// `selected` changes.
///
///     CardFanView(cards: hand, selected: picked) { card in toggle(card) }
///
/// Duplicate cards (multi-deck games) are fine: each copy gets its own identity, though selecting or
/// disabling a card applies to every copy because `selected`/`disabled` are `Set<Card>`.
public struct CardFanView: View {
    /// The cards, left to right.
    public let cards: [Card]
    /// Cards drawn lifted with an accent outline.
    public let selected: Set<Card>
    /// Cards drawn dimmed that ignore taps (e.g. unplayable cards).
    public let disabled: Set<Card>
    /// Size of each card.
    public let size: CardSize
    /// Show faces (true) or backs (false).
    public let faceUp: Bool
    /// Called when an enabled card is tapped.
    public let onTap: (Card) -> Void
    /// A tap plays the card straight away (rather than selecting it), so VoiceOver says "Double-tap to play".
    /// Also settable from outside a wrapping view with `.cardTapPlays()`.
    public let tapPlays: Bool

    @Environment(\.cardTapPlays) private var environmentTapPlays

    /// Creates a fanned hand. Defaults: nothing selected or disabled, `.medium`, face up, taps ignored.
    public init(cards: [Card], selected: Set<Card> = [], disabled: Set<Card> = [], size: CardSize = .medium,
                faceUp: Bool = true, tapPlays: Bool = false, onTap: @escaping (Card) -> Void = { _ in }) {
        self.cards = cards
        self.selected = selected
        self.disabled = disabled
        self.size = size
        self.faceUp = faceUp
        self.tapPlays = tapPlays
        self.onTap = onTap
    }

    /// One fan position. IDs come from `CardFanLayout.identities(for:)`, so repeated cards never collide.
    private struct FanItem: Identifiable {
        let id: String
        let card: Card
        let index: Int
    }

    private var items: [FanItem] {
        let ids = CardFanLayout.identities(for: cards)
        return cards.indices.map { FanItem(id: ids[$0], card: cards[$0], index: $0) }
    }

    private var lift: CGFloat { (size.height * 0.2).rounded() }
    private var edgePadding: CGFloat { 8 }

    /// The view content.
    public var body: some View {
        GeometryReader { proxy in
            let layout = CardFanLayout(cardWidth: size.width, count: cards.count,
                                       availableWidth: proxy.size.width - 2 * edgePadding)
            // Only a hand too wide for the screen goes in a scroll view: a scroll view holds back each touch
            // ~150 ms before the card button sees it, so a quick tap would show no press at all.
            if layout.needsScrolling {
                ScrollView(.horizontal) {
                    fan(layout: layout, minWidth: proxy.size.width)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            } else {
                fan(layout: layout, minWidth: proxy.size.width)
            }
        }
        .frame(height: size.height + lift + 2 * edgePadding)
        .animation(.snappy, value: cards)
        .animation(.snappy, value: selected)
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func fan(layout: CardFanLayout, minWidth: CGFloat) -> some View {
        HStack(spacing: layout.spacing) {
            ForEach(items) { item in
                cardButton(item.card, index: item.index)
            }
        }
        .padding(.top, lift)
        .padding(.vertical, edgePadding)
        .padding(.horizontal, edgePadding)
        .frame(minWidth: minWidth)
    }

    private func cardButton(_ card: Card, index: Int) -> some View {
        let isSelected = selected.contains(card)
        let isDisabled = disabled.contains(card)
        let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        return Button {
            guard !isDisabled else { return }
            onTap(card)
        } label: {
            CardView(card: card, faceUp: faceUp, size: size)
                .overlay {
                    if isSelected {
                        shape.strokeBorder(Color.accentColor, lineWidth: 3)
                    } else if isDisabled {
                        shape.fill(Color.black.opacity(0.28))
                    }
                }
        }
        .buttonStyle(.plain)
        // Not `.disabled`: that also fades the button, so the table showed through dimmed cards. They stay solid
        // under the dark overlay and simply ignore touches.
        .allowsHitTesting(!isDisabled)
        .offset(y: isSelected ? -lift : 0)
        .zIndex(Double(index))
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isDisabled ? Text("Can't be played now")
                           : (tapPlays || environmentTapPlays) ? Text("Double-tap to play") : Text("Double-tap to select"))
    }
}

private struct CardTapPlaysKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Card fans inside this view play a card on tap (affects their VoiceOver hint only).
    public var cardTapPlays: Bool {
        get { self[CardTapPlaysKey.self] }
        set { self[CardTapPlaysKey.self] = newValue }
    }
}

extension View {
    /// Tells any `CardFanView` inside (for example one wrapped in `HandView`) that a tap plays the card.
    public func cardTapPlays(_ plays: Bool = true) -> some View {
        environment(\.cardTapPlays, plays)
    }
}

/// A draw or discard pile: a few offset card edges to suggest depth, the top card (face up when `top` is
/// given, otherwise a card back) and a Liquid Glass count badge. An empty pile shows a dashed slot.
///
///     CardPileView(count: drawPileCount)                  // face-down draw pile
///     CardPileView(count: discardCount, top: discardTop)  // face-up discard pile
public struct CardPileView: View {
    /// Number of cards in the pile, including the top card.
    public let count: Int
    /// The face-up top card, or nil for a face-down pile.
    public let top: Card?
    /// Size of each card.
    public let size: CardSize
    /// Whether to show the count badge.
    public let showsCount: Bool

    /// Creates a pile view. Defaults: face down, `.medium`, count badge shown.
    public init(count: Int, top: Card? = nil, size: CardSize = .medium, showsCount: Bool = true) {
        self.count = count
        self.top = top
        self.size = size
        self.showsCount = showsCount
    }

    private static let maxLayers = 4
    private var layers: Int { Swift.min(Swift.max(count - 1, 0), CardPileView.maxLayers) }
    private var layerOffset: CGFloat { Swift.max(1.5, (size.width * 0.035).rounded()) }

    /// The view content.
    public var body: some View {
        let reserve = CGFloat(CardPileView.maxLayers) * layerOffset
        ZStack(alignment: .topLeading) {
            if count <= 0 && top == nil {
                CardSlotView(size: size)
            } else {
                ForEach(0..<layers, id: \.self) { i in
                    underLayer
                        .offset(x: CGFloat(layers - i) * layerOffset, y: CGFloat(layers - i) * layerOffset)
                }
                if let top {
                    CardView(card: top, size: size)
                        .id(top.id)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                } else {
                    CardBackView(size: size)
                }
            }
        }
        .frame(width: size.width + reserve, height: size.height + reserve, alignment: .topLeading)
        .overlay(alignment: .bottomTrailing) {
            if showsCount && count > 0 {
                countBadge
            }
        }
        .animation(.snappy, value: count)
        .animation(.snappy, value: top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private var underLayer: some View {
        if top == nil {
            CardBackView(size: size)
        } else {
            RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                .fill(Color.white)
                .overlay {
                    RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                        .strokeBorder(CardPalette.edge, lineWidth: 1)
                }
                .frame(width: size.width, height: size.height)
                .shadow(color: CardPalette.shadow, radius: 1, x: 0, y: 1)
        }
    }

    private var countBadge: some View {
        Text(count, format: .number)
            .font(.system(size: Swift.max(11, size.indexFontSize * 0.8), weight: .bold, design: .rounded).monospacedDigit())
            .contentTransition(.numericText(value: Double(count)))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .glassEffect(.regular, in: Capsule())
    }

    private var accessibilityText: String {
        if count <= 0 && top == nil { return "Empty pile" }
        let cards = count == 1 ? "1 card" : "\(count) cards"
        if let top { return "\(cards), top card \(top.name)" }
        return cards
    }
}

#Preview("Cards") {
    @Previewable @State var selected: Set<Card> = []
    let hand = Card.list("AS 10H QC 7D 2S KH 9C JD 4H")!
    VStack(spacing: 24) {
        HStack(spacing: 12) {
            CardView(card: Card(.ace, .spades), size: .large)
            CardView(card: Card(.king, .hearts), size: .large)
            CardView(card: Card(.ten, .diamonds), faceUp: false, size: .large)
        }
        HStack(spacing: 24) {
            CardPileView(count: 31)
            CardPileView(count: 6, top: Card(.eight, .clubs))
            CardPileView(count: 0)
        }
        CardFanView(cards: hand, selected: selected, disabled: [Card(.two, .spades)]) { card in
            selected.formSymmetricDifference([card])
        }
    }
    .padding()
    .background(Color.green.opacity(0.25))
}
#endif
