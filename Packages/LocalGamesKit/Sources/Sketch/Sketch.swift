import Foundation
import GameCore

/// Sketch: a draw-and-guess game made for a call. Each round one player picks a secret word from three and draws
/// it; everyone else shouts guesses down the call (the drawer taps whoever said it) or types them (auto-matched,
/// with a private "So close!"). Guessers score for speed, the drawer scores when people get it, and the pen moves
/// round the table.
///
/// Phases: `choosing` (15 s, the drawer picks a word) -> `drawing` (75 s) -> `reveal` (until everyone taps Next, at
/// most 20 s) -> next drawer ...
/// -> `gameOver`. Every phase is timed with 1 s `.scheduleTick`s, so `secondsLeft` in the public view stays right
/// for phones that reconnect, and guess speed is measured on the host.
///
/// Drawing streams as small `.ink` chunks (quantised Int16 points, about every 120 ms while the finger moves). The
/// host simplifies finished strokes (Ramer-Douglas-Peucker) and caps the page (`SketchLimits`), so the page stays
/// far below one 32 KB SharePlay message however long someone scribbles.
///
/// The page is split across the two views so a chunk never re-sends the whole drawing. The host re-sends a view
/// only when its bytes change, so the public view carries just the newest strokes (the one in progress and the
/// last few finished, at most about 200 points) and the older, settled strokes ride in every private view, which
/// changes only every few strokes. A phone that joins late gets both views and so the whole page. `Sheet` puts
/// the two back together.
public enum Sketch: GameDefinition {
    public enum Phase: String, Codable, Sendable, Hashable {
        case choosing, drawing, reveal, gameOver
    }

    /// Phase lengths in seconds.
    public enum Timing {
        public static let choosing: TimeInterval = 15
        public static let drawing: TimeInterval = 75
        /// A backstop: the reveal normally ends when everyone taps Next, so nobody's laugh gets cut off.
        public static let reveal: TimeInterval = 20
        /// Ticks arrive this often while a phase runs.
        public static let tickInterval: TimeInterval = 1
        /// A tick this close to the deadline counts as on time.
        static let tolerance: TimeInterval = 0.05
    }

    /// Scoring and limits.
    public enum Rules {
        /// A guesser earns `guessBase` plus up to `guessSpeedBonus` for speed, plus the word tier's bonus.
        public static let guessBase = 50
        public static let guessSpeedBonus = 50
        /// The drawer earns this for the first person who gets it and `drawerPerExtra` for each one after.
        public static let drawerFirst = 25
        public static let drawerPerExtra = 10
        /// Typed guesses per player per round.
        public static let guessesPerRound = 40
        /// Longest typed guess accepted (characters).
        public static let guessLength = 40
        /// Wrong guesses show in the feed truncated to this many characters.
        public static let feedTextLength = 28
        /// Entries kept in the public guess feed.
        public static let feedLength = 6
        /// Word choices offered to the drawer.
        public static let optionCount = 3

        /// How many times each player draws.
        public static func laps(players: Int) -> Int {
            players <= 2 ? 3 : (players <= 4 ? 2 : 1)
        }

        /// Points for a guesser with `remaining` of `duration` seconds left on a word of `tier`.
        public static func guessPoints(remaining: TimeInterval, duration: TimeInterval, tier: SketchTier) -> Int {
            let fraction = duration > 0 ? min(max(remaining / duration, 0), 1) : 0
            let speed = Int((Double(guessSpeedBonus) * fraction / 5).rounded()) * 5
            return guessBase + speed + tier.bonus
        }

        /// Points for the drawer when `solvers` people got the word.
        public static func drawerPoints(solvers: Int) -> Int {
            solvers == 0 ? 0 : drawerFirst + drawerPerExtra * (solvers - 1)
        }

        /// Two-player team play: one star per `pointsPerStar` points per round drawn, out of `maxStars`.
        public static let maxStars = 5
        public static let pointsPerStar = 20

        /// Stars for a team that scored `total` over `rounds` rounds (about 100 points a round is five stars).
        public static func teamStars(total: Int, rounds: Int) -> Int {
            guard rounds > 0 else { return 0 }
            return min(maxStars, max(0, total / (pointsPerStar * rounds)))
        }
    }

    public struct WordOption: Codable, Sendable, Hashable {
        public var word: String
        public var tier: SketchTier
        public init(word: String, tier: SketchTier) { self.word = word; self.tier = tier }
    }

