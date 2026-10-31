#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Dawn: the dramatic banner — who the werewolves killed (and their role), or that everyone survived.
struct DawnStage: View {
    let context: GameViewContext<Werewolf>
    @State private var appeared = false

    var body: some View {
        let view = context.publicView
        VStack(spacing: 18) {
            Image(systemName: "sunrise.fill")
                .font(.system(size: 76))
                .foregroundStyle(Color(red: 1, green: 0.62, blue: 0.2).gradient)
                .symbolEffect(.bounce, value: appeared)
                .accessibilityHidden(true)
            Text("Dawn breaks")
                .font(.largeTitle.weight(.heavy))
                .fontDesign(.rounded)
            if let victim = view.nightVictim, let player = context.player(victim) {
                PlayerAvatarView(player: player, size: 104)
                    .grayscale(0.8)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.largeTitle)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .red)
                            .offset(x: 10, y: -10)
                    }
                Text(victim == context.me ? "You were killed in the night" : "\(player.name) was killed in the night")
                    .font(.title2.weight(.bold))
                    .fontDesign(.rounded)
                    .multilineTextAlignment(.center)
                if let role = Werewolf.revealedRole(of: victim, in: view) {
                    RoleBadge(role: role, prefix: victim == context.me ? "You were" : "They were")
                }
            } else {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 60))
                    .foregroundStyle(Color.green.gradient)
                    .accessibilityHidden(true)
                Text("Everyone survived the night!")
                    .font(.title2.weight(.bold))
                    .fontDesign(.rounded)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
        .scaleEffect(appeared ? 1 : 0.85)
        .opacity(appeared ? 1 : 0)
        .onAppear { withAnimation(.spring(duration: 0.7, bounce: 0.35)) { appeared = true } }
    }
}

/// Day discussion: a big countdown, the narrator's log, how many are still standing and — from day 2 — who
/// voted for whom yesterday (the best evidence the village has).
struct DiscussionStage: View {
    let context: GameViewContext<Werewolf>
    let phaseStart: Date

    var body: some View {
        let view = context.publicView
        VStack(spacing: 18) {
            PhaseClock(start: phaseStart, duration: view.phaseDuration, size: 116, tint: Color(paletteIndex: 5))
            Text("Day \(view.round)")
                .font(.largeTitle.weight(.heavy))
                .fontDesign(.rounded)
            Text(Werewolf.discussionHint(quiet: Werewolf.isQuiet(players: context.players, me: context.me)))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                CountChip(text: "\(view.living.count) alive", systemImage: "person.fill", tint: Color(paletteIndex: 2))
                CountChip(text: "\(view.dead.count) dead", systemImage: "xmark.circle.fill", tint: Color(paletteIndex: 0))
            }
            AnnouncementsCard(lines: view.announcements)
            if let tally = view.tally, tally.day < view.round {
                BallotRecap(tally: tally, context: context)
            }
        }
    }
}

/// "Yesterday's vote": who voted for whom, as plain lines.
private struct BallotRecap: View {
    let tally: Werewolf.VoteTally
    let context: GameViewContext<Werewolf>

    var body: some View {
        let lines = Werewolf.ballotLines(tally) { context.name($0) }
        VStack(alignment: .leading, spacing: 6) {
            Label("Day \(tally.day) vote", systemImage: "hand.raised.fill")
                .font(.headline)
                .fontDesign(.rounded)
            if lines.isEmpty {
                Text("Nobody voted.").foregroundStyle(.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: AppTheme.cornerRadius))
    }
}

private struct CountChip: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.subheadline.weight(.bold))
            .fontDesign(.rounded)
            .monospacedDigit()
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(tint.opacity(0.15), in: .capsule)
    }
}

/// Day vote: a grid of living players, a live "N of M voted" counter, then a locked-in card.
struct VotingStage: View {
    let context: GameViewContext<Werewolf>
    @Binding var selection: PlayerID?

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: 16) {
            Text("Vote someone out")
                .font(.title.weight(.heavy))
                .fontDesign(.rounded)
            Text("\(view.expected - view.pending) of \(view.expected) voted")
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(Color(paletteIndex: 5))
                .animation(.snappy, value: view.pending)
            if me.isDead || me.role == nil {
                SpectatorNote(text: "The living are voting…")
            } else if me.hasActed {
                LockedVoteCard(target: me.myChoice, context: context)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                Text("The most-voted player is out; a tie, or as many skips, saves everyone. Ballots are shown when voting closes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                PlayerPickGrid(players: view.living.compactMap { context.player($0) },
                               allowed: Set(me.allowedTargets),
                               selected: selection,
                               badges: [:],
                               me: context.me,
                               tint: Color(paletteIndex: 5)) { picked in
                    selection = picked
                }
            }
        }
        .animation(.smooth, value: me.hasActed)
    }
}

private struct LockedVoteCard: View {
    let target: PlayerID?
    let context: GameViewContext<Werewolf>

    var body: some View {
        VStack(spacing: 10) {
            if let target, let player = context.player(target) {
                PlayerAvatarView(player: player, size: 64)
                Text("You voted for \(player.name)")
                    .font(.title3.weight(.bold))
            } else {
                Image(systemName: "forward.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text("You skipped")
                    .font(.title3.weight(.bold))
            }
            Text("Vote locked in — waiting for the others")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .fontDesign(.rounded)
        .padding(22)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.cornerRadius))
    }
}

/// Shown for the moment between the final reveal and the app's standings screen.
struct GameOverStage: View {
    let context: GameViewContext<Werewolf>

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        let won = me.team != nil && me.team == view.winner
        VStack(spacing: 16) {
            Image(systemName: view.winner?.symbolName ?? "flag.checkered")
                .font(.system(size: 80, weight: .semibold))
                .foregroundStyle(Color.accentColor.gradient)
            Text(view.winner?.victoryLine ?? "Game over")
                .font(.largeTitle.weight(.heavy))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            if me.team != nil {
                Text(won ? "Your team won!" : "Your team lost this time.")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            AnnouncementsCard(lines: view.announcements)
        }
        .overlay {
            if won { ConfettiView() }
        }
    }
}
#endif
