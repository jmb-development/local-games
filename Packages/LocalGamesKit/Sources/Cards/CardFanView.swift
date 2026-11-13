#if os(iOS)
import SwiftUI

/// A hand of overlapping cards held in a gentle curve. `CardHandPlan` decides the layout: the overlap tightens to
/// fit the width, then (with `minimumCardWidth`) the cards shrink a little, then (with `allowsTwoRows`) a long hand
/// splits into two tiers, and only then does the hand scroll (only then is it wrapped in a scroll view, which would
/// otherwise delay every tap's pressed state).
///
/// Selected cards lift with a lifted shadow and an accent outline; disabled cards are dimmed and ignore taps
/// (a tap on one never falls through to the card under it). New cards are dealt in from above, 40 ms apart;
/// played cards rise away toward the table. Plays a selection haptic when `selected` changes, unless
/// `selectionHaptics` is off (for hands where `selected` means "playable" rather than a tap).
///
///     CardFanView(cards: hand, selected: picked) { card in toggle(card) }
///     CardFanView(cards: hand, size: .large, minimumCardWidth: 50, allowsTwoRows: true) { play($0) }
///
/// Duplicate cards (multi-deck games) are fine: each copy gets its own identity, though selecting or
/// disabling a card applies to every copy because `selected`/`disabled` are `Set<Card>`.
public struct CardFanView: View {
    /// The cards, left to right (back row first when the hand splits into two rows).
    public let cards: [Card]
    /// Cards drawn lifted with an accent outline.
    public let selected: Set<Card>
    /// Cards drawn dimmed that ignore taps (e.g. unplayable cards).
    public let disabled: Set<Card>
    /// Preferred size of each card.
    public let size: CardSize
    /// Show faces (true) or backs (false).
    public let faceUp: Bool
    /// Called when an enabled card is tapped.
    public let onTap: (Card) -> Void
    /// A tap plays the card straight away (rather than selecting it), so VoiceOver says "Double-tap to play".
    /// Also settable from outside a wrapping view with `.cardTapPlays()`.
    public let tapPlays: Bool
    /// Cards may shrink to this width before the hand splits or scrolls (nil: never shrink).
    public let minimumCardWidth: CGFloat?
    /// A long hand may split into two rows instead of scrolling.
    public let allowsTwoRows: Bool
    /// Hold the cards in a gentle curve.
    public let arcs: Bool
    /// Tick when `selected` changes.
    public let selectionHaptics: Bool

    @Environment(\.cardTapPlays) private var environmentTapPlays
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The width the hand has, measured.
    @State private var width: CGFloat = 0
    /// Card identities already on screen, so newly arrived cards can be dealt in one after another.
    @State private var knownIDs: Set<String> = []

    /// Creates a fanned hand. Defaults: nothing selected or disabled, `.medium`, face up, taps ignored, one row
    /// at the given size, curved.
    public init(cards: [Card], selected: Set<Card> = [], disabled: Set<Card> = [], size: CardSize = .medium,
                faceUp: Bool = true, tapPlays: Bool = false, minimumCardWidth: CGFloat? = nil,
                allowsTwoRows: Bool = false, arcs: Bool = true, selectionHaptics: Bool = true,
                onTap: @escaping (Card) -> Void = { _ in }) {
        self.cards = cards
        self.selected = selected
        self.disabled = disabled
        self.size = size
        self.faceUp = faceUp
        self.tapPlays = tapPlays
        self.minimumCardWidth = minimumCardWidth
        self.allowsTwoRows = allowsTwoRows
        self.arcs = arcs
        self.selectionHaptics = selectionHaptics
        self.onTap = onTap
    }

    /// One fan position. IDs come from `CardFanLayout.identities(for:)`, so repeated cards never collide.
    private struct FanItem: Identifiable {
        let id: String
        let card: Card
        let index: Int
    }

    private var ids: [String] { CardFanLayout.identities(for: cards) }

    private var items: [FanItem] {
        let ids = self.ids
        return cards.indices.map { FanItem(id: ids[$0], card: cards[$0], index: $0) }
    }

    private var edgePadding: CGFloat { 8 }

    /// Room at each side for the outermost cards' tilt.
    private var sidePadding: CGFloat {
        edgePadding + (arcs ? (size.height * CGFloat(sin(CardFanArc.maxAngle * .pi / 180))).rounded(.up) : 0)
    }

    private var plan: CardHandPlan {
        // Before the first measurement assume plenty of room: the plan settles on the next pass.
        let room = width > 0 ? width - 2 * sidePadding : 10_000
        return CardHandPlan(count: cards.count, preferredWidth: size.width,
                            minimumWidth: minimumCardWidth ?? size.width, availableWidth: room,
                            allowsTwoRows: allowsTwoRows)
    }

