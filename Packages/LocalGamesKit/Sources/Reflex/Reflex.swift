import Foundation
import GameCore
import RealtimeKit

/// Reflex: five quick micro-games for 2–8 players. Each round has an intro, a play phase and a results
/// screen; the first three correct players score 3/2/1 points and the most points after five rounds wins.
///
/// Event-driven: every phase change is a `.scheduleTick`. The host's arrival order decides who was first
/// (fair on a local network). The match clock starts when the first `.ready` arrives — each client sends
/// one automatically through `autoActions` (the host's own client does so the moment the match starts),
/// because `initialState` cannot schedule a tick by itself.
///
/// Rules live in `Reflex+Rules.swift`, round generators in `Reflex+Generators.swift`, the views and the
/// result in `Reflex+Views.swift`, and the SwiftUI screens in `ReflexView.swift` and friends.
public enum Reflex: GameDefinition {

    // MARK: - Tuning

    /// Rounds per match.
    public static let roundCount = 5
    /// How long the "next up" card is shown before a round starts.
    public static let introSeconds: TimeInterval = 2.5
    /// How long a round's results and the leaderboard stay up.
    public static let resultsSeconds: TimeInterval = 3
    /// The last round's results double as the final leaderboard, so they stay up a little longer.
    public static let finalResultsSeconds: TimeInterval = 5
    /// Green Light: the light stays red for a random time in this range (never sent to clients).
    public static let greenLightWait: ClosedRange<TimeInterval> = 1.5...5
    /// Tap Frenzy: extra time the host waits after the 5 s window so the clients' last batched counts arrive.
    public static let frenzyGrace: TimeInterval = 0.6
    /// Clients send `.tapProgress` at most this often during Tap Frenzy.
    public static let frenzyBatchInterval: TimeInterval = 0.3
    /// More taps than this in one Tap Frenzy round is not humanly possible (40 taps a second).
    public static let maxFrenzyTaps = 200
    /// Points for 1st, 2nd and 3rd place in a round; everyone else scores 0.
    public static let pointsByPlace = [3, 2, 1]
    /// Odd One Out grid: 5 × 5.
    public static let gridColumns = 5
    public static let gridCellCount = 25
    /// Answer buttons in Quick Math and Colour Word.
    public static let optionCount = 4
    /// Colour Word uses these `PlayerPalette` colours: red, blue, green, yellow, purple, orange.
    public static let colourWordPalette = [0, 1, 2, 3, 4, 5]
    /// Simon pads use `PlayerPalette` colours 0..<4: red, blue, green, yellow.
    public static let simonPadCount = 4
    public static let simonLength: ClosedRange<Int> = 4...6
    /// Simon playback, which every client animates from the public sequence: a pause, then one flash per step.
    public static let simonLeadIn: TimeInterval = 0.6
    public static let simonStep: TimeInterval = 0.7
    public static let simonFlash: TimeInterval = 0.45
    public static let simonTail: TimeInterval = 0.4
    /// A tick this close to its deadline counts as on time (the host measures real elapsed time).
    static let timerTolerance: TimeInterval = 0.05

    /// Seconds Simon spends showing a sequence of `count` colours before players may repeat it.
    public static func simonWatchSeconds(count: Int) -> TimeInterval {
        let raw = simonLeadIn + Double(max(0, count)) * simonStep + simonTail
        return (raw * 100).rounded() / 100
    }

    /// Host-side monotonic clock (seconds). It is read only to label reaction times ("0.42 s") in a round's
    /// results; placings never depend on it — they follow the order actions reach the host. Tests swap it for
    /// a fake so labels are deterministic.
    nonisolated(unsafe) static var clock: () -> Double = { SystemClock().now() }

    // MARK: - Metadata

