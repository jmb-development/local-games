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
    private var tint: Color { AppTheme.color(for: game.info) }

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
                                    .foregroundStyle(tint)
                            }
                        }
                    } header: {
                        Text("Opponents")
                    }
                }
                Section {
                    ForEach(BotDifficulty.choices(for: game.info)) { option in
                        DifficultyRow(option: option, record: record, isSelected: option == difficulty, tint: tint) {
                            difficulty = option
                        }
                    }
                } header: {
                    Text("Difficulty")
                } footer: {
                    if support?.adaptsLevel == false {
                        Text("Computer players can be on your team here, so the difficulty stays where you set it.")
                    } else {
                        Text("Adaptive starts gentle and makes the computer tougher or easier after every game, so matches stay close.")
                    }
                }
                Section {
                    LabeledContent("Record", value: record.summary)
                    if support?.adaptsLevel != false {
                        LabeledContent("Adaptive computer level", value: "Level \(record.displayLevel) of 20")
                    }
                } header: {
                    Text("You vs the computer")
                }
                if game.habitLearner != nil {
                    learningSection
                }
            }
            .scrollContentBackground(.hidden)
            .background { AppBackground() }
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
                .buttonStyle(.bigPrimary(tint: tint))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .sensoryFeedback(.selection, trigger: difficulty)
            .sensoryFeedback(.selection, trigger: opponents)
            .animation(.snappy, value: opponents)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    /// How many games the computer has learned the player's style from, and the reset.
    private var learningSection: some View {
        let matches = model.learnedMatches(gameID: game.id)
        return Section {
            LabeledContent("Learned from", value: matches == 0 ? "No games yet" : "\(matches) game\(matches == 1 ? "" : "s")")
            Button("Reset what the computer has learned about you", systemImage: "arrow.counterclockwise", role: .destructive) {
                confirmingReset = true
            }
            .disabled(matches == 0)
            .confirmationDialog("Forget your playing style?", isPresented: $confirmingReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { model.resetLearnedHabits(gameID: game.id) }
            } message: {
                Text("The computer starts over learning how you play \(game.info.title).")
            }
        } header: {
            Text("Your style")
        } footer: {
            Text("The computer picks up on how you play from what anyone at the table could see, and stronger computer players use it against you. It stays on this phone.")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: game.info.symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(tint.gradient)
                .frame(width: 60, height: 60)
                .background(tint.gradient.opacity(0.25), in: .rect(cornerRadius: 16))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(game.info.title)
                    .font(.title2.weight(.bold))
                    .fontDesign(.rounded)
                Label("Plays offline, no other phones needed", systemImage: "airplane")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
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
                    .foregroundStyle(isSelected ? tint : Color.secondary)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.headline)
                        .fontDesign(.rounded)
                        .foregroundStyle(Color.primary)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(tint)
                }
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var subtitle: String {
        switch option {
        case .adaptive:
            return "Computer level \(record.displayLevel) (\(BotDifficulty.relativeName(of: record.level))), adapts as you play"
        case .easy: return "Level \(level), relaxed, makes plenty of mistakes"
        case .medium: return "Level \(level), a fair game"
        case .hard: return "Level \(level), rarely slips up"
        case .expert: return "Level \(level), its very best play"
        }
    }

    private var level: Int { option.displayLevel ?? record.displayLevel }
}

/// Results-screen card for a vs-computer match: the level change (Adaptive) and the record.
struct ComputerOutcomeCard: View {
    let outcome: ComputerMatchOutcome

    var body: some View {
        VStack(spacing: 10) {
            if outcome.difficulty == .adaptive {
                Text("Computer level")
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                HStack(spacing: 10) {
                    levelPill(outcome.before.displayLevel, current: false)
                    Image(systemName: arrowSymbol)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.secondary)
                    levelPill(outcome.after.displayLevel, current: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Computer level: \(outcome.levelText ?? "")"))
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Label("\(outcome.difficulty.title) computer", systemImage: outcome.difficulty.symbol)
                    .font(.headline)
                    .fontDesign(.rounded)
            }
            Label(outcome.after.summary, systemImage: "chart.bar.fill")
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
            if let insight = outcome.learningInsight {
                Label(insight, systemImage: "brain")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private var arrowSymbol: String {
        let a = outcome.before.displayLevel, b = outcome.after.displayLevel
        return b > a ? "arrow.up.right" : b < a ? "arrow.down.right" : "arrow.right"
    }

    private var caption: String {
        let a = outcome.before.displayLevel, b = outcome.after.displayLevel
        if b > a + 1 { return "Nice! The computer will play tougher." }
        if b > a { return "The computer will play a touch tougher." }
        if b < a - 1 { return "The computer will go easier next time." }
        if b < a { return "The computer will go a touch easier next time." }
        return "Evenly matched. The computer level stays the same."
    }

    private func levelPill(_ level: Int, current: Bool) -> some View {
        Text("Level \(level)")
            .font(.headline.weight(.heavy))
            .fontDesign(.rounded)
            .monospacedDigit()
            .foregroundStyle(current ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(current ? AnyShapeStyle(AppTheme.accent.gradient) : AnyShapeStyle(Color.secondary.opacity(0.15)),
                        in: .capsule)
    }
}
#endif
