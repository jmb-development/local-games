import Foundation
import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension Minefield: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Minefield>) -> some View {
        MinefieldView(context: context)
    }
    #endif
}

#if os(iOS)
/// The Minefield table: scores on top, the turn line with the phase clock and the round's numbers, the field (a
/// wooden tray of glazed tiles, `MinefieldLook.swift`), a line about the last dig, and role-specific controls on a
/// cream card at the bottom (planting tools for the Planter; pencil and Dig for sweepers; a "keep a straight
/// face" panel for the Planter while others dig). A mine dug up gives the tray a short squash.
/// Rejected actions are toasted by the session container; this view only uses `lastError` to release a dig.
struct MinefieldView: View {
    @Bindable var context: GameViewContext<Minefield>

    enum PlantTool: String, CaseIterable, Identifiable {
        case mine, treasure
        var id: String { rawValue }
    }

    @State private var tool: PlantTool = .mine
    @State private var pencil = false
    /// A dig sent but not answered yet, keyed by the move token it was sent at.
    @State private var pending = PendingAction<Int>()
    @State private var clockStart = Date()
    @State private var taps = 0
    /// The tray's squash when a mine is dug up.
    @State private var jolt = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var view: Minefield.PublicView { context.publicView }
    private var role: Minefield.Role { context.privateView.role }
    private var tint: Color { AppTheme.color(for: Minefield.info) }
    /// The game's deep colour, for its main buttons.
    private var actionTint: Color { AppTheme.buttonColor(for: Minefield.info) }
    /// My deep colour, for the turn line when the move is mine.
    private var myTint: Color {
        context.player(context.me).map { Color(buttonPaletteIndex: $0.colorIndex) } ?? actionTint
    }
    private var myTurn: Bool { view.phase == .sweeping && view.currentSweeper == context.me }
    /// Any sweeper this round may point and flag, even one who is out of lives.
    private var amSweeper: Bool { view.phase == .sweeping && role == .sweeper }
    private var amOut: Bool { amSweeper && (view.livesLeft(context.me) ?? 0) == 0 }

    var body: some View {
        GameScaffold {
            PlayerStrip(players: context.players,
                        current: view.phase == .planting ? view.planter : view.currentSweeper,
                        badges: MinefieldPresentation.badges(view), me: context.me)
        } table: {
            VStack(spacing: 8) {
                header
                    // The field is the game: keep the header from squeezing it to nothing at the largest sizes.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                MinefieldGridView(view: view, players: context.players, me: context.me,
                                  plannedMines: Set(context.privateView.plannedMines),
                                  plannedTreasure: context.privateView.plannedTreasure,
                                  isEnabled: canTap, onTap: tap,
                                  onMark: amSweeper ? { context.send(.mark($0)) } : nil)
                    // The tray's rim (8) plus a little grout round the outer tiles.
                    .padding(AppTheme.Spacing.s)
                    .background { MinefieldTray() }
                    .scaleEffect(x: jolt ? 1.012 : 1, y: jolt ? 0.975 : 1, anchor: .bottom)
                    .layoutPriority(1)
                // At the round's end the banner and the panel already say what happened.
                if view.phase != .roundOver, let line = MinefieldPresentation.eventLine(view, me: context.me, name: context.name) {
                    SwapText(line)
                        .font(.footnote.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.xs)
            .padding(.vertical, AppTheme.Spacing.xxs)
        } hand: {
            // Docked content under the table, so opaque crockery rather than glass.
            controls
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(AppTheme.Spacing.s)
                .frame(maxWidth: .infinity)
                .cardSurface(radius: AppTheme.Radius.card)
                .padding(.horizontal, AppTheme.Spacing.xs)
                .padding(.bottom, AppTheme.Spacing.xxs)
        }
        .background { AppBackground() }
        .overlay {
            if view.phase == .roundOver, let finder = view.history.last?.finder, finder == context.me {
                // Paper-cut confetti in my colour with butter and cream (the art direction's 18-24 pieces).
                ConfettiView(count: 24, seed: UInt64(view.round + 1),
                             colors: [myBright, AppTheme.Accent.butter, KitchenPalette.chalk.color])
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .animation(AppTheme.Motion.state, value: view.phase)
        .onChange(of: view.lastEvent?.seq) { _, _ in
            if view.lastEvent?.kind == .mine { joltTray() }
        }
        .onChange(of: view.clock) { _, _ in clockStart = Date() }
        .onChange(of: view.phase) { _, _ in pencil = false }
        .sensoryFeedback(.selection, trigger: taps)
        .releasesPending($pending, error: context.lastError)
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: AppTheme.Spacing.xs) {
                MinefieldTurnLine(text: MinefieldPresentation.status(view, me: context.me, role: role, name: context.name),
                                  isMine: myTurn || (view.phase == .planting && role == .planter), tint: myTint,
                                  systemImage: MinefieldPresentation.statusSymbol(view, me: context.me, role: role))
                    .frame(maxWidth: .infinity)
                if view.phaseDuration > 0 {
                    TimelineView(.periodic(from: clockStart, by: 0.25)) { timeline in
                        CountdownRing(remaining: view.phaseDuration - timeline.date.timeIntervalSince(clockStart),
                                      total: view.phaseDuration, size: 44, tint: actionTint)
                    }
                    .padding(AppTheme.Spacing.xxs / 2)
                    .background(AppTheme.Surface.card, in: .circle)
                }
            }
            HStack(spacing: AppTheme.Spacing.xs) {
                chip(MinefieldPresentation.roundLine(view), symbol: "flag.2.crossed.fill")
                chip("\(view.mineCount)", symbol: "burst.fill", label: "\(view.mineCount) mines")
                if view.phase == .sweeping {
                    chip("\(view.treasureValue)", symbol: "diamond.fill", label: "Treasure worth \(view.treasureValue)")
                        .contentTransition(.numericText(value: Double(view.treasureValue)))
                        .animation(AppTheme.Motion.state, value: view.treasureValue)
                }
            }
        }
    }

    private func chip(_ text: String, symbol: String, label: String? = nil) -> some View {
        InfoPill(text: text, systemImage: symbol, tint: AppTheme.Ink.primary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label ?? text))
    }

