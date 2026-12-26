import Foundation
import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension PartyBoard: GameUI {
    #if os(iOS)
    @MainActor @ViewBuilder public static func makeView(_ context: GameViewContext<PartyBoard>) -> some View {
        PartyBoardView(context: context)
    }
    #endif
}

#if os(iOS)
/// Placemat Party on one phone: the kitchen the board is laid out in, and the minigame everyone plays after each round.
/// Upright all the way through.
struct PartyBoardView: View {
    let context: GameViewContext<PartyBoard>
    /// The 3D view everything is shown in, and where it is on the screen. (These inits are trivial: the defaults are
    /// re-evaluated on parent updates.)
    @State private var stage = PartyStage()
    @State private var stageFrame: CGRect = .zero
    /// The 3D board, built once for the match and shown again after every minigame. (Its entities come lazily.)
    @State private var scene = MatchScene()
    /// Learn: the steps this screen reports (`lessonReports`).
    @Environment(\.gameHints) private var hints

    var body: some View {
        let view = context.publicView
        ZStack {
            PartyStageView(stage: stage)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stageFrame = $0 }
                .ignoresSafeArea()
            if view.phase.isBoard || view.phase == .finished {
                BoardScreen(context: context, stage: stage, stageFrame: stageFrame, scene: scene).transition(.opacity)
            } else if let mini = view.mini {
                MinigameScreen(context: context, stage: stage, stageFrame: stageFrame, panel: mini).id(mini.seq).transition(.opacity)
            }
        }
        .background { KitchenPalette.wall.color.ignoresSafeArea() }
        .animation(.easeInOut(duration: 0.35), value: view.phase.isBoard)
        .sensoryFeedback(.impact(weight: .medium), trigger: view.turn == context.me && view.phase == .roll)
        .gameOrientation(.portrait)
        // Learn: the coach card waits while a minigame plays, and the watched steps are reported as they happen.
        .lessonCoachHidden(view.hidesLessonCoach)
        .onChange(of: LessonReports(step: hints?.lessonStep?.id, done: view.lessonReports(me: context.me)), initial: true) { _, reports in
            guard reports.step != nil else { return }
            for id in reports.done { hints?.complete(id) }
        }
    }

    private struct LessonReports: Equatable {
        var step: String?
        var done: [String]
    }
}
#endif
