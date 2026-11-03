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

/// Everything drawn over the board: the scoreboard (top centre, clear of the menu capsule in the top-leading
/// corner), the kickoff countdown with a short how-to before the first one, "Dizzy", and the goal and full-time
/// cards.
struct FootballHUD: View {
    let view: Football.PublicView
    let me: PlayerID
    let myTeam: Int?
    let players: [PlayerInfo]
    let isDizzy: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The goal card clears after a moment (the board stays the story); a winning goal's card stays.
    @State private var goalCardCleared = false

    var body: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            Scoreboard(view: view, me: me, myTeam: myTeam, players: players)
                .padding(.top, 6)
            if isDizzy && view.phase == .play {
                Label("Dizzy", systemImage: "sparkles")
                    .labelStyle(DizzyLabelStyle())
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .padding(.horizontal, AppTheme.Spacing.m)
                    .padding(.vertical, 6)
                    .hudGlass()
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .overlay { center }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: view.phase)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: isDizzy)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: goalCardCleared)
        .task(id: goalKey) {
            goalCardCleared = false
            guard goalKey > 0, view.decided != true else { return }
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { goalCardCleared = true }
        }
        .allowsHitTesting(false)
    }

    /// Goals so far while a goal card is up (0 otherwise).
    private var goalKey: Int { view.phase == .goal ? view.scores.reduce(0, +) : 0 }

    @ViewBuilder
    private var center: some View {
        switch view.phase {
        case .countdown:
            VStack(spacing: AppTheme.Spacing.xs) {
                HUDPill {
                    if view.tick >= Football.firstCountdownSteps + 2 {
                        KickaboutTeamMark(team: view.kickoffTeam, size: 18)
                    }
                    Text(view.tick < Football.firstCountdownSteps + 2 ? "Kickoff" : "\(Football.teamNames[view.kickoffTeam]) kick off")
                        .textRole(.cardTitle)
                }
                CountdownNumeral("\(max(1, Int(view.countdown.rounded(.up))))")
                    .contentTransition(.numericText(countsDown: true))
                if view.tick < Football.firstCountdownSteps + 2, let myTeam {
                    HowToTip(team: myTeam)
                }
            }
            .transition(.opacity)
        case .play:
            EmptyView()
        case .goal:
            if let goal = view.lastGoal, !goalCardCleared {
                GoalCard(goal: goal, scores: view.scores, decided: view.decided == true, players: players, me: me)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        case .fullTime:
            FullTimeCard(scores: view.scores)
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
    let view: Football.PublicView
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
                if view.overtime == true {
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
        .hudGlass()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Mint \(view.scores[0]), Mustard \(view.scores[1]), \(clockText) left"))
    }

    private var clockText: String {
        let left = Int(view.timeLeft.rounded(.up))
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
        let score = Text("\(view.scores[team])")
            .textRole(.hudNumeral)
            .contentTransition(.numericText())
        if team == 0 {
            HStack(spacing: AppTheme.Spacing.xs) { label; score }
        } else {
            HStack(spacing: AppTheme.Spacing.xs) { score; label }
        }
    }
}

private struct HowToTip: View {
    let team: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: AppTheme.Spacing.xs) {
                KickaboutTeamMark(team: team, size: 18)
                Text("You play for Team \(Football.teamNames[team]). Shoot into the far mug.")
                    .font(.subheadline.weight(.bold))
            }
            Label("Left side: drag to run", systemImage: "hand.draw.fill")
            Label("Hold Shoot, drag to aim, let go", systemImage: "scope")
            Label("Tackle to win the ball back", systemImage: "figure.soccer")
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(AppTheme.Spacing.s)
        .hudGlass(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .frame(maxWidth: 360)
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