    /// Someone who got this round's word.
    public struct Solve: Codable, Sendable, Hashable {
        public var player: PlayerID
        public var points: Int
        /// True when the drawer tapped their name (they said it on the call), false when they typed it.
        public var saidOutLoud: Bool
    }

    public enum FeedKind: String, Codable, Sendable, Hashable {
        /// A wrong typed guess (text shown).
        case guess
        /// A typed guess one or two letters off (text hidden from everyone else).
        case close
        /// A typed guess that matched.
        case correct
        /// The drawer tapped this player ("They got it!").
        case award
        /// The drawer took an award back.
        case revoke
    }

    public struct FeedEntry: Codable, Sendable, Hashable, Identifiable {
        public var serial: Int
        public var player: PlayerID
        public var kind: FeedKind
        public var text: String?
        public var id: Int { serial }
    }

    /// The private answer to your last typed guess.
    public struct GuessFeedback: Codable, Sendable, Hashable {
        /// Changes with every guess, so the same answer twice still triggers the UI.
        public var serial: Int
        public var match: GuessMatch
    }

    /// What happened in a finished round, shown during the reveal.
    public struct RoundSummary: Codable, Sendable, Hashable {
        public var round: Int
        public var drawer: PlayerID
        public var word: String
        public var tier: SketchTier
        public var drawerPoints: Int
        public var solves: [Solve]
        /// Why the round ended early, if it did ("Ava left", "Ava gave up").
        public var note: String?
    }

    public struct State: Codable, Sendable {
        public var seats: [PlayerID]
        public var names: [PlayerID: String]
        public var departed: Set<PlayerID> = []
        /// Two players: one shared team score instead of a contest.
        public var isCoop: Bool
        /// Who draws each round, in order (every seat, `Rules.laps` times).
        public var order: [PlayerID]
        public var roundIndex = 0
        public var phase: Phase = .choosing
        /// Changes every time a phase starts (the UI resets per-phase state on it).
        public var phaseSerial = 0
        public var phaseDuration: TimeInterval = Timing.choosing
        public var remaining: TimeInterval = Timing.choosing
        public var options: [WordOption] = []
        public var word: WordOption?
        public var page = SketchPage()
        /// Letter indices revealed as hints, in the order they will be revealed.
        public var hintPlan: [Int] = []
        public var hintsShown = 0
        public var solves: [Solve] = []
        /// Points banked at the end of each round.
        public var scores: [PlayerID: Int]
        public var feed: [FeedEntry] = []
        public var feedSerial = 0
        public var guessCounts: [PlayerID: Int] = [:]
        public var feedback: [PlayerID: GuessFeedback] = [:]
        /// Unused word indices per tier (refilled and reshuffled when one runs out).
        public var decks: [[Int]]
        public var rng: GameRNG
        public var lastSummary: RoundSummary?
        /// Players who tapped Next during the reveal.
        public var ready: Set<PlayerID> = []
        public var isOver = false
        public var endNote: String?
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Drawer: pick option `index` of the three.
        case choose(Int)
        /// Drawer: part of a stroke.
        case ink(StrokeChunk)
        /// Drawer: remove the stroke with this id.
        case undo(strokeID: Int)
        /// Drawer: wipe the page.
        case clear
        /// Drawer: this player said it on the call.
        case award(PlayerID)
        /// Drawer: take an award back (tapped the wrong name).
        case revoke(PlayerID)
        /// Drawer: end the round now and show the word.
        case giveUp
        /// Guesser: a typed guess.
        case guess(String)
        /// Anyone, during the reveal: ready for the next round (it starts once everyone has tapped Next).
        case next
    }

    public struct PublicView: Codable, Sendable, Equatable {
        public var phase: Phase
        public var phaseSerial: Int
        /// 1-based round number and total rounds.
        public var round: Int
        public var totalRounds: Int
        public var drawer: PlayerID?
        public var seats: [PlayerID]
        public var departed: [PlayerID]
        /// Banked points plus this round's so far.
        public var scores: [PlayerID: Int]
        public var isCoop: Bool
        public var secondsLeft: Int
        public var phaseDuration: Int
        /// While drawing: the word as blanks with any hint letters, e.g. "_a__ ____".
        public var pattern: String?
        public var tier: SketchTier?
        /// The newest strokes (see `SketchPage.recentStrokes`); older ones are in `PrivateView.page`.
        public var strokes: [SketchStroke]
        /// The stroke still being drawn, if any (the last of `strokes`).
        public var liveStrokeID: Int?
        /// Highest stroke id the host has accepted this match.
        public var lastStrokeID: Int
        /// Percent of the page's ink left.
        public var inkLeft: Int
        /// Who has got the word this round, in order.
        public var solved: [PlayerID]
        public var feed: [FeedEntry]
        /// The round just finished (reveal and game over).
        public var summary: RoundSummary?
        /// Who has tapped Next during the reveal.
        public var ready: [PlayerID]
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        public var isDrawer: Bool
        /// The drawer's three choices while choosing.
        public var options: [WordOption]
        /// The word, for the drawer and for anyone who has got it.
        public var word: String?
        public var hasSolved: Bool
        public var feedback: GuessFeedback?
        /// The settled strokes on the page (the same for everyone). Kept here, not in the public view, because
        /// private views are only re-sent when they change: the drawing goes out once every few strokes instead
        /// of with every chunk of the stroke in progress.
        public var page: [SketchStroke]
    }