    /// My bright colour (confetti).
    private var myBright: Color {
        context.player(context.me).map { Color(paletteIndex: $0.colorIndex) } ?? tint
    }

    /// A mine dug up: the tray squashes for 80 ms and is set back down (impacts squash, never shake).
    private func joltTray() {
        guard !reduceMotion else { return }
        Task { @MainActor in
            withAnimation(AppTheme.Motion.land) { jolt = true }
            try? await Task.sleep(for: .seconds(AppTheme.Motion.landDuration))
            withAnimation(AppTheme.Motion.setDown) { jolt = false }
        }
    }

    // MARK: Controls

    @ViewBuilder
    private var controls: some View {
        switch view.phase {
        case .planting:
            if role == .planter { plantingTools } else { waitingForPlanter }
        case .sweeping:
            if role == .planter {
                planterWatching
            } else if amSweeper {
                sweeperTools
            } else {
                hint("Watching this round", symbol: "eye.fill")
            }
        case .roundOver:
            roundOverPanel
        case .finished:
            hint("Game over", symbol: "flag.checkered")
        }
    }

    private var plantingTools: some View {
        let mines = context.privateView.plannedMines.count
        let hasTreasure = context.privateView.plannedTreasure != nil
        let complete = mines == view.mineCount && hasTreasure
        return VStack(spacing: 10) {
            Picker("Tool", selection: $tool) {
                Label("Mines \(mines) of \(view.mineCount)", systemImage: "burst.fill").tag(PlantTool.mine)
                Label(hasTreasure ? "Treasure hidden" : "Treasure", systemImage: "diamond.fill").tag(PlantTool.treasure)
            }
            .pickerStyle(.segmented)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppTheme.Spacing.xs) {
                    surpriseButton(complete: complete)
                    clearButton(empty: mines == 0 && !hasTreasure)
                }
                VStack(spacing: AppTheme.Spacing.xs) {
                    surpriseButton(complete: complete)
                    clearButton(empty: mines == 0 && !hasTreasure)
                }
            }
            .buttonStyle(CapsuleButtonStyle(fill: nil, fullWidth: true))
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            Button {
                context.send(.lockIn)
            } label: {
                Label(complete ? "Lock in" : MinefieldPresentation.plantingTodo(mines: mines, of: view.mineCount,
                                                                                treasureHidden: hasTreasure),
                      systemImage: complete ? "lock.fill" : "hand.point.down.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.capsulePrimary(tint: actionTint, fullWidth: true))
            .disabled(!complete)
        }
        .onChange(of: hasTreasure) { _, hidden in
            if hidden && tool == .treasure { tool = .mine }
        }
    }

    private func surpriseButton(complete: Bool) -> some View {
        Button("Surprise me", systemImage: "dice.fill") { context.send(.fillRandomly) }
            .disabled(complete)
            .accessibilityHint(Text("Fills in the rest at random"))
    }

