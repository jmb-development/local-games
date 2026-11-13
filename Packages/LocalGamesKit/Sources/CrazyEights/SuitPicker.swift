#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// Shown after tapping an 8: the 8 held up beside a serif "Choose a suit", then four big suit tiles printed like
/// cards (cream card stock and card ink in both modes). The suit I hold most of is outlined and marked
/// "Most in hand". Picking one plays the 8; the chosen suit then lands on a coaster by the discard pile.
struct SuitPickerSheet: View {
    let eight: Card
    let hand: [Card]
    let onPick: (Suit) -> Void
    let onCancel: () -> Void

    var body: some View {
        let counts = CrazyEightsPresentation.suitCounts(in: hand, excluding: eight)
        let suggested = CrazyEightsPresentation.suggestedSuit(in: hand, excluding: eight)
        ScrollView {
            VStack(spacing: AppTheme.Spacing.l) {
                HStack(spacing: AppTheme.Spacing.m) {
                    CardView(card: eight, size: CardSize(width: 52))
                        .rotationEffect(.degrees(-6))
                        .elevation(.lifted)
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                        Text("Choose a suit")
                            .textRole(.display)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .accessibilityAddTraits(.isHeader)
                        Text("The next player has to match it.")
                            .textRole(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: AppTheme.Spacing.s),
                                    GridItem(.flexible(), spacing: AppTheme.Spacing.s)],
                          spacing: AppTheme.Spacing.s) {
                    ForEach(Suit.displayOrder, id: \.self) { suit in
                        SuitTile(suit: suit, count: counts[suit] ?? 0, isSuggested: suit == suggested) {
                            onPick(suit)
                        }
                    }
                }

                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(.capsulePrimary(tint: AppTheme.Surface.oat, label: AppTheme.Ink.primary, fullWidth: true))
            }
            .padding(.horizontal, AppTheme.Spacing.l)
            .padding(.top, AppTheme.Spacing.xl)
            .padding(.bottom, AppTheme.Spacing.s)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// One big suit button, printed like a playing card: cream card stock with a hairline, the suit symbol in card
/// ink, its name and how many I would keep. The suggestion gets the 2 pt terracotta outline and a butter tag.
struct SuitTile: View {
    let suit: Suit
    let count: Int
    let isSuggested: Bool
    let action: () -> Void

    private static let radius = AppTheme.Radius.tile
    /// Card stock and card ink: the tile is printed like a card, so it stays cream in dark mode too.
    private static let stock = KitchenPalette.cardStock.color
    private static let ink = DesignTokens.Ink.primary.light.color
    private static let inkSecondary = DesignTokens.Ink.secondary.light.color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        Button(action: action) {
            VStack(spacing: AppTheme.Spacing.xxs) {
                Image(systemName: suit.systemImageName)
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(suit.color)
                Text(suit.name)
                    .textRole(.cardTitle)
                    .foregroundStyle(Self.ink)
                Text(count == 1 ? "You have 1" : "You have \(count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Self.inkSecondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 112)
            .background(Self.stock, in: shape)
            .glazeFinish(shape)
            .overlay { shape.strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
            .overlay(alignment: .top) {
                if isSuggested {
                    Text("Most in hand")
                        .textRole(.badge)
                        .foregroundStyle(AppTheme.Label.onButter)
                        .padding(.horizontal, AppTheme.Spacing.xs)
                        .padding(.vertical, 2)
                        .background(AppTheme.Accent.butter, in: .capsule)
                        .offset(y: -9)
                }
            }
            .selectionOutline(isSuggested ? AppTheme.Accent.terracotta : nil, radius: Self.radius)
            .elevation(.resting)
            .contentShape(shape)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text(suit.name))
        .accessibilityHint(Text(isSuggested ? "Suggested. You have \(count) of these." : "You have \(count) of these."))
    }
}
#endif