    public static let info = GameInfo(
        id: "reflex",
        title: "Reflex",
        tagline: "Five lightning-fast mini games. Be the quickest!",
        rules: """
        Reflex is five quick rounds, each one a different mini game. Everyone plays at the same time on their own phone.

        Before each round a card tells you which game is next and how to play it. Then it's GO!

        🚦 Green Light — wait for the screen to turn green, then tap. Tap while it's red and you're out for the round.

        🔍 Odd One Out — one picture in the grid is slightly different. Find it and tap it.

        🧮 Quick Math — solve the sum and tap the right answer.

        🎨 Colour Word — a colour word is printed in a different colour. Tap the colour of the INK, not the word!

        👆 Tap Frenzy — tap the big button as fast as you can for 5 seconds. Most taps wins.

        🧠 Simon — watch the colours flash, then tap them back in the same order.

        In most games a wrong tap knocks you out for that round, so be quick but careful. The fastest correct player scores 3 points, the second 2 and the third 1.

        After every round you'll see who was fastest and the leaderboard. After five rounds the player with the most points wins. Tied players share their place.
        """,
        emoji: "⚡️",
        categories: [.party, .kids],
        minPlayers: 2, maxPlayers: 8, minimumAge: 6, estimatedMinutes: 5)

    // MARK: - Micro-games

    /// The six micro-games. A match plays five different ones in a random order.
    public enum MicroGame: String, Codable, Sendable, Hashable, CaseIterable {
        case greenLight, oddOneOut, quickMath, colourWord, tapFrenzy, simon

        public var title: String {
            switch self {
            case .greenLight: return "Green Light"
            case .oddOneOut: return "Odd One Out"
            case .quickMath: return "Quick Math"
            case .colourWord: return "Colour Word"
            case .tapFrenzy: return "Tap Frenzy"
            case .simon: return "Simon"
            }
        }

        public var emoji: String {
            switch self {
            case .greenLight: return "🚦"
            case .oddOneOut: return "🔍"
            case .quickMath: return "🧮"
            case .colourWord: return "🎨"
            case .tapFrenzy: return "👆"
            case .simon: return "🧠"
            }
        }

        /// One-sentence instructions for the intro card.
        public var howTo: String {
            switch self {
            case .greenLight: return "Wait for GREEN, then tap as fast as you can. Tap on red and you're out!"
            case .oddOneOut: return "One picture is different. Find it and tap it! A wrong tap knocks you out."
            case .quickMath: return "Solve the sum and tap the right answer. One wrong tap and you're out."
            case .colourWord: return "Tap the colour of the INK — not the colour the word says!"
            case .tapFrenzy: return "Tap the big button as fast as you can for 5 seconds. Most taps wins!"
            case .simon: return "Watch the colours flash, then tap them back in the same order."
            }
        }

        /// `PlayerPalette` index used to theme this micro-game's screens.
        public var paletteIndex: Int {
            switch self {
            case .greenLight: return 2
            case .oddOneOut: return 4
            case .quickMath: return 1
            case .colourWord: return 7
            case .tapFrenzy: return 5
            case .simon: return 6
            }
        }

        /// The round timer once the round is live: 8 s, 5 s for Tap Frenzy, 15 s for Simon.
        public var playSeconds: TimeInterval {
            switch self {
            case .tapFrenzy: return 5
            case .simon: return 15
            default: return 8
            }
        }
    }

    // MARK: - Round specs

    public enum MathOperator: String, Codable, Sendable, Hashable, CaseIterable {
        case plus = "+", minus = "−", times = "×"

        public func apply(_ a: Int, _ b: Int) -> Int {
            switch self {
            case .plus: return a + b
            case .minus: return a - b
            case .times: return a * b
            }
        }
    }

    /// Quick Math as the host knows it.
    public struct MathProblem: Codable, Sendable, Hashable {
        public var left: Int
        public var op: MathOperator
        public var right: Int
        /// Four distinct answers; exactly one equals `answer`.
        public var options: [Int]

        public var answer: Int { op.apply(left, right) }
        public var question: String { "\(left) \(op.rawValue) \(right)" }
        public var correctIndex: Int? { options.firstIndex(of: answer) }
    }

