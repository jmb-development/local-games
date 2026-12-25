import Foundation
import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension PartyBoard: GameUI {
    #if os(iOS)
    @MainActor @ViewBuilder public static func makeView(_ context: GameViewContext<PartyBoard>) -> some View {
        #if DEBUG
        if let shot = StageShot.requested {
            StageShotView(shot: shot, players: context.players, me: context.me)
        } else {
            PartyBoardView(context: context)
        }
        #else
        PartyBoardView(context: context)
        #endif
    }
    #endif
}

#if os(iOS)
/// The whole Placemat Party screen. Top: the score strip and a round/phase header. Middle: the tabletop board,
/// or the current minigame, bake-off or awards. Bottom (Liquid Glass bar): what I can do now (roll, pick a path,
/// pick a rival) or my secret recipe while others play.
///
/// The stick minigames (`MinigameKind.prefersLandscape`) turn the phone sideways from their intro card to the
/// end of play: the strip and header give way to the whole screen, with only the minigame clock in the top-trailing
/// corner. The results come back upright.
struct PartyBoardView: View {
    let context: GameViewContext<PartyBoard>
    /// The 3D board, built once for the whole match and shown again after every minigame and bake-off.
    /// (`Board3DScene.init` is trivial: this default is re-evaluated on parent updates; entities come lazily.)
    @State private var boardScene = Board3DScene()
    /// Learn: the steps this screen reports (`lessonReports`).
    @Environment(\.gameHints) private var hints

    var body: some View {
        let view = context.publicView
        let orientation = PartyBoard.screenOrientation(phase: view.phase, mini: view.mini?.kind)
        Group {
            if section(view.phase) == 0 {
                BoardStage(context: context, scene: boardScene)
                    .transition(.opacity)
            } else if orientation.isLandscape {
                table(view)
                    .overlay(alignment: .topTrailing) {
                        if view.phase == .miniPlay, let s = view.secs {
                            SecondsChip(seconds: s)
                                .padding(.top, 6)
                                .padding(.trailing, 8)
                                .transition(.opacity)
                        }
                    }
            } else {
                GameScaffold {
                    VStack(spacing: 4) {
                        PartyStrip(seats: view.seats, players: context.players, turn: view.turn, me: context.me)
                        PartyHeader(view: view, players: context.players, me: context.me)
                    }
                    // On an iPad the strip and header keep to a readable width (no change on a phone).
                    .readableColumn()
                } table: {
                    table(view)
                }
            }
        }
        .background { PartyBackdrop(phase: view.phase, kind: view.mini?.kind) }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: section(view.phase))
        .sensoryFeedback(.impact(weight: .medium), trigger: view.turn == context.me && view.phase == .roll)
        .gameOrientation(orientation)
        // Learn: the coach card waits while a minigame plays, and the watched steps are reported as they happen.
        .lessonCoachHidden(view.hidesLessonCoach)
        .onChange(of: LessonReports(step: hints?.lessonStep?.id, done: view.lessonReports(me: context.me)),
                  initial: true) { _, reports in
            guard reports.step != nil else { return }
            for id in reports.done { hints?.complete(id) }
        }
    }

    private struct LessonReports: Equatable {
        var step: String?
        var done: [String]
    }

    private func table(_ view: PartyBoard.PublicView) -> some View {
        content(view)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .id(section(view.phase))
    }

    @ViewBuilder
    private func content(_ view: PartyBoard.PublicView) -> some View {
        switch view.phase {
        case .roll, .moving, .fork, .duel, .event:
            BoardStage(context: context, scene: boardScene)
        case .miniIntro, .miniPlay, .miniResults:
            MinigameScreen(context: context)
        case .bakeOff, .bakeResults:
            BakeOffScreen(context: context)
        case .awards, .finished:
            AwardsScreen(view: view, players: context.players, me: context.me)
        }
    }

    /// Phases that share a screen keep their identity (so the board doesn't rebuild every turn).
    private func section(_ phase: PartyBoard.Phase) -> Int {
        switch phase {
        case .roll, .moving, .fork, .duel, .event: return 0
        case .miniIntro, .miniPlay, .miniResults: return 1
        case .bakeOff, .bakeResults: return 2
        case .awards, .finished: return 3
        }
    }

}

