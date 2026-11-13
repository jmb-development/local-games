import Foundation
import GameCore

// MARK: - Table settings
//
// The host picks these before the first hand (the "Table settings" sheet, `Action.configure`); everyone sees them
// on the table while the first hand is coming up and in the menu afterwards (`PublicView.settings`). The defaults
// are exactly the game before settings existed: 1,000 chips, blinds 10/20 rising every 10 hands, no ante, a
// minute to act, no rebuys. Every field decodes with its default when missing, and the public view carries the
// settings as an optional, so phones on an older build still decode the views (and ignore what they don't know).

extension HoldEm {
    /// The table's rules for one tournament.
    public struct TableSettings: Codable, Sendable, Hashable {
        /// Chips every player starts with (and gets back on a rebuy).
        public var startingChips: Int
        /// Small blind at the first level.
        public var smallBlind: Int
        /// Big blind at the first level.
        public var bigBlind: Int
        /// Hands played at each blind level; 0 = the blinds never go up.
        public var handsPerLevel: Int
        /// Ante every player posts at the first level (0 = none). It rises with the blinds.
        public var ante: Int
        /// Seconds the player to act has before they check or fold; 0 = no clock.
        public var turnSeconds: Int
        /// How many times each player may buy back in after losing every chip (0 = off).
        public var rebuys: Int

        public init(startingChips: Int = 1000, smallBlind: Int = 10, bigBlind: Int = 20, handsPerLevel: Int = 10,
                    ante: Int = 0, turnSeconds: Int = 60, rebuys: Int = 0) {
            self.startingChips = startingChips
            self.smallBlind = smallBlind
            self.bigBlind = bigBlind
            self.handsPerLevel = handsPerLevel
            self.ante = ante
            self.turnSeconds = turnSeconds
            self.rebuys = rebuys
        }

        private enum CodingKeys: String, CodingKey {
            case startingChips, smallBlind, bigBlind, handsPerLevel, ante, turnSeconds, rebuys
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = TableSettings()
            startingChips = try c.decodeIfPresent(Int.self, forKey: .startingChips) ?? d.startingChips
            smallBlind = try c.decodeIfPresent(Int.self, forKey: .smallBlind) ?? d.smallBlind
            bigBlind = try c.decodeIfPresent(Int.self, forKey: .bigBlind) ?? d.bigBlind
            handsPerLevel = try c.decodeIfPresent(Int.self, forKey: .handsPerLevel) ?? d.handsPerLevel
            ante = try c.decodeIfPresent(Int.self, forKey: .ante) ?? d.ante
            turnSeconds = try c.decodeIfPresent(Int.self, forKey: .turnSeconds) ?? d.turnSeconds
            rebuys = try c.decodeIfPresent(Int.self, forKey: .rebuys) ?? d.rebuys
        }

        // MARK: Presets

        /// Today's game: 1,000 chips, 10/20 rising every 10 hands, no ante, a minute to act, no rebuys.
        public static let standard = TableSettings()
        /// Short stacks, fast blinds and a short clock: done in about 15 minutes.
        public static let quick = TableSettings(startingChips: 500, smallBlind: 10, bigBlind: 20, handsPerLevel: 5,
                                                ante: 0, turnSeconds: 30, rebuys: 0)
        /// Deep stacks, slow blinds, one rebuy each: an evening's game.
        public static let long = TableSettings(startingChips: 2000, smallBlind: 10, bigBlind: 20, handsPerLevel: 15,
                                               ante: 0, turnSeconds: 90, rebuys: 1)

        /// A named preset.
        public struct Preset: Hashable, Sendable, Identifiable {
            public var name: String
            public var detail: String
            public var symbol: String
            public var settings: TableSettings
            public var id: String { name }
        }

        public static let presets: [Preset] = [
            Preset(name: "Quick", detail: "About 15 minutes", symbol: "hare.fill", settings: .quick),
            Preset(name: "Standard", detail: "About 30 minutes", symbol: "suit.diamond.fill", settings: .standard),
            Preset(name: "Long", detail: "An hour or more", symbol: "tortoise.fill", settings: .long),
        ]

        /// The preset these settings match, or nil ("Custom").
        public var preset: Preset? { Self.presets.first { $0.settings == self } }

        // MARK: Choices offered in the sheet

        public static let startingChipChoices = [500, 1000, 1500, 2000, 3000, 5000]
        /// Small / big blind pairs.
        public static let blindChoices: [BlindLevel] = [.init(small: 5, big: 10), .init(small: 10, big: 20),
                                                        .init(small: 25, big: 50), .init(small: 50, big: 100)]
        /// 0 = never.
        public static let handsPerLevelChoices = [0, 5, 10, 15, 20]
        public static let anteChoices = [0, 5, 10, 25]
        /// 0 = no clock.
        public static let turnSecondsChoices = [0, 20, 30, 60, 90]
        public static let rebuyChoices = [0, 1, 2, 3]

        // MARK: Validation

        /// Why the host may not use these settings, or nil when they are fine. Wider than the sheet's choices
        /// (so a later build can offer more), but never anything that breaks the game.
        public var problem: String? {
            guard (100...100_000).contains(startingChips) else { return "Starting chips must be between 100 and 100,000" }
            guard smallBlind >= 1, bigBlind >= smallBlind else { return "The big blind must be at least the small blind" }
            guard bigBlind * 4 <= startingChips else { return "Blinds that big would end the game in a hand or two" }
            guard (0...100).contains(handsPerLevel) else { return "Blinds can go up every 1 to 100 hands, or never" }
            guard ante >= 0, ante <= bigBlind else { return "The ante can't be more than the big blind" }
            guard turnSeconds == 0 || (10...600).contains(turnSeconds) else {
                return "The turn timer must be off or 10 seconds to 10 minutes"
            }
            guard (0...10).contains(rebuys) else { return "Rebuys must be off or up to 10" }
            return nil
        }

