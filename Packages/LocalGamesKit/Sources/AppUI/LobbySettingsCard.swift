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
                        .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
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

/// The selected game's choices for this phone (`PhoneSetting`, such as how I pitch in Spoon Ball): every player
/// picks their own here, host or not, at any time, and the pick stays on this phone (`UserDefaults`). The same
/// lobby row tile as the host's settings, marked "On this phone" so nobody thinks they changed it for everyone.
struct PhoneSettingsCard: View {
    let settings: [PhoneSetting]

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            ForEach(settings) { setting in
                PhoneSettingRow(setting: setting)
            }
        }
        .padding(AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: nil)
    }
}

/// One phone setting: its title, a segmented picker (a menu at accessibility text sizes) bound to this phone's
/// `UserDefaults` under the setting's key, and the line on what the pick does. With no pick stored it shows the
/// setting's default, and stores nothing until the player picks.
private struct PhoneSettingRow: View {
    let setting: PhoneSetting
    @AppStorage private var stored: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(setting: PhoneSetting) {
        self.setting = setting
        _stored = AppStorage(wrappedValue: setting.setting.defaultChoice, setting.storageKey)
    }

    var body: some View {
        let value = setting.value(stored: stored)
        let selection = Binding(get: { value }, set: { stored = $0 })
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text("\(setting.setting.title) · on this phone")
                .textRole(.eyebrow)
                .accessibilityHidden(true)
            if dynamicTypeSize.isAccessibilitySize {
                Picker(setting.setting.title, selection: selection) {
                    ForEach(setting.setting.choices) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.menu)
                .accessibilityHint(Text("Only changes this phone"))
            } else {
                Picker(setting.setting.title, selection: selection) {
                    ForEach(setting.setting.choices) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.segmented)
                .accessibilityHint(Text("Only changes this phone"))
            }
            if let detail = setting.setting.choice(value)?.detail {
                Text(detail)
                    .textRole(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sensoryFeedback(.selection, trigger: stored)
    }
}

/// One phone setting as a submenu in the in-match options menu (`LandscapeControls`): its title with the pick
/// beside it, opening onto the choices with a check by the current one. The same `UserDefaults` key as the
/// lobby's row, so a change there or here is the same change, and a game reading it switches at once.
struct PhoneSettingMenuPicker: View {
    let setting: PhoneSetting
    @AppStorage private var stored: String

    init(setting: PhoneSetting) {
        self.setting = setting
        _stored = AppStorage(wrappedValue: setting.setting.defaultChoice, setting.storageKey)
    }

    var body: some View {
        let value = setting.value(stored: stored)
        Picker(setting.setting.title, selection: Binding(get: { value }, set: { stored = $0 })) {
            ForEach(setting.setting.choices) { Text($0.title).tag($0.id) }
        }
        .pickerStyle(.menu)
        .accessibilityHint(Text("Only changes this phone"))
    }
}
#endif
