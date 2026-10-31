#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Between rounds: who was fastest (placing, time or taps, points won), the answer, and the leaderboard.
/// The last round's results double as the final leaderboard, with confetti.
struct ReflexResultsView: View {
    let view: Reflex.PublicView
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let heading: String = view.isFinalRound ? "Final results" : "Round \(view.round) results"
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 4) {
                    Text(heading)
                        .font(.title.weight(.black))
                    if let reveal = ReflexText.reveal(view.challenge) {
                        Text(reveal)
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                }
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)

                GlassEffectContainer(spacing: 8) {
                    VStack(spacing: 8) {
                        ForEach(Array(view.results.enumerated()), id: \.element.id) { index, line in
                            ReflexResultRow(line: line, player: reflexPlayer(line.player, in: players),
                                            isMe: line.player == me, delay: Double(index) * 0.08)
                        }
                    }
                }

                ReflexLeaderboard(scoreboard: view.scoreboard, players: players, me: me,
                                  title: view.isFinalRound ? "Final scores" : "Leaderboard")
            }
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .overlay {
            if view.isFinalRound {
                ConfettiView(count: 150, seed: UInt64(clamping: view.stage))
                    .ignoresSafeArea()
            }
        }
    }
}

/// One line of a round's results; slides in shortly after the one above.
private struct ReflexResultRow: View {
    let line: Reflex.ResultLine
    let player: PlayerInfo
    let isMe: Bool
    let delay: Double
    @State private var shown = false

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let place = line.place, let medal = StandingsFormatter.medal(forRank: place) {
                    MedalView(medal, size: 24)
                } else {
                    Text(line.place.map { "\($0)" } ?? "–")
                        .font(.title2.weight(.heavy))
                }
            }
            .frame(width: 36)
            PlayerAvatarView(player: player, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(isMe ? player.name + " (you)" : player.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(line.detail)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(line.place == nil ? Color.secondary : Color(player: player))
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            Text(line.points > 0 ? "+" + String(line.points) : "0")
                .font(.title2.weight(.black))
                .monospacedDigit()
                .foregroundStyle(line.points > 0 ? Color(paletteIndex: 2) : Color.secondary)
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(isMe ? Glass.regular.tint(Color(player: player).opacity(0.35)) : Glass.regular,
                     in: .rect(cornerRadius: AppTheme.Radius.card))
        .opacity(shown ? 1 : 0)
        .offset(x: shown ? 0 : 40)
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.75).delay(delay)) { shown = true }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Everyone still playing, ranked by points (ties share a place), with a bar showing the gap to the leader.
struct ReflexLeaderboard: View {
    let scoreboard: [Reflex.ScoreLine]
    let players: [PlayerInfo]
    let me: PlayerID
    let title: String

    var body: some View {
        let rows = ReflexText.ranked(scoreboard)
        let top = max(1, rows.map(\.line.points).max() ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.weight(.heavy))
                .fontDesign(.rounded)
            ForEach(rows, id: \.line.id) { row in
                let player = reflexPlayer(row.line.player, in: players)
                HStack(spacing: 10) {
                    Text(StandingsFormatter.ordinal(row.rank))
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .leading)
                    PlayerAvatarView(player: player, size: 30, isHighlighted: row.rank == 1 && row.line.points > 0)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.line.player == me ? player.name + " (you)" : player.name)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                        GeometryReader { proxy in
                            Capsule()
                                .fill(Color(player: player).gradient)
                                .frame(width: max(6, proxy.size.width * CGFloat(row.line.points) / CGFloat(top)))
                        }
                        .frame(height: 6)
                    }
                    Text("\(row.line.points)")
                        .font(.headline.weight(.black))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                .fontDesign(.rounded)
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: scoreboard)
    }
}

/// Shown if the session lingers on the finished match before the standings screen: the final leaderboard.
struct ReflexFinalView: View {
    let view: Reflex.PublicView
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "trophy.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(Color(red: 0.96, green: 0.75, blue: 0.16).gradient)
                    .accessibilityHidden(true)
                ReflexLeaderboard(scoreboard: view.scoreboard, players: players, me: me, title: "Final scores")
            }
            .padding(.vertical, 8)
        }
        .overlay {
            ConfettiView(count: 160, seed: 11)
                .ignoresSafeArea()
        }
    }
}
#endif