        // MARK: The blind schedule

        /// Today's schedule, as multiples of the first level: 10/20, 20/40, 30/60, 50/100, 100/200, 200/400, then
        /// doubling.
        static let levelMultipliers = [1, 2, 3, 5, 10, 20]

        /// 0-based blind level of a 1-based hand number.
        public func levelIndex(forHand handNumber: Int) -> Int {
            handsPerLevel > 0 ? max(0, handNumber - 1) / handsPerLevel : 0
        }

        /// How many times the first level the blinds (and ante) are at `level`.
        static func multiplier(level: Int) -> Int {
            if level < levelMultipliers.count { return levelMultipliers[max(0, level)] }
            var m = levelMultipliers[levelMultipliers.count - 1]
            for _ in 0..<min(level - levelMultipliers.count + 1, 40) {
                guard m < Int.max / 4 else { break }
                m *= 2
            }
            return m
        }

        /// Blinds for a 1-based hand number. With the default settings this is exactly `BlindLevel.forHand`.
        public func blinds(forHand handNumber: Int) -> BlindLevel {
            let m = Self.multiplier(level: levelIndex(forHand: handNumber))
            return BlindLevel(small: smallBlind.multipliedReportingOverflow(by: m).overflow ? Int.max / 4 : smallBlind * m,
                              big: bigBlind.multipliedReportingOverflow(by: m).overflow ? Int.max / 2 : bigBlind * m)
        }

        /// Ante for a 1-based hand number (rises with the blinds).
        public func ante(forHand handNumber: Int) -> Int {
            guard ante > 0 else { return 0 }
            let m = Self.multiplier(level: levelIndex(forHand: handNumber))
            return ante.multipliedReportingOverflow(by: m).overflow ? Int.max / 4 : ante * m
        }

        /// Hands left at this level including `handNumber`; 0 when the blinds never go up.
        public func handsLeft(atHand handNumber: Int) -> Int {
            guard handsPerLevel > 0 else { return 0 }
            return handsPerLevel - (max(0, handNumber - 1) % handsPerLevel)
        }

        public var blindsRise: Bool { handsPerLevel > 0 }
        public var hasClock: Bool { turnSeconds > 0 }

        // MARK: Plain words

        /// "Every 10 hands" / "Never".
        public static func riseText(_ hands: Int) -> String { hands > 0 ? "Every \(hands) hands" : "Never" }
        /// "60 seconds" / "Off".
        public static func clockText(_ seconds: Int) -> String {
            guard seconds > 0 else { return "Off" }
            return seconds % 60 == 0 && seconds >= 120 ? "\(seconds / 60) minutes" : "\(seconds) seconds"
        }
        /// "Off" / "1 each" / "2 each".
        public static func rebuyText(_ count: Int) -> String { count > 0 ? "\(count) each" : "Off" }
        /// "Off" / "5".
        public static func anteText(_ ante: Int) -> String { ante > 0 ? "\(ante)" : "Off" }

        /// The settings as label / value rows, for the table card and the sheet.
        public var rows: [(label: String, value: String)] {
            [("Starting chips", Self.formatted(startingChips)),
             ("Blinds", "\(smallBlind)/\(bigBlind)"),
             ("Blinds go up", Self.riseText(handsPerLevel)),
             ("Ante", Self.anteText(ante)),
             ("Turn timer", Self.clockText(turnSeconds)),
             ("Rebuys", Self.rebuyText(rebuys))]
        }

        /// One short line: "1,000 chips · Blinds 10/20, up every 10 hands".
        public var headline: String {
            let rise = blindsRise ? "up every \(handsPerLevel) hands" : "never rising"
            return "\(Self.formatted(startingChips)) chips · Blinds \(smallBlind)/\(bigBlind), \(rise)"
        }

        /// The second line: "No ante · 60 seconds to act · No rebuys".
        public var detailLine: String {
            [ante > 0 ? "Ante \(ante)" : "No ante",
             turnSeconds > 0 ? "\(Self.clockText(turnSeconds)) to act" : "No turn timer",
             rebuys > 0 ? (rebuys == 1 ? "1 rebuy each" : "\(rebuys) rebuys each") : "No rebuys"]
                .joined(separator: " · ")
        }

        /// "1,000".
        static func formatted(_ n: Int) -> String {
            let digits = String(n.magnitude)
            var out = ""
            for (i, ch) in digits.enumerated() {
                if i > 0 && (digits.count - i) % 3 == 0 { out.append(",") }
                out.append(ch)
            }
            return (n < 0 ? "-" : "") + out
        }
    }

    // MARK: Applying settings (host)

    /// The host changes the table settings: only before the first hand. Starting stacks are reset to the new
    /// amount, and the first-hand countdown stops so the host deals when ready (nobody is dealt in mid-choice).
    static func configure(_ state: inout State, _ settings: TableSettings, from: PlayerID) throws -> [GameEffect] {
        guard from == state.hostID else { throw GameError("Only the host can change the table settings") }
        guard state.phase == .waiting, state.handNumber == 0 else {
            throw GameError("The table settings are fixed once the first hand is dealt")
        }
        if let problem = settings.problem { throw GameError(problem) }
        state.settings = settings
        for i in state.table.seats.indices { state.table.seats[i].chips = settings.startingChips }
        state.table.blinds = settings.blinds(forHand: 1)
        state.timer = nil
        state.headline = "\(name(state, state.hostID)) is setting up the table"
        return []
    }
}
