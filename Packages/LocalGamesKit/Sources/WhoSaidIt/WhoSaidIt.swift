import Foundation
import GameCore

/// Who Said It?: a chatty guessing game for a group call. Everyone answers the same prompt in secret
/// ("The best thing I ate this month"), then the answers come up one at a time with no names and everyone taps
/// who they think wrote it. The writer is revealed after each answer, which is the moment to ask for the story.
///
/// Flow: `.packVote` → (`.writing` → (`.guessing` → `.reveal`) per answer → `.roundEnd`) per round → `.gameOver`.
/// Every phase has a timer driven by `.scheduleTick`, and ends early once every player still in the game has
/// acted. `phaseRemaining` makes stale or early ticks harmless.
///
/// The writer of the answer on screen also taps a player (their pick is ignored), so the "who has guessed"
/// progress never gives them away.
public enum WhoSaidIt: GameDefinition {
    // MARK: - Model

    /// The prompt pack, chosen by a quick vote at the start.
    public enum Pack: String, Codable, Sendable, Hashable, CaseIterable {
        /// "What's new with you" prompts: the best thing I ate this month, a tiny annoyance this week.
        case catchUp
        /// Silly hypotheticals and kid-friendly questions.
        case family
        /// A little cheeky (white lies, petty moments, embarrassing crushes). Never explicit.
        case spicy
        /// Catch-up and Family shuffled together.
        case mix

        public var title: String {
            switch self {
            case .catchUp: return "Catch-up"
            case .family: return "Family"
            case .spicy: return "Spicy"
            case .mix: return "Mix"
            }
        }

        /// One line under the title on the vote screen.
        public var blurb: String {
            switch self {
            case .catchUp: return "What's new with you lately"
            case .family: return "Silly questions for all ages"
            case .spicy: return "A little cheeky, for grown-ups"
            case .mix: return "Catch-up and Family together"
            }
        }

        /// SF Symbol for the pack tile.
        public var symbol: String {
            switch self {
            case .catchUp: return "cup.and.saucer.fill"
            case .family: return "house.fill"
            case .spicy: return "flame.fill"
            case .mix: return "shuffle"
            }
        }
    }

    public enum Phase: String, Codable, Sendable, Hashable, CaseIterable {
        case packVote, writing, guessing, reveal, roundEnd, gameOver
    }

    /// Phase lengths in seconds. Each phase ends early once everyone still playing has acted.
    public enum Timing {
        public static let packVote: TimeInterval = 25
        public static let writing: TimeInterval = 90
        public static let guessing: TimeInterval = 40
        /// The talk-about-it moment. Normally ends when everyone taps "Next"; this is only a long backstop so a
        /// story is never cut off mid-sentence.
        public static let reveal: TimeInterval = 90
        public static let roundEnd: TimeInterval = 20
        /// A tick this close to the deadline counts as on time.
        static let tolerance: TimeInterval = 0.25

        public static func duration(of phase: Phase) -> TimeInterval {
            switch phase {
            case .packVote: return packVote
            case .writing: return writing
            case .guessing: return guessing
            case .reveal: return reveal
            case .roundEnd: return roundEnd
            case .gameOver: return 0
            }
        }
    }

    public enum Points {
        /// For tapping the right writer.
        public static let correctGuess = 2
        /// For the writer, per player who guessed someone else.
        public static let perPlayerFooled = 1
    }

    /// Longest answer, in characters (grapheme clusters).
    public static let maxAnswerLength = 80
    /// The game needs at least this many players still connected; below it the match ends with the scores so far.
    public static let minimumActivePlayers = 3
    /// A round with fewer answers than this is skipped (there is nothing to guess between).
    public static let minimumAnswers = 2

    /// How many rounds a match of `playerCount` plays: about a dozen answers in total.
    public static func roundCount(forPlayers playerCount: Int) -> Int {
        switch playerCount {
        case ...3: return 4
        case 4...5: return 3
        default: return 2
        }
    }

