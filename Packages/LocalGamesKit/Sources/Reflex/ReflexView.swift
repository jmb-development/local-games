import Foundation
import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension Reflex: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Reflex>) -> some View {
        ReflexView(context: context)
    }
    #endif
}

#if os(iOS)
/// The Reflex screen: player strip, round header with a countdown and a "what now" banner on top; the current
/// phase (intro card, micro-game, results, final scores) fills the rest on a backdrop in the micro-game's color.
/// Rejected actions are toasted globally by `SessionContainerView`, so this view never shows `lastError`.
struct ReflexView: View {
    let context: GameViewContext<Reflex>
    /// When the current round went live on this screen (system uptime), so answers carry the reaction time
    /// this device measured (`Action.timed`) and nobody's network delay counts against them.
    @State private var liveAt: Double?

    var body: some View {
        let view = context.publicView
        let status = context.privateView.status
        GameScaffold {
            ReflexHeader(view: view, status: status, players: context.players, me: context.me)
        } table: {
            phaseContent(view, status: status)
                .id(contentKey(view))
                .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity),
                                        removal: .opacity))
                // Once I've answered, the round's (now disabled) tiles step up to make room for the outcome chip,
                // so it never sits on top of an answer. Green Light's full-screen button keeps its size.
                .padding(.bottom, showsOutcomeChip(view, status) && !isFullBleed(view) ? 64 : 0)
                .overlay(alignment: .bottom) {
                    if showsOutcomeChip(view, status) {
                        ReflexOutcomeChip(status: status, game: view.game)
                            .padding(.bottom, 24)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 16)
                // Green Light's card runs down to the home indicator (the whole screen is the button).
                .padding(.bottom, isFullBleed(view) ? 0 : 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { ReflexBackdrop(game: view.game, phase: view.phase, isLive: view.isLive) }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: contentKey(view))
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: status)
        .onChange(of: view.stage, initial: true) {
            let now = context.publicView
            liveAt = now.phase == .play && now.isLive ? ProcessInfo.processInfo.systemUptime : nil
        }
    }

    /// Sends an answer stamped with my reaction time; untimed while not live (a red-light tap is simply out).
    private func answer(_ action: Reflex.Action) {
        guard let liveAt else { return context.send(action) }
        context.send(.timed(action, reaction: ProcessInfo.processInfo.systemUptime - liveAt))
    }

    private func showsOutcomeChip(_ view: Reflex.PublicView, _ status: Reflex.RoundStatus) -> Bool {
        view.phase == .play && status != .waiting
    }

    private func isFullBleed(_ view: Reflex.PublicView) -> Bool {
        view.phase == .play && view.game == .greenLight
    }

    /// Identity of the main content: a new round or phase swaps the whole card with a transition.
    private func contentKey(_ view: Reflex.PublicView) -> String {
        "\(view.round)-\(view.phase.rawValue)"
    }

    @ViewBuilder
    private func phaseContent(_ view: Reflex.PublicView, status: Reflex.RoundStatus) -> some View {
        switch view.phase {
        case .intro:
            ReflexIntroCard(game: view.game, round: view.round, totalRounds: view.totalRounds)
        case .play:
            playContent(view, status: status)
        case .results:
            ReflexResultsView(view: view, players: context.players, me: context.me)
        case .finished:
            ReflexFinalView(view: view, players: context.players, me: context.me)
        }
    }

    @ViewBuilder
    private func playContent(_ view: Reflex.PublicView, status: Reflex.RoundStatus) -> some View {
        switch view.challenge {
        case .greenLight?:
            ReflexGreenLightView(isLive: view.isLive, status: status) { answer(.tap) }
        case let .oddOneOut(grid)?:
            ReflexOddOneOutView(grid: grid, status: status) { answer(.choose($0)) }
        case let .quickMath(question, options, _)?:
            ReflexQuickMathView(question: question, options: options, status: status) { answer(.choose($0)) }
        case let .colourWord(card)?:
            ReflexColorWordView(card: card, status: status) { answer(.choose($0)) }
        case .tapFrenzy?:
            ReflexTapFrenzyView(isLive: view.isLive,
                                duration: view.phaseDuration ?? Reflex.MicroGame.tapFrenzy.playSeconds,
                                confirmed: context.privateView.taps) {
                context.send(.tapProgress($0))
            }
        case let .simon(sequence)?:
            ReflexSimonView(sequence: sequence, isLive: view.isLive, status: status) {
                answer(.sequence($0))
            }
        case nil:
            ProgressView()
                .controlSize(.large)
        }
    }
}

/// Full-screen wash in the micro-game's color (red/green for Green Light), over the app background.
struct ReflexBackdrop: View {
    let game: Reflex.MicroGame
    let phase: Reflex.Phase
    let isLive: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let index: Int = {
            if game == .greenLight && phase == .play { return isLive ? 2 : 0 }
            return phase == .finished ? 3 : game.paletteIndex
        }()
        let strength = colorScheme == .dark ? 0.38 : 0.28
        LinearGradient(colors: [Color(paletteIndex: index).opacity(strength),
                                Color(paletteIndex: index + 3).opacity(strength * 0.6),
                                Color(paletteIndex: index).opacity(strength * 0.4)],
                       startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.4), value: index)
    }
}

/// Big floating chip once I'm done this round: "1st!" with a crown or check, or "Out this round" with an xmark.
struct ReflexOutcomeChip: View {
    let status: Reflex.RoundStatus
    let game: Reflex.MicroGame

    var body: some View {
        let chip = content
        Label(chip.text, systemImage: chip.symbol)
            .font(.title2.weight(.heavy))
            .fontDesign(.rounded)
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .glassEffect(.regular.tint(Color(paletteIndex: chip.colorIndex)), in: .capsule)
            .symbolEffect(.bounce, value: chip.text)
            .accessibilityElement(children: .combine)
    }

    private var content: (text: String, symbol: String, colorIndex: Int) {
        switch status {
        case let .answered(place):
            return ("\(StandingsFormatter.ordinal(place))!", place == 1 ? "crown.fill" : "checkmark.circle.fill", 2)
        case .out:
            return (game == .greenLight ? "Too early!" : "Out this round", "xmark.circle.fill", 0)
        case .waiting:
            return ("", "hourglass", 1)
        }
    }
}
#endif
