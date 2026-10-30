#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// Shown after tapping an 8: four big suit buttons (red and black, like on the cards). The suit you hold most
/// of is starred as a suggestion.
struct SuitPickerSheet: View {
    let eight: Card
    let hand: [Card]
    let onPick: (Suit) -> Void
    let onCancel: () -> Void

    var body: some View {
        let counts = CrazyEightsPresentation.suitCounts(in: hand, excluding: eight)
        let suggested = CrazyEightsPresentation.suggestedSuit(in: hand, excluding: eight)
        ScrollView {
            VStack(spacing: 18) {
                HStack(spacing: 14) {
                    CardView(card: eight, size: .small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Crazy eight!")
                            .font(.title2.weight(.heavy))
                            .fontDesign(.rounded)
                        Text("Pick the suit the next player has to match.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                          spacing: 12) {
                    ForEach(Suit.displayOrder, id: \.self) { suit in
                        SuitTile(suit: suit, count: counts[suit] ?? 0, isSuggested: suit == suggested) {
                            onPick(suit)
                        }
                    }
                }

                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(.bigSecondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// One big suit button: a white card-like tile with the suit symbol in card ink.
struct SuitTile: View {
    let suit: Suit
    let count: Int
    let isSuggested: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: suit.systemImageName)
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(suit.color)
                Text(suit.name)
                    .font(.headline)
                    .fontDesign(.rounded)
                    .foregroundStyle(Color.black.opacity(0.85))
                Text(count == 1 ? "You have 1" : "You have \(count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.black.opacity(0.55))
            }
            .frame(maxWidth: .infinity, minHeight: 116)
            .background(Color.white, in: shape)
            .overlay {
                shape.strokeBorder(isSuggested ? AppTheme.accent : Color.black.opacity(0.12),
                                   lineWidth: isSuggested ? 3 : 1)
            }
            .overlay(alignment: .topTrailing) {
                if isSuggested {
                    Image(systemName: "star.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.accent)
                        .padding(10)
                }
            }
            .shadow(color: Color.black.opacity(0.15), radius: 4, x: 0, y: 2)
            .contentShape(shape)
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel(Text(suit.name))
        .accessibilityHint(Text(isSuggested ? "Suggested. You have \(count) of these." : "You have \(count) of these."))
    }
}

/// Shrinks a little while pressed.
struct PressScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// The chosen suit after an 8, pinned to the discard pile: the symbol on a white disc inside a glass ring.
struct SuitBadge: View {
    let suit: Suit
    var diameter: CGFloat = 46

    var body: some View {
        Image(systemName: suit.systemImageName)
            .font(.system(size: diameter * 0.52, weight: .bold))
            .foregroundStyle(suit.color)
            .symbolEffect(.bounce, value: suit)
            .frame(width: diameter, height: diameter)
            .background(Color.white, in: .circle)
            .overlay { Circle().strokeBorder(suit.color.opacity(0.45), lineWidth: 2) }
            .padding(4)
            .glassEffect(.regular, in: .circle)
            .shadow(color: Color.black.opacity(0.2), radius: 4, x: 0, y: 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Suit is now \(suit.name)"))
    }
}
#endif
