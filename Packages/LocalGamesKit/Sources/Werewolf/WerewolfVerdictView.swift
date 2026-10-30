#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The elimination reveal: who was voted out, a beat later their role, and the tally.
struct VerdictStage: View {
    let context: GameViewContext<Werewolf>
    @State private var showRole = false

    var body: some View {
        let view = context.publicView
        VStack(spacing: 18) {
            if let tally = view.tally {
                if let out = tally.eliminated, let player = context.player(out) {
                    PlayerAvatarView(player: player, size: 104)
                        .grayscale(showRole ? 0.8 : 0)
                    Text(out == context.me ? "You were voted out" : "\(player.name) was voted out")
                        .font(.title.weight(.heavy))
                        .fontDesign(.rounded)
                        .multilineTextAlignment(.center)
                    if let role = Werewolf.revealedRole(of: out, in: view) {
                        RoleBadge(role: role, prefix: out == context.me ? "You were" : "They were")
                            .scaleEffect(showRole ? 1 : 0.3)
                            .opacity(showRole ? 1 : 0)
                            .sensoryFeedback(.impact(weight: .heavy), trigger: showRole) { _, new in new }
                    }
                } else {
                    Image(systemName: "hand.raised.slash.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(Werewolf.verdictLine(tally) { context.name($0) })
                        .font(.title.weight(.heavy))
                        .fontDesign(.rounded)
                        .multilineTextAlignment(.center)
                    Text("Everyone survives the day.")
                        .foregroundStyle(.secondary)
                }
                TallyView(tally: tally, context: context)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(1))
            withAnimation(.spring(duration: 0.6, bounce: 0.45)) { showRole = true }
        }
    }
}

/// Vote counts as bars, each with the faces of who voted that way (ballots are open once the vote closes).
private struct TallyView: View {
    let tally: Werewolf.VoteTally
    let context: GameViewContext<Werewolf>

    var body: some View {
        let most = max(1, (tally.entries.map(\.votes) + [tally.skips]).max() ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            Label("The votes", systemImage: "chart.bar.fill")
                .font(.headline)
                .fontDesign(.rounded)
            ForEach(tally.entries, id: \.player) { entry in
                TallyRow(label: context.name(entry.player), player: context.player(entry.player),
                         votes: entry.votes, most: most, isOut: entry.player == tally.eliminated,
                         voters: entry.voters.compactMap { context.player($0) })
            }
            if tally.skips > 0 {
                TallyRow(label: "Skip", player: nil, votes: tally.skips, most: most, isOut: false,
                         voters: tally.skipped.compactMap { context.player($0) })
            }
            if tally.entries.isEmpty && tally.skips == 0 {
                Text("No votes were cast.").foregroundStyle(.secondary)
            }
            if tally.abstained > 0 {
                Text("\(tally.abstained) didn't vote")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: AppTheme.cornerRadius))
    }
}

private struct TallyRow: View {
    let label: String
    let player: PlayerInfo?
    let votes: Int
    let most: Int
    let isOut: Bool
    /// Who cast these votes.
    let voters: [PlayerInfo]
    @State private var grown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            bar
            if !voters.isEmpty {
                HStack(spacing: -6) {
                    ForEach(voters) { voter in
                        PlayerAvatarView(player: voter, size: 22)
                    }
                }
                .padding(.leading, 40)
            }
        }
        .onAppear { withAnimation(.spring(duration: 0.8, bounce: 0.2).delay(0.2)) { grown = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var accessibilityText: String {
        var text = "\(label): \(votes) vote\(votes == 1 ? "" : "s")"
        if !voters.isEmpty { text += ", from \(voters.map(\.name).formatted(.list(type: .and)))" }
        return text
    }

    private var bar: some View {
        let tint = player.map { Color(player: $0) } ?? Color.gray
        return HStack(spacing: 10) {
            if let player {
                PlayerAvatarView(player: player, size: 30)
            } else {
                Image(systemName: "forward.fill")
                    .frame(width: 30, height: 30)
                    .foregroundStyle(.secondary)
            }
            Text(label)
                .font(.callout.weight(isOut ? Font.Weight.heavy : Font.Weight.semibold))
                .lineLimit(1)
                .frame(width: 84, alignment: .leading)
            Capsule()
                .fill(tint.gradient)
                .frame(width: grown ? max(10, 130 * CGFloat(votes) / CGFloat(most)) : 10, height: 14)
            Text("\(votes)")
                .font(.callout.weight(.bold))
                .monospacedDigit()
            Spacer(minLength: 0)
        }
    }
}
#endif
