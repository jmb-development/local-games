#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// Top zone: hand number and blinds, the fairness badge, whose turn it is and what just happened.
struct HoldEmHeader: View {
    let context: GameViewContext<HoldEm>
    let badge: (text: String, symbol: String, isGood: Bool?)?
    let onHistory: () -> Void
    let onHelp: () -> Void
    let onEndGame: () -> Void

    private var view: HoldEm.PublicView { context.publicView }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(headerTitle)
                    .font(.caption.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityLabel(Text("\(headerTitle). Blinds rise in \(view.handsUntilBlindsRise) hands"))
                if let badge {
                    Button(action: onHistory) {
                        Label(badge.text, systemImage: badge.symbol)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .buttonStyle(.glass)
                    .tint(badgeTint(badge.isGood))
                    .transition(.scale.combined(with: .opacity))
                }
                Spacer(minLength: 0)
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        Button("Hand history", systemImage: "clock.arrow.circlepath", action: onHistory)
                        Button("How the deck stays fair", systemImage: "lock.shield", action: onHelp)
                        if context.isHost && !view.isOver {
                            Menu {
                                Button("End game now", systemImage: "flag.checkered", role: .destructive, action: onEndGame)
                            } label: {
                                Label("Host options", systemImage: "ellipsis")
                            }
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                }
            }
            .padding(.horizontal, 12)
            TurnBanner(text: bannerText, isMyTurn: view.actor == context.me,
                       tint: context.player(context.me).map { Color(player: $0) }, systemImage: bannerSymbol)
            Text(view.headline)
                .font(.subheadline.weight(.medium))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 16)
                .contentTransition(.opacity)
                .animation(.snappy, value: view.headline)
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    /// During a hand: its number and blinds. Between hands: the blinds the next hand is played at.
    private var headerTitle: String {
        let blinds = "\(view.blinds.small)/\(view.blinds.big)"
        if view.handNumber == 0 { return "Blinds \(blinds)" }
        if view.phase == .waiting || view.phase == .gameOver { return "Next hand · \(blinds)" }
        return "Hand \(view.handNumber) · \(blinds)"
    }

    private func badgeTint(_ isGood: Bool?) -> Color? {
        switch isGood {
        case true?: return Color(paletteIndex: 2)
        case false?: return Color(paletteIndex: 0)
        case nil: return nil
        }
    }

    private var bannerText: String {
        if view.isOver { return "Game over" }
        if let actor = view.actor {
            guard actor == context.me else { return "\(context.name(actor))'s turn" }
            if let legal = view.legal, legal.callAmount > 0 { return "Your turn — \(legal.callAmount) to call" }
            return "Your turn"
        }
        switch view.phase {
        case .waiting:
            if view.handNumber == 0 {
                if view.timer != nil { return "The first hand is coming up" }
                return context.isHost ? "Tap Deal to start" : "Waiting for \(context.name(view.hostID)) to deal"
            }
            return "Next hand coming up"
        case .handComplete:
            return view.lastHand?.summary ?? "Hand over"
        default:
            return view.progressText ?? view.phase.title
        }
    }

    private var bannerSymbol: String? {
        if view.actor != nil { return nil }
        switch view.phase {
        case .shuffling: return "shuffle"
        case .dealing, .flop, .turn, .river: return "rectangle.portrait.on.rectangle.portrait.angled"
        case .showdown: return "eye"
        case .handComplete: return "trophy.fill"
        case .verifying: return "checkmark.shield"
        case .waiting: return "play.circle"
        default: return nil
        }
    }
}

/// My two hole cards (read from LocalState — they never travel in a view), or face-down placeholders while the
/// deck is being shuffled and dealt.
struct MyCardsShelf: View {
    let context: GameViewContext<HoldEm>
    let cards: [Card]?

    private var view: HoldEm.PublicView { context.publicView }
    private var seat: HoldEm.SeatView? { view.seat(context.me) }