    /// The page as one phone shows it: the settled strokes from the private view plus the newest ones from the
    /// public view. The host sends the private view first, so for a moment a stroke that just settled can be in
    /// both; the settled copy wins.
    public struct Sheet: Equatable, Sendable {
        public var strokes: [SketchStroke]
        /// The stroke still being drawn, if it is on the sheet.
        public var liveStrokeID: Int?
        public var lastStrokeID: Int

        public init(strokes: [SketchStroke], liveStrokeID: Int?, lastStrokeID: Int) {
            self.strokes = strokes
            self.liveStrokeID = liveStrokeID
            self.lastStrokeID = lastStrokeID
        }

        public init(_ publicView: PublicView, _ privateView: PrivateView) {
            let settled = Set(privateView.page.map(\.id))
            let strokes = (privateView.page + publicView.strokes.filter { !settled.contains($0.id) })
                .sorted { $0.id < $1.id }
            let live = publicView.liveStrokeID.flatMap { settled.contains($0) ? nil : $0 }
            self.init(strokes: strokes, liveStrokeID: live,
                      lastStrokeID: max(publicView.lastStrokeID, strokes.last?.id ?? -1))
        }
    }

    public static let info = GameInfo(
        id: "sketch",
        title: "Sketch",
        tagline: "Draw it, shout it out on the call. Best with everyone on speaker.",
        rules: """
        Each round one player picks a secret word from three and draws it. Everyone else guesses: shout it out on the call, or type it.

        Said it out loud? The drawer taps your name. Typed guesses are checked for you, spelling slips get a private "So close", and wrong guesses show up for everyone to see.

        The faster you get it, the more you score, and harder words are worth a bonus. The drawer scores when people get it. After a while a letter or two of the word appears as a hint.

        Drawers: no letters or numbers in your picture. Pick a color and a brush, and use undo, the eraser or clear if it goes wrong. If the page runs out of ink, undo or clear to keep going.

        After each round, take a moment to laugh at the drawing; tap Next when you're ready.

        Everyone draws once in big groups, twice with 3 or 4 players, three times with 2. Most points at the end wins. With two players you are a team: draw for each other and earn up to 5 stars together.
        """,
        quickStart: [
            QuickStep(symbol: "scribble.variable", text: "Draw the secret word, or guess what others draw"),
            QuickStep(symbol: "hand.draw.fill", text: "Draw with your finger, then shout or type your guess"),
            QuickStep(symbol: "trophy.fill", text: "Guess fast to score more, most points wins"),
        ],
        symbol: "scribble.variable",
        categories: [.party, .kids],
        minPlayers: 2, maxPlayers: 8, minimumAge: 6, estimatedMinutes: 12)

