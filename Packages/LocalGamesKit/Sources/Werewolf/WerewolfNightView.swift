#if os(iOS)
import SwiftUI
import GameCore
import AppUI
#if canImport(GroupActivities)
import GroupActivities
#endif

/// Night: every living player answers a role-specific prompt on their own phone. Werewolves also see their pack's
/// votes; the Seer sees what they learned; after submitting, a "waiting for the village" card.
///
/// Colours, haptics and button titles are the same for every role (the night accent, not the role colour), so
/// nobody can read a role off a neighbour's screen from across the table.
struct NightStage: View {
    let context: GameViewContext<Werewolf>
    @Binding var selection: PlayerID?

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: 18) {
            MoonHeader(night: view.round)
            if me.isDead || me.role == nil {
                SpectatorNote(text: "The village sleeps… the night creatures are busy.")
            } else if let role = me.role {
                if me.hasActed && role != .werewolf {
                    SubmittedCard(result: tonightsVision(me: me, round: view.round), context: context)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                } else {
                    prompt(role)
                    PlayerPickGrid(players: view.living.compactMap { context.player($0) },
                                   allowed: Set(me.allowedTargets),
                                   selected: selection ?? me.myChoice,
                                   badges: badges(role: role, me: me),
                                   me: context.me,
                                   tint: Color(paletteIndex: view.phase.accentIndex)) { picked in
                        selection = picked
                    }
                }
                if role == .werewolf {
                    PackPanel(context: context)
                }
            }
            // "N of M have chosen" lives in the top bar, next to the clock, where the action bar can't cover it.
        }
        .animation(.smooth, value: me.hasActed)
    }

    private func prompt(_ role: Werewolf.Role) -> some View {
        VStack(spacing: 6) {
            Text(role.nightPrompt)
                .font(.title2.weight(.heavy))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            Text(role.nightHint)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tonightsVision(me: Werewolf.PrivateView, round: Int) -> Werewolf.SeerResult? {
        me.seerResults.last { $0.night == round }
    }

    /// Tile captions: pack votes for werewolves, past visions for the Seer, last night's patient for the Doctor.
    /// Small plain words rather than big emoji, so they don't catch a neighbour's eye.
    private func badges(role: Werewolf.Role, me: Werewolf.PrivateView) -> [PlayerID: String] {
        var badges: [PlayerID: String] = [:]
        switch role {
        case .werewolf:
            for wolf in me.fellowWolves { badges[wolf] = "Pack" }
            var counts: [PlayerID: Int] = [:]
            for vote in me.packVotes { if let target = vote.target { counts[target, default: 0] += 1 } }
            for (target, count) in counts { badges[target] = count == 1 ? "1 vote" : "\(count) votes" }
        case .seer:
            for result in me.seerResults { badges[result.target] = result.isWerewolf ? "Wolf!" : "Not a wolf" }
        case .doctor:
            if let last = me.lastDoctorPick { badges[last] = "Saved last night" }
        case .villager:
            break
        }
        return badges
    }
}

/// The moon over "Night N".
struct MoonHeader: View {
    let night: Int

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 60))
                .foregroundStyle(Color(red: 1, green: 0.92, blue: 0.65).gradient)
                .shadow(color: Color(red: 1, green: 0.9, blue: 0.5).opacity(0.6), radius: 18)
                .symbolEffect(.pulse)
                .accessibilityHidden(true)
            Text("Night \(night)")
                .font(.largeTitle.weight(.heavy))
                .fontDesign(.rounded)
        }
    }
}

/// After a non-werewolf submits: a calm confirmation (and the Seer's vision).
private struct SubmittedCard: View {
    let result: Werewolf.SeerResult?
    let context: GameViewContext<Werewolf>
    @State private var appeared = false
    #if canImport(GroupActivities)
    /// Whether this phone is on a FaceTime call (everyone can see each other's faces).
    @StateObject private var call = GroupStateObserver()
    private var isOnCall: Bool { call.isEligibleForGroupSession }
    #else
    private var isOnCall: Bool { false }
    #endif

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color(paletteIndex: 2))
                .symbolEffect(.bounce, value: appeared)
                .onAppear { appeared = true }
            Text("Submitted — waiting for the village…")
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            if let result, let player = context.player(result.target) {
                VisionCard(result: result, player: player)
            }
            if let line = Werewolf.pokerFaceLine(quiet: Werewolf.isQuiet(players: context.players, me: context.me),
                                                 onCall: isOnCall) {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.cornerRadius))
    }
}

/// The Seer's answer for tonight. Drawn in neutral colours (a big red or green block would be readable from
/// across the table); the words and a small symbol carry the answer.
private struct VisionCard: View {
    let result: Werewolf.SeerResult
    let player: PlayerInfo
    @State private var shown = false

    var body: some View {
        HStack(spacing: 12) {
            PlayerAvatarView(player: player, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Label("Your vision", systemImage: "eye.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(Werewolf.seerLine(result, name: player.name))
                    .font(.headline)
                    .fontDesign(.rounded)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            SeerVerdictIcon(isWerewolf: result.isWerewolf).font(.title2)
        }
        .padding(12)
        .background(Color.primary.opacity(0.07), in: .rect(cornerRadius: 12))
        .scaleEffect(shown ? 1 : 0.6)
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.spring(duration: 0.6, bounce: 0.4)) { shown = true } }
        // No haptic here: every phone already buzzes once on submitting, and a second, different buzz on the
        // Seer's phone would be audible on a table.
        .accessibilityElement(children: .combine)
    }
}

/// Werewolves only: who in the pack voted for whom tonight.
private struct PackPanel: View {
    let context: GameViewContext<Werewolf>

    var body: some View {
        let me = context.privateView
        let living = Set(context.publicView.living)
        let pack = ([context.me] + me.fellowWolves).filter { living.contains($0) }
        VStack(alignment: .leading, spacing: 8) {
            Label("Your pack", systemImage: "pawprint.fill")
                .font(.headline)
                .fontDesign(.rounded)
            ForEach(pack, id: \.self) { wolf in
                let vote = me.packVotes.first { $0.wolf == wolf }
                HStack(spacing: 8) {
                    Text(wolf == context.me ? "You" : context.name(wolf))
                        .font(.callout.weight(.bold))
                    if wolf != context.me, context.player(wolf)?.isBot == true {
                        BotBadge(size: 14)
                    }
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(voteText(vote))
                        .font(.callout)
                        .foregroundStyle(vote == nil ? Color.secondary : Color.primary)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.07), in: .rect(cornerRadius: 20))
        .animation(.snappy, value: me.packVotes)
    }

    private func voteText(_ vote: Werewolf.WolfVote?) -> String {
        Werewolf.packVoteLine(vote, living: context.publicView.living) { context.name($0) }
    }
}
#endif