    /// Odd One Out: a 5 × 5 grid of `common` with `odd` at `oddIndex`.
    public struct OddOneOutGrid: Codable, Sendable, Hashable {
        public var common: String
        public var odd: String
        public var oddIndex: Int

        /// The 25 cells, row-major.
        public var cells: [String] { (0..<Reflex.gridCellCount).map { $0 == oddIndex ? odd : common } }
    }

    /// Colour Word: the name of colour `word` printed in colour `ink`. Values are `PlayerPalette` indices.
    public struct ColourWordCard: Codable, Sendable, Hashable {
        public var word: Int
        public var ink: Int
        /// Four distinct colours to tap; contains `ink` (the answer) and `word` (the trap).
        public var options: [Int]

        public var correctIndex: Int? { options.firstIndex(of: ink) }
    }

    /// Everything about one round, including the host's secrets (Green Light's wait, the maths answer).
    /// Never sent as is — `publicView` turns it into a `Challenge`.
    public enum RoundSpec: Codable, Sendable, Hashable {
        case greenLight(wait: TimeInterval)
        case oddOneOut(OddOneOutGrid)
        case quickMath(MathProblem)
        case colourWord(ColourWordCard)
        case tapFrenzy
        case simon(sequence: [Int])

        public var game: MicroGame {
            switch self {
            case .greenLight: return .greenLight
            case .oddOneOut: return .oddOneOut
            case .quickMath: return .quickMath
            case .colourWord: return .colourWord
            case .tapFrenzy: return .tapFrenzy
            case .simon: return .simon
            }
        }
    }

    /// The current round as players see it. Sent only once the round has left its intro.
    public enum Challenge: Codable, Sendable, Hashable {
        /// Whether the light is green is `PublicView.isLive`; the red-light wait is never sent.
        case greenLight
        case oddOneOut(OddOneOutGrid)
        /// `answerIndex` is only filled in after the play phase.
        case quickMath(question: String, options: [Int], answerIndex: Int?)
        case colourWord(ColourWordCard)
        case tapFrenzy
        /// Pad indices (0..<4). Clients animate the flashes from `Reflex.simonLeadIn`/`simonStep`/`simonFlash`.
        case simon(sequence: [Int])
    }

    // MARK: - Progress

    public enum Phase: String, Codable, Sendable, Hashable {
        /// The "next up" card. No challenge is visible yet.
        case intro
        /// The round is on. For Green Light and Simon it starts not live (red light / sequence playing).
        case play
        /// Who was fastest and the leaderboard.
        case results
        /// The match is over; `result` is non-nil.
        case finished
    }

    /// The local player's state in the current round.
    public enum RoundStatus: Codable, Sendable, Hashable {
        case waiting
        /// Correct; `place` is the order the host received it (1 = fastest).
        case answered(place: Int)
        /// Disqualified for this round (tapped on red, wrong answer or wrong sequence).
        case out
    }

    /// A player's state in the current play phase, as shown on the player strip.
    public enum Mark: String, Codable, Sendable, Hashable {
        case answered, out
    }

    public struct ScoreLine: Codable, Sendable, Hashable, Identifiable {
        public var player: PlayerID
        public var points: Int
        /// Answered / out during the play phase; nil otherwise.
        public var mark: Mark?
        public var id: PlayerID { player }
    }

    public struct ResultLine: Codable, Sendable, Hashable, Identifiable {
        public var player: PlayerID
        /// 1-based placing; nil when the player scored nothing (out, too slow, no taps).
        public var place: Int?
        public var points: Int
        /// "0.42 s", "37 taps", "Too early!", "Wrong answer", "Too slow".
        public var detail: String
        public var id: PlayerID { player }
    }

    public enum EndReason: String, Codable, Sendable, Hashable {
        case completed
        /// Fewer than `info.minPlayers` were left.
        case playersLeft
        /// The match started with fewer than `info.minPlayers`.
        case notEnoughPlayers
    }

    // MARK: - State

