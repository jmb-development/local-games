#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Dawn: one card set down on the table with the night's news: who was attacked and their role, or that everyone
/// survived. The window above shows the sun coming up.
struct DawnStage: View {
    let context: GameViewContext<Werewolf>
    @State private var appeared = false

    var body: some View {
        let view = context.publicView
        VStack(spacing: AppTheme.Spacing.m) {
            if let victim = view.nightVictim, let player = context.player(victim) {
                let isMe = victim == context.me
                PlayerAvatarView(player: player, size: 96)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 96)
                    .grayscale(0.7)
                    .overlay(alignment: .topTrailing) { OutToken().offset(x: 6, y: -6) }
                VStack(spacing: AppTheme.Spacing.xxs) {
                    Text(isMe ? "You are out" : "\(player.name) is out")
                        .textRole(.display)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .multilineTextAlignment(.center)
                    Text(isMe ? "You were attacked in the night." : "They were attacked in the night.")
                        .textRole(.secondary)
                        .multilineTextAlignment(.center)
                }
                if let role = Werewolf.revealedRole(of: victim, in: view) {
                    RoleBadge(role: role, prefix: isMe ? "You were" : "They were")
                }
            } else {
                SaucerTile(systemImage: "sun.max.fill", tint: AppTheme.Accent.sage, size: 72)
                VStack(spacing: AppTheme.Spacing.xxs) {
                    Text("Everyone survived the night")
                        .textRole(.display)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .multilineTextAlignment(.center)
                    Text("Nobody was attacked, or someone was protected.")
                        .textRole(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .padding(.vertical, AppTheme.Spacing.s)
        .tableCard(padding: AppTheme.Spacing.l)
        .settleIn()
        .onAppear { appeared = true }
        // A heavy tap only on the phone of the player who is out: it is about them.
        .sensoryFeedback(.impact(weight: .heavy), trigger: appeared) { _, new in
            new && view.nightVictim == context.me
        }
    }
}

/// A small ink disc with a cross, on the avatar of a player who is out.
struct OutToken: View {
    var body: some View {
        Image(systemName: "xmark")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(KitchenPalette.chalk.color)
            .frame(width: 28, height: 28)
            .background(AppTheme.Ink.onFill, in: .circle)
            .overlay { Circle().strokeBorder(KitchenPalette.chalk.color, lineWidth: 2) }
            .elevation(.contact)
            .accessibilityHidden(true)
    }
}

/// Day discussion: a kitchen timer with "Day N" and the brief, the narrator's log and, from day 2, who voted for
/// whom yesterday (the best evidence the village has).
struct DiscussionStage: View {
    let context: GameViewContext<Werewolf>
    let phaseStart: Date

    var body: some View {
        let view = context.publicView
        VStack(spacing: AppTheme.Spacing.s) {
            HStack(spacing: AppTheme.Spacing.m) {
                PhaseClock(start: phaseStart, duration: view.phaseDuration, size: 84)
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                    Text("Day \(view.round)")
                        .textRole(.display)
                        .foregroundStyle(AppTheme.Ink.primary)
                    Text(Werewolf.discussionHint(quiet: Werewolf.isQuiet(players: context.players, me: context.me)))
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: AppTheme.Spacing.xs) {
                        InfoPill(text: "\(view.living.count) in", systemImage: "person.fill")
                        InfoPill(text: "\(view.dead.count) out", systemImage: "xmark")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .tableCard()
            .settleIn()
            AnnouncementsCard(lines: view.announcements)
                .settleIn(order: 1)
            if let tally = view.tally, tally.day < view.round {
                BallotRecap(tally: tally, context: context)
                    .settleIn(order: 2)
            }
        }
    }
}

/// "Day 1 vote": who voted for whom, as plain lines.
private struct BallotRecap: View {
    let tally: Werewolf.VoteTally
    let context: GameViewContext<Werewolf>

    var body: some View {
        let lines = Werewolf.ballotLines(tally) { context.name($0) }
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Label("Day \(tally.day) vote", systemImage: "hand.raised.fill")
                .textRole(.eyebrow)
            if lines.isEmpty {
                Text("Nobody voted.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tableCard(alignment: .leading)
    }
}

/// Day vote: a card with the rule and the live count, then the place cards, then a locked-in card once I have voted.
struct VotingStage: View {
    let context: GameViewContext<Werewolf>
    @Binding var selection: PlayerID?

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: AppTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Vote someone out")
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                    Spacer(minLength: AppTheme.Spacing.xs)
                    Text("\(view.expected - view.pending) of \(view.expected) voted")
                        .textRole(.chip)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .contentTransition(.numericText())
                }
                ProgressPips(done: view.expected - view.pending, total: view.expected)
                Text("The player with the most votes is out. A tie, or as many skips, saves everyone. Ballots are shown when voting closes.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tableCard(padding: AppTheme.Spacing.s + 2, alignment: .leading)
            .animation(AppTheme.Motion.state, value: view.pending)
            .settleIn()
            if me.isDead || me.role == nil {
                SpectatorNote(text: "The players still in are voting.")
                    .settleIn(order: 1)
            } else if me.hasActed {
                LockedVoteCard(target: me.myChoice, context: context)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                PlayerPickGrid(players: view.living.compactMap { context.player($0) },
                               allowed: Set(me.allowedTargets),
                               selected: selection,
                               badges: [:],
                               me: context.me) { picked in
                    selection = picked
                }
                .settleIn(order: 1)
            }
        }
        .animation(AppTheme.Motion.screen, value: me.hasActed)
    }
}

private struct LockedVoteCard: View {
    let target: PlayerID?
    let context: GameViewContext<Werewolf>

    var body: some View {
        VStack(spacing: AppTheme.Spacing.s) {
            if let target, let player = context.player(target) {
                PlayerAvatarView(player: player, size: 64)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 64)
                Text("You voted for \(player.name)")
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
            } else {
                SaucerTile(systemImage: "forward.fill", tint: AppTheme.Ink.secondary, size: 56)
                Text("You skipped")
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
            }
            Text("Your vote is in. It can't be changed.")
                .textRole(.secondary)
        }
        .tableCard(padding: AppTheme.Spacing.l)
        .settleIn()
    }
}

/// Shown for the moment between the final reveal and the app's standings screen.
struct GameOverStage: View {
    let context: GameViewContext<Werewolf>

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        let won = me.team != nil && me.team == view.winner
        VStack(spacing: AppTheme.Spacing.s) {
            VStack(spacing: AppTheme.Spacing.s) {
                SaucerTile(systemImage: view.winner?.symbolName ?? "flag.checkered", tint: AppTheme.Accent.terracotta, size: 72)
                Text(view.winner?.victoryLine ?? "Game over")
                    .textRole(.displayLarge)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                if me.team != nil {
                    Text(won ? "Your team won." : "Your team lost this time.")
                        .textRole(.secondary)
                }
            }
            .padding(.vertical, AppTheme.Spacing.s)
            .tableCard(padding: AppTheme.Spacing.l)
            .overlay(alignment: .top) {
                if won {
                    Capsule()
                        .fill(AppTheme.Accent.butter)
                        .frame(width: 56, height: 4)
                        .padding(.top, AppTheme.Spacing.xs)
                }
            }
            .settleIn()
            AnnouncementsCard(lines: view.announcements)
                .settleIn(order: 1)
        }
        .overlay(alignment: .top) {
            if won {
                ConfettiView(count: 24, seed: 9,
                             colors: [AppTheme.Accent.butter, AppTheme.Accent.terracotta, KitchenPalette.chalk.color])
                    .frame(height: 360)
            }
        }
    }
}
#endif
