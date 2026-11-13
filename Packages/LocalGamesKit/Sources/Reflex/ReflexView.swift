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
/// The Reflex screen: player strip, round header and a status line on top; below, one wooden board on the kitchen
/// table that every phase is played on (intro card, micro-game, results). Rejected actions are toasted globally by
/// `SessionContainerView`, so this view never shows `lastError`.
///
/// Speed rules (a reaction game lives on them):
/// - Answers fire on touch-down, with the haptic played in the same callback, before anything is sent.
/// - A round's play content appears in the same frame the round goes live (no entrance animation), and the intro
///   card leaves with no fade, so nothing covers the board when the clock starts.
/// - My reaction time is measured on this phone from that frame to the touch and shown at once; the host's
///   verdict (place, out) follows a round trip later.
struct ReflexView: View {
    let context: GameViewContext<Reflex>
    /// When the current round went live on this screen (system uptime), so answers carry the reaction time this
    /// device measured (`Action.timed`) and nobody's network delay counts against them.
    @State private var liveAt: Double?
    /// My reaction time this round, as measured here, shown before the host's verdict arrives.
    @State private var myReaction: Double?
    /// Green Light: when I tapped while the light was still red here, and (once green came) how early that was.
    @State private var earlyAt: Double?
    @State private var earlyBy: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let view = context.publicView
        let status = context.privateView.status
        let myColor = context.players.first { $0.id == context.me }?.colorIndex ?? 0
        let chip = outcomeChip(view, status)
        GameScaffold {
            ReflexHeader(view: view, status: status, players: context.players, me: context.me, myColorIndex: myColor)
        } table: {
            VStack(spacing: AppTheme.Spacing.s) {
                ReflexBoard {
                    phaseContent(view, status: status, myColor: myColor)
                        .id(contentKey(view))
                        .transition(transition(for: view.phase))
                }
                // Once I've answered, the board steps up to make room for the outcome, so it never covers a tile.
                if let chip {
                    ReflexOutcomeChip(text: chip.text, kind: chip.kind)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.bottom, AppTheme.Spacing.xs)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { AppBackground() }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: contentKey(view))
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: chip?.text)
        .onChange(of: view.stage, initial: true) {
            stageChanged(context.publicView)
        }
        .onAppear { ReflexHaptics.prepare() }
    }

    // MARK: - Timing

    private func stageChanged(_ now: Reflex.PublicView) {
        let t = ProcessInfo.processInfo.systemUptime
        if now.phase == .play && now.isLive {
            liveAt = t
            if let earlyAt {
                earlyBy = t - earlyAt
                self.earlyAt = nil
            }
            ReflexHaptics.prepare()
        } else {
            liveAt = nil
        }
        if now.phase != .play {
            myReaction = nil
            earlyAt = nil
        }
        if now.phase == .intro { earlyBy = nil }
    }

    /// Sends an answer stamped with my reaction time; untimed while not live (a red-light tap is simply out).
    private func answer(_ action: Reflex.Action) {
        let t = ProcessInfo.processInfo.systemUptime
        guard let liveAt else {
            context.send(action)
            if context.publicView.game == .greenLight { earlyAt = t }
            return
        }
        context.send(.timed(action, reaction: t - liveAt))
        myReaction = t - liveAt
    }

    // MARK: - Layout

    /// Identity of the board's content: a new round or phase swaps what lies on the board.
    private func contentKey(_ view: Reflex.PublicView) -> String {
        "\(view.round)-\(view.phase.rawValue)"
    }

    /// Cards are set down (a short rise and fade); a round's play content appears at once, and the intro card
    /// leaves at once, so the board is clear the moment the clock starts.
    private func transition(for phase: Reflex.Phase) -> AnyTransition {
        let setDown: AnyTransition = reduceMotion
            ? .opacity
            : .opacity.combined(with: .offset(y: AppTheme.Motion.entranceRise)).combined(with: .scale(scale: 0.98))
        switch phase {
        case .intro:
            return .asymmetric(insertion: setDown, removal: .identity)
        case .play:
            return .asymmetric(insertion: .identity,
                               removal: AnyTransition.opacity.animation(.easeOut(duration: AppTheme.Motion.reducedDuration)))
        case .results, .finished:
            return .asymmetric(insertion: setDown,
                               removal: AnyTransition.opacity.animation(.easeOut(duration: AppTheme.Motion.reducedDuration)))
        }
    }

    /// The outcome under the board once I'm done with a tile round (Green Light and Tap Frenzy show theirs on the
    /// board). Shows my own time the moment I answer, then the host's verdict.
    private func outcomeChip(_ view: Reflex.PublicView, _ status: Reflex.RoundStatus)
        -> (text: String, kind: ReflexOutcomeChip.Kind)? {
        guard view.phase == .play, view.game != .greenLight, view.game != .tapFrenzy else { return nil }
        switch status {
        case .waiting:
            guard let myReaction else { return nil }
            return (Reflex.timeText(myReaction), .pending)
        case let .answered(place):
            let text = ReflexText.outcome(status, game: view.game, reaction: myReaction, earlyBy: nil) ?? ""
            return (text, place == 1 ? .first : .placed)
        case .out:
            return (ReflexText.outcome(status, game: view.game, reaction: nil, earlyBy: nil) ?? "Out this round", .out)
        }
    }

    @ViewBuilder
    private func phaseContent(_ view: Reflex.PublicView, status: Reflex.RoundStatus, myColor: Int) -> some View {
        switch view.phase {
        case .intro:
            ReflexIntroCard(game: view.game, round: view.round, totalRounds: view.totalRounds)
        case .play:
            playContent(view, status: status, myColor: myColor)
        case .results:
            ReflexResultsView(view: view, players: context.players, me: context.me)
        case .finished:
            ReflexFinalView(view: view, players: context.players, me: context.me)
        }
    }

    @ViewBuilder
    private func playContent(_ view: Reflex.PublicView, status: Reflex.RoundStatus, myColor: Int) -> some View {
        switch view.challenge {
        case .greenLight?:
            ReflexGreenLightView(isLive: view.isLive, status: status, reaction: myReaction, earlyBy: earlyBy) {
                answer(.tap)
            }
        case let .oddOneOut(grid)?:
            ReflexOddOneOutView(grid: grid, status: status, myColor: myColor) { answer(.choose($0)) }
        case let .quickMath(question, options, _)?:
            ReflexQuickMathView(question: question, options: options, status: status, myColor: myColor) {
                answer(.choose($0))
            }
        case let .colourWord(card)?:
            ReflexColorWordView(card: card, status: status, myColor: myColor) { answer(.choose($0)) }
        case .tapFrenzy?:
            ReflexTapFrenzyView(isLive: view.isLive,
                                duration: view.phaseDuration ?? Reflex.MicroGame.tapFrenzy.playSeconds,
                                confirmed: context.privateView.taps, myColor: myColor) {
                context.send(.tapProgress($0))
            }
        case let .simon(sequence)?:
            ReflexSimonView(sequence: sequence, isLive: view.isLive, status: status) {
                answer(.sequence($0))
            }
        case nil:
            ProgressView()
                .controlSize(.large)
                .tint(AppTheme.Ink.onFill)
        }
    }
}

