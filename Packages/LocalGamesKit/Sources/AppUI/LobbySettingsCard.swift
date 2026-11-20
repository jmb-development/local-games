#if os(iOS)
import SwiftUI
import GameCore

/// The selected game's lobby settings (`GameSetting`, such as Spoon Ball's Easy / Pro): for the host, a segmented
/// picker per setting (a menu at accessibility text sizes, where segments would truncate); for everyone else the
/// pick as text. Under it, one plain line on what the pick changes. A lobby row tile, like the player rows.
struct LobbySettingsCard: View {
    let settings: [GameSetting]
    /// The picks, resolved (every setting present).
    let values: GameSettingValues
    /// Called with the setting and the choice picked; nil shows the picks read-only (not the host, or a match is
    /// being played).
    let onPick: ((String, String) -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            ForEach(settings) { setting in
                row(setting)
            }
        }
        .padding(AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: nil)
    }

    private func row(_ setting: GameSetting) -> some View {
        let value = setting.value(in: values)
        let choice = setting.choice(value)
        return VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            if let onPick {
                Text(setting.title)
                    .textRole(.eyebrow)
                    .accessibilityHidden(true)
                picker(setting, value: value, onPick: onPick)
            } else {
                HStack(spacing: AppTheme.Spacing.xs) {
                    Text(setting.title)
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                    Spacer(minLength: 0)
                    Text(choice?.title ?? value)
                        .textRole(.chip)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .padding(.horizontal, AppTheme.Spacing.xs)
                        .padding(.vertical, 3)
                        .background(AppTheme.Surface.oat, in: .capsule)
                }
                .accessibilityElement(children: .combine)
            }
            if let detail = choice?.detail {
                Text(detail)
                    .textRole(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func picker(_ setting: GameSetting, value: String, onPick: @escaping (String, String) -> Void) -> some View {
        let selection = Binding(get: { value }, set: { onPick(setting.id, $0) })
        if dynamicTypeSize.isAccessibilitySize {
            Picker(setting.title, selection: selection) {
                ForEach(setting.choices) { Text($0.title).tag($0.id) }
            }
            .pickerStyle(.menu)
        } else {
            Picker(setting.title, selection: selection) {
                ForEach(setting.choices) { Text($0.title).tag($0.id) }
            }
            .pickerStyle(.segmented)
        }
    }
}
#endif