    private func clearButton(empty: Bool) -> some View {
        Button("Start over", systemImage: "arrow.counterclockwise") { context.send(.clearPlan) }
            .disabled(empty)
    }

    private var waitingForPlanter: some View {
        VStack(spacing: 4) {
            Label(MinefieldPresentation.plantingProgress(view), systemImage: "eye.slash.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.Ink.primary)
                .contentTransition(.numericText())
            Text("Ask where they're hiding it, and watch their face.")
                .font(.footnote)
                .foregroundStyle(AppTheme.Ink.secondary)
        }
        .fontDesign(.rounded)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    private var sweeperTools: some View {
        let pointed = view.pointer(of: context.me)
        return HStack(spacing: AppTheme.Spacing.xs) {
            Button {
                pencil.toggle()
            } label: {
                Label(pencil ? "Flagging" : "Flag", systemImage: pencil ? "flag.fill" : "flag")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(CapsuleButtonStyle(fill: pencil ? AppTheme.Accent.terracotta : nil,
                                            label: pencil ? AppTheme.Label.onTerracotta : nil))
            .animation(AppTheme.Motion.state, value: pencil)
            .accessibilityAddTraits(pencil ? .isSelected : [])
            .accessibilityHint(Text("When on, tapping a tile toggles a pencil flag"))
            if myTurn {
                Button {
                    if let pointed { dig(pointed) }
                } label: {
                    Label(pointed.map { "Dig \(MinefieldPresentation.coordinate($0, columns: view.columns))" } ?? "Pick a tile",
                          systemImage: "hand.point.down.fill")
                }
                .buttonStyle(.capsulePrimary(tint: actionTint, fullWidth: true))
                .disabled(pointed == nil || pencil || pending.isPending(at: view.moves))
            } else {
                Text(amOut ? "You're out of lives. Point and flag to help the others."
                           : "Point at tiles to talk it over. \(view.currentSweeper.map(context.name) ?? "The next player") digs.")
                    .font(.footnote.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var planterWatching: some View {
        let pointing = view.pointers.map { "\(context.name($0.player)): \(MinefieldPresentation.coordinate($0.tile, columns: view.columns))" }
        return VStack(spacing: 4) {
            Label("Keep a straight face", systemImage: "face.dashed.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(AppTheme.Ink.primary)
            Text(pointing.isEmpty ? "You'll see where they point, live" : "Pointing at " + pointing.joined(separator: ", "))
                .font(.footnote)
                .foregroundStyle(AppTheme.Ink.secondary)
                .lineLimit(2)
        }
        .fontDesign(.rounded)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    private var roundOverPanel: some View {
        let isLast = view.round + 1 >= view.totalRounds
        let waiting = view.ready.contains(context.me)
        return VStack(spacing: 8) {
            if let summary = MinefieldPresentation.roundSummary(view, name: context.name) {
                Text(summary)
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
            }
            Button {
                context.send(.ready)
            } label: {
                SwapText(waiting ? MinefieldPresentation.waitingLine(view, me: context.me, name: context.name)
                                 : isLast ? "See results" : "Next round")
            }
            .buttonStyle(.capsulePrimary(tint: actionTint, fullWidth: true))
            .disabled(waiting)
        }
    }

    private func hint(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .fontDesign(.rounded)
            .foregroundStyle(AppTheme.Ink.primary)
            .multilineTextAlignment(.center)
            .frame(minHeight: 44)
    }

    // MARK: Taps

    private func canTap(_ tile: Int) -> Bool {
        switch view.phase {
        case .planting:
            return role == .planter
        case .sweeping:
            return amSweeper && view.tiles.indices.contains(tile) && view.tiles[tile].isHidden
        default:
            return false
        }
    }

    private func tap(_ tile: Int) {
        guard canTap(tile) else { return }
        taps += 1
        switch view.phase {
        case .planting:
            if tool == .mine { context.send(.toggleMine(tile)) } else { context.send(.hideTreasure(tile)) }
        case .sweeping:
            if pencil {
                context.send(.mark(tile))
            } else if myTurn && view.pointer(of: context.me) == tile {
                dig(tile)
            } else {
                context.send(.point(tile))
            }
        default:
            break
        }
    }

    /// Sends a dig once; further taps wait until the host answers, refuses, or 1.5 s pass.
    private func dig(_ tile: Int) {
        guard myTurn, pending.begin(at: view.moves) else { return }
        context.send(.dig(tile))
    }
}
#endif
