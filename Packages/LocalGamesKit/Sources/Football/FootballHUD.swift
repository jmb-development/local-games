#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Everything drawn over the board: the scoreboard (top centre, clear of the menu capsule in the top-leading
/// corner), the kickoff countdown with a short how-to before the first one, "Dizzy!", and the goal and full-time
/// cards.
struct FootballHUD: View {
    let view: Football.PublicView
    let me: PlayerID
    let myTeam: Int?
    let players: [PlayerInfo]
    let isDizzy: Bool

    var body: some View {
        VStack(spacing: 6) {
            Scoreboard(view: view, me: me, myTeam: myTeam, players: players)
                .padding(.top, 6)
            if isDizzy && view.phase == .play {
                Label("Dizzy!", systemImage: "sparkles")
                    .font(.headline.weight(.heavy))
                    .fontDesign(.rounded)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .glassEffect(.regular.tint(.yellow.opacity(0.6)), in: .capsule)
                    .transition(.scale.combined(with: .opacity))
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .overlay { center }
        .animation(.smooth, value: view.phase)
        .animation(.smooth, value: isDizzy)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var center: some View {
        switch view.phase {
        case .countdown:
            VStack(spacing: 6) {
                Text(view.tick < Football.firstCountdownSteps + 2 ? "Kickoff" : "\(Football.teamNames[view.kickoffTeam]) kick off")
                    .font(.title2.weight(.heavy))
                    .fontDesign(.rounded)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                Text("\(max(1, Int(view.countdown.rounded(.up))))")
                    .font(.system(size: 72, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                    .contentTransition(.numericText(countsDown: true))
                if view.tick < Football.firstCountdownSteps + 2, let myTeam {
                    HowToTip(team: myTeam)
                }
            }
            .transition(.opacity)
        case .play:
            EmptyView()
        case .goal:
            if let goal = view.lastGoal {
                GoalCard(goal: goal, scores: view.scores, decided: view.decided == true, players: players, me: me)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        case .fullTime:
            FullTimeCard(scores: view.scores)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
        case .finished:
            EmptyView()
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
        HStack(spacing: 12) {
            side(0)
            VStack(spacing: 0) {
                Text(clockText)
                    .font(.headline.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
                if view.overtime == true {
                    Text("NEXT GOAL WINS")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(Color(paletteIndex: 0))
                }
            }
            .fontDesign(.rounded)
            .frame(minWidth: 70)
            side(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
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
            Text(Football.teamNames[team].uppercased())
                .font(.caption.weight(.heavy))
                .fontDesign(.rounded)
                .foregroundStyle(FootballColors.onTeam[team])
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(FootballColors.teams[team]))
        }
        let score = Text("\(view.scores[team])")
            .font(.title2.weight(.black).monospacedDigit())
            .fontDesign(.rounded)
            .contentTransition(.numericText())
        if team == 0 {
            HStack(spacing: 8) { label; score }
        } else {
            HStack(spacing: 8) { score; label }
        }
    }
}

private struct HowToTip: View {
    let team: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("You play for Team \(Football.teamNames[team]). Shoot into the far mug!")
                .font(.subheadline.weight(.bold))
            Label("Left side: drag to run", systemImage: "hand.draw.fill")
            Label("Hold Shoot, drag to aim, let go", systemImage: "scope")
            Label("Tackle to win the ball back", systemImage: "figure.soccer")
        }
        .font(.footnote.weight(.semibold))
        .fontDesign(.rounded)
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .frame(maxWidth: 360)
    }
}

private struct GoalCard: View {
    let goal: Football.GoalInfo
    let scores: [Int]
    let decided: Bool
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        VStack(spacing: 6) {
            Text(goal.ownGoal ? "OWN GOAL!" : "GOAL!")
                .font(.system(size: 64, weight: .black, design: .rounded))
                .foregroundStyle(FootballColors.teams[goal.team])
                .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
            Text(subtitle)
                .font(.title3.weight(.heavy))
                .fontDesign(.rounded)
            Text("\(scores[0]) - \(scores[1])")
                .font(.title2.weight(.black).monospacedDigit())
                .fontDesign(.rounded)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }

    private var subtitle: String {
        let team = "Team \(Football.teamNames[goal.team])"
        if decided { return "\(team) wins!" }
        if let scorer = goal.scorer {
            if scorer == me { return "You scored!" }
            if let p = players.first(where: { $0.id == scorer }) { return "\(p.name) scores for \(team)" }
        }
        return "\(team) scores"
    }
}

private struct FullTimeCard: View {
    let scores: [Int]

    var body: some View {
        VStack(spacing: 6) {
            Text("Full time")
                .font(.system(size: 48, weight: .black, design: .rounded))
            Text("Mint \(scores[0]) - \(scores[1]) Mustard")
                .font(.title3.weight(.heavy).monospacedDigit())
                .fontDesign(.rounded)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }
}
#endif