    // MARK: - Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var rng = GameRNG(seed: seed)
        let seats = players.map(\.id)
        let laps = Rules.laps(players: seats.count)
        let firstDrawer = seats.isEmpty ? 0 : rng.int(in: 0...(seats.count - 1))
        let rotation = Array(seats[firstDrawer...] + seats[..<firstDrawer])
        var order: [PlayerID] = []
        for _ in 0..<laps { order += rotation }
        let decks = SketchTier.allCases.map { rng.shuffled(Array(SketchWords.words($0).indices)) }
        var state = State(seats: seats, names: Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
                          isCoop: seats.count <= 2, order: order,
                          scores: Dictionary(uniqueKeysWithValues: seats.map { ($0, 0) }), decks: decks, rng: rng)
        if seats.count < 2 {
            state.phase = .gameOver
            state.isOver = true
            state.endNote = "Sketch needs at least two players"
        } else {
            _ = startRound(&state)
        }
        return state
    }

    public static func initialEffects(_ state: State) -> [GameEffect] {
        state.isOver ? [] : [.scheduleTick(after: min(Timing.tickInterval, state.remaining))]
    }

    // MARK: - Views

    public static func publicView(_ state: State) -> PublicView {
        let drawing = state.phase == .drawing
        var pattern: String?
        if drawing, let word = state.word?.word {
            pattern = GuessMatcher.pattern(for: word, revealed: Set(state.hintPlan.prefix(state.hintsShown)))
        }
        let showsPage = showsPage(state)
        return PublicView(
            phase: state.phase, phaseSerial: state.phaseSerial,
            round: min(state.roundIndex + 1, state.order.count), totalRounds: state.order.count,
            drawer: currentDrawer(state), seats: state.seats, departed: state.departed.sorted(),
            scores: liveScores(state), isCoop: state.isCoop,
            secondsLeft: state.isOver ? 0 : Int((state.remaining - 1e-6).rounded(.up)).clamped(0, Int(state.phaseDuration)),
            phaseDuration: Int(state.phaseDuration.rounded()),
            pattern: pattern, tier: drawing ? state.word?.tier : nil,
            strokes: showsPage ? state.page.recentStrokes : [], liveStrokeID: state.page.liveStrokeID,
            lastStrokeID: state.page.lastStrokeID, inkLeft: state.page.inkLeft,
            solved: state.solves.map(\.player), feed: drawing ? state.feed : [],
            summary: state.phase == .reveal || state.phase == .gameOver ? state.lastSummary : nil,
            ready: state.phase == .reveal ? state.ready.sorted() : [])
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView {
        let isDrawer = currentDrawer(state) == player && (state.phase == .choosing || state.phase == .drawing)
        let solved = state.solves.contains { $0.player == player }
        var word: String?
        if state.phase == .drawing && (isDrawer || solved) { word = state.word?.word }
        return PrivateView(isDrawer: isDrawer,
                           options: isDrawer && state.phase == .choosing ? state.options : [],
                           word: word, hasSolved: solved,
                           feedback: state.phase == .drawing ? state.feedback[player] : nil,
                           page: showsPage(state) ? state.page.settledStrokes : [])
    }

    public static func result(_ state: State) -> GameResult? {
        guard state.isOver else { return nil }
        if state.isCoop {
            let total = state.scores.values.reduce(0, +)
            let standings = state.seats.map {
                PlayerStanding(playerID: $0, rank: 1, score: state.scores[$0] ?? 0,
                               detail: state.departed.contains($0) ? "Left" : nil)
            }
            let stars = Rules.teamStars(total: total, rounds: state.order.count)
            return GameResult(standings: standings,
                              headline: "Team score: \(total). \(stars) of \(Rules.maxStars) stars")
        }
        var ranked = GameResult.ranked(byScore: state.scores, names: state.names)
        for i in ranked.standings.indices where state.departed.contains(ranked.standings[i].playerID) {
            ranked.standings[i].detail = "Left"
        }
        return ranked
    }

    // MARK: - Helpers shared with the rules

    static func currentDrawer(_ state: State) -> PlayerID? {
        guard !state.isOver, state.order.indices.contains(state.roundIndex) else { return nil }
        return state.order[state.roundIndex]
    }

    /// The drawing is on screen while drawing, at the reveal and at the end.
    static func showsPage(_ state: State) -> Bool {
        state.phase == .drawing || state.phase == .reveal || state.phase == .gameOver
    }

    static func name(_ state: State, _ player: PlayerID) -> String { state.names[player] ?? player.rawValue }

    static func active(_ state: State) -> [PlayerID] { state.seats.filter { !state.departed.contains($0) } }

    /// Players still in the game who are guessing this round.
    static func guessers(_ state: State) -> [PlayerID] {
        let drawer = currentDrawer(state)
        return active(state).filter { $0 != drawer }
    }

    static func liveScores(_ state: State) -> [PlayerID: Int] {
        var scores = state.scores
        guard state.phase == .drawing else { return scores }
        for solve in state.solves { scores[solve.player, default: 0] += solve.points }
        if let drawer = currentDrawer(state) {
            scores[drawer, default: 0] += Rules.drawerPoints(solvers: state.solves.count)
        }
        return scores
    }
}

fileprivate extension Int {
    func clamped(_ low: Int, _ high: Int) -> Int { Swift.min(Swift.max(self, low), Swift.max(low, high)) }
}