    private func lift(for card: CardSize) -> CGFloat { (card.height * 0.18).rounded() }

    private var motion: Animation { CardMotion.resolved(CardMotion.setDown, reduceMotion: reduceMotion) }

    /// The view content.
    public var body: some View {
        let plan = self.plan
        let cardSize = CardSize(width: plan.cardWidth)
        let lift = lift(for: cardSize)
        let drop = arcs ? CardFanArc.maxDrop(count: plan.backRowCount, cardHeight: cardSize.height) : 0
        let fanHeight = plan.contentHeight + lift + drop
        Group {
            // Only a hand too wide for the screen goes in a scroll view: a scroll view holds back each touch
            // ~150 ms before the card button sees it, so a quick tap would show no press at all.
            if plan.needsScrolling {
                ScrollView(.horizontal) {
                    fan(plan: plan, cardSize: cardSize, lift: lift, height: fanHeight)
                        .padding(.horizontal, sidePadding)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            } else {
                fan(plan: plan, cardSize: cardSize, lift: lift, height: fanHeight)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: fanHeight + 2 * edgePadding)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: ids, initial: true) { _, new in knownIDs = Set(new) }
        .animation(motion, value: cards)
        .animation(motion, value: selected)
        .animation(motion, value: plan)
        .sensoryFeedback(.selection, trigger: selected) { _, _ in selectionHaptics }
    }

    private func fan(plan: CardHandPlan, cardSize: CardSize, lift: CGFloat, height: CGFloat) -> some View {
        let items = self.items
        // Cards not on screen before this update, in hand order: they arrive one after another.
        var arrival: [String: Int] = [:]
        for item in items where !knownIDs.contains(item.id) && !knownIDs.isEmpty {
            arrival[item.id] = arrival.count
        }
        return ZStack(alignment: .topLeading) {
            ForEach(items) { item in
                let place = plan.position(of: item.index)
                let pose = arcs ? CardFanArc.pose(column: place.column, count: plan.count(inRow: place.row),
                                                  cardHeight: cardSize.height) : (angle: 0.0, drop: CGFloat(0))
                let isSelected = selected.contains(item.card)
                cardButton(item.card, size: cardSize, isSelected: isSelected)
                    .rotationEffect(.degrees(pose.angle), anchor: .bottom)
                    .offset(x: plan.x(of: item.index),
                            y: lift + CGFloat(place.row) * plan.rowOffset + pose.drop - (isSelected ? lift : 0))
                    .zIndex(Double(item.index))
                    .transition(transition(order: arrival[item.id] ?? 0, cardHeight: cardSize.height))
            }
        }
        .frame(width: plan.contentWidth, height: height, alignment: .topLeading)
        .padding(.vertical, edgePadding)
    }

    /// Dealt in: a short drop from the table above with a soft settle; played: rises away toward the table.
    private func transition(order: Int, cardHeight: CGFloat) -> AnyTransition {
        if reduceMotion { return .opacity }
        let delay = Double(Swift.min(order, CardMotion.staggerCap)) * CardMotion.stagger
        return .asymmetric(
            insertion: AnyTransition.offset(y: -cardHeight * 0.7)
                .combined(with: .scale(scale: 0.94))
                .combined(with: .opacity)
                .animation(CardMotion.setDown.delay(delay)),
            removal: AnyTransition.offset(y: -cardHeight * 0.6).combined(with: .opacity))
    }

    private func cardButton(_ card: Card, size: CardSize, isSelected: Bool) -> some View {
        let isDisabled = disabled.contains(card)
        let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        return Button {
            guard !isDisabled else { return }
            onTap(card)
        } label: {
            CardView(card: card, faceUp: faceUp, size: size)
                .overlay {
                    if isSelected {
                        shape.strokeBorder(Color.accentColor, lineWidth: Swift.max(2, (size.width / 30).rounded()))
                    } else if isDisabled {
                        shape.fill(CardPalette.black.opacity(0.26))
                    }
                }
                // Lifted out of the hand: the design system's lifted shadow (warm, never black).
                .shadow(color: CardPalette.warm.opacity(isSelected ? 0.16 : 0), radius: isSelected ? 10 : 0,
                        x: 0, y: isSelected ? 8 : 0)
        }
        // Not `.disabled` and not `allowsHitTesting(false)`: a disabled card stays solid under its dark overlay
        // and still takes the touch (doing nothing), so a tap on it can never reach the card underneath.
        .buttonStyle(CardPressStyle(isEnabled: !isDisabled))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isDisabled ? Text("Can't be played now")
                           : (tapPlays || environmentTapPlays) ? Text("Double-tap to play") : Text("Double-tap to select"))
    }
}

