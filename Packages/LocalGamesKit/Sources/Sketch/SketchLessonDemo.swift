#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// Learn's walk-through for Sketch: the real Sketch screen over a pretend round on this phone alone
// (`SketchLessonRound`). The player's taps go to the round's rules instead of a host; Mia and Theo move when the
// lesson gets to them. Each step is reported done through `\.gameHints` (`LessonCatalog.sketch`).

extension Sketch: LessonDemoGame {
    @MainActor public static func makeLessonDemo() -> some View {
        SketchLessonDemo()
    }
}

/// Seats this phone's player (`\.lessonPlayer`) in the pretend round.
struct SketchLessonDemo: View {
    @Environment(\.lessonPlayer) private var player

    var body: some View {
        SketchLessonStage(me: player ?? PlayerInfo(id: PlayerID("lesson-you"), name: "You", colorIndex: 0))
    }
}

private struct SketchLessonStage: View {
    @State private var model: SketchLessonModel
    @Environment(\.gameHints) private var hints

    init(me: PlayerInfo) {
        _model = State(initialValue: SketchLessonModel(me: me))
    }

    var body: some View {
        let view = model.context.publicView
        let step = hints?.lessonStep?.id
        SketchView(context: model.context)
            .gameOrientation(.portrait)
            // The coach card's place when the screen marks none (picking a word): at the bottom, clear of the
            // words and the top bar. A slot the screen marks (above the tray, the guess box) comes after and wins.
            .background(alignment: .bottom) {
                Color.clear.frame(height: 1).gameHintSlot(.above)
            }
            .onAppear { model.hints = hints }
            .onChange(of: step, initial: true) { _, id in model.stepCameUp(id) }
            .task(id: StageKey(serial: view.phaseSerial, step: step, solved: view.solved.count)) {
                await model.stage(step: step)
            }
    }

    private struct StageKey: Hashable {
        var serial: Int
        var step: String?
        var solved: Int
    }
}

/// Runs the pretend round: my actions through the real rules, the others' moves on cue, the steps reported done.
@MainActor
final class SketchLessonModel {
    private typealias Step = LessonCatalog.SketchStep
    private var round: SketchLessonRound
    let context: GameViewContext<Sketch>
    weak var hints: GameHints?
    /// Steps already done, so one done ahead of its turn ticks as soon as it comes up.
    private var done: Set<String> = []

    init(me: PlayerInfo) {
        let round = SketchLessonRound(me: me)
        self.round = round
        context = GameViewContext(me: round.me, players: round.players, isHost: true,
                                  publicView: round.publicView, privateView: round.privateView)
        context.sendAction = { [weak self] data in self?.receive(data) }
    }

    private func receive(_ data: Data) {
        guard let action = try? GameCoding.decode(Sketch.Action.self, from: data) else { return }
        do {
            var steps = try round.play(action)
            // Giving up on my word skips the rest of my turn (nothing left to draw or award).
            if case .giveUp = action { steps = [Step.draw, Step.undo, Step.saidIt] }
            push()
            report(steps)
        } catch {
            context.actionRejected((error as? GameError)?.message ?? "\(error)")
        }
    }

    private func push() {
        _ = try? context.receive(publicView: GameCoding.encode(round.publicView),
                                 privateView: GameCoding.encode(round.privateView))
    }

    private func report(_ steps: [String]) {
        for id in steps {
            done.insert(id)
            hints?.complete(id)
        }
    }

    func stepCameUp(_ id: String?) {
        if let id, done.contains(id) { hints?.complete(id) }
    }

    /// The others' moves for this moment of the lesson. Cancelled (and run again) whenever the phase, the step
    /// or who has got the word changes; every move checks it is still due, so a re-run picks up where it was.
    func stage(step: String?) async {
        let now = Self.index(of: step)
        let mine = round.drawer == round.me
        switch round.phase {
        case .drawing where mine:
            if round.hasSolves, now >= Self.index(of: Step.saidIt) {
                // I've tapped who said it (and the lesson is there): the other one types it and the round ends.
                guard await pause(1.6) else { return }
                round.othersGetIt()
                push()
            } else if now >= Self.index(of: Step.undo) {
                // Theo's wrong guess shows in the guesses line while I fix my drawing.
                guard await pause(1.2) else { return }
                round.theoGuessesWrong()
                push()
            }
        case .reveal where round.roundIndex == 0:
            round.othersReady()
            push()
        case .choosing where round.drawer == SketchLessonRound.mia:
            guard await pause(1.5) else { return }
            round.miaChooses()
            push()
        case .drawing:
            while round.miaDrawsMore() {
                push()
                guard await pause(0.12) else { return }
            }
            push()
            if !round.iHaveSolved {
                guard await pause(1.5) else { return }
                round.theoGuessesWrong()
                push()
            } else {
                guard await pause(1.4) else { return }
                round.othersGetIt()
                push()
            }
        default:
            // Mia's reveal waits: nobody else taps Next, so the lesson's last steps read over it.
            break
        }
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }

    /// Where `id` is in the lesson; past the end once it is over.
    private static func index(of id: String?) -> Int {
        id.flatMap { id in LessonCatalog.sketch.firstIndex { $0.id == id } } ?? LessonCatalog.sketch.count
    }
}
#endif
