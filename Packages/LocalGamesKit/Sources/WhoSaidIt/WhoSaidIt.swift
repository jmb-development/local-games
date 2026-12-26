import Foundation
import GameCore

/// Who Said It?: a chatty guessing game for a group call. Everyone answers the same prompt in secret
/// ("The best thing I ate this month"), then the answers come up one at a time with no names and everyone taps
/// who they think wrote it. The writer is revealed after each answer, which is the moment to ask for the story.
///
/// The final scores (`.gameOver`) stay up for a moment before the match ends with its result.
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
        /// Shown as "Embarrassing": awkward stories, white lies, petty moments. Never explicit. Chosen only when every
        /// player votes for it (`choosePack`). The case keeps its old name because it goes between phones.
        case spicy
        /// Catch-up and Family shuffled together.
        case mix

        public var title: String {
            switch self {
            case .catchUp: return "Catch-up"
            case .family: return "Family"
            case .spicy: return "Embarrassing"
            case .mix: return "Mix"
            }
        }

        /// One line under the title on the vote screen.
        public var blurb: String {
            switch self {
            case .catchUp: return "What's new with you lately"
            case .family: return "Silly questions for all ages"
            case .spicy: return "Awkward stories and white lies. Needs every vote"
            case .mix: return "Catch-up and Family together"
            }
        }

        /// SF Symbol for the pack tile.
        public var symbol: String {
            switch self {
            case .catchUp: return "cup.and.saucer.fill"
            case .family: return "house.fill"
            case .spicy: return "face.smiling.inverse"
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
        /// Guessing shows every answer of the round at once: this much per answer, and at least `guessingMinimum`.
        public static let guessingPerAnswer: TimeInterval = 20
        public static let guessingMinimum: TimeInterval = 45
        /// The talk-about-it moment. Normally ends when everyone taps "Next"; this is only a long backstop so a
        /// story is never cut off mid-sentence.
        public static let reveal: TimeInterval = 90
        public static let roundEnd: TimeInterval = 20
        /// How long the final scores show before the results screen.
        public static let finalScores: TimeInterval = 2.5
        /// A tick this close to the deadline counts as on time.
        static let tolerance: TimeInterval = 0.25

        /// Guessing time for a round with `answers` cards.
        public static func guessing(answers: Int) -> TimeInterval {
            max(guessingMinimum, guessingPerAnswer * Double(max(answers, 0)))
        }

        public static func duration(of phase: Phase) -> TimeInterval {
            switch phase {
            case .packVote: return packVote
            case .writing: return writing
            case .guessing: return guessingMinimum
            case .reveal: return reveal
            case .roundEnd: return roundEnd
            case .gameOver: return finalScores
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
        /// Stable within the round (guesses refer to it), so dropping a card never moves anyone's picks.
        public var id: Int = 0
        public var author: PlayerID
        public var text: String
        /// Other players who wrote the same thing, in seat order.
        public var coAuthors: [PlayerID] = []

        public var authors: [PlayerID] { [author] + coAuthors }
    }

    /// An anonymous answer card while everyone guesses.
    public struct Card: Codable, Sendable, Hashable {
        public var id: Int
        public var text: String
    }

    /// One of my picks while guessing: who I think wrote card `answer`.
    public struct Pick: Codable, Sendable, Hashable {
        public var answer: Int
        public var writer: PlayerID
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
        /// Index into `answers` of the one being revealed.
        public var answerIndex: Int = 0
        /// This round's guesses: guesser, then answer id, then who they picked. Everyone guesses every answer that
        /// isn't theirs at once, before any writer is revealed, so a reveal never narrows down the next answer.
        public var guesses: [PlayerID: [Int: PlayerID]] = [:]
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
        /// The final scores have been up long enough (or the match ended early): the result appears then.
        public var finished = false
        public var rng: GameRNG
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Pack vote (changeable until the vote closes).
        case votePack(Pack)
        /// Your answer to this round's prompt (replaces an earlier one or a skip).
        case submit(String)
        /// Skip this round's prompt.
        case pass
        /// Who you think wrote answer card `answer` (changeable until guessing ends).
        case guess(answer: Int, writer: PlayerID)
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
        /// 1-based number of the answer being revealed.
        public var answerNumber: Int
        public var answerCount: Int
        /// The answer being revealed.
        public var answerText: String?
        /// Every answer of the round, anonymous, while guessing.
        public var cards: [Card]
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
        /// True when the answer being revealed is this player's own.
        public var isMyAnswer: Bool
        /// While guessing: my picks so far, and the cards I wrote (nothing to guess there).
        public var myPicks: [Pick]
        public var myCards: [Int]
        public var isReady: Bool
        public var isPlaying: Bool
    }

    public static let info = GameInfo(
        id: "who-said-it",
        title: "Who Said It?",
        tagline: "For 3 or more on a call: answer in secret, then guess who wrote what.",
        rules: """
        For 3 to 8 players, best on a call where everyone can hear each other.

        First, vote on a prompt pack: Catch-up, Family, Embarrassing (awkward stories and white lies, never rude) or Mix. Embarrassing is only picked when everyone votes for it.

        Each round everyone gets the same prompt, like "The best thing I ate this month", and writes a short answer in secret. Stuck? Tap Stuck for a few ideas, or skip this one. Wrote exactly the same thing as someone else? Jinx: it shows up once, and either of you counts as a right guess.

        Then all the answers come up together with no names. Tap who you think wrote each one (your own is marked, so skip it). Keep a straight face: nobody finds out who wrote what until everyone has guessed.

        Then the writers are revealed one answer at a time. That's the moment to talk: ask for the story behind it, and tap Next when you're ready.

        A right guess scores 2 points. The writer scores 1 point for every player they fooled.

        Most points after the last round wins.
        """,
        quickStart: [
            QuickStep(symbol: "quote.bubble.fill", text: "Answer in secret, then guess who wrote what"),
            QuickStep(symbol: "hand.tap.fill", text: "See every answer, tap who you think wrote each one"),
            QuickStep(symbol: "trophy.fill", text: "Most points after the last round wins"),
        ],
        symbol: "quote.bubble.fill",
        categories: [.party],
        minPlayers: 3, maxPlayers: 8, minimumAge: 8, estimatedMinutes: 15,
        // 2: every answer guessed at once (`Action.guess(answer:writer:)`, `PublicView.cards`), then the reveals.
        wireVersion: 2)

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
            state.finished = true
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
        case .guessing: return Set(state.active.filter { finishedGuessing($0, state) })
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

    /// The answers `player` has to guess: every card they didn't write.
    static func cardsToGuess(for player: PlayerID, _ state: State) -> [Answer] {
        state.answers.filter { !$0.authors.contains(player) }
    }

    /// True once `player` has picked a writer for every card they didn't write.
    static func finishedGuessing(_ player: PlayerID, _ state: State) -> Bool {
        let picks = state.guesses[player] ?? [:]
        return cardsToGuess(for: player, state).allSatisfy { picks[$0.id] != nil }
    }

    static func currentAnswer(_ state: State) -> Answer? {
        guard state.phase == .reveal,
              state.answers.indices.contains(state.answerIndex) else { return nil }
        return state.answers[state.answerIndex]
    }

    public static func publicView(_ state: State) -> PublicView {
        let done = doneSet(state)
        let showsAnswers = state.phase == .reveal
        let guessing = state.phase == .guessing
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
            cards: guessing ? state.answers.map { Card(id: $0.id, text: $0.text) } : [],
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
            isMyAnswer: currentAnswer(state)?.authors.contains(player) == true,
            myPicks: state.phase == .guessing
                ? state.answers.compactMap { a in state.guesses[player]?[a.id].map { Pick(answer: a.id, writer: $0) } } : [],
            myCards: state.phase == .guessing ? state.answers.filter { $0.authors.contains(player) }.map(\.id) : [],
            isReady: (state.phase == .reveal || state.phase == .roundEnd) && state.ready.contains(player),
            isPlaying: state.active.contains(player))
    }

    // MARK: - Result

    /// Non-nil once the final scores have been seen (at once when too few players are left).
    public static func result(_ state: State) -> GameResult? {
        guard state.phase == .gameOver, state.finished else { return nil }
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