    /// One submitted answer. Identical answers (ignoring case, spacing and punctuation) share one card: a jinx.
    public struct Answer: Codable, Sendable, Hashable {
        public var author: PlayerID
        public var text: String
        /// Other players who wrote the same thing, in seat order.
        public var coAuthors: [PlayerID] = []

        public var authors: [PlayerID] { [author] + coAuthors }
    }

    /// One player's guess, published at the reveal.
    public struct GuessLine: Codable, Sendable, Hashable {
        public var guesser: PlayerID
        public var picked: PlayerID
        public var isCorrect: Bool
    }

    /// The reveal of one answer: who wrote it and how everyone guessed.
    public struct Reveal: Codable, Sendable, Hashable {
        public var author: PlayerID
        public var text: String
        /// Guesses by everyone but the writer, in seat order.
        public var guesses: [GuessLine]
        /// Points the writer earned for fooling people.
        public var authorPoints: Int
        /// Players (not the writer) who didn't guess in time, in seat order.
        public var missed: [PlayerID]
        /// Other players who wrote the very same answer ("Jinx!"). Each writer scores `authorPoints`.
        public var coAuthors: [PlayerID] = []

        public var authors: [PlayerID] { [author] + coAuthors }

        /// Guessers who got it right.
        public var correctGuessers: [PlayerID] { guesses.filter(\.isCorrect).map(\.guesser) }
        /// How many guessed someone else.
        public var fooledCount: Int { guesses.filter { !$0.isCorrect }.count }
    }

    /// A pack vote, for showing who wants which pack.
    public struct PackVote: Codable, Sendable, Hashable {
        public var player: PlayerID
        public var pack: Pack
    }

    public struct ScoreLine: Codable, Sendable, Hashable {
        public var player: PlayerID
        public var score: Int
    }

    public struct State: Codable, Sendable, Hashable {
        /// Seat order (lobby order).
        public var seats: [PlayerID]
        /// Display names, so text never shows raw IDs.
        public var names: [PlayerID: String]
        /// Players still connected, in seat order.
        public var active: [PlayerID]
        public var departed: Set<PlayerID> = []
        public var phase: Phase = .packVote
        /// 1-based round number; 0 during the pack vote.
        public var round: Int = 0
        public var roundCount: Int
        /// Increments on every phase change (and every new answer), so clients restart their local countdown.
        public var phaseSerial: Int = 0
        public var phaseDuration: TimeInterval = Timing.packVote
        /// Seconds left in this phase, reduced by every `.tick`.
        public var phaseRemaining: TimeInterval = Timing.packVote
        public var packVotes: [PlayerID: Pack] = [:]
        public var pack: Pack?
        /// Prompt indices into `WhoSaidItPrompts.pool(for: pack)` not used yet, next one last.
        public var deck: [Int] = []
        /// The current round's prompt index.
        public var promptIndex: Int?
        /// This round's answers by author.
        public var written: [PlayerID: String] = [:]
        /// Players who chose to skip this round's prompt.
        public var passed: Set<PlayerID> = []
        /// This round's answers in reveal order.
        public var answers: [Answer] = []
        /// Index into `answers` of the one being guessed or revealed.
        public var answerIndex: Int = 0
        /// Guesses for the current answer (the writer's decoy pick included).
        public var guesses: [PlayerID: PlayerID] = [:]
        /// Players who tapped "Next" on a reveal or the round summary.
        public var ready: Set<PlayerID> = []
        public var reveal: Reveal?
        public var scores: [PlayerID: Int]
        /// Right guesses per player, for the results screen.
        public var correctGuesses: [PlayerID: Int] = [:]
        /// People fooled per writer, for the results screen.
        public var playersFooled: [PlayerID: Int] = [:]
        /// Accepted actions per player; the private view carries it so a phone knows its last tap arrived.
        public var actionCounts: [PlayerID: Int] = [:]
        /// True when the match ended because too few players were left.
        public var endedEarly = false
        public var rng: GameRNG
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Pack vote (changeable until the vote closes).
        case votePack(Pack)
        /// Your answer to this round's prompt (replaces an earlier one or a skip).
        case submit(String)
        /// Skip this round's prompt.
        case pass
        /// Who you think wrote the answer on screen (changeable until everyone has guessed).
        case guess(PlayerID)
        /// "Next" on a reveal or the round summary.
        case ready
    }

