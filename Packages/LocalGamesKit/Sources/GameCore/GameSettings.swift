import Foundation

/// A choice the host makes in the lobby before a match, such as a game's difficulty. A game lists its settings in
/// `GameDefinition.settings`; the lobby shows them for the selected game (the host picks, everyone else sees the
/// pick), and the host hands the picks to `GameDefinition.initialState(players:seed:settings:)` when the match
/// starts. Only the host's state ever reads them, so a game that wants every phone to agree puts the setting in
/// its state and its public view.
public struct GameSetting: Hashable, Sendable, Identifiable {
    /// One of the setting's options.
    public struct Choice: Hashable, Sendable, Identifiable {
        /// Stable value sent in the lobby, e.g. "easy".
        public var id: String
        /// Short label for the picker, e.g. "Easy".
        public var title: String
        /// One plain sentence on what it changes, shown under the picker.
        public var detail: String

        public init(id: String, title: String, detail: String) {
            self.id = id
            self.title = title
            self.detail = detail
        }
    }

    /// Stable key, e.g. "difficulty".
    public var id: String
    /// Label for the picker, e.g. "Difficulty".
    public var title: String
    public var choices: [Choice]
    /// The choice used when the host has not picked one (or picked one this build doesn't know).
    public var defaultChoice: String

    public init(id: String, title: String, choices: [Choice], defaultChoice: String) {
        precondition(choices.contains { $0.id == defaultChoice }, "the default must be one of the choices")
        self.id = id
        self.title = title
        self.choices = choices
        self.defaultChoice = defaultChoice
    }

    /// The choice `values` holds for this setting when it is a valid one, otherwise the default.
    public func value(in values: GameSettingValues) -> String {
        if let v = values[id], choices.contains(where: { $0.id == v }) { return v }
        return defaultChoice
    }

    /// The `Choice` for `value`, if it is one of this setting's.
    public func choice(_ value: String) -> Choice? { choices.first { $0.id == value } }

    /// `values` cut down to `settings`: every setting present with a valid choice (its default where `values` has
    /// none or an unknown one), and nothing else.
    public static func resolve(_ values: GameSettingValues, for settings: [GameSetting]) -> GameSettingValues {
        var out: GameSettingValues = [:]
        for setting in settings { out[setting.id] = setting.value(in: values) }
        if isLesson(values) { out[lessonKey] = lessonOn }
        return out
    }

    /// Set by a Learn session (`HostSession.isLesson`) on the match it starts: a solo match on this phone that walks
    /// the player through the controls step by step. A game may make that match gentler (no hazard until the
    /// computers join in, an item in reach); it is never a lobby pick, never shown, and only the host's state reads
    /// it, like every setting.
    public static let lessonKey = "lesson"
    static let lessonOn = "on"

    /// True when `values` (a game's settings at `initialState`) are a Learn session's.
    public static func isLesson(_ values: GameSettingValues) -> Bool { values[lessonKey] == lessonOn }

    /// `values` with the Learn flag set.
    public static func withLesson(_ values: GameSettingValues) -> GameSettingValues {
        var out = values
        out[lessonKey] = lessonOn
        return out
    }
}

/// A game's lobby settings as picked: the chosen `GameSetting.Choice.id` by `GameSetting.id`.
public typealias GameSettingValues = [String: String]

/// A choice each player makes for their own phone, such as how they like to pitch in Spoon Ball. Unlike a
/// `GameSetting` (the host's pick, the same for everyone and handed to the game's state), it never leaves the
/// phone: it is kept in that phone's `UserDefaults` under `storageKey` and read only by that phone's game view.
/// The lobby shows a game's phone settings to every player, host or not, so each can pick their own.
///
/// `storageKey` may depend on the host's picks (`GameDefinition.phoneSettings(lobby:)`): Spoon Ball keeps one
/// pitching choice per difficulty, so each level keeps its own default until the player changes it.
public struct PhoneSetting: Hashable, Sendable, Identifiable {
    /// The title, the choices and the default (used while this phone has never picked).
    public var setting: GameSetting
    /// This phone's `UserDefaults` key for the pick (a `GameSetting.Choice.id`).
    public var storageKey: String

    public var id: String { storageKey }

    public init(setting: GameSetting, storageKey: String) {
        self.setting = setting
        self.storageKey = storageKey
    }

    /// The pick to use for `stored` (what `UserDefaults` holds under `storageKey`): it when it is one of the
    /// choices, otherwise the default.
    public func value(stored: String?) -> String {
        if let stored, setting.choices.contains(where: { $0.id == stored }) { return stored }
        return setting.defaultChoice
    }
}
