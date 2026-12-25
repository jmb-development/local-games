#if DEBUG
import GameCore

/// Every seat plays itself for screenshots (`-LGDebugScreen watch:sketch`): the drawer draws a sun a stroke at a time,
/// the others guess wrong once, then the round is given up and everyone goes on.
extension Sketch: DebugDemoGame {
    public static func makeDebugPlayer(me: PlayerID, players: [PlayerInfo]) -> ScriptedBot<Sketch> {
        let seat = players.firstIndex { $0.id == me } ?? 0
        let guesses = ["a ball", "pizza", "a flower", "a wheel"]
        let guess = guesses[seat % guesses.count]
        return ScriptedBot { context in
            let mine = context.privateView, table = context.publicView
            switch table.phase {
            case .choosing:
                return mine.isDrawer ? BotDecision(actions: [.choose(0)], delay: 4) : .wait
            case .drawing where mine.isDrawer:
                let sheet = Sheet(table, mine), drawing = SketchLessonRound.sunDrawing
                guard sheet.strokes.count < drawing.count else { return BotDecision(actions: [.giveUp], delay: 12) }
                let next = drawing[sheet.strokes.count]
                let points = next.points.map { SketchCanvas.quantise(x: $0.x, y: $0.y) }
                return BotDecision(actions: [.ink(StrokeChunk(strokeID: sheet.lastStrokeID + 1, ink: next.ink,
                                                              brush: next.brush, points: points, ends: true))], delay: 0.6)
            case .drawing:
                let guessed = table.feed.contains { $0.player == me }
                return guessed ? .wait : BotDecision(actions: [.guess(guess)], delay: 3 + Double(seat))
            case .reveal:
                return table.ready.contains(me) ? .wait : BotDecision(actions: [.next], delay: 10)
            case .gameOver:
                return .wait
            }
        }
    }
}
#endif
