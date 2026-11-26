#if os(iOS)
import SwiftUI
import GameCore

/// "vs Computer" setup: how many opponents, which difficulty (Adaptive shows the player's level), the record so
/// far, and Start. Starting creates an offline session (no radio) via `AppModel.playVsComputer`.
struct ComputerSetupSheet: View {
    let model: AppModel
    let game: AnyGame
    /// Called with the chosen opponents and difficulty; the caller dismisses and starts.
    let onStart: (_ opponents: Int, _ difficulty: BotDifficulty) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var opponents: Int
    @State private var difficulty: BotDifficulty
    @State private var confirmingReset = false

    init(model: AppModel, game: AnyGame, onStart: @escaping (_ opponents: Int, _ difficulty: BotDifficulty) -> Void) {
        self.model = model
        self.game = game
        self.onStart = onStart
        _opponents = State(initialValue: model.suggestedOpponents(for: game))
        _difficulty = State(initialValue: model.suggestedDifficulty(for: game))
    }

    private var support: BotSupport? { game.info.botSupport }
    private var record: ComputerRecord { model.computerRecord(gameID: game.id) }
    private var tint: Color { AppTheme.Accent.terracotta }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    header
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                if let support, support.opponents.count > 1 {
                    Section {
                        Stepper(value: $opponents, in: support.opponents) {
                            Label {
                                Text("\(opponents) opponent\(opponents == 1 ? "" : "s")")
                                    .font(.headline)
                                    .fontDesign(.rounded)
                                    .contentTransition(.numericText())
                            } icon: {
                                Image(systemName: "cpu")
                                    .foregroundStyle(AppTheme.Ink.secondary)
                            }
                        }
                        .creamListRow()
                    } header: {
                        EyebrowHeader("Opponents")
                    }
                }
                Section {
                    ForEach(BotDifficulty.choices(for: game.info)) { option in
                        DifficultyRow(option: option, record: record, isSelected: option == difficulty, tint: tint) {
                            difficulty = option
                        }
                        .creamListRow()
                    }
                } header: {
                    EyebrowHeader("Difficulty")
                } footer: {
                    if support?.adaptsLevel == false {
                        Text("Computer players can be on your team here, so the difficulty stays where you set it.")
                    }
                }
                Section {
                    LabeledContent("Record", value: record.summary)
                        .creamListRow()
                    if support?.adaptsLevel != false {
                        LabeledContent("Adaptive computer level", value: "Level \(record.displayLevel) of 20")
                            .creamListRow()
                    }
                } header: {
                    EyebrowHeader("You vs the computer")
                }
                if game.habitLearner != nil {
                    learningSection
                }
            }
            .scrollContentBackground(.hidden)
            // A readable column when the sheet is wide (an iPad); no change on a phone.
            .readableColumn(maxWidth: ScreenLayout.sheetWidth)
            .background { AppBackground() }
            .tint(AppTheme.accent)
            .navigationTitle("vs Computer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .safeAreaBar(edge: .bottom) {
                Button {
                    onStart(opponents, difficulty)
                } label: {
                    Label("Start", systemImage: "play.fill")
                }
                .buttonStyle(.bigPrimary)
                .padding(.horizontal, AppTheme.Spacing.gutter)
                .padding(.vertical, AppTheme.Spacing.xs)
                // In the list's column on a wide sheet, not stretched edge to edge.
                .readableColumn(maxWidth: ScreenLayout.sheetWidth)
            }
            .sensoryFeedback(.selection, trigger: difficulty)
            .sensoryFeedback(.selection, trigger: opponents)
            .animation(AppTheme.Motion.state, value: opponents)
            .animation(AppTheme.Motion.state, value: difficulty)
        }
        .shellSheetSizing()
        .presentationDragIndicator(.visible)
    }

    /// How many games the computer has learned the player's style from, and the reset.
    private var learningSection: some View {
        let matches = model.learnedMatches(gameID: game.id)
        return Section {
            LabeledContent("Learned from", value: matches == 0 ? "No games yet" : "\(matches) game\(matches == 1 ? "" : "s")")
                .creamListRow()
            Button("Reset what the computer has learned about you", systemImage: "arrow.counterclockwise", role: .destructive) {
                confirmingReset = true
            }
            .disabled(matches == 0)
            .creamListRow()
            .confirmationDialog("Forget your playing style?", isPresented: $confirmingReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { model.resetLearnedHabits(gameID: game.id) }
            } message: {
                Text("The computer starts over learning how you play \(game.info.title).")
            }
        } header: {
            EyebrowHeader("Your style")
        } footer: {
            Text("The computer picks up on how you play from what anyone at the table could see, and stronger computer players use it against you. It stays on this device.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            HStack(spacing: AppTheme.Spacing.s) {
                SaucerTile(systemImage: game.info.symbol, tint: AppTheme.color(for: game.info), size: 64)
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                    Text(game.info.title)
                        .textRole(.displaySmall)
                        .foregroundStyle(AppTheme.Ink.primary)
                    Label("Just you and the computer. Works offline.", systemImage: "iphone")
                        .textRole(.secondary)
                }
                Spacer(minLength: 0)
            }
            // Tapping a game card with "Just me" chosen comes straight here, so say what the game is (issue 76).
            Text(game.info.tagline)
                .font(.subheadline)
                .foregroundStyle(AppTheme.Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !game.info.quickStart.isEmpty {
                QuickStartList(steps: game.info.quickStart, tint: AppTheme.color(for: game.info), compact: true)
            }
        }
        .padding(.vertical, AppTheme.Spacing.xxs)
        .padding(.horizontal, AppTheme.Spacing.xxs)
    }
}

