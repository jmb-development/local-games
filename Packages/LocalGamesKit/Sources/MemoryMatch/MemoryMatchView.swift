import Foundation
import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension MemoryMatch: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<MemoryMatch>) -> some View {
        // Portrait (the default) said out loud so that on an iPad the game gets its column (`gameOrientation`).
        MemoryMatchView(context: context)
            .gameOrientation(.portrait)
    }
    #endif
}

#if os(iOS)
/// The Memory Match table: players and pair counts on top, the turn line and "what just happened", the tiles on a
/// linen tea towel on a wooden table (`MemoryMatchLook.swift`), and a cream status card (theme, moves, pairs
/// left, solo best) at the bottom.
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
    /// Holds a second card's outcome back until the card has turned over. Everything drawn comes from `hold.shown`;
    /// what may be tapped comes from the live view.
    @State private var hold: MemoryOutcomeHold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// First-time hints (flip two cards), on this phone's first match only.
    @Environment(\.gameHints) private var hints

    init(context: GameViewContext<MemoryMatch>) {
        _context = Bindable(wrappedValue: context)
        _hold = State(initialValue: MemoryOutcomeHold(context.publicView))
    }

    var body: some View {
        let view = hold.shown
        GameScaffold {
            PlayerStrip(players: context.players, current: view.currentPlayer,
                        badges: MemoryMatchPresentation.badges(view), me: context.me)
        } table: {
            table(view)
        } hand: {
            MemoryStatusBar(view: view, isSolo: context.isSolo, best: bestMoves, isNewBest: isNewBest)
        }
        .background { AppBackground() }
        .overlay { celebration(view) }
        .sensoryFeedback(.selection, trigger: tapCount)
        .onChange(of: context.publicView) { _, new in hold.receive(new) }
        // The second card lands: its outcome shows.
        .task(id: hold.flips) {
            guard hold.isHolding else { return }
            try? await Task.sleep(for: .seconds(reduceMotion ? AppTheme.Motion.reducedDuration
                                                             : MemoryMatchPresentation.cardFlipDuration))
            guard !Task.isCancelled else { return }
            hold.land()
        }
        .sensoryFeedback(trigger: hold.landed) { _, landed in
            switch landed.flatMap({ MemoryMatchPresentation.outcomeHaptic($0, me: context.me) }) {
            case .success: return SensoryFeedback.success
            case .light: return SensoryFeedback.impact(weight: .light)
            default: return nil
            }
        }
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
        .onChange(of: MemoryMatchPresentation.banner(view, me: context.me, isSolo: context.isSolo).isMyTurn,
                  initial: true) { _, mine in
            hints?.cue(GameHintCatalog.ID.flip, mine)
        }
        // Learn: a pair of my own (each new one; the step only counts one found after it shows).
        .onChange(of: view.lastEvent) { _, event in
            if MemoryMatchPresentation.isPair(event, by: context.me) {
                hints?.complete(LessonCatalog.MemoryMatchStep.pair)
            }
        }
    }

    // MARK: - Pieces

    /// Turn line, "what just happened", and the tiles on the table.
    private func table(_ view: MemoryMatch.PublicView) -> some View {
        let banner = MemoryMatchPresentation.banner(view, me: context.me, isSolo: context.isSolo)
        return VStack(spacing: AppTheme.Spacing.xs) {
            MemoryTurnLine(text: banner.text(name: { context.name($0) }), isMyTurn: banner.isMyTurn,
                           tint: myTint, systemImage: banner.systemImage, tapsWhenMine: !context.isSolo)
            eventLine(view)
                .frame(maxWidth: ScreenLayout.readableWidth) // iPad: not one line across 1000 pt
                // Not over the turn line above it, or the cards.
                .firstHintRow(GameHintCatalog.ID.flip)
            if DeviceKind.current == .pad {
                // iPad: the cards stop at `maxCardSide`, so the towel hugs the grid (plus its usual margin) in the
                // middle of the space instead of stretching across it (`towelSize`).
                GeometryReader { geo in
                    let towel = MemoryMatchPresentation.towelSize(
                        width: Double(geo.size.width), height: Double(geo.size.height),
                        columns: max(1, view.columns), rows: max(1, view.rows),
                        spacing: Double(AppTheme.Spacing.xs),
                        marginX: Double(2 * AppTheme.Spacing.s),
                        marginY: Double(AppTheme.Spacing.m + AppTheme.Spacing.s),
                        device: .pad)
                    towelGrid(view, wood: false)
                        .frame(width: CGFloat(towel.width), height: CGFloat(towel.height))
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                // The wooden table still fills the space; only the towel hugs the cards.
                .background { MemoryTableTop(towel: false) }
                // Learn's coach card stands on top of the table, over the players and the turn line.
                .lessonHintSlot(.above)
            } else {
                towelGrid(view)
                    .lessonHintSlot(.above)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.xs)
        .padding(.top, AppTheme.Spacing.xxs)
        .padding(.bottom, AppTheme.Spacing.xs)
    }

    /// The tiles on the tea towel, with the towel's margin round them (the grid fills whatever space it is given).
    private func towelGrid(_ view: MemoryMatch.PublicView, wood: Bool = true) -> some View {
        MemoryGridView(view: view, live: context.publicView, players: context.players, me: context.me,
                       inFlight: inFlight) { index in
            flip(index)
        }
        // The cards are disabled then, so without this a tap would do nothing at all.
        .simultaneousGesture(TapGesture().onEnded { nudges += 1 },
                             isEnabled: MemoryMatchPresentation.isWaitingForFlipBack(context.publicView, me: context.me))
        .sensoryFeedback(.impact(weight: .light, intensity: 0.5), trigger: nudges)
        // Room for the towel round the tiles, and for a tile's lift and shadow (`towelSize` uses the same margins).
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.top, AppTheme.Spacing.m)
        .padding(.bottom, AppTheme.Spacing.s)
        .background { MemoryTableTop(wood: wood) }
    }

    /// Paper-cut confetti over the cleared board while the last pair settles, before the results screen: the
    /// winner's colour (mine, solo) with butter and cream; butter and cream alone on a tie.
    @ViewBuilder
    private func celebration(_ view: MemoryMatch.PublicView) -> some View {
        if view.isComplete {
            ConfettiView(count: 24, seed: UInt64(clamping: view.moves), colors: celebrationColors(view))
                .ignoresSafeArea()
        }
    }

    private func celebrationColors(_ view: MemoryMatch.PublicView) -> [Color] {
        let cream = KitchenPalette.chalk.color, butter = AppTheme.Accent.butter
        let winner = context.isSolo ? context.me : MemoryMatchPresentation.leader(view)
        guard let id = winner, let player = context.player(id) else { return [butter, cream] }
        return [Color(paletteIndex: player.colorIndex), butter, cream]
    }

    @ViewBuilder
    private func eventLine(_ view: MemoryMatch.PublicView) -> some View {
        let text = MemoryMatchPresentation.eventText(view, me: context.me, name: { context.name($0) })
            ?? MemoryMatchPresentation.introLine(isSolo: context.isSolo)
        SwapText(text)
            .font(.subheadline.weight(.semibold))
            .fontDesign(.rounded)
            .foregroundStyle(AppTheme.Ink.secondary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .accessibilityAddTraits(.updatesFrequently)
    }

    /// My deep colour for the turn line (its label is picked to read on it).
    private var myTint: Color {
        guard let me = context.player(context.me) else { return AppTheme.accent }
        return Color(buttonPaletteIndex: me.colorIndex)
    }

    // MARK: - Actions

    private func flip(_ index: Int) {
        guard MemoryMatchPresentation.canFlip(context.publicView, index: index, me: context.me, inFlight: inFlight) else {
            return
        }
        let second = MemoryMatchPresentation.isSecondFlip(context.publicView, inFlight: inFlight)
        inFlight.append(index)
        tapCount += 1
        hints?.complete(GameHintCatalog.ID.flip)
        if second { hints?.complete(LessonCatalog.MemoryMatchStep.flipTwo) }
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

/// Bottom card: theme, pairs left and, solo, moves and the best score on this grid size. Opaque crockery (it is
/// content docked under the table, not chrome floating over it).
struct MemoryStatusBar: View {
    let view: MemoryMatch.PublicView
    let isSolo: Bool
    let best: Int?
    let isNewBest: Bool

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            HStack(spacing: AppTheme.Spacing.xs) {
                SaucerTile(systemImage: view.themeSymbol, tint: AppTheme.color(for: MemoryMatch.info), size: 36)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Pictures").textRole(.eyebrow)
                    Text(view.themeName)
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: AppTheme.Spacing.xxs)
            // Moves only mean something solo (fewest wins); with others, the race is for pairs.
            if isSolo {
                stat(MemoryMatchPresentation.movesLabel(view.moves), value: view.moves)
            }
            stat("Pairs left", value: view.pairsLeft)
            if isSolo, let best {
                stat(isNewBest ? "New best" : "Best", value: best,
                     color: isNewBest ? AppTheme.Accent.sage : AppTheme.Ink.primary)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 56)
        .cardSurface(radius: AppTheme.Radius.card)
        // iPad: a centred card no wider than the readable column, not a bar across the whole screen.
        .readableColumn()
        .padding(.horizontal, AppTheme.Spacing.xs)
        .padding(.bottom, AppTheme.Spacing.xxs)
        .animation(AppTheme.Motion.state, value: isNewBest)
    }

    private func stat(_ title: String, value: Int, color: Color = AppTheme.Ink.primary) -> some View {
        VStack(spacing: 0) {
            Text("\(value)")
                .font(.title3.weight(.heavy))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(color)
                .contentTransition(.numericText(value: Double(value)))
                .animation(AppTheme.Motion.state, value: value)
            Text(title)
                .textRole(.eyebrow)
                .lineLimit(1)
        }
        .frame(minWidth: 44)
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
