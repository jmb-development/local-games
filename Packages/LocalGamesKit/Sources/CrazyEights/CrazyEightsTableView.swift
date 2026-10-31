#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// The middle of the screen: turn banner, the draw and discard piles, what to match, what just happened and
/// what you can do now. Cards grow to `.large` when there is room and shrink on small phones.
struct CrazyEightsTableView: View {
    let context: GameViewContext<CrazyEights>
    /// True while my last move is on its way to the host; the draw pile stops taking taps.
    var isWaiting = false
    let onDraw: () -> Void

    private var view: CrazyEights.PublicView { context.publicView }
    private var mine: CrazyEights.PrivateView { context.privateView }
    private var isMyTurn: Bool { view.currentPlayer == context.me }
    private var iWon: Bool { view.winner == context.me }

    var body: some View {
        GeometryReader { proxy in
            let size = cardSize(forHeight: proxy.size.height)
            // Scroll only when the table really overflows: a scroll view holds back touches ~150 ms, so the
            // draw pile would only look pressed on a long press.
            ViewThatFits(in: .vertical) {
                content(cardSize: size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ScrollView {
                    content(cardSize: size)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
            }
        }
    }

    private func cardSize(forHeight height: CGFloat) -> CardSize {
        if height >= 440 { return .large }
        if height >= 370 { return CardSize(width: 76) }
        return .medium
    }

    private func content(cardSize: CardSize) -> some View {
        VStack(spacing: 14) {
            TurnBanner(text: CrazyEightsPresentation.banner(view: view, me: context.me, name: { context.name($0) }),
                       isMyTurn: isMyTurn || iWon,
                       systemImage: bannerSymbol)

            HStack(alignment: .top, spacing: 32) {
                DrawPileButton(count: view.drawPileCount, size: cardSize, isEnabled: mine.canDraw && !isWaiting,
                               isSuggested: mine.canDraw && mine.playable.isEmpty, action: onDraw)
                DiscardPileView(view: view, size: cardSize)
            }
            .padding(.top, 4)

            if let match = CrazyEightsPresentation.matchText(view: view) {
                Text(match)
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }

            EventLine(text: view.lastEvent, actor: view.lastActor.flatMap { context.player($0) },
                      moveNumber: view.moveNumber)

            if let hint = CrazyEightsPresentation.hint(view: view, mine: mine, me: context.me,
                                                       name: { context.name($0) }) {
                Label(hint, systemImage: isMyTurn ? "lightbulb.fill" : "ellipsis.bubble.fill")
                    .font(.callout.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(isMyTurn ? AnyShapeStyle(AppTheme.accent) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .animation(.snappy, value: view.moveNumber)
        .animation(.snappy, value: isMyTurn)
    }

    private var bannerSymbol: String? {
        if view.winner != nil { return iWon ? "trophy.fill" : "crown.fill" }
        if view.isOver { return "flag.checkered" }
        return nil
    }
}

/// The face-down draw pile as a big button. Pulses gently when drawing is the only thing you can do.
struct DrawPileButton: View {
    let count: Int
    let size: CardSize
    let isEnabled: Bool
    let isSuggested: Bool
    let action: () -> Void
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                CardPileView(count: count, size: size)
                    .shadow(color: AppTheme.accent.opacity(isSuggested ? (pulse ? 0.85 : 0.3) : 0),
                            radius: isSuggested ? (pulse ? 18 : 6) : 0)
                    .scaleEffect(isSuggested && pulse ? 1.04 : 1)
                PileCaption(text: isEnabled ? "Tap to draw" : "Draw pile",
                            systemImage: isEnabled ? "hand.tap.fill" : "square.stack.fill",
                            isActive: isEnabled)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onChange(of: isSuggested, initial: true) { _, suggested in
            if suggested && !reduceMotion {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
            } else {
                pulse = false
            }
        }
        .accessibilityLabel(Text(count == 1 ? "Draw pile, 1 card" : "Draw pile, \(count) cards"))
        .accessibilityHint(Text(isEnabled ? "Draws one card" : "You can't draw right now"))
    }
}

/// The face-up discard pile, with a suit badge when an 8 changed the suit.
struct DiscardPileView: View {
    let view: CrazyEights.PublicView
    let size: CardSize

    var body: some View {
        VStack(spacing: 8) {
            CardPileView(count: view.discardCount, top: view.topCard, size: size, showsCount: false)
                .overlay(alignment: .topTrailing) {
                    if view.suitWasChanged, let suit = view.currentSuit {
                        SuitBadge(suit: suit, diameter: max(40, size.width * 0.5))
                            .offset(x: 14, y: -14)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
            PileCaption(text: "Discard", systemImage: "rectangle.portrait.on.rectangle.portrait.fill", isActive: false)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: view.topCard)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: view.currentSuit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var accessibilityText: String {
        guard let top = view.topCard else { return "Discard pile, empty" }
        if view.suitWasChanged, let suit = view.currentSuit {
            return "Discard pile, top card \(top.name). The suit is now \(suit.name)."
        }
        return "Discard pile, top card \(top.name)"
    }
}

/// Small caption under a pile.
struct PileCaption: View {
    let text: String
    let systemImage: String
    let isActive: Bool

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.bold))
            .fontDesign(.rounded)
            .foregroundStyle(isActive ? AnyShapeStyle(AppTheme.accent) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
    }
}

/// "Ava played 8♠ and chose ♥" with the actor's avatar, swapped in on every move. The old line goes at once
/// and the new one fades in over the same spot, so two lines never sit on top of each other.
struct EventLine: View {
    let text: String
    let actor: PlayerInfo?
    let moveNumber: Int

    var body: some View {
        ZStack {
            line
                .id(moveNumber)
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
        }
    }

    @ViewBuilder
    private var line: some View {
        if !text.isEmpty {
            HStack(spacing: 8) {
                if let actor {
                    PlayerAvatarView(player: actor, size: 26)
                }
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, actor == nil ? 14 : 6)
            .padding(.trailing, 14)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}
#endif