/// One selectable difficulty with its symbol and a short description.
private struct DifficultyRow: View {
    let option: BotDifficulty
    let record: ComputerRecord
    let isSelected: Bool
    let tint: Color
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 14) {
                Image(systemName: option.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isSelected ? tint : AppTheme.Ink.secondary)
                    .symbolEffect(.bounce, value: isSelected)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? tint : AppTheme.Ink.tertiary)
                    .contentTransition(.symbolEffect(.replace.downUp))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var subtitle: String {
        switch option {
        case .adaptive: return "Gets tougher or easier as you play (now level \(record.displayLevel))"
        case .easy: return "Relaxed, makes plenty of mistakes"
        case .medium: return "A fair game"
        case .hard: return "Rarely slips up"
        case .expert: return "Its very best play"
        }
    }
}

/// Results-screen card for a vs-computer match: the level change (Adaptive) and the record.
struct ComputerOutcomeCard: View {
    let outcome: ComputerMatchOutcome

    var body: some View {
        VStack(spacing: 10) {
            if outcome.difficulty == .adaptive {
                Text("Computer level")
                    .textRole(.eyebrow)
                    .accessibilityHidden(true)
                HStack(spacing: 10) {
                    levelPill(outcome.before.displayLevel, current: false)
                    Image(systemName: arrowSymbol)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                    levelPill(outcome.after.displayLevel, current: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Computer level: \(outcome.levelText ?? "")"))
                Text(caption)
                    .textRole(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Label("\(outcome.difficulty.title) computer", systemImage: outcome.difficulty.symbol)
                    .font(.headline)
                    .fontDesign(.rounded)
            }
            Label(outcome.after.summary, systemImage: "chart.bar.fill")
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
            if let insight = outcome.learningInsight {
                Label(insight, systemImage: "brain")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity)
        .cardSurface()
    }

    private var arrowSymbol: String {
        let a = outcome.before.displayLevel, b = outcome.after.displayLevel
        return b > a ? "arrow.up.right" : b < a ? "arrow.down.right" : "arrow.right"
    }

    private var caption: String {
        let a = outcome.before.displayLevel, b = outcome.after.displayLevel
        if b > a + 1 { return "The computer will play tougher next time." }
        if b > a { return "The computer will play a touch tougher." }
        if b < a - 1 { return "The computer will go easier next time." }
        if b < a { return "The computer will go a touch easier next time." }
        return "Evenly matched. The computer level stays the same."
    }

    private func levelPill(_ level: Int, current: Bool) -> some View {
        Text("Level \(level)")
            .font(.headline.weight(.bold))
            .fontDesign(.rounded)
            .monospacedDigit()
            .foregroundStyle(current ? AppTheme.Label.onTerracotta : AppTheme.Ink.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(current ? AppTheme.Accent.terracotta : AppTheme.Surface.oat, in: .capsule)
    }
}
#endif
