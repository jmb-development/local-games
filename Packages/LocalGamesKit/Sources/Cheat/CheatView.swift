import GameCore
import AppUI
import Cards

extension Cheat: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Cheat>) -> some View {
        CheatView(context: context)
    }
    #endif
}

#if os(iOS)
import SwiftUI

/// The Cheat screen, on the portrait template: everyone's card counts on top, the card table in the middle, and
/// my hand docked at the bottom on a crockery shelf. Everything I do happens on the shelf, under my thumb: pick
/// cards and play them on my turn; call Cheat or say "I believe you" while someone else's play is judged. A long
/// hand splits into two rows instead of scrolling. Rejected moves and game haptics are shown globally by the
/// session container.
struct CheatView: View {
    let context: GameViewContext<Cheat>
    @State private var picked: Set<Card> = []
    /// A play, call or pass sent to the host and not yet answered. Keyed by my private view, which every one of
    /// those changes (hand, `canCall`, `canPass`), so other players' moves don't end it early.
    @State private var pending = PendingAction<Cheat.PrivateView>()
    @State private var plays = 0
    @State private var calls = 0
    @State private var passes = 0
    /// The screen's height, to pick a hand card size that leaves the table room on a small phone.
    @State private var screenHeight: CGFloat = 800

    private var view: Cheat.PublicView { context.publicView }
    private var mine: Cheat.PrivateView { context.privateView }
    private var me: PlayerInfo? { context.player(context.me) }

