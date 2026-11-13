#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

// MARK: - Things written on the table
//
// The table, the board, the bowl, the stakes, the lids and the placemats are drawn in `HoldEmKitchen.swift`. This
// file has the small written pieces that sit on the table (the tags beside bets and the pot), the deck, and the
// header's crockery. Tags on the table are world crockery (chalk with fixed ink), so the table reads the same in
// dark mode, like the 3D kitchen scenes; the header and the buttons follow the shell.

/// A small chalk tag with an amount, for a bet or the pot: rounded heavy digits in fixed ink, or sage with a "+"
/// for winnings.
struct TableTag: View {
    let text: String
    var isWinnings = false
    var font: Font = .caption.weight(.heavy)

    var body: some View {
        Text(text)
            .font(font)
            .fontDesign(.rounded)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(isWinnings ? AppTheme.Label.onSage : HoldEmLook.ink.color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(isWinnings ? AppTheme.Accent.sage : KitchenPalette.chalk.color, in: .capsule)
            .overlay {
                Capsule().strokeBorder(HoldEmLook.placematWeave.mixed(with: KitchenPalette.contact, amount: 0.15).color.opacity(0.8),
                                       lineWidth: isWinnings ? 0 : 0.8)
            }
            .shadow(color: HoldEmLook.contact.color.opacity(0.18), radius: 1.5, y: 1)
    }
}

/// Stakes pushed out in front of a seat: the stack and its amount. Winnings show on a sage tag.
struct BetChip: View, Equatable {
    let amount: Int
    var isWinnings = false

    var body: some View {
        HStack(spacing: 2) {
            StakeStackView(amount: amount, width: 15)
            TableTag(text: isWinnings ? "+\(amount)" : "\(amount)", isWinnings: isWinnings)
                .contentTransition(.numericText(value: Double(amount)))
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(isWinnings ? "Won \(amount)" : "Bet \(amount)"))
    }
}

/// The deck, lying on its side by the bowl: a few backs squared up with a little thickness showing.
struct DeckView: View {
    var body: some View {
        let size = CardSize(width: 27)
        ZStack {
            ForEach(0..<3, id: \.self) { k in
                CardBackView(size: size)
                    .rotationEffect(.degrees(90))
                    .offset(x: CGFloat(2 - k) * 0.8, y: CGFloat(2 - k) * 1.2)
            }
        }
        .frame(width: HoldEmPresentation.deckWidth, height: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Deck"))
    }
}

// MARK: - Status line

/// The one-line "whose turn" status on solid crockery: cream with ink normally, painted in my deep colour on my
/// turn (with a bounce of its symbol and a light tap).
struct TableTurnLine: View {
    let text: String
    let isMyTurn: Bool
    let tint: Color
    let systemImage: String?

    @Environment(\.self) private var environment

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: systemImage ?? (isMyTurn ? "hand.point.down.fill" : "hourglass"))
                .symbolEffect(.bounce, value: isMyTurn)
                .contentTransition(.symbolEffect(.replace))
            SwapText(text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(isMyTurn ? Color.readableLabel(on: tint, in: environment) : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .frame(minHeight: 40)
        .hudSolid(in: Capsule(), tint: isMyTurn ? tint : nil)
        .animation(AppTheme.Motion.state, value: isMyTurn)
        .sensoryFeedback(.impact(weight: .light), trigger: isMyTurn) { _, new in new }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A round crockery icon button for the header (44 pt hit target).
struct TableIconLabel: View {
    let systemImage: String
    var tint: Color = AppTheme.Ink.primary

    var body: some View {
        Image(systemName: systemImage)
            .font(.body.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .hudSolid(in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(.circle)
    }
}

// MARK: - Motion

/// Tilts a card as it is laid down (used as a transition's starting state).
struct TiltModifier: ViewModifier {
    let degrees: Double
    func body(content: Content) -> some View { content.rotationEffect(.degrees(degrees)) }
}

extension AnyTransition {
    /// Laid on the table from `offset` (the deck, a seat): slides in, a little smaller and tilted, then settles
    /// (the `setDown` spring's one small overshoot is the weight). A fade under Reduce Motion.
    static func laidDown(from offset: CGSize, tilt: Double = -6, reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .offset(offset)
            .combined(with: .scale(scale: 0.86))
            .combined(with: .modifier(active: TiltModifier(degrees: tilt), identity: TiltModifier(degrees: 0)))
            .combined(with: .opacity)
    }
}
#endif
