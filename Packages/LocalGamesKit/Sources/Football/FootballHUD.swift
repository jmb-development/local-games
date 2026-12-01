#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// A team's shape mark (Mint circle, Mustard square) in its deep colour on a chalk disc ringed in its bright
/// colour: the non-colour team cue next to every team name.
struct KickaboutTeamMark: View {
    let team: Int
    var size: CGFloat = 14

    var body: some View {
        let style = FootballColors.style(team)
        Image(systemName: style.markSymbol)
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(style.deep.color)
            .frame(width: size, height: size)
            .background(KitchenPalette.chalk.color, in: .circle)
            .overlay { Circle().strokeBorder(style.bright.color, lineWidth: max(1.5, size * 0.12)) }
            .accessibilityHidden(true)
    }
}

/// Just what the HUD draws, at the precision it draws it (whole seconds), so the 30 Hz snapshots only redraw it
/// when something visible changed.
struct FootballHUDState: Equatable {
    var phase: Football.Phase
    var scores: [Int]
    /// Whole seconds of play left.
    var clock: Int
    var overtime: Bool
    /// The countdown's number (0 outside a countdown).
    var countdownNumber: Int
    var kickoffTeam: Int
    /// The opening countdown (shows the how-to).
    var isFirstKickoff: Bool
    var lastGoal: Football.GoalInfo?
    var decided: Bool
    var isDizzy: Bool

    init(_ view: Football.PublicView, isDizzy: Bool) {
        phase = view.phase
        scores = view.scores
        clock = Int(view.timeLeft.rounded(.up))
        overtime = view.overtime == true
        countdownNumber = view.phase == .countdown ? max(1, Int(view.countdown.rounded(.up))) : 0
        kickoffTeam = view.kickoffTeam
        isFirstKickoff = view.tick < Football.firstCountdownSteps + 2
        lastGoal = view.lastGoal
        decided = view.decided == true
        self.isDizzy = isDizzy
    }
}

/// Everything drawn over the board, on the solid warm HUD surface (glass washed out over the light board): the scoreboard (top centre, clear of the menu capsule in the top-leading
/// corner), the kickoff countdown with a short how-to strip before the first one, "Dizzy", and the goal and
/// full-time cards. Centre content stays narrow (`centerWidth`) so it never reaches the stick (left) or the
/// buttons (right) at 667 x 375.
struct FootballHUD: View, Equatable {
    let state: FootballHUDState
    let me: PlayerID
    let myTeam: Int?
    let players: [PlayerInfo]
    /// A Learn lesson is running: its coach card hangs under the scoreboard and teaches the controls, so the
    /// opening how-to strip stays off.
    var isLesson = false

    static let centerWidth: CGFloat = 220

