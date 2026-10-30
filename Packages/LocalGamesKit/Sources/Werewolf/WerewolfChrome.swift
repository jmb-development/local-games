#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Top zone: every player (dead ones badged with their revealed role, your pack marked at night), the phase
/// banner saying what to do now, the countdown, and a button to peek at your role.
struct WerewolfTopBar: View {
    let context: GameViewContext<Werewolf>
    let phaseStart: Date
    @Binding var showingRole: Bool

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: 4) {
            PlayerStrip(players: context.players, current: nil, badges: badges(view: view, me: me), me: context.me)
            Text(Werewolf.phaseTitle(view).uppercased())
                .font(.caption.weight(.heavy))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
            HStack(spacing: 10) {
                TurnBanner(text: Werewolf.statusLine(view, me), isMyTurn: Werewolf.needsAction(view, me),
                           tint: me.role.map { Color(paletteIndex: $0.paletteIndex) },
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

    /// Dead players show their revealed role; at night a werewolf also sees their pack marked.
    private func badges(view: Werewolf.PublicView, me: Werewolf.PrivateView) -> [PlayerID: String] {
        var badges: [PlayerID: String] = [:]
        if view.phase == .night || view.phase == .roleReveal {
            for wolf in me.fellowWolves { badges[wolf] = "🐺 Pack" }
        }
        for death in view.dead {
            badges[death.player] = (death.cause == .left ? "🚪 " : "💀 ") + death.role.name
        }
        return badges
    }
}

/// Bottom zone: the one thing this player can do right now — "Got it", confirm/skip a choice, or (host) call
/// the vote. Dead players get the "enjoy the show" banner instead.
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

    @ViewBuilder
    private func controls(view: Werewolf.PublicView, me: Werewolf.PrivateView) -> some View {
        let tint = me.role.map { Color(paletteIndex: $0.paletteIndex) } ?? AppTheme.accent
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
                        Button(confirmTitle(view: view, me: me)) { submit(selection, phase: view.phase) }
                            .buttonStyle(.bigPrimary(tint: view.phase == .voting ? Color(paletteIndex: 5) : tint))
                            .disabled(selection == nil)
                    }
                }
            }
        case .discussion:
            if context.isHost || view.hostID == context.me {
                Button {
                    context.send(.endDiscussion)
                } label: {
                    Label("Call the vote", systemImage: "hand.raised.fill")
                }
                .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 5)))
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

    private func confirmTitle(view: Werewolf.PublicView, me: Werewolf.PrivateView) -> String {
        guard let selection else { return "Pick a player" }
        let name = context.name(selection)
        if view.phase == .voting { return "Vote out \(name)" }
        return "\(me.role?.nightVerb ?? "Choose") \(name)"
    }

    private func submit(_ target: PlayerID?, phase: Werewolf.Phase) {
        context.send(phase == .voting ? Werewolf.Action.vote(target) : Werewolf.Action.pick(target))
        selection = nil
    }
}
#endif