    var body: some View {
        if let cards {
            HandView(cards: cards, size: .large, title: title(cards)) { _ in }
                .opacity(seat?.status == .folded ? 0.5 : 1)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            VStack(spacing: 8) {
                Text(placeholderText)
                    .font(.caption.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if isBeingDealt {
                    HStack(spacing: 10) {
                        CardBackView(size: .large)
                        CardBackView(size: .large)
                    }
                    .overlay {
                        if let progress = view.progress {
                            ProgressView(value: progress)
                                .tint(.white)
                                .padding(.horizontal, 24)
                        } else {
                            ProgressView().tint(.white)
                        }
                    }
                    .phaseAnimator([false, true]) { content, lifted in
                        content.offset(y: lifted ? -3 : 0)
                    } animation: { _ in .easeInOut(duration: 0.8) }
                }
                if seat?.isSittingOut == true && !view.isOver {
                    Button("Sit back in", systemImage: "arrow.uturn.backward.circle") { context.send(.sitIn) }
                        .buttonStyle(.bigPrimary)
                        .padding(.horizontal, 24)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .rect(cornerRadius: 28))
            .padding(.horizontal, 8)
        }
    }

    private var isBeingDealt: Bool {
        guard let seat, seat.status == .active || seat.status == .allIn else { return false }
        return view.phase == .shuffling || view.phase == .dealing
    }

    private func title(_ cards: [Card]) -> String {
        guard seat?.status != .folded else { return "Your cards (folded)" }
        let name = HoldEmPresentation.myHandDescription(hole: cards, board: view.community)
        return name.map { "Your cards · \($0)" } ?? "Your cards"
    }

    private var placeholderText: String {
        if let seat, seat.isSittingOut {
            return "Your phone stopped answering, so you're sitting out. Tap below to be dealt in from the next hand."
        }
        if let seat, seat.isGone { return "You left the table" }
        if let seat, seat.status == .out, view.handNumber > 0 {
            return seat.eliminatedInHand.map { "You're out (hand \($0)). Enjoy the show!" } ?? "You're watching this hand"
        }
        if isBeingDealt { return view.progressText ?? "Shuffling the deck…" }
        if view.phase == .waiting {
            return view.handNumber == 0 && view.timer == nil ? "Cards are dealt when the host starts" : "Waiting for the next hand"
        }
        return "Waiting for the next hand"
    }
}

/// What I can do now: fold / check or call / raise (with slider and quick sizes) on my turn, or deal for the host.
struct HoldEmActionBar: View {
    let context: GameViewContext<HoldEm>
    let timerStart: Date
    @State private var raising = false
    @State private var raiseValue: Double = 0
    /// The action just tapped, until the host answers: its button shows a spinner and the others ignore taps, so a
    /// joining phone reacts at once and an impatient second tap cannot earn a "not your turn" toast.
    @State private var sent: Sent?
    @State private var tapCount = 0

    private struct Sent: Equatable {
        var decision: String
        var button: String
    }

    private var view: HoldEm.PublicView { context.publicView }
    private var isSending: Bool { sent != nil }

    var body: some View {
        Group {
            if view.isOver {
                EmptyView()
            } else if let legal = context.privateView.legal, view.actor == context.me {
                myTurn(legal)
            } else if view.phase == .waiting {
                waiting
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .animation(.snappy, value: raising)
        .animation(.snappy, value: sent)
        .onChange(of: view.actor) { _, _ in raising = false }
        .onChange(of: context.updateCount) { _, _ in
            if let sent, sent.decision != HoldEmPresentation.decisionKey(context.publicView) { self.sent = nil }
        }
        .onChange(of: context.lastError) { _, error in
            // Refused (the session toasts why): let the player act again at once.
            if error != nil { sent = nil }
        }
        .task(id: sent) {
            // If the host never answers, give the buttons back.
            guard sent != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            sent = nil
        }
        .sensoryFeedback(.impact(weight: .light), trigger: tapCount)
    }

    /// Sends `action` once per decision; `button` names the button that shows the spinner.
    private func send(_ action: HoldEm.Action, button: String) {
        guard sent == nil else { return }
        sent = Sent(decision: HoldEmPresentation.decisionKey(view), button: button)
        tapCount += 1
        context.send(action)
    }

    /// The button's title, with a spinner in front while its action is on the way to the host.
    @ViewBuilder
    private func sendingLabel(_ title: String, button: String) -> some View {
        if sent?.button == button {
            HStack(spacing: 8) {
                ProgressView()
                Text(title)
            }
        } else {
            Text(title)
        }
    }

    private func myTurn(_ legal: LegalActions) -> some View {
        VStack(spacing: 10) {
            if raising && legal.canRaise {
                RaisePanel(legal: legal, pot: view.pot, bigBlind: view.blinds.big, value: $raiseValue) { amount in
                    guard !isSending else { return }
                    raising = false
                    send(amount >= legal.maxRaiseTo ? .allIn : .raise(to: amount), button: "raise")
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    if let timer = view.timer {
                        clock(timer, size: 40)
                    }
                    Button { send(.fold, button: "fold") } label: { sendingLabel("Fold", button: "fold") }
                        .buttonStyle(.bigSecondary)
                        .disabled(isSending)
                    Button { send(legal.canCheck ? .check : .call, button: "call") } label: {
                        sendingLabel(callTitle(legal), button: "call")
                    }
                    .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 2)))
                    .disabled(isSending)
                    if legal.canRaise {
                        Button {
                            if !raising { raiseValue = Double(legal.minRaiseTo) }
                            raising.toggle()
                        } label: {
                            sendingLabel(raising ? "Close" : (legal.isOpening ? "Bet…" : "Raise…"), button: "raise")
                        }
                        .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 5)))
                        .disabled(isSending)
                    }
                }
            }
        }
    }

    /// The host's countdown, animated locally from when this phone saw it start.
    private func clock(_ timer: HoldEm.TimerView, size: CGFloat) -> some View {
        TimelineView(.periodic(from: timerStart, by: 0.25)) { timeline in
            CountdownRing(remaining: timer.seconds - timeline.date.timeIntervalSince(timerStart),
                          total: timer.seconds, size: size)
        }
        .accessibilityLabel(Text(timer.label))
    }

    /// Fewer than two players can be dealt in until a sat-out player comes back (the host can still end the game).
    private var waitingForSatOutPlayers: Bool {
        view.handNumber > 0 && view.timer == nil && view.seats.contains { $0.isSittingOut }
    }

    private func callTitle(_ legal: LegalActions) -> String {
        if legal.canCheck { return "Check" }
        return legal.callIsAllIn ? "All-in \(legal.callAmount)" : "Call \(legal.callAmount)"
    }

    private var waiting: some View {
        HStack(spacing: 12) {
            if let timer = view.timer {
                clock(timer, size: 52)
            }
            if waitingForSatOutPlayers {
                Text(view.headline)
                    .font(.headline)
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if context.isHost {
                Button { send(.deal, button: "deal") } label: {
                    sendingLabel(view.handNumber == 0 ? "Deal first hand" : "Deal now", button: "deal")
                }
                .buttonStyle(.bigPrimary)
                .disabled(isSending)
            } else if view.timer != nil {
                Text("Next hand starting…")
                    .font(.headline)
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

#endif
