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

/// The Crazy Eights screen, on the portrait template: players across the top, the card table in the middle, and
/// my hand docked at the bottom on a crockery shelf, with what I can do now written right above it. Playable cards
/// stand raised in the hand; tapping one plays it (an 8 asks for a suit first). On my turn the shelf is outlined in
/// my colour. Rejected moves, toasts and effect haptics are shown globally by the session container.
struct CrazyEightsView: View {
    let context: GameViewContext<CrazyEights>
    /// The 8 the player tapped, waiting for a suit choice.
    @State private var pendingEight: Card? = nil
    /// A play, draw or pass sent to the host and not yet answered (keyed by `moveNumber`), and the card played.
    @State private var pending = PendingAction<Int>()
    @State private var sentCard: Card?
    @State private var sends = 0
    /// The screen's height, to pick a hand card size that leaves the table room on a small phone.
    @State private var screenHeight: CGFloat = 800

    /// Explicit so the private `@State` above never narrows the initializer's access (the previews file uses it).
    init(context: GameViewContext<CrazyEights>) {
        self.context = context
    }

    private var view: CrazyEights.PublicView { context.publicView }
    private var mine: CrazyEights.PrivateView { context.privateView }
    private var isMyTurn: Bool { view.currentPlayer == context.me }
    private var isWaiting: Bool { pending.isPending(at: view.moveNumber) }
    private var me: PlayerInfo? { context.player(context.me) }

    var body: some View {
        GameScaffold {
            PlayerStrip(players: context.players,
                        current: view.currentPlayer ?? view.winner,
                        badges: CrazyEightsPresentation.badges(for: view, players: context.players),
                        me: context.me)
        } table: {
            CrazyEightsTableView(context: context, isWaiting: isWaiting, onDraw: draw)
        } hand: {
            hand
        }
        .background { AppBackground() }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
        .overlay {
            if let winner = view.winner {
                // The winner's colour, butter and cream (docs/ART_DIRECTION.md 5, "Results").
                ConfettiView(count: 90, seed: UInt64(truncatingIfNeeded: view.moveNumber),
                             colors: [Color(paletteIndex: context.player(winner)?.colorIndex ?? 0),
                                      AppTheme.Accent.butter, KitchenPalette.chalk.color])
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .animation(AppTheme.Motion.setDown, value: view.moveNumber)
        .animation(AppTheme.Motion.screen, value: view.winner)
        .sheet(item: $pendingEight) { eight in
            SuitPickerSheet(eight: eight, hand: mine.hand) { suit in
                pendingEight = nil
                send(.play(eight, declaredSuit: suit), card: eight)
            } onCancel: {
                pendingEight = nil
            }
        }
        .onChange(of: isMyTurn) { _, nowMyTurn in
            // Someone left or the game ended while the picker was open: close it.
            if !nowMyTurn { pendingEight = nil }
        }
        // Something of mine set down on the table (a card played, a card drawn, a pass).
        .sensoryFeedback(.impact(weight: .medium), trigger: sends)
        .releasesPending($pending, error: context.lastError)
    }

    // MARK: Hand

    /// Cards in the hand on this phone: large where there is height to spare, smaller on an SE-sized screen. Long
    /// hands shrink toward 50 pt and then split into two rows rather than scroll.
    private var handCardSize: CardSize { screenHeight < 740 ? CardSize(width: 70) : .large }

    private var hand: some View {
        let playable: Set<Card> = isMyTurn ? mine.playableSet : []
        let disabled: Set<Card> = isMyTurn ? Set(mine.hand).subtracting(playable) : []
        // While a play is on its way only the card being played stays raised, so the tap shows at once.
        let raised: Set<Card> = isWaiting ? (sentCard.map { [$0] } ?? []) : playable
        let hint = CrazyEightsPresentation.hint(view: view, mine: mine, me: context.me, name: { context.name($0) })
        return VStack(spacing: AppTheme.Spacing.xs) {
            HStack(alignment: .center, spacing: AppTheme.Spacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your hand · " + CrazyEightsPresentation.cardCountText(mine.hand.count))
                        .textRole(.eyebrow)
                        .contentTransition(.numericText())
                    if let hint {
                        SwapText(hint)
                            .font(.subheadline.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(isMyTurn ? AppTheme.Ink.primary : AppTheme.Ink.secondary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if mine.canPass {
                    passButton
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .frame(minHeight: 36)

            if mine.hand.isEmpty {
                Text("No cards")
                    .textRole(.secondary)
                    .frame(height: handCardSize.height * 0.6)
            } else {
                CardFanView(cards: mine.hand, selected: raised, disabled: disabled, size: handCardSize,
                            tapPlays: true, minimumCardWidth: 50, allowsTwoRows: true, selectionHaptics: false) { card in
                    tap(card)
                }
                .padding(.horizontal, AppTheme.Spacing.xxs)
            }
        }
        .padding(.top, AppTheme.Spacing.s)
        .padding(.bottom, AppTheme.Spacing.xs)
        .cardSurface(radius: AppTheme.Radius.card)
        // My turn: the shelf is outlined in my deep colour, so whose turn it is never rests on the top line alone.
        .selectionOutline(isMyTurn ? Color(buttonPaletteIndex: me?.colorIndex ?? 0) : nil, radius: AppTheme.Radius.card)
        .padding(.horizontal, AppTheme.Spacing.xs)
        .padding(.top, AppTheme.Spacing.xxs)
        .padding(.bottom, AppTheme.Spacing.xs / 2)
        .allowsHitTesting(!isWaiting)
        .animation(AppTheme.Motion.state, value: isMyTurn)
        .animation(AppTheme.Motion.state, value: mine.canPass)
        .animation(AppTheme.Motion.state, value: hint)
    }

    /// Pass: the primary action when it is the only move, otherwise a quiet secondary next to a playable drawn card.
    @ViewBuilder
    private var passButton: some View {
        if mine.playable.isEmpty {
            Button("Pass") { send(.pass) }
                .buttonStyle(.capsulePrimary)
                .disabled(isWaiting)
        } else {
            Button("Pass") { send(.pass) }
                .buttonStyle(.capsuleSecondary)
                .disabled(isWaiting)
        }
    }

    // MARK: Actions

    private func tap(_ card: Card) {
        switch CrazyEightsPresentation.tapOutcome(for: card, view: view, mine: mine, me: context.me) {
        case .ignore:
            break
        case let .play(suit):
            send(.play(card, declaredSuit: suit), card: card)
        case .chooseSuit:
            pendingEight = card
        }
    }

    private func draw() {
        guard mine.canDraw else { return }
        send(.draw)
    }

    /// Sends a move once: further taps are ignored until the host answers, refuses, or 1.5 s pass.
    private func send(_ action: CrazyEights.Action, card: Card? = nil) {
        guard pending.begin(at: view.moveNumber) else { return }
        sentCard = card
        sends += 1
        context.send(action)
    }
}

#endif
