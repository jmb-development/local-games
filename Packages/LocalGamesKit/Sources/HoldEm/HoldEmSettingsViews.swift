#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The table settings on the cloth while the first hand is coming up, so everyone sees what they are playing:
/// a crockery card with every rule, or (on a short table) the same in two lines.
struct TableSettingsCard: View {
    let settings: HoldEm.TableSettings
    let isHost: Bool

    var body: some View {
        ViewThatFits(in: .vertical) {
            full
            compact
            Text(settings.headline)
                .font(.caption.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, AppTheme.Spacing.xs)
                .cardSurface(radius: AppTheme.Radius.small, elevation: .contact)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Table settings, \(name). \(settings.headline). \(settings.detailLine)"))
    }

    private var name: String { settings.preset.map { "\($0.name) game" } ?? "Custom game" }

    private var title: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Table settings").textRole(.eyebrow)
            Spacer(minLength: AppTheme.Spacing.xs)
            Text(name)
                .textRole(.badge)
                .foregroundStyle(AppTheme.Ink.primary)
        }
    }

    private var full: some View {
        let rows = settings.rows
        return VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            title
            Grid(alignment: .leading, horizontalSpacing: AppTheme.Spacing.s, verticalSpacing: AppTheme.Spacing.xxs) {
                ForEach(0..<3, id: \.self) { r in
                    GridRow {
                        cell(rows[r * 2])
                        cell(rows[r * 2 + 1])
                    }
                }
            }
            if isHost {
                Text("Tap this card or Settings to change them before the first deal.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .lineLimit(2)
            }
        }
        .padding(AppTheme.Spacing.s)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: .resting)
    }

    private func cell(_ row: (label: String, value: String)) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(row.label)
                .font(.caption2)
                .foregroundStyle(AppTheme.Ink.secondary)
            Text(row.value)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(AppTheme.Ink.primary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var compact: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
            title
            Text(settings.headline)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppTheme.Ink.primary)
            Text(settings.detailLine)
                .font(.caption)
                .foregroundStyle(AppTheme.Ink.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(AppTheme.Spacing.s)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: .resting)
    }
}

/// The host's table settings before the first hand (presets, then every rule as a row of chips), or everyone's
/// read-only view of them during the game. Each change is sent at once, so the card on everyone's table follows.
struct TableSettingsSheet: View {
    /// The settings in force (what a read-only sheet shows, kept current as the host changes them).
    let current: HoldEm.TableSettings
    let editable: Bool
    let onChange: (HoldEm.TableSettings) -> Void
    @State private var draft: HoldEm.TableSettings
    @Environment(\.dismiss) private var dismiss

    init(settings: HoldEm.TableSettings, editable: Bool, onChange: @escaping (HoldEm.TableSettings) -> Void) {
        current = settings
        self.editable = editable
        self.onChange = onChange
        _draft = State(initialValue: settings)
    }

