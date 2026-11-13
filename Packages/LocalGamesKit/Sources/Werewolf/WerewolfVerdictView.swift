#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The elimination reveal: who was voted out, a beat later their role set down on the card, and the open ballots.
struct VerdictStage: View {
    let context: GameViewContext<Werewolf>
    @State private var showRole = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let view = context.publicView
        VStack(spacing: AppTheme.Spacing.s) {
            if let tally = view.tally {
                VStack(spacing: AppTheme.Spacing.m) {
                    if let out = tally.eliminated, let player = context.player(out) {
                        let isMe = out == context.me
                        PlayerAvatarView(player: player, size: 96)
                            .playerMark(colorIndex: player.colorIndex, avatarSize: 96)
                            .grayscale(showRole ? 0.7 : 0)
                            .overlay(alignment: .topTrailing) {
                                if showRole { OutToken().offset(x: 6, y: -6).transition(.scale.combined(with: .opacity)) }
                            }
                        Text(isMe ? "You were voted out" : Werewolf.verdictLine(tally) { context.name($0) })
                            .textRole(.display)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .multilineTextAlignment(.center)
                        if let role = Werewolf.revealedRole(of: out, in: view) {
                            RoleBadge(role: role, prefix: isMe ? "You were" : "They were")
                                .scaleEffect(showRole || reduceMotion ? 1 : 0.85)
                                .offset(y: showRole || reduceMotion ? 0 : AppTheme.Motion.entranceRise)
                                .opacity(showRole ? 1 : 0)
                                // Set down on the card: a medium tap, only for the player it is about.
                                .sensoryFeedback(.impact(weight: .medium), trigger: showRole) { _, new in new && isMe }
                        }
                    } else {
                        SaucerTile(systemImage: "hand.raised.slash.fill", tint: AppTheme.Ink.secondary, size: 72)
                        Text(Werewolf.verdictLine(tally) { context.name($0) })
                            .textRole(.display)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .multilineTextAlignment(.center)
                        Text("Everyone stays in for another night.")
                            .textRole(.secondary)
                    }
                }
                .padding(.vertical, AppTheme.Spacing.xs)
                .tableCard(padding: AppTheme.Spacing.l)
                .settleIn()
                TallyView(tally: tally, context: context)
                    .settleIn(order: 1)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(1))
            withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)) { showRole = true }
        }
    }
}

/// Vote counts as bars in each player's colour, with the faces of who voted that way (ballots are open once the
/// vote closes).
private struct TallyView: View {
    let tally: Werewolf.VoteTally
    let context: GameViewContext<Werewolf>

    var body: some View {
        let most = max(1, (tally.entries.map(\.votes) + [tally.skips]).max() ?? 1)
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            Label("The votes", systemImage: "chart.bar.fill")
                .textRole(.eyebrow)
            ForEach(Array(tally.entries.enumerated()), id: \.element.player) { index, entry in
                TallyRow(label: context.name(entry.player), player: context.player(entry.player),
                         votes: entry.votes, most: most, isOut: entry.player == tally.eliminated,
                         voters: entry.voters.compactMap { context.player($0) }, order: index)
            }
            if tally.skips > 0 {
                TallyRow(label: "Skip", player: nil, votes: tally.skips, most: most, isOut: false,
                         voters: tally.skipped.compactMap { context.player($0) }, order: tally.entries.count)
            }
            if tally.entries.isEmpty && tally.skips == 0 {
                Text("No votes were cast.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
            if tally.abstained > 0 {
                Text("\(tally.abstained) didn't vote")
                    .textRole(.badge)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
        }
        .tableCard(alignment: .leading)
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
    let order: Int
    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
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
        .onAppear {
            let delay = 0.25 + Double(min(order, AppTheme.Motion.entranceStaggerCap)) * AppTheme.Motion.entranceStagger
            withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion).delay(reduceMotion ? 0 : delay)) {
                grown = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var accessibilityText: String {
        var text = "\(label): \(votes) vote\(votes == 1 ? "" : "s")"
        if !voters.isEmpty { text += ", from \(Werewolf.listed(voters.map(\.name)))" }
        if isOut { text += ", voted out" }
        return text
    }

    private var bar: some View {
        let fill = player.map { Color(adaptivePaletteIndex: $0.colorIndex) } ?? AppTheme.Ink.tertiary
        return HStack(spacing: AppTheme.Spacing.s - 2) {
            if let player {
                PlayerAvatarView(player: player, size: 30)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 30)
            } else {
                Image(systemName: "forward.fill")
                    .frame(width: 30, height: 30)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .background(AppTheme.Surface.oat, in: .circle)
            }
            Text(label)
                .font(.subheadline.weight(isOut ? .bold : .semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 84, alignment: .leading)
            Capsule()
                .fill(fill)
                .overlay { Capsule().strokeBorder(AppTheme.Shadow.warm.opacity(0.18), lineWidth: AppTheme.Stroke.hairline) }
                .frame(width: grown ? max(12, 120 * CGFloat(votes) / CGFloat(most)) : 12, height: 14)
            Text("\(votes)")
                .textRole(.chip)
                .foregroundStyle(AppTheme.Ink.primary)
            Spacer(minLength: 0)
        }
    }
}
#endif
