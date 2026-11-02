#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// Top zone: hand number and blinds, the fairness shield, one menu (history, how the deck stays fair, and the
/// host's "End game now"), whose turn it is and what just happened. Every line has a fixed height (one line of
/// text, scaled down rather than wrapped), so the table below never jumps.
struct HoldEmHeader: View {
    let context: GameViewContext<HoldEm>
    let badge: (text: String, symbol: String, isGood: Bool?)?
    let onHistory: () -> Void
    let onHelp: () -> Void
    let onEndGame: () -> Void

    private var view: HoldEm.PublicView { context.publicView }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(headerTitle)
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityLabel(Text("\(headerTitle). Blinds go up in \(view.handsUntilBlindsRise) hands"))
                    .layoutPriority(1)
                Spacer(minLength: 0)
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        if let badge {
                            // Icon only: green shield when the last deal checked out, red when it didn't. The
                            // words are in the history sheet it opens, and in its VoiceOver label.
                            Button(action: onHistory) {
                                Image(systemName: shieldSymbol(badge))
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(badgeTint(badge.isGood) ?? Color.secondary)
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.glass)
                            .accessibilityLabel(Text(badge.text))
                            .accessibilityHint(Text("Shows the last hands"))
                            .transition(.scale.combined(with: .opacity))
                        }
                        Menu {
                            Button("Last hands", systemImage: "clock.arrow.circlepath", action: onHistory)
                            Button("How the deck stays fair", systemImage: "lock.shield", action: onHelp)
                            if context.isHost && !view.isOver {
                                Divider()
                                if view.lastHandCalled {
                                    Button("Keep playing after this hand", systemImage: "arrow.clockwise") {
                                        context.send(.lastHand(false))
                                    }
                                } else {
                                    Button(view.phase == .waiting ? "Make the next hand the last" : "Make this the last hand",
                                           systemImage: "flag.checkered") {
                                        context.send(.lastHand(true))
                                    }
                                }
                                Button("End game now", systemImage: "xmark.octagon", role: .destructive,
                                       action: onEndGame)
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.title3.weight(.semibold))
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.glass)
                        .accessibilityLabel(Text("More"))
                    }
                }
            }
            .padding(.horizontal, 16)
            TurnBanner(text: bannerText, isMyTurn: view.actor == context.me,
                       tint: context.player(context.me).map { Color(buttonPaletteIndex: $0.colorIndex) },
                       systemImage: bannerSymbol)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 12)
            // Swapped by id: the old line goes at once and the new one fades in, never two lines on top of each other.
            // Left blank when it would only repeat the banner ("Shuffling…" twice).
            ZStack {
                Text(view.headline == bannerText ? " " : view.headline)
                    .font(.footnote.weight(.medium))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .id(view.headline == bannerText ? "" : view.headline)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            .frame(height: 18)
            .padding(.horizontal, 16)
            .animation(.snappy, value: view.headline)
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
    }

    /// During a hand: its number and blinds. Between hands: the blinds the next hand is played at.
    private var headerTitle: String {
        let blinds = "Blinds \(view.blinds.small)/\(view.blinds.big)"
        if view.lastHandCalled { return view.phase == .waiting ? "Last hand next · \(blinds)" : "Last hand · \(blinds)" }
        if view.handNumber == 0 { return blinds }
        if view.phase == .waiting || view.phase == .gameOver { return "Next hand · \(blinds)" }
        return "Hand \(view.handNumber) · \(blinds)"
    }

    /// A shield for the fairness check: checked, failed, or (still checking, skipped) the badge's own symbol.
    private func shieldSymbol(_ badge: (text: String, symbol: String, isGood: Bool?)) -> String {
        switch badge.isGood {
        case true?: return "checkmark.shield.fill"
        case false?: return "exclamationmark.shield.fill"
        case nil: return badge.symbol
        }
    }

    private func badgeTint(_ isGood: Bool?) -> Color? {
        switch isGood {
        case true?: return Color(paletteIndex: 2)
        case false?: return Color(paletteIndex: 0)
        case nil: return nil
        }
    }

    /// Short on purpose (one line): the full story is in the headline under it.
    private var bannerText: String {
        if view.isOver { return "Game over" }
        if let actor = view.actor {
            guard actor == context.me else { return "\(context.name(actor))'s turn" }
            if let legal = view.legal, legal.callAmount > 0 { return "Your turn · \(legal.callAmount) to call" }
            return "Your turn"
        }
        switch view.phase {
        case .waiting:
            if view.handNumber == 0 {
                if view.timer != nil { return "The first hand is coming up" }
                return context.isHost ? "Tap Deal to start" : "Waiting for \(context.name(view.hostID)) to deal"
            }
            return "Next hand coming up"
        case .handComplete, .verifying:
            guard let record = view.lastHand, record.handNumber == view.handNumber, !record.cancelled else {
                return view.phase.title
            }
            return HoldEmPresentation.resultBanner(record, me: context.me, name: { context.name($0) })
        case .shuffling: return "Shuffling…"
        case .dealing: return "Dealing…"
        default:
            return view.phase.title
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

/// My seat, under the table: my two hole cards (read from LocalState — they never travel in a view), what they
/// make so far, my chips, the dealer button and blinds, and my bet. Before my cards arrive it shows face-down cards
/// (or empty slots) in the same place, and it always has the same height, so dealing never shifts the table.
struct MyHandRow: View {
    let context: GameViewContext<HoldEm>
    let cards: [Card]?
    /// Winning cards while the hand's result is up.
    let highlight: Set<Card>
    let showsResult: Bool

    static let cardSize = CardSize.medium
    static let height: CGFloat = CardSize.medium.height + 20

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var view: HoldEm.PublicView { context.publicView }
    private var seat: HoldEm.SeatView? { view.seat(context.me) }
    private var isMyTurn: Bool { view.actor == context.me }

    var body: some View {
        HStack(spacing: 12) {
            cardsView
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("You")
                        .font(.subheadline.weight(.heavy))
                        .fontDesign(.rounded)
                    if seat?.isDealer == true { DealerButton() }
                    if seat?.isSmallBlind == true || seat?.isBigBlind == true { BlindTag(isBig: seat?.isBigBlind == true) }
                    Spacer(minLength: 4)
                    Label {
                        Text(chipText)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(seat?.chips ?? 0)))
                    } icon: {
                        Image(systemName: "circle.circle.fill").foregroundStyle(Color(paletteIndex: 3))
                    }
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .lineLimit(1)
                }
                ZStack(alignment: .topLeading) {
                    Text(hint)
                        .font(.headline)
                        .fontDesign(.rounded)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .id(hint)
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if let footnote {
                    Text(footnote)
                        .font(.caption.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(footnoteIsGood ? Color(paletteIndex: 2) : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .contentTransition(.numericText())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(height: Self.height)
        .glassEffect(isMyTurn ? Glass.regular.tint(myTint.opacity(0.35)) : Glass.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 8)
        .animation(.snappy, value: isMyTurn)
        .animation(.snappy, value: hint)
        .accessibilityElement(children: .combine)
    }

    private var myTint: Color { context.player(context.me).map { Color(player: $0) } ?? AppTheme.accent }

    @ViewBuilder private var cardsView: some View {
        HStack(spacing: 6) {
            if let cards {
                ForEach(cards, id: \.self) { card in
                    HighlightedCard(card: card, size: Self.cardSize, isHighlighted: showsResult && highlight.contains(card),
                                    isDimmed: seat?.status == .folded
                                        || (showsResult && !highlight.isEmpty && !highlight.contains(card)))
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                }
            } else if isBeingDealt {
                if reduceMotion {
                    ForEach(0..<2, id: \.self) { _ in CardBackView(size: Self.cardSize) }
                        .transition(.opacity)
                } else {
                    ForEach(0..<2, id: \.self) { _ in CardBackView(size: Self.cardSize) }
                        .phaseAnimator([false, true]) { content, lifted in
                            content.offset(y: lifted ? -3 : 0)
                        } animation: { _ in .easeInOut(duration: 0.8) }
                        .transition(.opacity)
                }
            } else {
                ForEach(0..<2, id: \.self) { _ in CardSlotView(size: Self.cardSize) }
            }
        }
        .frame(width: Self.cardSize.width * 2 + 6, alignment: .leading)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: cards)
    }

    private var isBeingDealt: Bool {
        guard let seat, seat.status == .active || seat.status == .allIn else { return false }
        return view.phase == .shuffling || view.phase == .dealing
    }

    private var chipText: String {
        guard let seat else { return "" }
        return seat.status == .allIn ? "All-in" : "\(seat.chips)"
    }

    /// What my cards make, or why there are none.
    private var hint: String {
        if let seat, seat.isSittingOut { return "You're sitting out" }
        if let seat, seat.isGone { return "You left the table" }
        if let seat, seat.status == .out, view.handNumber > 0 {
            return seat.eliminatedInHand.map { "You're out (hand \($0))" } ?? "You're watching"
        }
        if let cards {
            let made = HoldEmPresentation.handHint(hole: cards, board: view.community) ?? "Your cards"
            return seat?.status == .folded ? "Folded · \(made)" : made
        }
        if isBeingDealt { return "Your cards are on the way…" }
        if view.phase == .waiting {
            if view.handNumber == 0 {
                return view.timer == nil ? "Cards are dealt when the host starts" : "First hand coming up"
            }
            return "Next hand coming up"
        }
        return "Waiting for the next hand"
    }

    /// My winnings, my bet this round, or my last action.
    private var footnote: String? {
        guard let seat else { return nil }
        if showsResult, let won = seat.won, won > 0 { return "+\(won)" }
        if seat.betThisRound > 0 { return "Bet \(seat.betThisRound)" }
        return seat.lastAction
    }

    private var footnoteIsGood: Bool { showsResult && (seat?.won ?? 0) > 0 }
}

/// What I can do now, in a zone of fixed height so the table never moves:
/// - my turn: one-tap quick raises (min, half pot, pot, all-in with a confirmation) above one-tap fold and
///   check/call; the slider button swaps the quick raises for a slider and its own confirm button;
/// - someone else's turn while I'm in the hand: "Check/Fold" or "Check" chosen in advance (played on my turn);
/// - between hands: the host's Deal button and the countdown; when sat out, "Sit back in".
struct HoldEmActionBar: View {
    let context: GameViewContext<HoldEm>
    let timerStart: Date
    @State private var sizing = false
    @State private var raiseValue: Double = 0
    /// An all-in raise tapped once: the bottom row asks to confirm it.
    @State private var confirmingAllIn: Int?
    @State private var preAction: HoldEmPresentation.PreActionChoice?
    /// True for a moment after my turn arrives: the pre-action buttons turn into Fold / Call in the same spot, so
    /// a tap aimed at a pre-action as the turn flips must not land on a live action.
    @State private var turnJustArrived = false
    /// The action just tapped, until the host answers: its button shows a spinner and the others ignore taps, so a
    /// joining phone reacts at once and an impatient second tap cannot earn a "not your turn" toast.
    @State private var sent: Sent?
    @State private var tapCount = 0

    static let rowHeight: CGFloat = 50
    static let height: CGFloat = rowHeight * 2 + 8

    private struct Sent: Equatable {
        var decision: String
        var button: String
    }

    /// How long the my-turn buttons ignore taps after the turn arrives.
    static let turnArrivalGuard: Duration = .milliseconds(350)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var view: HoldEm.PublicView { context.publicView }
    private var isSending: Bool { sent != nil }
    private var mySeat: HoldEm.SeatView? { view.seat(context.me) }
    private var myLegal: LegalActions? { view.actor == context.me ? context.privateView.legal : nil }

    var body: some View {
        Group {
            if view.isOver {
                Color.clear
            } else if let seat = mySeat, seat.isSittingOut {
                Button("Sit back in", systemImage: "arrow.uturn.backward.circle") { context.send(.sitIn) }
                    .buttonStyle(.bigPrimary)
            } else if let legal = myLegal {
                myTurn(legal)
                    .allowsHitTesting(!turnJustArrived)
            } else if view.phase == .waiting {
                waiting
            } else if canPreAct {
                preActions
            } else {
                status
            }
        }
        .frame(height: Self.height)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .animation(.snappy, value: sizing)
        .animation(.snappy, value: confirmingAllIn)
        .animation(.snappy, value: sent)
        .animation(.snappy, value: myLegal != nil)
        .onChange(of: view.actor) { _, _ in
            sizing = false
            confirmingAllIn = nil
        }
        // The public and private views arrive separately, so wait for my legal actions rather than the turn alone.
        .onChange(of: myLegal, initial: true) { _, _ in playPreActionIfMyTurn() }
        .onChange(of: view.handNumber) { _, _ in preAction = nil }
        .onChange(of: view.phase) { _, _ in
            // A new street: a choice made before these cards came out no longer applies.
            if let choice = preAction, !choice.applies(to: view) { preAction = nil }
        }
        .task(id: myLegal != nil) {
            guard myLegal != nil else { return turnJustArrived = false }
            turnJustArrived = true
            try? await Task.sleep(for: Self.turnArrivalGuard)
            turnJustArrived = false
        }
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
        sizing = false
        confirmingAllIn = nil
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
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    // MARK: My turn

    private func myTurn(_ legal: LegalActions) -> some View {
        VStack(spacing: 8) {
            Group {
                if sizing && legal.canRaise {
                    RaiseSlider(legal: legal, bigBlind: view.blinds.big, value: $raiseValue)
                } else if let amount = confirmingAllIn {
                    Text("Go all-in for \(amount)?")
                        .font(.headline)
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity)
                } else if legal.canRaise {
                    QuickRaiseRow(legal: legal, pot: view.pot, isSending: isSending, onRaise: quickRaise) {
                        raiseValue = Double(legal.minRaiseTo)
                        sizing = true
                    }
                } else {
                    Text(legal.callIsAllIn ? "Calling puts you all-in" : "No raise possible: call or fold")
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: Self.rowHeight)
            .transition(.opacity)
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    if sizing && legal.canRaise {
                        let amount = HoldEmPresentation.snapRaise(raiseValue, legal: legal, bigBlind: view.blinds.big)
                        Button("Back") { sizing = false }
                            .buttonStyle(.bigSecondary)
                            .frame(maxWidth: 110)
                        Button { raise(amount, legal: legal) } label: {
                            sendingLabel(HoldEmPresentation.raiseTitle(legal, amount: amount), button: "raise")
                        }
                        .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: 5)))
                        .contentTransition(.numericText(value: Double(amount)))
                        .disabled(isSending)
                    } else if let amount = confirmingAllIn {
                        Button("Cancel") { confirmingAllIn = nil }
                            .buttonStyle(.bigSecondary)
                            .frame(maxWidth: 110)
                        Button { send(.allIn, button: "raise") } label: {
                            sendingLabel("All-in \(amount)", button: "raise")
                        }
                        .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: 0)))
                        .disabled(isSending)
                    } else {
                        if let timer = view.timer {
                            clock(timer, size: 40)
                        } else {
                            // Keep Fold and Call in the same place whether or not a countdown is running.
                            Color.clear.frame(width: 40, height: 40)
                        }
                        Button { send(.fold, button: "fold") } label: { sendingLabel("Fold", button: "fold") }
                            .buttonStyle(.bigSecondary)
                            .disabled(isSending)
                        Button { send(legal.canCheck ? .check : .call, button: "call") } label: {
                            sendingLabel(callTitle(legal), button: "call")
                        }
                        .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: 2)))
                        .disabled(isSending)
                    }
                }
            }
            .frame(height: Self.rowHeight)
        }
    }

    /// One tap raises at once; all-in asks first.
    private func quickRaise(_ amount: Int, legal: LegalActions) {
        if HoldEmPresentation.needsConfirmation(amount, legal: legal) {
            confirmingAllIn = amount
        } else {
            raise(amount, legal: legal)
        }
    }

    private func raise(_ amount: Int, legal: LegalActions) {
        send(amount >= legal.maxRaiseTo ? .allIn : .raise(to: amount), button: "raise")
    }

    private func callTitle(_ legal: LegalActions) -> String {
        if legal.canCheck { return "Check" }
        return legal.callIsAllIn ? "All-in \(legal.callAmount)" : "Call \(legal.callAmount)"
    }

    /// The host's countdown, animated locally from when this phone saw it start.
    private func clock(_ timer: HoldEm.TimerView, size: CGFloat) -> some View {
        TimelineView(.periodic(from: timerStart, by: 0.25)) { timeline in
            CountdownRing(remaining: timer.seconds - timeline.date.timeIntervalSince(timerStart),
                          total: timer.seconds, size: size)
        }
        .accessibilityLabel(Text(timer.label))
    }

    // MARK: Someone else's turn

    /// I'm still in a betting round that is someone else's turn.
    private var canPreAct: Bool {
        guard view.phase.isBetting, view.actor != nil, view.actor != context.me, let seat = mySeat else { return false }
        return seat.status == .active
    }

    private var preActions: some View {
        VStack(spacing: 8) {
            status.frame(height: Self.rowHeight)
            HStack(spacing: 10) {
                ForEach(HoldEmPresentation.PreAction.allCases, id: \.self) { action in
                    let choice = HoldEmPresentation.PreActionChoice(action: action, hand: view.handNumber, phase: view.phase)
                    let isOn = preAction == choice
                    Button {
                        preAction = isOn ? nil : choice
                        tapCount += 1
                    } label: {
                        Label(action.title, systemImage: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline.weight(.bold))
                            .fontDesign(.rounded)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .tint(isOn ? Color(paletteIndex: 2) : nil)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .frame(height: Self.rowHeight)
        }
    }

    /// When my turn comes, plays the action chosen in advance (if it still applies) and clears it.
    private func playPreActionIfMyTurn() {
        guard let choice = preAction else { return }
        guard choice.applies(to: view) else {
            preAction = nil
            return
        }
        guard let legal = myLegal else { return }
        preAction = nil
        if let action = HoldEmPresentation.resolve(choice.action, legal: legal) {
            send(action, button: action == .fold ? "fold" : "call")
        }
    }

    /// Who we are waiting for (or what the deck is doing), with the thinking dots.
    private var status: some View {
        HStack(spacing: 10) {
            if view.actor == context.me {
                ProgressView()
                Text("Your turn")
            } else if let actor = view.actor, let player = context.player(actor) {
                PlayerAvatarView(player: player, size: 30)
                Text("\(player.name) is thinking")
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Image(systemName: "ellipsis")
                    .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
            } else if view.phase == .shuffling || view.phase == .dealing || view.phase == .showdown {
                ProgressView()
                Text(view.progressText ?? view.phase.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else if mySeat?.status == .folded {
                Text("You folded · next hand soon")
            } else {
                Text(view.phase == .handComplete || view.phase == .verifying ? "Next hand in a moment" : view.phase.title)
            }
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Between hands

    /// Fewer than two players can be dealt in until a sat-out player comes back (the host can still end the game).
    private var waitingForSatOutPlayers: Bool {
        view.handNumber > 0 && view.timer == nil && view.seats.contains { $0.isSittingOut }
    }

    private var waiting: some View {
        HStack(spacing: 12) {
            if let timer = view.timer {
                clock(timer, size: 48)
            }
            if waitingForSatOutPlayers {
                Text(view.headline)
                    .font(.headline)
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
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
        .frame(maxHeight: .infinity)
    }
}
#endif
