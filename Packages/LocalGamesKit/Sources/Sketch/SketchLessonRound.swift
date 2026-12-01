import Foundation
import GameCore
import AppUI

/// Learn's pretend round of Sketch (`LessonCatalog.sketch`), played on this phone alone: the real rules run here
/// with two made-up players, Mia and Theo, and no session, no network and no clock (the lesson waits for the
/// player, so the timers never run down). You draw first while they guess; then Mia draws a sun and you guess.
///
/// A value type with the rules in it, tested on Linux; `SketchLessonDemo` shows it through the real Sketch screen
/// and decides when the others move.
public struct SketchLessonRound: Sendable {
    public typealias Step = LessonCatalog.SketchStep

    public static let mia = PlayerID("lesson-mia")
    public static let theo = PlayerID("lesson-theo")
    /// Mia's word when she draws: easy to draw and to guess.
    public static let miasWord = Sketch.WordOption(word: "sun", tier: .easy)
    /// What Theo types before anyone has it, so the guesses line shows a wrong guess (the first that is wrong).
    static let theosGuesses = ["a ball", "pizza", "a hat", "a dog"]

    public let me: PlayerID
    /// Me, Mia and Theo, in seat order.
    public let players: [PlayerInfo]
    public private(set) var state: Sketch.State
    /// My wrong typed guesses while Mia draws. Every two show one more letter of her word (never all of it).
    public private(set) var wrongGuesses = 0
    /// Points of Mia's drawing sent so far, by stroke.
    private var miaProgress: (stroke: Int, point: Int) = (0, 0)
    /// The round in which Theo last made his wrong guess.
    private var theoGuessedInRound: Int?

    /// `me`: this phone's player (a plain "You" in a preview).
    public init(me: PlayerInfo) {
        var you = me
        you.isBot = false
        let colours = (0..<PlayerPalette.count).filter { $0 != you.colorIndex }
        players = [
            you,
            PlayerInfo(id: Self.mia, name: "Mia", avatar: "cat.fill", colorIndex: colours[0]),
            PlayerInfo(id: Self.theo, name: "Theo", avatar: "dog.fill", colorIndex: colours[1]),
        ]
        self.me = you.id
        var state = Sketch.initialState(players: players, seed: 2_024)
        // I draw first, then Mia (each draws twice with three players, as in a real game).
        let laps = Sketch.Rules.laps(players: players.count)
        state.order = Array(repeating: [you.id, Self.mia, Self.theo], count: laps).flatMap { $0 }
        self.state = state
    }

    // MARK: - Views

    public var publicView: Sketch.PublicView { Sketch.publicView(state) }
    public var privateView: Sketch.PrivateView { Sketch.privateView(state, for: me) }
    public var phase: Sketch.Phase { state.phase }
    public var drawer: PlayerID? { Sketch.currentDrawer(state) }
    /// 0 while I draw, 1 while Mia draws.
    public var roundIndex: Int { state.roundIndex }
    public var hasSolves: Bool { !state.solves.isEmpty }
    public var iHaveSolved: Bool { state.solves.contains { $0.player == me } }

    // MARK: - What I do

    /// Plays my action by the real rules (throws as a host would reject it) and returns the lesson steps it did.
    public mutating func play(_ action: Sketch.Action) throws -> [String] {
        _ = try Sketch.reduce(&state, .action(action, from: me))
        switch action {
        case .choose: return [Step.pickWord]
        case let .ink(chunk): return chunk.ends ? [Step.draw] : []
        case .undo, .clear: return [Step.undo]
        case .award: return [Step.saidIt]
        case .next: return [Step.next]
        case .guess:
            if iHaveSolved { return [Step.guess] }
            wrongGuesses += 1
            showLetters()
            return []
        case .revoke, .giveUp: return []
        }
    }

    /// A letter of the word for every two wrong guesses, always leaving at least one hidden.
    private mutating func showLetters() {
        guard state.phase == .drawing, let word = state.word?.word else { return }
        let letters = GuessMatcher.letterIndices(word)
        state.hintPlan = letters
        state.hintsShown = max(state.hintsShown, min(wrongGuesses / 2, max(letters.count - 1, 0)))
    }