    public struct PublicView: Codable, Sendable, Equatable {
        public var phase: Phase
        public var round: Int
        public var roundCount: Int
        public var phaseSerial: Int
        public var phaseDuration: TimeInterval
        public var pack: Pack?
        /// Pack votes in seat order (during the pack vote).
        public var packVotes: [PackVote]
        /// This round's prompt.
        public var prompt: String?
        /// Players still in the game, in seat order. Anyone here can be picked as a guess.
        public var active: [PlayerID]
        /// Players who have acted in this phase (answered or skipped, guessed, tapped Next). Never says which.
        public var done: [PlayerID]
        /// 1-based number of the answer on screen.
        public var answerNumber: Int
        public var answerCount: Int
        /// The answer being guessed or revealed (anonymous until the reveal).
        public var answerText: String?
        public var reveal: Reveal?
        /// Every seat's score, in seat order.
        public var scores: [ScoreLine]
        public var endedEarly: Bool
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        /// Accepted actions so far; changes whenever the host takes one of this player's actions.
        public var actionCount: Int
        public var packVote: Pack?
        /// This round's answer, while writing and guessing.
        public var myAnswer: String?
        public var passed: Bool
        /// Quick-pick example answers for this round's prompt (writing phase only).
        public var suggestions: [String]
        /// True when the answer on screen is this player's own.
        public var isMyAnswer: Bool
        public var myGuess: PlayerID?
        public var isReady: Bool
        public var isPlaying: Bool
    }

    public static let info = GameInfo(
        id: "who-said-it",
        title: "Who Said It?",
        tagline: "For 3 or more on a call: answer in secret, then guess who wrote what.",
        rules: """
        For 3 to 8 players, best on a call where everyone can hear each other.

        First, vote on a prompt pack: Catch-up, Family, Spicy (a little cheeky, never rude) or Mix.

        Each round everyone gets the same prompt, like "The best thing I ate this month", and writes a short answer in secret. Stuck? Tap Stuck for a few ideas, or skip this one. Wrote exactly the same thing as someone else? Jinx: it shows up once, and either of you counts as a right guess.

        Then the answers come up one at a time with no names. Tap who you think wrote each one. Wrote it yourself? Tap someone anyway so nobody can tell, and keep a straight face.

        A right guess scores 2 points. The writer scores 1 point for every player they fooled.

        Then the writer is revealed. That's the moment to talk: ask for the story behind it, and tap Next when you're ready.

        Most points after the last round wins.
        """,
        quickStart: [
            QuickStep(symbol: "quote.bubble.fill", text: "Answer in secret, then guess who wrote what"),
            QuickStep(symbol: "hand.tap.fill", text: "Type your answer, then tap who you think wrote each one"),
            QuickStep(symbol: "trophy.fill", text: "Most points after the last round wins"),
        ],
        symbol: "quote.bubble.fill",
        categories: [.party],
        minPlayers: 3, maxPlayers: 8, minimumAge: 8, estimatedMinutes: 15)

    // MARK: - Setup

