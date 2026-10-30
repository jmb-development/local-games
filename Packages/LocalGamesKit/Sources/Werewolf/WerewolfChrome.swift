#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Top zone: every player (dead ones badged with their revealed role), the phase banner saying what to do now,
/// the countdown, and a button to peek at your role.
///
/// Nothing here depends on your role: the banner tint is the phase's, and the pack is shown only inside the
/// night stage and on the role card. A neighbour glancing at the top of your screen learns nothing.
struct WerewolfTopBar: View {
    let context: GameViewContext<Werewolf>
    let phaseStart: Date
    @Binding var showingRole: Bool

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: 4) {
            PlayerStrip(players: context.players, current: nil, badges: badges(view: view), me: context.me)
            Text(Werewolf.phaseTitle(view).uppercased())
                .font(.caption.weight(.heavy))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
            HStack(spacing: 10) {
                TurnBanner(text: Werewolf.statusLine(view, me), isMyTurn: Werewolf.needsAction(view, me),
                           tint: Color(paletteIndex: view.phase.accentIndex),
                           systemImage: view.phase.symbolName)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if view.phase.showsClock && view.phaseDuration > 0 {
                    PhaseClock(start: phaseStart, duration: view.phaseDuration, size: 46)
                        .id(view.phaseSerial)
                }
                if me.role != nil && view.phase != .roleReveal && view.phase != .gameOver {
                    Button {
                        showingRole = true
                    } label: {
                        Label("My role", systemImage: "person.text.rectangle")
                            .labelStyle(.iconOnly)
                            .font(.title3)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(Text("Show my role"))
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
    }

    /// Dead players show their revealed role (public information only).
    private func badges(view: Werewolf.PublicView) -> [PlayerID: String] {
        var badges: [PlayerID: String] = [:]
        for death in view.dead {
            badges[death.player] = (death.cause == .left ? "🚪 " : "💀 ") + death.role.name
        }
        return badges
    }
}

/// Bottom zone: the one thing this player can do right now — "Got it", confirm/skip a choice, or (host) call
/// the vote. Dead players get the "enjoy the show" banner instead (a dead host keeps the "Call the vote" button).
/// Buttons are tinted by phase, never by role, and the night button reads "Choose …" for everyone.
struct WerewolfActionBar: View {
    let context: GameViewContext<Werewolf>
    @Binding var selection: PlayerID?
    /// The player has looked at their role card at least once.
    let hasPeeked: Bool

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: 8) {
            if me.isDead && view.phase != .gameOver {
                if Werewolf.canCallVote(view, me: context.me) { callTheVote }
                DeadBanner()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                controls(view: view, me: me)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .animation(.snappy, value: selection)
        .animation(.snappy, value: me.hasActed)
        .animation(.snappy, value: view.phase)
    }

    private var callTheVote: some View {
        Button {
            context.send(.endDiscussion)
        } label: {
            Label("Call the vote", systemImage: "hand.raised.fill")
        }
        .buttonStyle(.bigPrimary(tint: Color(paletteIndex: Werewolf.Phase.voting.accentIndex)))
    }

    @ViewBuilder
    private func controls(view: Werewolf.PublicView, me: Werewolf.PrivateView) -> some View {
        let tint = Color(paletteIndex: view.phase.accentIndex)
        switch view.phase {
        case .roleReveal:
            if me.role != nil && !me.hasActed {
                Button {
                    context.send(.ready)
                } label: {
                    Label(hasPeeked ? "Got it" : "Tap the card first", systemImage: "checkmark")
                }
                .buttonStyle(.bigPrimary(tint: tint))
                .disabled(!hasPeeked)
            }
        case .night, .voting:
            if Werewolf.canChoose(view, me) {
                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        Button(view.phase == .voting ? "Skip vote" : "Skip") { submit(nil, phase: view.phase) }
                            .buttonStyle(.bigSecondary)
                            .frame(maxWidth: 130)
                        Button(Werewolf.confirmTitle(phase: view.phase, targetName: selection.map { context.name($0) })) {
                            submit(selection, phase: view.phase)
                        }
                        .buttonStyle(.bigPrimary(tint: tint))
                        .disabled(selection == nil)
                    }
                }
            }
        case .discussion:
            // The reducer's `hostID` is authoritative (it moves on if the host leaves), not `context.isHost`.
            if Werewolf.canCallVote(view, me: context.me) {
                callTheVote
            } else {
                Text("\(context.name(view.hostID)) can call the vote early")
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
        case .dawn, .verdict, .gameOver:
            EmptyView()
        }
    }

    private func submit(_ target: PlayerID?, phase: Werewolf.Phase) {
        context.send(phase == .voting ? Werewolf.Action.vote(target) : Werewolf.Action.pick(target))
        selection = nil
    }
}
#endif
