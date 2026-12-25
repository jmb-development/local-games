#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// Learn's walk-through for Who Said It?: the real screen over a pretend round on this phone alone
// (`WhoSaidItLessonRound`). The player's taps go to the round's rules instead of a host; Mia and Theo vote, write,
// guess and tap Next a beat after each phase starts. Each step is reported done through `\.gameHints`
// (`LessonCatalog.whoSaidIt`).

extension WhoSaidIt: LessonDemoGame {
    @MainActor public static func makeLessonDemo() -> some View {
        WhoSaidItLessonDemo()
    }
}

/// Seats this phone's player (`\.lessonPlayer`) in the pretend round.
struct WhoSaidItLessonDemo: View {
    @Environment(\.lessonPlayer) private var player

    var body: some View {
        WhoSaidItLessonStage(me: player ?? PlayerInfo(id: PlayerID("lesson-you"), name: "You", colorIndex: 0))
    }
}

private struct WhoSaidItLessonStage: View {
    @State private var model: WhoSaidItLessonModel
    @Environment(\.gameHints) private var hints

    init(me: PlayerInfo) {
        _model = State(initialValue: WhoSaidItLessonModel(me: me))
    }

    var body: some View {
        let serial = model.context.publicView.phaseSerial
        let step = hints?.lessonStep?.id
        WhoSaidItView(context: model.context)
            .gameOrientation(.portrait)
            // The pack vote's coach card goes at the bottom, clear of the packs. Elsewhere the screen's own place
            // (above the answer box) or the top, where it covers only the players and the status line.
            .background(alignment: .bottom) {
                if model.context.publicView.phase == .packVote {
                    Color.clear.frame(height: 1).gameHintSlot(.above)
                }
            }
            .onAppear { model.hints = hints }
            .onChange(of: step, initial: true) { _, id in model.stepCameUp(id) }
            .task(id: serial) { await model.stage() }
    }
}

/// Runs the pretend round: my actions through the real rules, the others' moves a beat into each phase, the steps
/// reported done.
@MainActor
final class WhoSaidItLessonModel {
    private var round: WhoSaidItLessonRound
    let context: GameViewContext<WhoSaidIt>
    weak var hints: GameHints?
    /// Steps already done, so one done ahead of its turn ticks as soon as it comes up.
    private var done: Set<String> = []

    init(me: PlayerInfo) {
        let round = WhoSaidItLessonRound(me: me)
        self.round = round
        context = GameViewContext(me: round.me, players: round.players, isHost: true,
                                  publicView: round.publicView, privateView: round.privateView)
        context.sendAction = { [weak self] data in self?.receive(data) }
    }

    private func receive(_ data: Data) {
        guard let action = try? GameCoding.decode(WhoSaidIt.Action.self, from: data) else { return }
        do {
            let steps = try round.play(action)
            push()
            for id in steps {
                done.insert(id)
                hints?.complete(id)
            }
        } catch {
            context.actionRejected((error as? GameError)?.message ?? "\(error)")
        }
    }

    private func push() {
        _ = try? context.receive(publicView: GameCoding.encode(round.publicView),
                                 privateView: GameCoding.encode(round.privateView))
    }

    func stepCameUp(_ id: String?) {
        if let id, done.contains(id) { hints?.complete(id) }
    }

    /// The others' moves for this phase, one by one: a vote, an answer, a set of guesses. Cancelled (and run again)
    /// when the phase changes.
    func stage() async {
        switch round.phase {
        case .packVote, .writing, .guessing:
            // Long enough to read the step first; then the "Done" marks come in one at a time.
            let first: Double = round.phase == .writing ? 3 : 1.5
            guard await pause(first) else { return }
            while round.nextOtherActs() {
                push()
                guard await pause(1.4) else { return }
            }
        case .reveal:
            // Mia and Theo are ready at once, so my Next moves on.
            round.othersReady()
            push()
        case .roundEnd, .gameOver:
            // The scores wait: nobody else taps Next, so the lesson's last steps read over them.
            break
        }
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }
}
#endif