    /// With fewer than `minimumActivePlayers` (the lobby normally stops this) the match is over at once and the
    /// result says why, rather than a guessing game with only one person to guess.
    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        let seats = players.map(\.id)
        var state = State(seats: seats,
                     names: Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
                     active: seats,
                     roundCount: roundCount(forPlayers: seats.count),
                     scores: Dictionary(seats.map { ($0, 0) }, uniquingKeysWith: { a, _ in a }),
                     rng: GameRNG(seed: seed))
        if seats.count < minimumActivePlayers {
            state.phase = .gameOver
            state.phaseDuration = 0
            state.phaseRemaining = 0
            state.endedEarly = true
        }
        return state
    }

    /// The pack vote is timed from the start.
    public static func initialEffects(_ state: State) -> [GameEffect] {
        guard state.phase != .gameOver else { return [] }
        return [.scheduleTick(after: state.phaseRemaining)]
    }

    // MARK: - Views

    /// Who has acted in the current phase.
    static func doneSet(_ state: State) -> Set<PlayerID> {
        switch state.phase {
        case .packVote: return Set(state.packVotes.keys)
        case .writing: return Set(state.written.keys).union(state.passed)
        case .guessing: return Set(state.guesses.keys)
        case .reveal, .roundEnd: return state.ready
        case .gameOver: return []
        }
    }

    /// The current round's prompt, if any.
    static func currentPrompt(_ state: State) -> WhoSaidItPrompts.Prompt? {
        guard let pack = state.pack, let index = state.promptIndex else { return nil }
        let pool = WhoSaidItPrompts.pool(for: pack)
        return pool.indices.contains(index) ? pool[index] : nil
    }

    static func currentAnswer(_ state: State) -> Answer? {
        guard state.phase == .guessing || state.phase == .reveal,
              state.answers.indices.contains(state.answerIndex) else { return nil }
        return state.answers[state.answerIndex]
    }

    public static func publicView(_ state: State) -> PublicView {
        let done = doneSet(state)
        let showsAnswers = state.phase == .guessing || state.phase == .reveal
        return PublicView(
            phase: state.phase,
            round: state.round,
            roundCount: state.roundCount,
            phaseSerial: state.phaseSerial,
            phaseDuration: state.phaseDuration,
            pack: state.pack,
            packVotes: state.phase == .packVote
                ? state.seats.compactMap { p in state.packVotes[p].map { PackVote(player: p, pack: $0) } } : [],
            prompt: state.phase == .packVote || state.phase == .gameOver ? nil : currentPrompt(state)?.text,
            active: state.active,
            done: state.active.filter { done.contains($0) },
            answerNumber: showsAnswers ? state.answerIndex + 1 : 0,
            answerCount: showsAnswers ? state.answers.count : 0,
            answerText: currentAnswer(state)?.text,
            reveal: state.phase == .reveal ? state.reveal : nil,
            scores: state.seats.map { ScoreLine(player: $0, score: state.scores[$0] ?? 0) },
            endedEarly: state.endedEarly)
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        let writing = state.phase == .writing
        let keepsAnswer = writing || state.phase == .guessing || state.phase == .reveal
        return PrivateView(
            actionCount: state.actionCounts[player] ?? 0,
            packVote: state.phase == .packVote ? state.packVotes[player] : nil,
            myAnswer: keepsAnswer ? state.written[player] : nil,
            passed: writing && state.passed.contains(player),
            suggestions: writing ? currentPrompt(state)?.suggestions ?? [] : [],
            isMyAnswer: state.phase == .guessing && currentAnswer(state)?.authors.contains(player) == true,
            myGuess: state.phase == .guessing ? state.guesses[player] : nil,
            isReady: (state.phase == .reveal || state.phase == .roundEnd) && state.ready.contains(player),
            isPlaying: state.active.contains(player))
    }

    // MARK: - Result

    public static func result(_ state: State) -> GameResult? {
        guard state.phase == .gameOver else { return nil }
        let ranked = GameResult.ranked(byScore: state.scores, names: state.names)
        let standings = ranked.standings.map { s -> PlayerStanding in
            var s = s
            if state.departed.contains(s.playerID) {
                s.detail = "Left"
            } else {
                let right = state.correctGuesses[s.playerID] ?? 0
                let fooled = state.playersFooled[s.playerID] ?? 0
                s.detail = "\(right) right, fooled \(fooled)"
            }
            return s
        }
        if state.seats.count < minimumActivePlayers {
            return GameResult(standings: standings,
                              headline: "Who Said It? needs at least \(minimumActivePlayers) players. Invite one more and play again.")
        }
        let headline = state.endedEarly ? "Too few players left. \(ranked.headline)" : ranked.headline
        return GameResult(standings: standings, headline: headline)
    }

    static func name(_ state: State, _ player: PlayerID) -> String { state.names[player] ?? player.rawValue }
}
