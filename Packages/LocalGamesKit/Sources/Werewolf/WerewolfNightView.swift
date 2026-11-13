#if os(iOS)
import SwiftUI
import GameCore
import AppUI
#if canImport(GroupActivities)
import GroupActivities
#endif

/// Night, under the lamp: every living player answers a prompt on their own phone. Before choosing: a prompt card,
/// the place cards to pick from, and "Your notes". After choosing: a "choice made" card and "Your notes".
///
/// Every role gets the same three pieces in the same places, the same terracotta, the same haptics and button
/// titles, so a neighbour can't read a role off a screen from across the table. A werewolf who has voted sees the
/// same "choice made" card as everyone else, with a small "Change my vote" inside it.
struct NightStage: View {
    let context: GameViewContext<Werewolf>
    @Binding var selection: PlayerID?
    /// A werewolf who has voted asked to change it: the place cards come back.
    @State private var changing = false

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: AppTheme.Spacing.s) {
            if me.isDead || me.role == nil {
                SpectatorNote(text: "The village is asleep. The others are choosing.", systemImage: "moon.zzz.fill")
                    .settleIn()
            } else if let role = me.role {
                // A werewolf whose target has left must choose again.
                let targetGone = role == .werewolf && (me.myChoice.map { !view.living.contains($0) } ?? false)
                if me.hasActed && !changing && !targetGone {
                    ChoiceMadeCard(context: context, canChange: role == .werewolf) {
                        changing = true
                    }
                    .settleIn()
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    PromptCard(role: role)
                        .settleIn()
                    PlayerPickGrid(players: view.living.compactMap { context.player($0) },
                                   allowed: Set(me.allowedTargets),
                                   selected: selection ?? me.myChoice,
                                   badges: badges(role: role, me: me),
                                   me: context.me) { picked in
                        selection = picked
                    }
                    .settleIn(order: 1)
                }
                NotesCard(context: context)
                    .settleIn(order: 2)
            }
        }
        .animation(AppTheme.Motion.screen, value: me.hasActed)
        .animation(AppTheme.Motion.screen, value: changing)
        .onChange(of: me.myChoice) { _, _ in changing = false }
        .onChange(of: selection) { old, new in
            // A changed vote went through (or was the same one again): back to the "choice made" card.
            if old != nil && new == nil && context.privateView.hasActed { changing = false }
        }
        .onChange(of: view.phaseSerial) { _, _ in changing = false }
    }

    /// Card captions: pack votes for werewolves, past visions for the Seer, last night's patient for the Doctor.
    /// Small plain words, so they don't catch a neighbour's eye.
    private func badges(role: Werewolf.Role, me: Werewolf.PrivateView) -> [PlayerID: String] {
        var badges: [PlayerID: String] = [:]
        switch role {
        case .werewolf:
            for wolf in me.fellowWolves { badges[wolf] = "Pack" }
            var counts: [PlayerID: Int] = [:]
            for vote in me.packVotes { if let target = vote.target { counts[target, default: 0] += 1 } }
            for (target, count) in counts { badges[target] = count == 1 ? "1 vote" : "\(count) votes" }
        case .seer:
            for result in me.seerResults { badges[result.target] = result.isWerewolf ? "Werewolf" : "Not a werewolf" }
        case .doctor:
            if let last = me.lastDoctorPick { badges[last] = "Saved last night" }
        case .villager:
            break
        }
        return badges
    }
}

/// The night prompt for this role, on a cream card. The words differ by role; the card does not.
private struct PromptCard: View {
    let role: Werewolf.Role

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
            Text("Tonight").textRole(.eyebrow)
            Text(role.nightPrompt)
                .textRole(.cardTitle)
                .foregroundStyle(AppTheme.Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(role.nightHint)
                .font(.subheadline)
                .foregroundStyle(AppTheme.Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tableCard(padding: AppTheme.Spacing.s + 2, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// After choosing: a calm confirmation of what I chose (and the Seer's vision for tonight).
private struct ChoiceMadeCard: View {
    let context: GameViewContext<Werewolf>
    /// Werewolves may change their vote until the night ends.
    let canChange: Bool
    let onChange: () -> Void
    @State private var appeared = false
    #if canImport(GroupActivities)
    /// Whether this phone is on a FaceTime call (everyone can see each other's faces).
    @StateObject private var call = GroupStateObserver()
    private var isOnCall: Bool { call.isEligibleForGroupSession }
    #else
    private var isOnCall: Bool { false }
    #endif

    var body: some View {
        let me = context.privateView
        let vision = me.seerResults.last { $0.night == context.publicView.round }
        VStack(spacing: AppTheme.Spacing.s) {
            HStack(spacing: AppTheme.Spacing.s) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(AppTheme.Accent.sage)
                    .symbolEffect(.bounce, value: appeared)
                    .onAppear { appeared = true }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Choice made").textRole(.eyebrow)
                    Text(choiceLine(me.myChoice))
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let vision, let player = context.player(vision.target) {
                VisionCard(result: vision, player: player)
            }
            if canChange {
                HStack {
                    Text("You can change your vote until the night ends.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: AppTheme.Spacing.xs)
                    Button("Change", action: onChange)
                        .buttonStyle(.capsuleSecondary)
                }
            }
            if let line = Werewolf.pokerFaceLine(quiet: Werewolf.isQuiet(players: context.players, me: context.me),
                                                 onCall: isOnCall) {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .tableCard(padding: AppTheme.Spacing.s + 2)
    }

    private func choiceLine(_ target: PlayerID?) -> String {
        guard let target else { return "You chose nobody" }
        return target == context.me ? "You chose yourself" : "You chose \(context.name(target))"
    }
}

/// The Seer's answer for tonight, set down on the card. Neutral colours: the words and the symbol's shape carry
/// the answer, so nothing flashes red or green across the table.
private struct VisionCard: View {
    let result: Werewolf.SeerResult
    let player: PlayerInfo
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            PlayerAvatarView(player: player, size: 44)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 44)
            VStack(alignment: .leading, spacing: 2) {
                Label("Your vision", systemImage: "eye.fill")
                    .textRole(.eyebrow)
                Text(Werewolf.seerLine(result, name: player.name))
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            SeerVerdictIcon(isWerewolf: result.isWerewolf).font(.title2)
        }
        .padding(AppTheme.Spacing.s)
        .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .scaleEffect(shown || reduceMotion ? 1 : 0.9)
        .opacity(shown ? 1 : 0)
        .onAppear {
            withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion).delay(0.15)) { shown = true }
        }
        // No haptic here: every phone already buzzes once on choosing, and a second, different buzz on the Seer's
        // phone would be audible on a table.
        .accessibilityElement(children: .combine)
    }
}
#endif