    static func == (a: FootballHUD, b: FootballHUD) -> Bool {
        a.state == b.state && a.me == b.me && a.myTeam == b.myTeam && a.players == b.players
            && a.isLesson == b.isLesson
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The goal card clears after a moment (the board stays the story); a winning goal's card stays.
    @State private var goalCardCleared = false

    var body: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            Scoreboard(state: state, me: me, myTeam: myTeam, players: players)
                .padding(.top, 6)
                // First-time hints hang under the scoreboard, in the opening tip's place once it has gone.
                .gameHintSlot(.below, busy: state.phase == .countdown && state.isFirstKickoff)
            if state.phase == .countdown, state.isFirstKickoff, !isLesson, let myTeam {
                HowToTip(team: myTeam)
                    .transition(.opacity)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        // Over the Tackle button, which on an iPad sits in and up from the corner (`ThumbReach`, as in
        // `FootballControls`), so the label's full-size layer takes the same insets. No change on a phone.
        .overlay {
            Color.clear
                .overlay(alignment: .bottomTrailing) { dizzy }
                .thumbReach()
        }
        .overlay { center }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: state.phase)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: state.isDizzy)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: goalCardCleared)
        .task(id: goalKey) {
            goalCardCleared = false
            guard goalKey > 0, !state.decided else { return }
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { goalCardCleared = true }
        }
        .allowsHitTesting(false)
    }

    /// "Dizzy" (now over the Slide button, the top of the arc; the old sums below are from before it), just above the Tackle button it explains (Tackle is dimmed with its ready ring running while I am
    /// dizzy), not under the scoreboard where it read as part of the score. Centred over the 108 pt button in a
    /// 140 pt slot: trailing 20 + 54 - 70 = 4 pt, bottom 18 + 108 + 10 = 136 pt (clear of the ready ring, which
    /// reaches 4 pt past the button). The pill is about 100 pt wide, so it spans W - 124 ... W - 24 and stays 17 pt
    /// right of the Switch button (W - 220 ... W - 142); its top is H - 168, 207 pt down on a 375 pt tall phone, far
    /// below the scoreboard. Dizzy only happens without the ball, so Tackle (not Shoot) is always the button under it.
    @ViewBuilder
    private var dizzy: some View {
        if state.isDizzy && state.phase == .play {
            Label("Dizzy", systemImage: "sparkles")
                .labelStyle(DizzyLabelStyle())
                .textRole(.cardTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(AppTheme.Ink.primary)
                .padding(.horizontal, AppTheme.Spacing.m)
                .padding(.vertical, 6)
                .hudSolid()
                .frame(width: 140)
                .padding(.trailing, FootballButtonsLayout.trailing + FootballButtonsLayout.topTrailing
                         + FootballButtonsLayout.smallSize / 2 - 70)
                .padding(.bottom, FootballButtonsLayout.bottom + FootballButtonsLayout.topBottom
                         + FootballButtonsLayout.smallSize + 10)
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
        }
    }

    /// Goals so far while a goal card is up (0 otherwise).
    private var goalKey: Int { state.phase == .goal ? state.scores.reduce(0, +) : 0 }

    @ViewBuilder
    private var center: some View {
        switch state.phase {
        case .countdown:
            VStack(spacing: AppTheme.Spacing.xs) {
                HUDPill(surface: .solid) {
                    if !state.isFirstKickoff {
                        KickaboutTeamMark(team: state.kickoffTeam, size: 18)
                    }
                    Text(state.isFirstKickoff ? "Kickoff" : "\(Football.teamNames[state.kickoffTeam]) kick off")
                        .textRole(.cardTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                CountdownNumeral("\(state.countdownNumber)")
                    .contentTransition(.numericText(countsDown: true))
            }
            .frame(maxWidth: Self.centerWidth)
            // Below the how-to strip on the first kickoff, and below the coach card all through a lesson.
            .padding(.top, state.isFirstKickoff || isLesson ? 70 : 0)
            .transition(.opacity)
        case .play:
            EmptyView()
        case .goal:
            if let goal = state.lastGoal, !goalCardCleared {
                GoalCard(goal: goal, scores: state.scores, decided: state.decided, players: players, me: me)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        case .fullTime:
            FullTimeCard(scores: state.scores)
                .transition(.scale(scale: 0.92).combined(with: .opacity))
        case .finished:
            EmptyView()
        }
    }
}

private struct DizzyLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            configuration.icon.foregroundStyle(AppTheme.Accent.butter)
            configuration.title
        }
    }
}