    // MARK: - What the others do

    private var guessers: [PlayerID] { Sketch.guessers(state) }
    private var bots: [PlayerID] { [Self.mia, Self.theo] }

    /// Theo types a wrong guess, once a round, while someone else draws and before he has it.
    public mutating func theoGuessesWrong() {
        guard state.phase == .drawing, theoGuessedInRound != state.roundIndex, let word = state.word?.word,
              guessers.contains(Self.theo), !state.solves.contains(where: { $0.player == Self.theo }) else { return }
        theoGuessedInRound = state.roundIndex
        guard let guess = Self.theosGuesses.first(where: { GuessMatcher.match($0, word: word) == .wrong }) else { return }
        _ = try? Sketch.reduce(&state, .action(.guess(guess), from: Self.theo))
    }

    /// Mia and Theo, whichever are guessing and haven't got it, type the word. Once everyone has it the round ends.
    public mutating func othersGetIt() {
        guard state.phase == .drawing, let word = state.word?.word else { return }
        for bot in bots where guessers.contains(bot) && !state.solves.contains(where: { $0.player == bot }) {
            _ = try? Sketch.reduce(&state, .action(.guess(word), from: bot))
            guard state.phase == .drawing else { return }
        }
    }

    /// Mia and Theo tap Next on the reveal.
    public mutating func othersReady() {
        guard state.phase == .reveal else { return }
        for bot in bots where !state.ready.contains(bot) {
            _ = try? Sketch.reduce(&state, .action(.next, from: bot))
            guard state.phase == .reveal else { return }
        }
    }

    /// Mia picks her word when it's her turn.
    public mutating func miaChooses() {
        guard state.phase == .choosing, drawer == Self.mia, !state.options.isEmpty else { return }
        state.options[0] = Self.miasWord
        _ = try? Sketch.reduce(&state, .action(.choose(0), from: Self.mia))
    }

    /// The next few points of Mia's drawing. False once it is all on the page (or it isn't her turn).
    public mutating func miaDrawsMore(points: Int = 6) -> Bool {
        guard state.phase == .drawing, drawer == Self.mia else { return false }
        let drawing = Self.sunDrawing
        guard drawing.indices.contains(miaProgress.stroke) else { return false }
        let stroke = drawing[miaProgress.stroke]
        let start = miaProgress.point
        let end = min(start + max(points, 1), stroke.points.count)
        let ends = end == stroke.points.count
        let id = start == 0 ? state.page.lastStrokeID + 1 : (state.page.liveStrokeID ?? state.page.lastStrokeID)
        let chunk = StrokeChunk(strokeID: id, ink: stroke.ink, brush: stroke.brush,
                                points: stroke.points[start..<end].map { SketchCanvas.quantise(x: $0.x, y: $0.y) },
                                ends: ends)
        _ = try? Sketch.reduce(&state, .action(.ink(chunk), from: Self.mia))
        miaProgress = ends ? (miaProgress.stroke + 1, 0) : (miaProgress.stroke, end)
        return drawing.indices.contains(miaProgress.stroke)
    }

    /// Mia's sun: a round face and eight rays, high on the page (with the keyboard up the coach card stands over the
    /// lower part).
    static let sunDrawing: [(ink: SketchInk, brush: SketchBrush, points: [(x: Double, y: Double)])] = {
        let centre = (x: 0.5, y: 0.3)
        let circle = (0...40).map { i -> (x: Double, y: Double) in
            let a = Double(i) / 40 * 2 * .pi
            return (centre.x + 0.15 * cos(a), centre.y + 0.15 * sin(a))
        }
        let rays = (0..<8).map { i -> [(x: Double, y: Double)] in
            let a = Double(i) / 8 * 2 * .pi + .pi / 8
            return [0.21, 0.25, 0.29].map { r in (centre.x + r * cos(a), centre.y + r * sin(a)) }
        }
        return [(SketchInk.orange, SketchBrush.thick, circle)] + rays.map { (SketchInk.orange, SketchBrush.medium, $0) }
    }()
}
