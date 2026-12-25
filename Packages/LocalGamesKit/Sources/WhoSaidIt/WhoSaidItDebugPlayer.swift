#if DEBUG
import GameCore

/// Every seat plays itself for screenshots (`-LGDebugScreen watch:who-said-it`): about ten seconds a phase.
extension WhoSaidIt: DebugDemoGame {
    public static func makeDebugPlayer(me: PlayerID, players: [PlayerInfo]) -> ScriptedBot<WhoSaidIt> {
        let seat = players.firstIndex { $0.id == me } ?? 0
        let answers = ["Grandma's dumplings", "A burnt grilled cheese", "Pancakes for dinner", "The last slice of pizza"]
        let answer = answers[seat % answers.count]
        return ScriptedBot { context in
            let mine = context.privateView, table = context.publicView
            guard mine.isPlaying else { return .wait }
            switch table.phase {
            case .packVote:
                return mine.packVote == nil ? BotDecision(actions: [.votePack(.catchUp)], delay: 1) : .wait
            case .writing:
                return mine.myAnswer == nil ? BotDecision(actions: [.submit(answer)], delay: 10) : .wait
            case .guessing:
                let done = Set(mine.myPicks.map(\.answer)).union(mine.myCards)
                let others = table.active.filter { $0 != me }
                let guesses = table.cards.filter { !done.contains($0.id) && !others.isEmpty }
                    .map { WhoSaidIt.Action.guess(answer: $0.id, writer: others[$0.id % others.count]) }
                return BotDecision(actions: guesses, delay: 10)
            case .reveal, .roundEnd:
                return mine.isReady ? .wait : BotDecision(actions: [.ready], delay: 10)
            case .gameOver:
                return .wait
            }
        }
    }
}
#endif