/// Mint score, the clock, Mustard score; my team's side carries my avatar.
private struct Scoreboard: View {
    let state: FootballHUDState
    let me: PlayerID
    let myTeam: Int?
    let players: [PlayerInfo]

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            side(0)
            VStack(spacing: 0) {
                Text(clockText)
                    .font(.headline.weight(.bold).monospacedDigit())
                    .fontDesign(.rounded)
                    .contentTransition(.numericText(countsDown: true))
                if state.overtime {
                    Text("Next goal wins")
                        .foregroundStyle(AppTheme.Accent.tomato)
                        .textRole(.eyebrow)
                }
            }
            .frame(minWidth: 70)
            side(1)
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, 6)
        .hudSolid()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Mint \(state.scores[0]), Mustard \(state.scores[1]), \(clockText) left"))
    }

    private var clockText: String {
        let left = state.clock
        return String(format: "%d:%02d", left / 60, left % 60)
    }

    @ViewBuilder
    private func side(_ team: Int) -> some View {
        let label = HStack(spacing: 6) {
            if team == myTeam, let player = players.first(where: { $0.id == me }) {
                PlayerAvatarView(player: player, size: 24, isHighlighted: true)
            }
            KickaboutTeamMark(team: team, size: 18)
            Text(Football.teamNames[team])
                .textRole(.hudCaption)
        }
        let score = Text("\(state.scores[team])")
            .textRole(.hudNumeral)
            .contentTransition(.numericText())
        if team == 0 {
            HStack(spacing: AppTheme.Spacing.xs) { label; score }
        } else {
            HStack(spacing: AppTheme.Spacing.xs) { score; label }
        }
    }
}

/// The opening how-to: one line on whose side you are, then the three controls in short words. A strip under the
/// scoreboard, narrow enough to stay clear of the top-leading menu and of the controls at 667 x 375.
private struct HowToTip: View {
    let team: Int

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: AppTheme.Spacing.xs) {
                KickaboutTeamMark(team: team, size: 16)
                Text("You play for \(Football.teamNames[team]). Score in the far goal.")
                    .font(.footnote.weight(.bold))
            }
            HStack(spacing: AppTheme.Spacing.s) {
                Label("Left side: run, edge: sprint", systemImage: "hand.draw.fill")
                Label("Hold Shoot: aim", systemImage: "scope")
                Label("Tackle: win it", systemImage: "figure.soccer")
            }
            .font(.caption.weight(.semibold))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, 6)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .frame(maxWidth: 440)
        .accessibilityElement(children: .combine)
    }
}

/// The goal moment: a cream card with "Goal" in serif, the scorer's avatar and the score.
private struct GoalCard: View {
    let goal: Football.GoalInfo
    let scores: [Int]
    let decided: Bool
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let scorer = goal.scorer.flatMap { id in players.first { $0.id == id } }
        VStack(spacing: AppTheme.Spacing.xs) {
            HStack(spacing: AppTheme.Spacing.s) {
                if let scorer {
                    PlayerAvatarView(player: scorer, size: 44)
                        .playerMark(colorIndex: scorer.colorIndex, avatarSize: 44)
                }
                Text(goal.ownGoal ? "Own goal" : "Goal")
                    .textRole(.displayLarge)
            }
            HStack(spacing: AppTheme.Spacing.xs) {
                KickaboutTeamMark(team: goal.team, size: 18)
                Text(subtitle)
                    .textRole(.cardTitle)
            }
            ScoreLine(scores: scores)
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.xl)
        .padding(.vertical, AppTheme.Spacing.m)
        .cardSurface(radius: AppTheme.Radius.card, elevation: .lifted)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        let team = "Team \(Football.teamNames[goal.team])"
        if decided { return "\(team) wins" }
        if let scorer = goal.scorer {
            if scorer == me { return "You scored" }
            if let p = players.first(where: { $0.id == scorer }) { return "\(p.name) scores for \(team)" }
        }
        return "\(team) scores"
    }
}

/// "Mint 2 - 1 Mustard", with each team's mark.
private struct ScoreLine: View {
    let scores: [Int]

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            KickaboutTeamMark(team: 0, size: 16)
            Text("\(scores[0]) - \(scores[1])")
                .textRole(.hudNumeral)
            KickaboutTeamMark(team: 1, size: 16)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Mint \(scores[0]), Mustard \(scores[1])"))
    }
}

private struct FullTimeCard: View {
    let scores: [Int]

    var body: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            Text("Full time")
                .textRole(.display)
            ScoreLine(scores: scores)
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.xl)
        .padding(.vertical, AppTheme.Spacing.m)
        .cardSurface(radius: AppTheme.Radius.card, elevation: .lifted)
    }
}
#endif
