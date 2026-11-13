#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Top zone: everyone's avatar with points (a sage check or tomato cross once they are done this round), the round
/// and micro-game, a countdown ring, and one status line saying what is happening and what I can do now. The status
/// line is painted in my colour while I can act, so "now" is never in doubt.
struct ReflexHeader: View {
    let view: Reflex.PublicView
    let status: Reflex.RoundStatus
    let players: [PlayerInfo]
    let me: PlayerID
    /// My palette index (paints the status line while I can act).
    let myColorIndex: Int

    var body: some View {
        let banner = ReflexText.banner(view, status: status)
        let roundText: String = view.phase == .finished ? "All \(view.totalRounds) rounds played"
            : view.isFinalRound ? "Final round" : "Round \(view.round) of \(view.totalRounds)"
        let titleText: String = view.phase == .finished ? "Final scores"
            : view.phase == .intro ? "Next up" : view.game.title
        let titleSymbol: String = view.phase == .finished ? "trophy.fill"
            : view.phase == .intro ? "forward.fill" : view.game.symbol
        VStack(spacing: AppTheme.Spacing.xs) {
            ReflexPlayerStrip(players: playersInGame, scoreboard: view.scoreboard, me: me)
            HStack(spacing: AppTheme.Spacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(roundText)
                        .textRole(.eyebrow)
                        .contentTransition(.numericText())
                    HStack(spacing: AppTheme.Spacing.xs) {
                        Image(systemName: titleSymbol)
                            .foregroundStyle(view.phase == .play || view.phase == .results
                                             ? Color(adaptivePaletteIndex: view.game.paletteIndex) : AppTheme.Ink.secondary)
                            .contentTransition(.symbolEffect(.replace))
                            .accessibilityHidden(true)
                        Text(titleText)
                            .foregroundStyle(AppTheme.Ink.primary)
                    }
                    .font(.title3.weight(.bold))
                    .fontDesign(.rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: AppTheme.Spacing.xs)
                RoundDots(round: view.round, total: view.totalRounds, phase: view.phase)
                ReflexCountdown(duration: view.phaseDuration,
                                isRedLight: view.phase == .play && view.game == .greenLight && !view.isLive)
                    .id(view.stage)   // a fresh ring (and start time) for every phase / play stage
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            ReflexStatusLine(text: banner.text, canAct: banner.canAct,
                             tint: Color(buttonPaletteIndex: myColorIndex), systemImage: symbol)
                .padding(.horizontal, AppTheme.Spacing.gutter)
        }
        .padding(.bottom, AppTheme.Spacing.s)
        .animation(AppTheme.Motion.state, value: view.round)
    }

    /// Players still in the match, in seat order.
    private var playersInGame: [PlayerInfo] {
        let ids = Set(view.scoreboard.map(\.player))
        return players.filter { ids.contains($0.id) }
    }

    private var symbol: String {
        switch view.phase {
        case .intro: return "book.fill"
        case .results: return "list.number"
        case .finished: return "trophy.fill"
        case .play:
            switch status {
            case .answered: return "checkmark.circle.fill"
            case .out: return "xmark.circle.fill"
            case .waiting:
                if !view.isLive { return view.game == .simon ? "eye.fill" : "hand.raised.fill" }
                return "hand.tap.fill"
            }
        }
    }
}

/// The one status line, on solid crockery: cream with ink normally, painted in my deep colour while I can act.
/// Changes are instant (no fade on the way in), so "Go, tap now" never trails the signal.
struct ReflexStatusLine: View {
    let text: String
    let canAct: Bool
    let tint: Color
    let systemImage: String
    @Environment(\.self) private var environment

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: systemImage)
                .symbolEffect(.bounce, value: canAct)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            Text(text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(canAct ? Color.readableLabel(on: tint, in: environment) : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, minHeight: 40)
        .hudSolid(in: Capsule(), tint: canAct ? tint : nil)
        .animation(nil, value: canAct)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Everyone still playing: avatar with mark, name and points, with a sage check (answered) or tomato cross (out)
/// once they are done this round. Centered when everyone fits; scrolls sideways when the table is crowded.
private struct ReflexPlayerStrip: View {
    let players: [PlayerInfo]
    let scoreboard: [Reflex.ScoreLine]
    let me: PlayerID

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(compact: false).frame(maxWidth: .infinity)
            row(compact: true).frame(maxWidth: .infinity)
            ScrollView(.horizontal) { row(compact: true) }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
        }
    }

    private func row(compact: Bool) -> some View {
        HStack(alignment: .top, spacing: compact ? AppTheme.Spacing.xs : AppTheme.Spacing.s) {
            ForEach(players) { player in
                ReflexStripItem(player: player, line: scoreboard.first { $0.player == player.id },
                                isMe: player.id == me, avatarSize: compact ? 40 : 46)
            }
        }
        .padding(.horizontal, compact ? AppTheme.Spacing.s : AppTheme.Spacing.gutter)
        .padding(.vertical, AppTheme.Spacing.xs)
    }
}