/// Round counter, what's happening, and the countdown (the minigame, bake-off and awards screens; the board has
/// its own solid `BoardStatusRow`).
struct PartyHeader: View {
    let view: PartyBoard.PublicView
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        HStack(spacing: 8) {
            Text("Round \(view.round)/\(view.totalRounds)")
                .font(.subheadline.weight(.heavy))
                .monospacedDigit()
                .foregroundStyle(AppTheme.Ink.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .hudSolid()
            HStack(spacing: 6) {
                if let t = view.boardTurn {
                    PlayerAvatarView(player: partyPlayer(t, in: players), size: 30, isHighlighted: t == me)
                        .transition(.scale.combined(with: .opacity))
                        .id(t)
                }
                TurnBanner(text: view.statusLine(me: me, players: players), isMyTurn: view.isMyMove(me),
                           tint: AppTheme.Accent.boxRed, systemImage: view.statusSymbol)
            }
            .frame(maxWidth: .infinity)
            .animation(.snappy, value: view.boardTurn)
            if let s = view.secs, view.showsClock(me) {
                SecondsChip(seconds: s)
            }
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 12)
    }
}

/// The status lines the headers show, phrased for one phone.
extension PartyBoard.PublicView {
    /// Whether this phone has a decision to make now.
    func isMyMove(_ me: PlayerID) -> Bool {
        switch phase {
        case .roll, .fork, .duel: return turn == me
        case .bakeOff: return true
        default: return false
        }
    }

    /// Whether the countdown shows (only while it is ticking for me, or for everyone in a timed game).
    func showsClock(_ me: PlayerID) -> Bool {
        switch phase {
        case .roll, .fork, .duel: return turn == me
        case .bakeOff, .miniPlay: return true
        default: return false
        }
    }

    /// Whose character the status shows: the player taking a board turn.
    var boardTurn: PlayerID? {
        switch phase {
        case .roll, .moving, .fork, .duel, .event: return turn
        default: return nil
        }
    }

    func statusLine(me: PlayerID, players: [PlayerInfo]) -> String {
        let name: String = {
            guard let t = turn else { return "" }
            return t == me ? "You" : partyPlayer(t, in: players).name
        }()
        switch phase {
        case .roll: return turn == me ? "Your turn: roll the die" : "\(name) is rolling"
        case .moving: return turn == me ? "You are moving" : "\(name) is moving"
        case .fork: return turn == me ? "Pick a path" : "\(name) is picking a path"
        case .duel: return turn == me ? "Pick a rival" : "\(name) is picking a rival"
        case .event:
            return note?.phrased(for: me) { id in players.first { $0.id == id }?.name }.title ?? ""
        case .miniIntro: return "Minigame"
        case .miniPlay: return mini?.kind.title ?? "Play"
        case .miniResults: return "Minigame results"
        case .bakeOff: return bake?.isGrand == true ? "Grand Bake-off" : "Bake-off"
        case .bakeResults: return "Bake-off results"
        case .awards: return "Awards"
        case .finished: return "Game over"
        }
    }

    var statusSymbol: String {
        switch phase {
        case .roll, .moving: return "dice.fill"
        case .fork: return "arrow.triangle.branch"
        case .duel: return SpaceKind.duel.symbol
        case .event: return note?.symbol ?? "sparkles"
        case .miniIntro, .miniPlay, .miniResults: return mini?.kind.symbol ?? "gamecontroller.fill"
        case .bakeOff, .bakeResults: return "birthday.cake.fill"
        case .awards, .finished: return "trophy.fill"
        }
    }
}

/// The table behind everything: the warm kitchen base with, for a minigame, the faintest wash of its colour at
/// the top (players own the saturated colours, so a game's colour never floods the screen).
struct PartyBackdrop: View {
    let phase: PartyBoard.Phase
    let kind: MinigameKind?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let strength = colorScheme == .dark ? 0.16 : 0.10
        let tint: Color = {
            switch phase {
            case .miniIntro, .miniPlay, .miniResults: return Color(paletteIndex: kind?.paletteIndex ?? 5)
            case .bakeOff, .bakeResults: return AppTheme.Accent.boxRed
            case .awards, .finished: return PartyColors.gold
            default: return KitchenPalette.wall.color
            }
        }()
        ZStack {
            AppTheme.Surface.base
            LinearGradient(colors: [tint.opacity(strength), tint.opacity(0)], startPoint: .top, endPoint: .center)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.5), value: tint)
    }
}
#endif