    private typealias S = HoldEm.TableSettings

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.l) {
                    if editable {
                        presets
                        choices
                        Text("Everyone at the table sees these. They are fixed once the first hand is dealt.")
                            .textRole(.secondary)
                    } else {
                        summary
                    }
                }
                .padding(AppTheme.Spacing.gutter)
            }
            .background(AppTheme.Surface.base)
            .navigationTitle("Table settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents(editable ? [.large] : [.medium, .large])
        .onChange(of: draft) { _, new in
            guard editable, new.problem == nil else { return }
            onChange(new)
        }
    }

    // MARK: Presets

    private var presets: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text("Game length").textRole(.eyebrow)
            HStack(spacing: AppTheme.Spacing.xs) {
                ForEach(S.presets) { preset in
                    let isOn = draft == preset.settings
                    Button { draft = preset.settings } label: {
                        VStack(spacing: AppTheme.Spacing.xxs) {
                            Image(systemName: preset.symbol)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(isOn ? AppTheme.Accent.terracotta : AppTheme.Ink.secondary)
                                .symbolEffect(.bounce, value: isOn)
                            Text(preset.name)
                                .textRole(.cardTitle)
                                .foregroundStyle(AppTheme.Ink.primary)
                            Text(preset.detail)
                                .font(.caption)
                                .foregroundStyle(AppTheme.Ink.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, AppTheme.Spacing.s)
                        .padding(.horizontal, AppTheme.Spacing.xxs)
                        .cardSurface(radius: AppTheme.Radius.tile, raised: isOn)
                        .selectionOutline(isOn ? AppTheme.Accent.terracotta : nil, radius: AppTheme.Radius.tile)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            if draft.preset == nil {
                Text("Custom: \(draft.headline)")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
        }
    }

    // MARK: Every rule

    private var choices: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.m) {
            row("Starting chips", values: S.startingChipChoices, selected: draft.startingChips,
                title: { S.formatted($0) }, allowed: { $0 >= draft.bigBlind * 4 },
                pick: { draft.startingChips = $0 })
            row("Blinds", values: Array(S.blindChoices.indices),
                selected: S.blindChoices.firstIndex(of: BlindLevel(small: draft.smallBlind, big: draft.bigBlind)) ?? -1,
                title: { "\(S.blindChoices[$0].small)/\(S.blindChoices[$0].big)" },
                allowed: { S.blindChoices[$0].big * 4 <= draft.startingChips },
                pick: { (i: Int) -> Void in
                    var next = draft
                    next.smallBlind = S.blindChoices[i].small
                    next.bigBlind = S.blindChoices[i].big
                    if next.ante > next.bigBlind { next.ante = S.anteChoices.last { $0 <= next.bigBlind } ?? 0 }
                    draft = next
                })
            row("Blinds go up", values: S.handsPerLevelChoices, selected: draft.handsPerLevel,
                title: { $0 > 0 ? "Every \($0)" : "Never" }, pick: { draft.handsPerLevel = $0 })
            row("Ante", values: S.anteChoices, selected: draft.ante,
                title: { S.anteText($0) }, allowed: { $0 <= draft.bigBlind },
                note: "A small bet everyone puts in every hand. It rises with the blinds.", pick: { draft.ante = $0 })
            row("Turn timer", values: S.turnSecondsChoices, selected: draft.turnSeconds,
                title: { $0 > 0 ? "\($0) s" : "Off" },
                note: "When time runs out you check, or fold if there is a bet to you.", pick: { draft.turnSeconds = $0 })
            row("Rebuys", values: S.rebuyChoices, selected: draft.rebuys,
                title: { $0 > 0 ? "\($0) each" : "Off" },
                note: "Lose every chip and buy back in for a fresh stack, this many times.", pick: { draft.rebuys = $0 })
        }
    }

    private func row(_ label: String, values: [Int], selected: Int, title: @escaping (Int) -> String,
                     allowed: @escaping (Int) -> Bool = { _ in true }, note: String? = nil,
                     pick: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text(label).textRole(.eyebrow)
            ScrollView(.horizontal) {
                HStack(spacing: AppTheme.Spacing.xs) {
                    ForEach(values, id: \.self) { value in
                        ChipButton(title(value), isSelected: value == selected) { pick(value) }
                            .disabled(!allowed(value))
                            .opacity(allowed(value) ? 1 : 0.4)
                    }
                }
            }
            .scrollIndicators(.hidden)
            if let note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
        }
    }

    // MARK: Read-only

    private var summary: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            Text(current.preset.map { "\($0.name) game" } ?? "Custom game")
                .textRole(.cardTitle)
                .foregroundStyle(AppTheme.Ink.primary)
            VStack(spacing: 0) {
                let rows = current.rows
                ForEach(rows.indices, id: \.self) { i in
                    HStack {
                        Text(rows[i].label).foregroundStyle(AppTheme.Ink.secondary)
                        Spacer(minLength: AppTheme.Spacing.s)
                        Text(rows[i].value)
                            .fontWeight(.semibold)
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.Ink.primary)
                    }
                    .font(.body)
                    .padding(.vertical, AppTheme.Spacing.s)
                    if i < rows.count - 1 {
                        Rectangle().fill(AppTheme.Line.hairline).frame(height: AppTheme.Stroke.hairline)
                    }
                }
            }
            .padding(.horizontal, AppTheme.Spacing.m)
            .cardSurface(radius: AppTheme.Radius.tile)
            Text("The host chose these before the first hand.")
                .textRole(.secondary)
        }
    }
}
#endif
