#if os(iOS)
import SwiftUI
import Cards

/// The three-zone screen template for turn-based games: a top strip (usually `PlayerStrip`), the shared table
/// filling the middle, and the local player's hand pinned to the bottom. The table is laid out between the
/// other two zones and respects the safe area, so nothing hides under the home indicator.
///
///     GameScaffold {
///         PlayerStrip(players: context.players, current: view.turn, me: context.me)
///     } table: {
///         CardPileView(count: view.discardCount, top: view.discardTop)
///     } hand: {
///         HandView(cards: context.privateView.hand, selected: picked) { picked = HandSelection.toggle($0, in: picked) }
///     }
public struct GameScaffold<Top: View, Table: View, Hand: View>: View {
    private let top: Top
    private let table: Table
    private let hand: Hand

    /// Creates the template from its three zones.
    public init(@ViewBuilder top: () -> Top, @ViewBuilder table: () -> Table, @ViewBuilder hand: () -> Hand) {
        self.top = top()
        self.table = table()
        self.hand = hand()
    }

    /// The view content.
    @ViewBuilder public var body: some View {
        if Hand.self == EmptyView.self {
            // No hand zone at all. An empty bottom inset is not harmless: `EmptyView().frame(maxWidth:)` took the
            // whole height as safe-area inset, leaving the table 0 points tall (Reflex's Simon pads vanished).
            table
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top, spacing: 0) { top }
        } else {
            table
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top, spacing: 0) { top }
                .safeAreaInset(edge: .bottom, spacing: 0) { hand.frame(maxWidth: .infinity) }
        }
    }
}

public extension GameScaffold where Hand == EmptyView {
    /// A template without a hand zone (board games, party games).
    init(@ViewBuilder top: () -> Top, @ViewBuilder table: () -> Table) {
        self.init(top: top, table: table, hand: { EmptyView() })
    }
}

/// The local player's hand: a `CardFanView` on a Liquid Glass shelf, with an optional caption and action button.
///
///     HandView(cards: hand, selected: picked, actionTitle: "Play", actionEnabled: !picked.isEmpty,
///              onAction: play) { card in picked = HandSelection.toggle(card, in: picked) }
public struct HandView: View {
    /// Cards, left to right.
    public let cards: [Card]
    /// Lifted cards.
    public let selected: Set<Card>
    /// Dimmed, untappable cards.
    public let disabled: Set<Card>
    /// Card size.
    public let size: CardSize
    /// Optional caption above the fan, e.g. "Your hand".
    public let title: String?
    /// Optional action button title, e.g. "Play 2 cards".
    public let actionTitle: String?
    /// Whether the action button is enabled.
    public let actionEnabled: Bool
    /// Called when the action button is tapped.
    public let onAction: (() -> Void)?
    /// Called when an enabled card is tapped.
    public let onTap: (Card) -> Void

    /// Creates a hand. `onTap` is required (pass `{ _ in }` for a read-only hand) so a trailing closure always
    /// binds to it rather than to `onAction`.
    public init(cards: [Card], selected: Set<Card> = [], disabled: Set<Card> = [], size: CardSize = .medium,
                title: String? = nil, actionTitle: String? = nil, actionEnabled: Bool = true,
                onAction: (() -> Void)? = nil, onTap: @escaping (Card) -> Void) {
        self.cards = cards
        self.selected = selected
        self.disabled = disabled
        self.size = size
        self.title = title
        self.actionTitle = actionTitle
        self.actionEnabled = actionEnabled
        self.onAction = onAction
        self.onTap = onTap
    }

    /// The view content.
    public var body: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            if let title {
                Text(title)
                    .font(.caption.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, AppTheme.Spacing.gutter)
            }
            if cards.isEmpty {
                Text("No cards")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(height: size.height)
            } else {
                CardFanView(cards: cards, selected: selected, disabled: disabled, size: size, onTap: onTap)
            }
            if let actionTitle, let onAction {
                Button(actionTitle, action: onAction)
                    .buttonStyle(.bigPrimary)
                    .disabled(!actionEnabled)
                    .padding(.horizontal, AppTheme.Spacing.gutter)
            }
        }
        .padding(.vertical, AppTheme.Spacing.s)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .padding(.horizontal, AppTheme.Spacing.xs)
        .padding(.bottom, AppTheme.Spacing.xs / 2)
    }
}
#endif
