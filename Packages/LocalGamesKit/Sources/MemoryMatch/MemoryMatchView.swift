import Foundation
import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension MemoryMatch: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<MemoryMatch>) -> some View {
        MemoryMatchView(context: context)
    }
    #endif
}

#if os(iOS)
/// The Memory Match table: players and pair counts on top, the turn banner and "what just happened", the card
/// grid, and a glass status bar (theme, moves, pairs left, solo best) at the bottom.
/// Rejected moves are toasted globally by `SessionContainerView`, so this view never shows `lastError`; it only
/// uses it to release a refused tap.
struct MemoryMatchView: View {
    @Bindable var context: GameViewContext<MemoryMatch>
    /// Cards tapped but not yet confirmed by the host (stops double taps and third flips).
    @State private var inFlight: [Int] = []
    @State private var tapCount = 0
    /// Taps on the grid while my own mismatch is still showing (multiplayer): a soft bump says "not yet".
    @State private var nudges = 0
    @State private var bestMoves: Int?
    @State private var isNewBest = false

    var body: some View {
        let view = context.publicView
        GameScaffold {
            PlayerStrip(players: context.players, current: view.currentPlayer,
                        badges: MemoryMatchPresentation.badges(view), me: context.me)
        } table: {
            table(view)
        } hand: {
            MemoryStatusBar(view: view, isSolo: context.isSolo, best: bestMoves, isNewBest: isNewBest)
        }
        .overlay { celebration(view) }
        .sensoryFeedback(.selection, trigger: tapCount)
        .onChange(of: context.updateCount) { _, _ in
            // Drop the taps the host has answered; keep the ones still on their way (no third card).
            inFlight = MemoryMatchPresentation.unconfirmed(inFlight, in: context.publicView, me: context.me)
        }
        .onChange(of: context.lastError) { _, error in
            // A tap was refused (the session toasts why): let the player tap again at once.
            if error != nil { inFlight = [] }
        }
        .onChange(of: view.isComplete) { _, done in
            if done { recordBest() }
        }
        .task(id: inFlight) {
            // If the host never answers, let the player tap again.
            guard !inFlight.isEmpty else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            inFlight = []
        }
        .onAppear { loadBest() }
    }

    // MARK: - Pieces

    /// Turn banner, "what just happened", and the grid.
    private func table(_ view: MemoryMatch.PublicView) -> some View {
        let banner = MemoryMatchPresentation.banner(view, me: context.me, isSolo: context.isSolo)
        return VStack(spacing: 10) {
            TurnBanner(text: banner.text(name: { context.name($0) }), isMyTurn: banner.isMyTurn,
                       tint: myTint, systemImage: banner.systemImage)
            eventLine(view)
            MemoryGridView(view: view, players: context.players, me: context.me, inFlight: inFlight) { index in
                flip(index)
            }
            // The cards are disabled then, so without this a tap would do nothing at all.
            .simultaneousGesture(TapGesture().onEnded { nudges += 1 },
                                 isEnabled: MemoryMatchPresentation.isWaitingForFlipBack(view, me: context.me))
            .sensoryFeedback(.impact(weight: .light, intensity: 0.5), trigger: nudges)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    /// Confetti over the cleared board while the last pair settles, before the results screen.
    @ViewBuilder
    private func celebration(_ view: MemoryMatch.PublicView) -> some View {
        if view.isComplete {
            ConfettiView(count: 160, seed: UInt64(clamping: view.moves))
                .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func eventLine(_ view: MemoryMatch.PublicView) -> some View {
        let text = MemoryMatchPresentation.eventText(view, me: context.me, name: { context.name($0) })
            ?? (context.isSolo ? "Tap any card to start." : "Watch every flip — even on other turns!")
        Text(text)
            .font(.subheadline.weight(.semibold))
            .fontDesign(.rounded)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .contentTransition(.opacity)
            .animation(.snappy, value: text)
    }

    /// My colour for the banner, unless it is too light for the banner's white text.
    private var myTint: Color {
        guard let me = context.player(context.me) else { return AppTheme.accent }
        return PlayerTint(player: me).prefersDarkText ? AppTheme.accent : Color(player: me)
    }

    // MARK: - Actions

    private func flip(_ index: Int) {
        guard MemoryMatchPresentation.canFlip(context.publicView, index: index, me: context.me, inFlight: inFlight) else {
            return
        }
        inFlight.append(index)
        tapCount += 1
        context.send(.flip(index))
    }

    // MARK: - Solo best (view-only; never part of the game state)

    private var bestKey: String {
        MemoryMatchPresentation.bestMovesKey(cellCount: context.publicView.cells.count)
    }

    private func loadBest() {
        guard context.isSolo else { return }
        let stored = UserDefaults.standard.integer(forKey: bestKey)
        bestMoves = stored > 0 ? stored : nil
    }

    private func recordBest() {
        guard context.isSolo else { return }
        let moves = context.publicView.moves
        guard moves > 0 else { return }
        if let best = bestMoves, best <= moves { return }
        bestMoves = moves
        isNewBest = true
        UserDefaults.standard.set(moves, forKey: bestKey)
    }
}

/// Bottom bar: theme, pairs left and, solo, moves and the best score on this grid size.
struct MemoryStatusBar: View {
    let view: MemoryMatch.PublicView
    let isSolo: Bool
    let best: Int?
    let isNewBest: Bool

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: view.themeSymbol)
                    .font(.title3.weight(.semibold))
                    .accessibilityHidden(true)
                Text(view.themeName)
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 6)
            // Moves only mean something solo (fewest wins); with others, the race is for pairs.
            if isSolo {
                stat(MemoryMatchPresentation.movesLabel(view.moves), value: view.moves)
            }
            stat("Pairs left", value: view.pairsLeft)
            if isSolo, let best {
                stat(isNewBest ? "New best!" : "Best", value: best)
                    .foregroundStyle(isNewBest ? Color(paletteIndex: 2) : Color.primary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .animation(.snappy, value: isNewBest)
    }

    private func stat(_ title: String, value: Int) -> some View {
        VStack(spacing: 0) {
            Text("\(value)")
                .font(.title3.weight(.heavy))
                .fontDesign(.rounded)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(value)))
                .animation(.snappy, value: value)
            Text(title)
                .font(.caption2.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
/// Sample contexts for Xcode previews: one found pair, everything else face down.
@MainActor
enum MemoryMatchPreview {
    static func context(players count: Int, seed: UInt64 = 5) -> GameViewContext<MemoryMatch> {
        let players = [PlayerInfo].sample(count)
        var state = MemoryMatch.initialState(players: players, seed: seed)
        if let owner = state.seats.first, let first = state.tiles.first?.symbol {
            for i in state.tiles.indices where state.tiles[i].symbol == first { state.tiles[i].matchedBy = owner }
            state.scores[owner] = 1
        }
        return GameViewContext<MemoryMatch>(me: players[0].id, players: players, isHost: true,
                                            publicView: MemoryMatch.publicView(state),
                                            privateView: MemoryMatch.PrivateView())
    }
}

#Preview("Memory Match — 3 players") {
    MemoryMatch.makeView(MemoryMatchPreview.context(players: 3))
}

#Preview("Memory Match — solo") {
    MemoryMatch.makeView(MemoryMatchPreview.context(players: 1))
}
#endif
#endif
