import Foundation
import GameCore
import AppUI

/// Learn's pretend round of Who Said It? (`LessonCatalog.whoSaidIt`), played on this phone alone: the real rules run
/// here with two made-up players, Mia and Theo, and no session, no network and no clock (the lesson waits for the
/// player, so the timers never run down). They vote, write, guess and tap Next when the lesson gets to them.
///
/// A value type with the rules in it, tested on Linux; `WhoSaidItLessonDemo` shows it through the real screen and
/// decides when the others move.
public struct WhoSaidItLessonRound: Sendable {
    public typealias Step = LessonCatalog.WhoSaidItStep

    public static let mia = PlayerID("lesson-mia")
    public static let theo = PlayerID("lesson-theo")
    /// Answers for when the prompt's quick picks are used up (never, with its three and two writers; a backstop).
    static let spareAnswers = ["Honestly, no idea", "I'll tell you later"]
    /// How Mia and Theo vote.
    static let votes: [PlayerID: WhoSaidIt.Pack] = [mia: .family, theo: .catchUp]

    public let me: PlayerID
    /// Me, Mia and Theo, in seat order.
    public let players: [PlayerInfo]
    public private(set) var state: WhoSaidIt.State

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
        state = WhoSaidIt.initialState(players: players, seed: 2_024)
    }

    // MARK: - Views

    public var publicView: WhoSaidIt.PublicView { WhoSaidIt.publicView(state) }
    public var privateView: WhoSaidIt.PrivateView { WhoSaidIt.privateView(state, for: me) }
    public var phase: WhoSaidIt.Phase { state.phase }
    /// 1 for the first answer revealed (0 outside the reveals).
    public var revealNumber: Int { state.phase == .reveal ? state.answerIndex + 1 : 0 }

    // MARK: - What I do

    /// Plays my action by the real rules (throws as a host would reject it) and returns the lesson steps it did.
    public mutating func play(_ action: WhoSaidIt.Action) throws -> [String] {
        try WhoSaidIt.validate(action, from: me, in: state)
        // Mia or Theo wrote the very answer I'm sending (a quick pick both used): they change theirs, so the
        // lesson's reveals aren't a jinx.
        if case let .submit(text) = action { dodge(AnswerText.matchKey(AnswerText.sanitize(text))) }
        let phase = state.phase
        _ = try WhoSaidIt.reduce(&state, .action(action, from: me))
        switch action {
        case .votePack: return [Step.pack]
        case .submit, .pass: return [Step.write]
        case .guess:
            // Done once every card I didn't write has a pick (guessing may already be over).
            return phase == .guessing && (state.phase != .guessing || WhoSaidIt.finishedGuessing(me, state))
                ? [Step.guess] : []
        case .ready: return phase == .reveal ? [Step.next] : []
        }
    }

    // MARK: - What the others do

    private var bots: [PlayerID] { [Self.mia, Self.theo] }

    /// One of the others does what this phase asks of them (votes, writes, guesses every card), the next one each
    /// call. False when they have all done it (or there is nothing for them to do now).
    public mutating func nextOtherActs() -> Bool {
        switch state.phase {
        case .packVote:
            guard let bot = bots.first(where: { state.packVotes[$0] == nil }) else { return false }
            _ = try? WhoSaidIt.reduce(&state, .action(.votePack(Self.votes[bot] ?? .mix), from: bot))
            return true
        case .writing:
            guard let bot = bots.first(where: { state.written[$0] == nil && !state.passed.contains($0) }) else {
                return false
            }
            _ = try? WhoSaidIt.reduce(&state, .action(.submit(freshAnswer()), from: bot))
            return true
        case .guessing:
            guard let bot = bots.first(where: { !WhoSaidIt.finishedGuessing($0, state) }) else { return false }
            for card in WhoSaidIt.cardsToGuess(for: bot, state) where state.phase == .guessing {
                _ = try? WhoSaidIt.reduce(&state, .action(.guess(answer: card.id, writer: pick(card, by: bot)),
                                                         from: bot))
            }
            return true
        case .reveal, .roundEnd, .gameOver:
            return false
        }
    }

    /// Mia and Theo tap Next on the reveal.
    public mutating func othersReady() {
        guard state.phase == .reveal else { return }
        for bot in bots where !state.ready.contains(bot) {
            _ = try? WhoSaidIt.reduce(&state, .action(.ready, from: bot))
            guard state.phase == .reveal else { return }
        }
    }

    /// Mia reads people well (she picks the writer); Theo always picks someone else, so somebody gets fooled.
    private func pick(_ card: WhoSaidIt.Answer, by bot: PlayerID) -> PlayerID {
        let candidates = state.active.filter { $0 != bot }
        let right = candidates.first { card.authors.contains($0) }
        let wrong = candidates.first { !card.authors.contains($0) }
        return (bot == Self.mia ? right ?? wrong : wrong ?? right) ?? candidates[0]
    }

    /// A quick pick of this prompt nobody has written yet.
    private func freshAnswer(avoiding extra: String? = nil) -> String {
        var taken = Set(state.written.values.map(AnswerText.matchKey))
        if let extra { taken.insert(extra) }
        let ideas = (WhoSaidIt.currentPrompt(state)?.suggestions ?? []) + Self.spareAnswers
        return ideas.first { !taken.contains(AnswerText.matchKey($0)) } ?? Self.spareAnswers[0]
    }

    /// The others who wrote `key` write something else.
    private mutating func dodge(_ key: String) {
        guard state.phase == .writing, !key.isEmpty else { return }
        for bot in bots where state.written[bot].map(AnswerText.matchKey) == key {
            let answer = freshAnswer(avoiding: key)
            _ = try? WhoSaidIt.reduce(&state, .action(.submit(answer), from: bot))
        }
    }
}