    var body: some View {
        let names = displayNames
        GameScaffold {
            PlayerStrip(players: seatedPlayers, current: view.currentPlayer, badges: badges, me: context.me)
        } table: {
            CheatTableView(context: context, names: names)
        } hand: {
            dock(names: names)
        }
        .background { AppBackground() }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
        .overlay {
            if let winner = view.winner {
                ConfettiView(count: 90, seed: UInt64(truncatingIfNeeded: view.lastPlay?.number ?? 0),
                             colors: [Color(paletteIndex: context.player(winner)?.colorIndex ?? 0),
                                      AppTheme.Accent.butter, KitchenPalette.chalk.color])
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .releasesPending($pending, error: context.lastError)
        .onChange(of: mine.hand) { _, hand in
            // Cards that left the hand (played, or the hand changed) can't stay selected.
            picked.formIntersection(hand)
        }
        // My cards set down on the pile; my call; my "I believe you".
        .sensoryFeedback(.impact(weight: .medium), trigger: plays)
        .sensoryFeedback(.impact(weight: .medium), trigger: calls)
        .sensoryFeedback(.impact(weight: .light), trigger: passes)
        .animation(AppTheme.Motion.state, value: view.seats)
        .animation(AppTheme.Motion.state, value: view.currentPlayer)
        .animation(AppTheme.Motion.screen, value: view.winner)
    }

    private var isWaiting: Bool { pending.isPending(at: mine) }

    // MARK: Hand dock

    /// Hand cards: medium where there is height to spare, a little smaller on an SE-sized screen; long hands
    /// shrink toward 44 pt and split into two rows.
    private var handCardSize: CardSize { screenHeight < 740 ? CardSize(width: 54) : .medium }

    private func dock(names: [PlayerID: String]) -> some View {
        let hint = CheatText.handHint(hand: mine.hand, view: view, me: context.me, isMyPlay: mine.isMyPlay,
                                      canCall: mine.canCall)
        return VStack(spacing: AppTheme.Spacing.xs) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your hand · " + CheatText.cards(mine.hand.count))
                    .textRole(.eyebrow)
                    .contentTransition(.numericText())
                if let hint {
                    SwapText(hint)
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(mine.isMyPlay || mine.canCall ? AppTheme.Ink.primary : AppTheme.Ink.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AppTheme.Spacing.gutter)

            if mine.hand.isEmpty {
                Text("No cards")
                    .textRole(.secondary)
                    .frame(height: handCardSize.height * 0.6)
            } else {
                CardFanView(cards: mine.hand, selected: picked, size: handCardSize,
                            minimumCardWidth: 44, allowsTwoRows: true) { card in
                    picked = HandSelection.toggle(card, in: picked, limit: Cheat.maxCardsPerPlay)
                }
                .padding(.horizontal, AppTheme.Spacing.xxs)
            }

            actions(names: names)
                .padding(.horizontal, AppTheme.Spacing.s)
                .frame(minHeight: 48)
        }
        .padding(.top, AppTheme.Spacing.s)
        .padding(.bottom, AppTheme.Spacing.s)
        .cardSurface(radius: AppTheme.Radius.card)
        // My turn: the shelf is outlined in my deep colour (the line up top says so too).
        .selectionOutline(mine.isMyPlay ? Color(buttonPaletteIndex: me?.colorIndex ?? 0) : nil,
                          radius: AppTheme.Radius.card)
        .padding(.horizontal, AppTheme.Spacing.xs)
        .padding(.top, AppTheme.Spacing.xxs)
        .padding(.bottom, AppTheme.Spacing.xs / 2)
        .allowsHitTesting(!isWaiting)
        .animation(AppTheme.Motion.state, value: mine.isMyPlay)
        .animation(AppTheme.Motion.state, value: mine.canCall)
        .animation(AppTheme.Motion.state, value: mine.canPass)
        .animation(AppTheme.Motion.state, value: hint)
    }

    /// The shelf's one row of actions, by moment: call or believe while someone else's play is judged; wait while
    /// mine is; otherwise play the picked cards (the button says what the claim will be).
    @ViewBuilder
    private func actions(names: [PlayerID: String]) -> some View {
        let judged = view.phase.challengeSeconds != nil ? view.lastPlay : nil
        if let judged, judged.player != context.me {
            HStack(spacing: AppTheme.Spacing.xs) {
                Button {
                    calls += 1
                    send(.callCheat)
                } label: {
                    Label("Call Cheat", systemImage: "hand.raised.fill")
                        .textRole(.bigButton)
                }
                .buttonStyle(.capsulePrimary(tint: AppTheme.Accent.terracotta, label: AppTheme.Label.onTerracotta,
                                             fullWidth: true))
                .disabled(!mine.canCall)
                .accessibilityHint(Text(mine.canCall ? "Challenge the last play"
                                        : "You can call Cheat right after someone else plays"))
                if mine.canPass {
                    Button {
                        passes += 1
                        send(.pass)
                    } label: {
                        Label("I believe you", systemImage: "hand.thumbsup.fill")
                    }
                    .buttonStyle(.capsulePrimary(tint: AppTheme.Surface.oat, label: AppTheme.Ink.primary, fullWidth: true))
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
        } else if judged != nil {
            VStack(spacing: 2) {
                Text("Will anyone call Cheat?")
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                if let believers = CheatText.believers(view: view) {
                    Text(believers)
                        .textRole(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        } else {
            Button(CheatText.playButton(selected: picked.count, rank: view.currentRank, isMyPlay: mine.isMyPlay)) {
                play()
            }
            .buttonStyle(.capsulePrimary(tint: AppTheme.Accent.terracotta, label: AppTheme.Label.onTerracotta,
                                         fullWidth: true))
            .disabled(!CheatText.canPlay(selected: picked.count, isMyPlay: mine.isMyPlay))
        }
    }

    /// Sends a move once: further taps are ignored until the host answers, refuses, or 1.5 s pass.
    private func send(_ action: Cheat.Action) {
        guard pending.begin(at: mine) else { return }
        context.send(action)
    }

    /// Players still at the table, in seat order.
    private var seatedPlayers: [PlayerInfo] {
        let seated = Set(view.seats.map(\.id))
        return context.players.filter { seated.contains($0.id) }
    }

    private var badges: [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        let believers = Set(view.passed)
        for seat in view.seats {
            out[seat.id] = CheatText.badge(cards: seat.cards, believes: believers.contains(seat.id))
        }
        return out
    }

    private var displayNames: [PlayerID: String] {
        Dictionary(context.players.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private func play() {
        let cards = mine.hand.filter { picked.contains($0) }
        guard CheatText.canPlay(selected: cards.count, isMyPlay: mine.isMyPlay) else { return }
        plays += 1
        send(.play(cards))
        withAnimation(AppTheme.Motion.setDown) { picked = [] }
    }
}
#endif
