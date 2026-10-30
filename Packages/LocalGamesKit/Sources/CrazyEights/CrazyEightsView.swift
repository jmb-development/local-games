import GameCore
import AppUI
import Cards
#if os(iOS)
import SwiftUI
#endif

extension CrazyEights: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<CrazyEights>) -> some View {
        CrazyEightsView(context: context)
    }
    #endif
}

#if os(iOS)

/// The Crazy Eights screen: players across the top, draw and discard piles in the middle, your hand at the
/// bottom. Playable cards lift and glow; tapping one plays it (an 8 asks for a suit first). Rejected moves,
/// toasts and effect haptics are shown globally by the session container, so this view doesn't repeat them.
struct CrazyEightsView: View {
    let context: GameViewContext<CrazyEights>
    /// The 8 the player tapped, waiting for a suit choice.
    @State private var pendingEight: Card? = nil

    /// Explicit so the private `@State` above never narrows the initializer's access (the previews file uses it).
    init(context: GameViewContext<CrazyEights>) {
        self.context = context
    }

    private var view: CrazyEights.PublicView { context.publicView }
    private var mine: CrazyEights.PrivateView { context.privateView }
    private var isMyTurn: Bool { view.currentPlayer == context.me }

    var body: some View {
        GameScaffold {
            PlayerStrip(players: context.players,
                        current: view.currentPlayer ?? view.winner,
                        badges: CrazyEightsPresentation.badges(for: view, players: context.players),
                        me: context.me)
        } table: {
            CrazyEightsTableView(context: context, onDraw: draw)
        } hand: {
            hand
        }
        .overlay {
            if view.winner != nil {
                ConfettiView(count: 140, seed: UInt64(truncatingIfNeeded: view.moveNumber))
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .animation(.snappy, value: view.moveNumber)
        .animation(.easeInOut(duration: 0.4), value: view.winner)
        .sheet(item: $pendingEight) { eight in
            SuitPickerSheet(eight: eight, hand: mine.hand) { suit in
                pendingEight = nil
                context.send(.play(eight, declaredSuit: suit))
            } onCancel: {
                pendingEight = nil
            }
        }
        .onChange(of: isMyTurn) { _, nowMyTurn in
            // Someone left or the game ended while the picker was open: close it.
            if !nowMyTurn { pendingEight = nil }
        }
    }

    // MARK: Hand

    private var hand: some View {
        let playable: Set<Card> = isMyTurn ? mine.playableSet : []
        let disabled: Set<Card> = isMyTurn ? Set(mine.hand).subtracting(playable) : []
        let passAction: (() -> Void)? = mine.canPass ? { context.send(.pass) } : nil
        return HandView(cards: mine.hand,
                        selected: playable,
                        disabled: disabled,
                        title: handTitle(playableCount: playable.count),
                        actionTitle: mine.canPass ? "Pass" : nil,
                        actionEnabled: mine.canPass,
                        onAction: passAction) { card in
            tap(card)
        }
        .animation(.snappy, value: mine.hand)
        .animation(.snappy, value: mine.canPass)
    }

    private func handTitle(playableCount: Int) -> String {
        let count = CrazyEightsPresentation.cardCountText(mine.hand.count)
        guard isMyTurn, playableCount > 0 else { return "Your hand · \(count)" }
        return "Your hand · \(count) · \(playableCount) can be played"
    }

    // MARK: Actions

    private func tap(_ card: Card) {
        switch CrazyEightsPresentation.tapOutcome(for: card, view: view, mine: mine, me: context.me) {
        case .ignore:
            break
        case let .play(suit):
            context.send(.play(card, declaredSuit: suit))
        case .chooseSuit:
            pendingEight = card
        }
    }

    private func draw() {
        guard mine.canDraw else { return }
        context.send(.draw)
    }
}

#endif