private struct ReflexStripItem: View {
    let player: PlayerInfo
    let line: Reflex.ScoreLine?
    let isMe: Bool
    let avatarSize: CGFloat

    var body: some View {
        let badge = line.map(ReflexText.badge)
        VStack(spacing: AppTheme.Spacing.xxs) {
            PlayerAvatarView(player: player, size: avatarSize)
                .playerMark(colorIndex: player.colorIndex, avatarSize: avatarSize)
                .overlay(alignment: .topTrailing) {
                    if let mark = line?.mark {
                        ReflexVerdictBadge(correct: mark == .answered, size: max(18, avatarSize * 0.42))
                            .offset(x: avatarSize * 0.1, y: -avatarSize * 0.08)
                    }
                }
                .overlay(alignment: .bottom) {
                    if isMe {
                        Text("YOU")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: player.colorIndex))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color(buttonPaletteIndex: player.colorIndex), in: .capsule)
                            .offset(y: 6)
                    }
                }
                .animation(AppTheme.Motion.setDown, value: line?.mark)
            Text(player.name)
                .font(.caption.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .frame(maxWidth: 76)
                .padding(.top, isMe ? AppTheme.Spacing.xxs : 0)
            if let badge {
                Text(badge.text)
                    .textRole(.badge)
                    .lineLimit(1)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .padding(.horizontal, AppTheme.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(AppTheme.Surface.oat, in: .capsule)
                    .overlay {
                        Capsule().strokeBorder(Color(adaptivePaletteIndex: player.colorIndex).opacity(0.55), lineWidth: 1)
                    }
                    .contentTransition(.numericText())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(([isMe ? "\(player.name), you" : player.name]
                                  + (player.isBot ? ["computer player"] : [])
                                  + (badge.map { [$0.spoken] } ?? [])).joined(separator: ", ")))
    }
}

/// Five little dots: done, current (wider), still to come.
private struct RoundDots: View {
    let round: Int
    let total: Int
    let phase: Reflex.Phase

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...max(1, total), id: \.self) { r in
                Capsule()
                    .fill(dotColor(r))
                    .frame(width: r == round && phase != .finished ? 16 : 7, height: 7)
            }
        }
        .animation(AppTheme.Motion.setDown, value: round)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Round \(round) of \(total)"))
    }

    private func dotColor(_ r: Int) -> Color {
        if r < round || phase == .finished { return AppTheme.Accent.terracotta.opacity(0.55) }
        if r == round { return AppTheme.Accent.terracotta }
        return AppTheme.Surface.oat
    }
}

/// A `CountdownRing` driven locally from the moment this device saw the phase start. While the light is red the
/// remaining time is secret, so a solid disc with a raised hand shows instead (pulsing only while waiting). The
/// header gives it a new identity per stage, so `start` is set when the stage first shows.
struct ReflexCountdown: View {
    let duration: TimeInterval?
    let isRedLight: Bool
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let duration, duration > 0 {
            TimelineView(.periodic(from: start, by: 0.1)) { timeline in
                CountdownRing(remaining: duration - timeline.date.timeIntervalSince(start), total: duration,
                              size: 48, tint: AppTheme.Accent.terracotta)
            }
        } else {
            Image(systemName: isRedLight ? "hand.raised.fill" : "hourglass")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(isRedLight ? AppTheme.Accent.tomato : AppTheme.Ink.secondary)
                .symbolEffect(.pulse, options: .repeating, isActive: isRedLight && !reduceMotion)
                .frame(width: 48, height: 48)
                .hudSolid(in: Circle())
                .accessibilityLabel(Text(isRedLight ? "Wait for green" : "Waiting"))
        }
    }
}

/// Fires `action` the instant a finger touches down (not on lift), for every Reflex answer target: lifting a
/// finger costs a reaction game 60-120 ms, and a Button that waits for it feels like it wants a hold. The light
/// haptic plays right here, on the touch, before anything is sent. One action per touch; each new touch fires
/// again (callers guard against double answers themselves); pieces sink from their own state.
struct ReflexTouchDown: ViewModifier {
    let isEnabled: Bool
    /// Plays the touch haptic (off for targets with their own feedback, like Simon pads).
    var haptic = true
    let action: () -> Void
    /// A `@GestureState` resets on its own when the touch ends *or is cancelled* (a system swipe, an alert), so
    /// a cancelled touch can never leave the target stuck pressed and deaf to the next one.
    @GestureState private var isDown = false

    func body(content: Content) -> some View {
        content
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDown) { _, isDown, _ in
                        // The first change of each touch is its touch-down.
                        guard !isDown else { return }
                        isDown = true
                        guard isEnabled else { return }
                        if haptic { ReflexHaptics.tap() }
                        action()
                    }
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if isEnabled { action() }
            }
    }
}

/// A player for avatars and names, with a stand-in for someone who already left.
func reflexPlayer(_ id: PlayerID, in players: [PlayerInfo]) -> PlayerInfo {
    players.first { $0.id == id }
        ?? PlayerInfo(id: id, name: StandingsFormatter.departedName, avatar: PlayerAvatar.fallback, colorIndex: 0)
}
#endif
