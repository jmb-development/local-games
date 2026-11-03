import Foundation
import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension PartyBoard: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<PartyBoard>) -> some View {
        PartyBoardView(context: context)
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
                } table: {
                    table(view)
                }
            }
        }
        .background { PartyBackdrop(phase: view.phase, kind: view.mini?.kind) }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: section(view.phase))
        .sensoryFeedback(.impact(weight: .medium), trigger: view.turn == context.me && view.phase == .roll)
        .gameOrientation(orientation)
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

/// Round counter, what's happening, and the countdown.
struct PartyHeader: View {
    let view: PartyBoard.PublicView
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        HStack(spacing: 8) {
            Text("Round \(view.round)/\(view.totalRounds)")
                .font(.subheadline.weight(.heavy))
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: .capsule)
            HStack(spacing: 6) {
                if let t = turnPlayer {
                    PlayerAvatarView(player: partyPlayer(t, in: players), size: 30, isHighlighted: t == me)
                        .transition(.scale.combined(with: .opacity))
                        .id(t)
                }
                TurnBanner(text: status, isMyTurn: isMine, tint: AppTheme.Accent.terracotta, systemImage: symbol)
            }
            .frame(maxWidth: .infinity)
            .animation(.snappy, value: turnPlayer)
            if let s = view.secs, showsTimer {
                SecondsChip(seconds: s)
            }
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 12)
    }

    private var isMine: Bool {
        switch view.phase {
        case .roll, .fork, .duel: return view.turn == me
        case .bakeOff: return true
        default: return false
        }
    }

    private var showsTimer: Bool {
        switch view.phase {
        case .roll, .fork, .duel: return view.turn == me
        case .bakeOff, .miniPlay: return true
        default: return false
        }
    }

    /// Whose character the banner shows: the player taking a board turn.
    private var turnPlayer: PlayerID? {
        switch view.phase {
        case .roll, .moving, .fork, .duel, .event: return view.turn
        default: return nil
        }
    }

    private var turnName: String {
        guard let t = view.turn else { return "" }
        return t == me ? "You" : partyPlayer(t, in: players).name
    }

    private var status: String {
        switch view.phase {
        case .roll: return view.turn == me ? "Your turn: roll the die!" : "\(turnName) is rolling"
        case .moving: return view.turn == me ? "You are moving" : "\(turnName) is moving"
        case .fork: return view.turn == me ? "Pick a path!" : "\(turnName) is picking a path"
        case .duel: return view.turn == me ? "Pick a rival!" : "\(turnName) is picking a rival"
        case .event:
            return view.note?.phrased(for: me) { id in players.first { $0.id == id }?.name }.title ?? "…"
        case .miniIntro: return "Minigame time!"
        case .miniPlay: return view.mini?.kind.title ?? "Go!"
        case .miniResults: return "Minigame results"
        case .bakeOff: return view.bake?.isGrand == true ? "Grand Bake-off!" : "Bake-off!"
        case .bakeResults: return "Bake-off results"
        case .awards: return "Awards"
        case .finished: return "Game over"
        }
    }

    private var symbol: String {
        switch view.phase {
        case .roll, .moving: return "dice.fill"
        case .fork: return "arrow.triangle.branch"
        case .duel: return SpaceKind.duel.symbol
        case .event: return view.note?.symbol ?? "sparkles"
        case .miniIntro, .miniPlay, .miniResults: return view.mini?.kind.symbol ?? "gamecontroller.fill"
        case .bakeOff, .bakeResults: return "birthday.cake.fill"
        case .awards, .finished: return "trophy.fill"
        }
    }
}

/// A warm wash behind everything; minigames tint it with their colour.
struct PartyBackdrop: View {
    let phase: PartyBoard.Phase
    let kind: MinigameKind?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let strength = colorScheme == .dark ? 0.34 : 0.24
        let tint: Color = {
            switch phase {
            case .miniIntro, .miniPlay, .miniResults: return Color(paletteIndex: kind?.paletteIndex ?? 5)
            case .bakeOff, .bakeResults: return Color(paletteIndex: 7)
            case .awards, .finished: return PartyColors.gold
            default: return KitchenPalette.wall.color
            }
        }()
        LinearGradient(colors: [tint.opacity(strength), tint.opacity(strength * 0.4)], startPoint: .top,
                       endPoint: .bottom)
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.5), value: tint)
    }
}
#endif
