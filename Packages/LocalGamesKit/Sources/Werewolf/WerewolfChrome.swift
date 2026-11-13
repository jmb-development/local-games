#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Top zone, on the kitchen wall: every player (dead ones badged with their revealed role); the window and lamp
/// that show the time of day, with the phase and how many have acted beside them; the countdown as a wall clock;
/// the button to look at your role; and one status line saying what to do now (terracotta when it is waiting on you).
///
/// Nothing here depends on your role. A neighbour glancing at the top of your screen learns nothing.
struct WerewolfTopBar: View {
    let context: GameViewContext<Werewolf>
    let phaseStart: Date
    @Binding var showingRole: Bool

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: AppTheme.Spacing.xs) {
            PlayerStrip(players: context.players, current: nil, badges: badges(view: view), me: context.me,
                        mutedBadges: Set(view.dead.map(\.player)))
            HStack(spacing: AppTheme.Spacing.s) {
                KitchenCorner(mood: view.phase.mood)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Werewolf.phaseTitle(view))
                        .textRole(.eyebrow)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let line = Werewolf.sceneLine(view) {
                        Text(line)
                            .font(.headline)
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.Ink.primary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)
                            .contentTransition(.numericText())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if view.phase.showsClock && view.phaseDuration > 0 {
                    PhaseClock(start: phaseStart, duration: view.phaseDuration, size: 42)
                        .id(view.phaseSerial)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
                if me.role != nil && view.phase != .roleReveal && view.phase != .gameOver {
                    Button {
                        showingRole = true
                    } label: {
                        WerewolfIconLabel(systemImage: "person.text.rectangle")
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(Text("Look at my role"))
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            WerewolfStatusLine(text: Werewolf.statusLine(view, me, quiet: Werewolf.isQuiet(players: context.players, me: context.me)),
                               needsMe: Werewolf.needsAction(view, me),
                               systemImage: view.phase.symbolName)
                .padding(.horizontal, AppTheme.Spacing.gutter)
        }
        .padding(.bottom, AppTheme.Spacing.s)
        .animation(AppTheme.Motion.state, value: view.phase)
        .animation(AppTheme.Motion.state, value: view.pending)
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

/// Bottom zone: a cream shelf at the edge of the table holding the one thing this player can do right now ("Got
/// it", skip or confirm a choice, the host's "Call the vote"), or, once they have acted, the same "waiting for the
/// others" row everyone sees. Dead players get a quiet note instead (a dead host keeps "Call the vote"). Buttons are
/// terracotta for every role, and the night button reads "Choose …" for everyone. No shelf when there is nothing
/// to do (dawn, verdict, game over), so the table runs to the bottom of the screen.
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
        Group {
            if hasShelf(view: view, me: me) {
                VStack(spacing: AppTheme.Spacing.xs) {
                    if me.isDead && me.role != nil {
                        if Werewolf.canCallVote(view, me: context.me) { callTheVote }
                        OutNote()
                    } else {
                        controls(view: view, me: me)
                    }
                }
                .padding(AppTheme.Spacing.s)
                .frame(maxWidth: .infinity)
                .cardSurface(radius: AppTheme.Radius.card, elevation: .lifted)
                .padding(.horizontal, AppTheme.Spacing.xs)
                .padding(.bottom, AppTheme.Spacing.xxs)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                // A definite height: an empty bottom inset must never take the table's room.
                Color.clear.frame(height: AppTheme.Spacing.xs)
            }
        }
        .animation(AppTheme.Motion.state, value: selection)
        .animation(AppTheme.Motion.state, value: me.hasActed)
        .animation(AppTheme.Motion.screen, value: view.phase)
        .animation(AppTheme.Motion.state, value: submitted)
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

    /// Whether the shelf has anything on it this phase.
    private func hasShelf(view: Werewolf.PublicView, me: Werewolf.PrivateView) -> Bool {
        switch view.phase {
        case .dawn, .verdict, .gameOver: return false
        case .discussion: return true
        case .roleReveal, .night, .voting: return me.role != nil
        }
    }

    /// A button label that turns into a spinner while its action is on the way to the host.
    @ViewBuilder
    private func sendingLabel(_ title: String, systemImage: String? = nil, for action: Werewolf.Action,
                              spinner: Color) -> some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            if submitted?.action == action {
                ProgressView().tint(spinner)
            } else if let systemImage {
                Image(systemName: systemImage)
            }
            Text(title)
        }
        .frame(maxWidth: .infinity, minHeight: 36)
    }

    private func send(_ action: Werewolf.Action) {
        guard submitted == nil else { return }
        submitted = Werewolf.Submission(phaseSerial: context.publicView.phaseSerial, action: action)
        context.send(action)
    }

    private var primary: CapsuleButtonStyle {
        CapsuleButtonStyle(fill: AppTheme.Accent.terracotta, label: AppTheme.Label.onTerracotta, fullWidth: true)
    }

    private var callTheVote: some View {
        Button {
            send(.endDiscussion)
        } label: {
            sendingLabel("Call the vote", systemImage: "hand.raised.fill", for: .endDiscussion,
                         spinner: AppTheme.Label.onTerracotta)
        }
        .buttonStyle(primary)
        .disabled(isSending)
    }

    /// The reason a button can't be pressed yet: a footnote above it, never inside it.
    private func reason(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(AppTheme.Ink.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .transition(.opacity)
    }

    private func waiting(_ view: Werewolf.PublicView) -> some View {
        WaitingRow(title: "Waiting for the others", progress: Werewolf.progressText(view),
                   done: view.expected - view.pending, total: view.expected)
    }

    @ViewBuilder
    private func controls(view: Werewolf.PublicView, me: Werewolf.PrivateView) -> some View {
        switch view.phase {
        case .roleReveal:
            if me.hasActed {
                waiting(view)
            } else if me.role != nil {
                if !hasPeeked { reason("Hold your card to look at your role first.") }
                Button {
                    send(.ready)
                } label: {
                    sendingLabel("Got it", systemImage: "checkmark", for: .ready, spinner: AppTheme.Label.onTerracotta)
                }
                .buttonStyle(primary)
                .disabled(!hasPeeked || isSending)
            }
        case .night, .voting:
            // A werewolf who has voted sees the same waiting row as everyone else, until they tap a new card.
            if Werewolf.canChoose(view, me) && (!me.hasActed || selection != nil) {
                if let why = Werewolf.confirmReason(phase: view.phase, hasSelection: selection != nil) { reason(why) }
                HStack(spacing: AppTheme.Spacing.s) {
                    let skip = choice(nil, phase: view.phase)
                    Button { send(skip) } label: {
                        sendingLabel("Skip", for: skip, spinner: AppTheme.Ink.primary)
                    }
                    .buttonStyle(CapsuleButtonStyle(fill: nil, fullWidth: true))
                    .frame(maxWidth: 116)
                    .disabled(isSending)
                    let confirm = choice(selection, phase: view.phase)
                    Button { send(confirm) } label: {
                        sendingLabel(Werewolf.confirmTitle(phase: view.phase, targetName: selection.map { context.name($0) }),
                                     for: confirm, spinner: AppTheme.Label.onTerracotta)
                    }
                    .buttonStyle(primary)
                    .disabled(selection == nil || isSending)
                }
            } else if me.hasActed {
                waiting(view)
            }
        case .discussion:
            // The reducer's `hostID` is authoritative (it moves on if the host leaves), not `context.isHost`.
            if Werewolf.canCallVote(view, me: context.me) {
                callTheVote
            } else {
                HStack(spacing: AppTheme.Spacing.xs) {
                    Image(systemName: "hand.raised")
                    Text("\(context.name(view.hostID)) can call the vote early")
                }
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(maxWidth: .infinity, minHeight: 36)
                .accessibilityElement(children: .combine)
            }
        case .dawn, .verdict, .gameOver:
            EmptyView()
        }
    }

    /// The night pick or day vote for `target`. The selection is kept while it is on its way (the card stays lit);
    /// WerewolfView clears it once `hasActed` arrives, and `onChange(of: updateCount)` for a werewolf's re-vote.
    private func choice(_ target: PlayerID?, phase: Werewolf.Phase) -> Werewolf.Action {
        phase == .voting ? .vote(target) : .pick(target)
    }
}

/// For players who are out: plain, calm, and a reminder not to give hints.
private struct OutNote: View {
    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            Image(systemName: "eye.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("You're out of the game")
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                Text("Keep watching, and keep what you know to yourself.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}
#endif