/// A card pressed in the hand: dips slightly toward the palm. Disabled cards don't react.
private struct CardPressStyle: ButtonStyle {
    let isEnabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(isEnabled && configuration.isPressed ? 0.96 : 1, anchor: .bottom)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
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

/// A pile of cards on a table. A squared pile (a draw deck) shows its thickness as stacked edges; a scattered
/// pile (a discard pile) lies a little messily, each card at its own small twist that it keeps as more land on
/// it (`CardPileScatter`). Both sit on a soft warm contact shadow. A new top card is set down from
/// `arrivalOffset` with a settle; a card taken off the top leaves toward `departureOffset`. The count sits on a
/// small card-stock tag. An empty pile shows a dashed place.
///
///     CardPileView(count: drawPileCount)                                  // squared, face down
///     CardPileView(count: discardCount, top: discardTop)                  // scattered, face up
///     CardPileView(count: pile, scattered: true, arrivalOffset: CGSize(width: 0, height: 40))
public struct CardPileView: View {
    /// Number of cards in the pile, including the top card.
    public let count: Int
    /// The face-up top card, or nil for a face-down pile.
    public let top: Card?
    /// Size of each card.
    public let size: CardSize
    /// Whether to show the count tag.
    public let showsCount: Bool
    /// Messy (a discard pile) rather than squared (a deck).
    public let isScattered: Bool
    /// Back colour for a face-down pile (nil: the default terracotta).
    public let backTint: Color?
    /// Where a newly placed top card comes from, relative to the pile.
    public let arrivalOffset: CGSize
    /// Where a card taken off the top goes. Read from the pile as last drawn before the card left.
    public let departureOffset: CGSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Creates a pile view. Defaults: face down, `.medium`, count shown, scattered when face up, cards arriving
    /// from just above and leaving upward.
    public init(count: Int, top: Card? = nil, size: CardSize = .medium, showsCount: Bool = true,
                scattered: Bool? = nil, backTint: Color? = nil,
                arrivalOffset: CGSize = CGSize(width: 0, height: -28),
                departureOffset: CGSize = CGSize(width: 0, height: -40)) {
        self.count = count
        self.top = top
        self.size = size
        self.showsCount = showsCount
        self.isScattered = scattered ?? (top != nil)
        self.backTint = backTint
        self.arrivalOffset = arrivalOffset
        self.departureOffset = departureOffset
    }

    /// The space a pile of `size` cards takes, room for the twist of a scattered pile and a deck's thickness
    /// included. Use it to line piles up.
    public static func footprint(for size: CardSize) -> CGSize {
        CGSize(width: (size.width * 1.24).rounded(.up), height: (size.height * 1.14).rounded(.up))
    }

    private static let maxScatterLayers = 5
    private static let maxDeckLayers = 6

    /// Edges showing under a squared deck: one per few cards, so a thick deck looks thick.
    private var deckLayers: Int {
        guard count > 1 else { return 0 }
        return Swift.min(CardPileView.maxDeckLayers, (count + 3) / 5)
    }

    private var deckEdge: CGFloat { Swift.max(1, (size.width * 0.018).rounded(.up)) }

