import Foundation
import GameCore

/// How forgiving a Spoon Ball match is, picked by the host in the lobby (`GameSetting`, id "difficulty") and fixed
/// for the match: in `Baseball.State.difficulty` on the host and `Baseball.PublicView.difficulty` on every phone,
/// so the batter's own contact preview, the host's judgment and everyone's readout use the same numbers.
///
/// **Easy** (the default) is the game as it always played: every number in its `Tuning` is today's, and a
/// multiplier of exactly 1 leaves every result bit for bit as before. **Pro** is the same game with smaller help:
/// tighter swing and catch timing, a smaller spoon ring, a wider pitch scatter and less forgiveness.
///
/// **One table for every assist.** All of Pro's numbers live in `Tuning` below. Anything that helps a young
/// player (the swing timing window, the catch windows, the spoon ring's reach, the off-centre Perfect allowance,
/// the ignored nervous tap, the pitch scatter) reads its size from here, and later work should too: the fielders' run-to-ball
/// steering pull, the pitch aim help and base-running help read `Tuning.assist` (1 on Easy, smaller on Pro) or
/// add their own field to `Tuning`, so the two levels stay defined in one place.
public enum SpoonBallDifficulty: String, Codable, Sendable, Hashable, CaseIterable {
    case easy
    case pro

    /// The sizes of every assist at this level.
    public var tuning: Tuning {
        switch self {
        case .easy: return .easy
        case .pro: return .pro
        }
    }

    public var title: String {
        switch self {
        case .easy: return "Easy"
        case .pro: return "Pro"
        }
    }

    /// Multipliers (1 = the game as it shipped) and absolute sizes for one level.
    public struct Tuning: Hashable, Sendable {
        /// Scales the swing timing window (`Baseball.timingWindow`), and with it the Perfect and Good bands.
        public var timing: Double
        /// Scales every fielding tap's window (`Baseball.popUpWindow` ... `diveWindow`).
        public var catchWindow: Double
        /// Scales the spoon ring (`Baseball.reachWidth`, `reachHeight`): how close to the ball it must be aimed.
        public var reach: Double
        /// How far off the ring's middle (in ring radii) a well-timed swing is still Perfect (`Baseball.perfectSpot`).
        public var perfectSpot: Double
        /// How long before a catch window a first tap is ignored instead of spent (`Baseball.earlyTapGrace`).
        public var earlyTapGrace: Double
        /// One scale for help that is not timing or reach: a steered fielder's pull onto the ball and the extra
        /// speed of their run (`Baseball.pull(for:)`, `hustle(for:)`), and later the pitch aim help and base-running
        /// help. 1 on Easy; work that adds such help multiplies it by this.
        public var assist: Double
        /// How far a pitch lands from where it was aimed, by how well the wind-up gauge was let go (the host's
        /// scatter in `Baseball.throwPitch`).
        public var pitchAccuracy: SpoonBallPitchAccuracy

        /// Today's numbers.
        public static let easy = Tuning(timing: 1, catchWindow: 1, reach: 1, perfectSpot: Baseball.perfectSpot,
                                        earlyTapGrace: Baseball.earlyTapGrace, assist: 1, pitchAccuracy: .easy)
        /// Modestly harder in every way: a fifth off the swing and catch windows, 7 % off the spoon ring, a
        /// smaller Perfect spot, a shorter allowance for a nervous early tap, the wider Pro pitch scatter, and 70 %
        /// of any other help. The ring and the Perfect spot are as small as stays readable: a fully loaded ring
        /// over 44 pt and its Perfect oval over 18 pt on the smallest phone (`BaseballFramingTests`).
        public static let pro = Tuning(timing: 0.8, catchWindow: 0.8, reach: 0.93, perfectSpot: 0.41,
                                       earlyTapGrace: 0.2, assist: 0.7, pitchAccuracy: .pro)
    }

    // MARK: Lobby setting

    /// The lobby picker (`Baseball.settings`).
    public static let setting = GameSetting(
        id: "difficulty", title: "Difficulty",
        choices: [
            GameSetting.Choice(id: SpoonBallDifficulty.easy.rawValue, title: SpoonBallDifficulty.easy.title,
                               detail: "Big spoon ring and plenty of time to swing and catch."),
            GameSetting.Choice(id: SpoonBallDifficulty.pro.rawValue, title: SpoonBallDifficulty.pro.title,
                               detail: "Smaller ring and tighter timing for players who want a challenge."),
        ],
        defaultChoice: SpoonBallDifficulty.easy.rawValue)

    /// The level the host's lobby picks name (Easy for a missing or unknown pick).
    public init(settings: GameSettingValues) {
        self = SpoonBallDifficulty(rawValue: Self.setting.value(in: settings)) ?? .easy
    }
}

extension Baseball {
    public static var settings: [GameSetting] { [SpoonBallDifficulty.setting] }

    /// A new match at the level the host picked in the lobby (Easy when none was picked).
    public static func initialState(players: [PlayerInfo], seed: UInt64, settings: GameSettingValues) -> State {
        var state = initialState(players: players, seed: seed)
        state.difficulty = SpoonBallDifficulty(settings: settings)
        // A Learn match: the host keeps it in each lesson step's situation (`SpoonBallLesson`).
        if GameSetting.isLesson(settings), !state.finished { state.lesson = true }
        return state
    }
}

extension Baseball.PublicView {
    /// The match's level (Easy in a view from before the field existed).
    public var level: SpoonBallDifficulty { difficulty ?? .easy }
}