    /// Host-only state. Never sent anywhere.
    public struct State: Codable, Sendable {
        public var rng: GameRNG
        /// Seat order at the start.
        public var seats: [PlayerID]
        /// Players still in the match, in seat order. Departed players are removed from scoring entirely.
        public var active: [PlayerID]
        /// Display names for headlines.
        public var names: [PlayerID: String]
        /// The five micro-games, in play order.
        public var plan: [MicroGame]
        public var roundIndex = 0
        public var phase: Phase = .intro
        /// In `.play`: false while the light is red (Green Light) or the sequence is playing (Simon).
        public var isLive = false
        /// Bumped on every phase or play-stage change, so clients restart their local countdowns.
        public var stage = 0
        /// Set once the first tick has been scheduled (see `Action.ready`).
        public var clockStarted = false
        /// Length of the current phase/stage on the host (Tap Frenzy includes `frenzyGrace`).
        public var phaseLength: TimeInterval = 0
        /// Seconds of the current phase/stage that ticks have reported so far.
        public var phaseElapsed: TimeInterval = 0
        /// The current round. Generated from `rng` when the round's intro starts.
        public var spec: RoundSpec = .tapFrenzy
        public var scores: [PlayerID: Int] = [:]
        public var roundWins: [PlayerID: Int] = [:]
        /// Correct answers this round in the order the host received them.
        public var answerOrder: [PlayerID] = []
        /// Reaction time per correct answer (cosmetic: results labels only).
        public var answerTimes: [PlayerID: TimeInterval] = [:]
        /// Disqualified this round.
        public var outPlayers: [PlayerID] = []
        /// Tap Frenzy: the highest count each player reported.
        public var taps: [PlayerID: Int] = [:]
        /// Host clock reading when the round went live.
        public var liveSince: Double?
        /// The last finished round's results.
        public var results: [ResultLine] = []
        public var endReason: EndReason?

        public var game: MicroGame { spec.game }
        public var isLastRound: Bool { roundIndex >= plan.count - 1 }

        func isDone(_ player: PlayerID) -> Bool {
            answerOrder.contains(player) || outPlayers.contains(player)
        }
    }

    // MARK: - Actions and views

    public enum Action: Codable, Sendable, Hashable {
        /// Sent automatically once by every client (`autoActions`); the first one starts the match clock.
        case ready
        /// Green Light.
        case tap
        /// Odd One Out (cell 0..<25), Quick Math and Colour Word (option 0..<4).
        case choose(Int)
        /// Tap Frenzy: my total taps so far (batched, at most every `frenzyBatchInterval`).
        case tapProgress(Int)
        /// Simon: the whole sequence of pad indices.
        case sequence([Int])
    }

    public struct PublicView: Codable, Sendable, Equatable {
        /// 1-based round number.
        public var round: Int
        public var totalRounds: Int
        public var phase: Phase
        /// The current (or, once finished, last) micro-game.
        public var game: MicroGame
        /// In `.play`: false while the light is red / Simon is playing the sequence.
        public var isLive: Bool
        /// Changes whenever the phase or play stage changes; restart local countdowns when it does.
        public var stage: Int
        /// Length of the current phase/stage for local countdowns; nil while the light is red (secret) and
        /// once the match is finished.
        public var phaseDuration: TimeInterval?
        /// nil during `.intro`.
        public var challenge: Challenge?
        /// Players still in the match, in seat order.
        public var scoreboard: [ScoreLine]
        /// The round's results, during `.results` and `.finished`; empty otherwise.
        public var results: [ResultLine]

        /// Players who answered correctly so far this round.
        public var answeredCount: Int { scoreboard.filter { $0.mark == .answered }.count }
        /// Players knocked out so far this round.
        public var outCount: Int { scoreboard.filter { $0.mark == .out }.count }
        public var isFinalRound: Bool { round >= totalRounds }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        public var status: RoundStatus
        /// Tap Frenzy: the count the host has accepted so far.
        public var taps: Int
    }

    /// Client-only memory so `.ready` is sent exactly once.
    public struct LocalState: Sendable, Hashable {
        public var sentReady = false
        public init() {}
    }
}