/// The outcome under the board once I'm done: my time while the verdict is on its way, then "1st · 0.27 s" on
/// butter with a crown, a lower place on sage with a check, or "Out this round" on tomato with a cross. Solid
/// crockery, never glass; shape, symbol and word all carry the result, not only colour.
struct ReflexOutcomeChip: View {
    enum Kind: Hashable {
        case pending, first, placed, out
    }

    let text: String
    let kind: Kind

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: symbol)
                .symbolEffect(.bounce, value: kind)
                .contentTransition(.symbolEffect(.replace))
            Text(text)
                .monospacedDigit()
                .contentTransition(.identity)
        }
        .font(.title3.weight(.bold))
        .fontDesign(.rounded)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .foregroundStyle(label)
        .padding(.horizontal, AppTheme.Spacing.l)
        .frame(minHeight: 52)
        .hudSolid(in: Capsule(), tint: fill)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch kind {
        case .pending: return "stopwatch.fill"
        case .first: return "crown.fill"
        case .placed: return "checkmark.circle.fill"
        case .out: return "xmark.circle.fill"
        }
    }

    private var fill: Color? {
        switch kind {
        case .pending: return nil
        case .first: return AppTheme.Accent.butter
        case .placed: return AppTheme.Accent.sage
        case .out: return AppTheme.Accent.tomato
        }
    }

    private var label: Color {
        switch kind {
        case .pending: return AppTheme.Ink.primary
        case .first: return AppTheme.Label.onButter
        case .placed: return AppTheme.Label.onSage
        case .out: return AppTheme.Label.onTomato
        }
    }
}
#endif