    /// The view content.
    public var body: some View {
        let footprint = CardPileView.footprint(for: size)
        ZStack {
            if count <= 0 && top == nil {
                emptyPlace
            } else {
                contactShadow
                if isScattered { scatteredUnder } else { deckUnder }
                topCard
                    .id(topKey)
                    .zIndex(Double(count) + 10)
                    .transition(topTransition)
            }
        }
        .frame(width: footprint.width, height: footprint.height)
        .overlay(alignment: .bottomTrailing) {
            if showsCount && count > 0 {
                countTag
                    .offset(x: -size.width * 0.04, y: -size.height * 0.02)
            }
        }
        .animation(CardMotion.resolved(CardMotion.setDown, reduceMotion: reduceMotion), value: count)
        .animation(CardMotion.resolved(CardMotion.setDown, reduceMotion: reduceMotion), value: top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var topKey: String { "\(count)-\(top?.id ?? "back")" }

    /// The top card's own lie: scattered piles twist it by its position in the pile; a deck sits square on top
    /// of its edges.
    private var topPose: (angle: Double, dx: CGFloat, dy: CGFloat) {
        if isScattered { return CardPileScatter.pose(position: count, cardWidth: size.width) }
        return (0, 0, -CGFloat(deckLayers) * deckEdge / 2)
    }

    private var topCard: some View {
        let pose = topPose
        return Group {
            if let top {
                CardView(card: top, size: size)
            } else {
                back
            }
        }
        .rotationEffect(.degrees(pose.angle))
        .offset(x: pose.dx, y: pose.dy)
    }

    private var topTransition: AnyTransition {
        if reduceMotion { return .opacity }
        if isScattered {
            // Set down from where it came from, a touch larger (nearer the eye) and settling flat; the card it
            // covers stays until the new one has landed, then gives way to the plain edge under it.
            return .asymmetric(
                insertion: AnyTransition.offset(arrivalOffset).combined(with: .scale(scale: 1.08)).combined(with: .opacity),
                removal: AnyTransition.opacity.animation(.easeOut(duration: 0.18).delay(0.32)))
        }
        // A deck: the card under is already there; the one taken lifts off toward whoever drew it.
        return .asymmetric(
            insertion: .identity,
            removal: AnyTransition.offset(departureOffset).combined(with: .scale(scale: 0.96)).combined(with: .opacity))
    }

    @ViewBuilder
    private var back: some View {
        if let backTint {
            CardBackView(size: size, tint: backTint)
        } else {
            CardBackView(size: size)
        }
    }

    /// Cards under the top of a messy pile, each keeping the twist it landed with.
    private var scatteredUnder: some View {
        let layers = Swift.min(Swift.max(count - 1, 0), CardPileView.maxScatterLayers)
        return ForEach(0..<layers, id: \.self) { i in
            // Bottom first: position count - layers ... count - 1.
            let position = count - layers + i
            let pose = CardPileScatter.pose(position: position, cardWidth: size.width)
            underCard
                .rotationEffect(.degrees(pose.angle))
                .offset(x: pose.dx, y: pose.dy)
        }
    }

    /// The edges of a squared deck, stepping down under the top card.
    private var deckUnder: some View {
        let layers = deckLayers
        return ForEach(0..<layers, id: \.self) { i in
            let depth = CGFloat(layers - i)
            underCard
                .offset(x: depth * 0.3, y: depth * deckEdge - CGFloat(layers) * deckEdge / 2)
        }
    }

    /// A card under the top: a back for a face-down pile, plain card stock for a face-up one.
    @ViewBuilder
    private var underCard: some View {
        if top == nil {
            back
        } else {
            let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
            shape
                .fill(CardPalette.face)
                .overlay { shape.strokeBorder(CardPalette.edge, lineWidth: 1) }
                .frame(width: size.width, height: size.height)
                .shadow(color: CardPalette.shadow, radius: 1, x: 0, y: 1)
        }
    }

    /// The pile's soft shadow on the cloth, a little wider than the cards and offset away from the light.
    private var contactShadow: some View {
        RoundedRectangle(cornerRadius: size.cornerRadius * 1.4, style: .continuous)
            .fill(CardPalette.warm.opacity(count > 8 ? 0.26 : 0.18))
            .frame(width: size.width * 1.04, height: size.height * 1.02)
            .offset(x: size.width * 0.03, y: size.height * 0.04)
            .blur(radius: Swift.max(3, size.width * 0.07))
            .accessibilityHidden(true)
    }

    /// Where the pile goes when there are no cards: a dashed place, like chalk on the cloth.
    private var emptyPlace: some View {
        let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        return shape
            .fill(CardPalette.warm.opacity(0.06))
            .overlay {
                shape.strokeBorder(CardPalette.warm.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
            .frame(width: size.width, height: size.height)
    }

    /// The count on a small card-stock tag (content on the table, so never glass).
    private var countTag: some View {
        Text(count, format: .number)
            .font(.system(size: Swift.max(11, size.indexFontSize * 0.75), weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(CardPalette.black)
            .contentTransition(.numericText(value: Double(count)))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(CardPalette.face, in: .capsule)
            .overlay { Capsule().strokeBorder(CardPalette.edge, lineWidth: 1) }
            .shadow(color: CardPalette.shadow, radius: 2, x: 0, y: 1)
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
    @Previewable @State var faceUp = false
    let hand = Card.list("AS 10H QC 7D 2S KH 9C JD 4H")!
    let long = Card.list("AS 2S 3S 4S 5S 6S 7S 8S 9S 10S JS QS KS AH 2H 3H 4H 5H")!
    ScrollView {
        VStack(spacing: 24) {
            HStack(spacing: 12) {
                CardView(card: Card(.ace, .spades), size: .large)
                CardView(card: Card(.king, .hearts), size: .large)
                CardFlipView(card: Card(.ten, .diamonds), isFaceUp: faceUp, size: .large)
                    .onTapGesture { faceUp.toggle() }
            }
            HStack(spacing: 24) {
                CardPileView(count: 31)
                CardPileView(count: 6, top: Card(.eight, .clubs))
                CardPileView(count: 0)
            }
            CardFanView(cards: hand, selected: selected, disabled: [Card(.two, .spades)]) { card in
                selected.formSymmetricDifference([card])
            }
            CardFanView(cards: long, minimumCardWidth: 46, allowsTwoRows: true)
        }
        .padding()
    }
    .background(Color(red: 0.93, green: 0.88, blue: 0.80))
}
#endif
