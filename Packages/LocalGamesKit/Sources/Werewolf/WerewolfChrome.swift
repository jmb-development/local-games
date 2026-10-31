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
            PlayerStrip(players: context.players, current: nil, badges: badges(view: view), me: context.me,
                        mutedBadges: Set(view.dead.map(\.player)))
            Text(Werewolf.phaseTitle(view).uppercased())
                .font(.caption.weight(.heavy))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
            HStack(spacing: 10) {
                TurnBanner(text: Werewolf.statusLine(view, me, quiet: Werewolf.isQuiet(players: context.players, me: context.me)),
                           isMyTurn: Werewolf.needsAction(view, me),
                           tint: Color(buttonPaletteIndex: view.phase.accentIndex),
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
            // Who has chosen so far sits with the clock, where the action bar never covers it. Voting shows its
            // own big count in the stage.
            if view.phase == .night || view.phase == .roleReveal, let progress = Werewolf.progressText(view) {
                ProgressPill(text: progress)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 16)
                    .transition(.opacity)
            }
        }
        .padding(.bottom, 8)
        .animation(.snappy, value: view.phase)
    }

    /// Dead players show their revealed role (public information only).
    private func badges(view: Werewolf.PublicView) -> [PlayerID: String] {
        var badges: [PlayerID: String] = [:]
        for death in view.dead {
            badges[death.player] = Werewolf.deathBadge(death)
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
    /// Sent but not answered by the host yet: the buttons show a spinner and ignore taps until the views catch
    /// up, the host refuses it, or 1.5 s pass (see `Werewolf.isAnswered`).
    @State private var submitted: Werewolf.Submission?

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
        .animation(.snappy, value: submitted)
        .onChange(of: context.updateCount) { _, _ in
            guard let submitted, Werewolf.isAnswered(submitted, view: context.publicView, me: context.privateView)
            else { return }
            self.submitted = nil
            // A werewolf changing their vote has already acted, so `hasActed` will not clear the grid for them.
            if case .pick = submitted.action { selection = nil }
        }
        .onChange(of: context.lastError) { _, error in
            // Refused (the session toasts why): let the player try again at once.
            if error != nil { submitted = nil }
        }
        .task(id: submitted) {
            // If the host never answers, give the buttons back.
            guard submitted != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            submitted = nil
        }
    }

    private var isSending: Bool { submitted != nil }

    /// A button label that turns into a spinner while its action is on the way to the host.
    @ViewBuilder
    private func sendingLabel(_ title: String, systemImage: String? = nil, for action: Werewolf.Action) -> some View {
        if submitted?.action == action {
            HStack(spacing: 8) {
                ProgressView()
                Text(title)
            }
        } else if let systemImage {
            Label(title, systemImage: systemImage)
        } else {
            Text(title)
        }
    }

    private func send(_ action: Werewolf.Action) {
        guard submitted == nil else { return }
        submitted = Werewolf.Submission(phaseSerial: context.publicView.phaseSerial, action: action)
        context.send(action)
    }

    private var callTheVote: some View {
        Button {
            send(.endDiscussion)
        } label: {
            sendingLabel("Call the vote", systemImage: "hand.raised.fill", for: .endDiscussion)
        }
        .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: Werewolf.Phase.voting.accentIndex)))
        .disabled(isSending)
    }

    @ViewBuilder
    private func controls(view: Werewolf.PublicView, me: Werewolf.PrivateView) -> some View {
        let tint = Color(buttonPaletteIndex: view.phase.accentIndex)
        switch view.phase {
        case .roleReveal:
            if me.role != nil && !me.hasActed {
                Button {
                    send(.ready)
                } label: {
                    sendingLabel(hasPeeked ? "Got it" : "Tap the card first", systemImage: "checkmark", for: .ready)
                }
                .buttonStyle(.bigPrimary(tint: tint))
                .disabled(!hasPeeked || isSending)
            }
        case .night, .voting:
            if Werewolf.canChoose(view, me) {
                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        let skip = choice(nil, phase: view.phase)
                        Button { send(skip) } label: {
                            sendingLabel(view.phase == .voting ? "Skip vote" : "Skip", for: skip)
                        }
                        .buttonStyle(.bigSecondary)
                        .frame(maxWidth: 130)
                        .disabled(isSending)
                        let confirm = choice(selection, phase: view.phase)
                        Button { send(confirm) } label: {
                            sendingLabel(Werewolf.confirmTitle(phase: view.phase, targetName: selection.map { context.name($0) }),
                                         for: confirm)
                        }
                        .buttonStyle(.bigPrimary(tint: tint))
                        .disabled(selection == nil || isSending)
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

    /// The night pick or day vote for `target`. The selection is kept while it is on its way (the tile stays lit);
    /// WerewolfView clears it once `hasActed` arrives, and `onChange(of: updateCount)` for a werewolf's re-vote.
    private func choice(_ target: PlayerID?, phase: Werewolf.Phase) -> Werewolf.Action {
        phase == .voting ? .vote(target) : .pick(target)
    }
}
#endif
