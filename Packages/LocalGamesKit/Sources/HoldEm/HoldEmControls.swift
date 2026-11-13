#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// Top zone: hand number, blinds and ante, the fairness shield, one menu (table settings, history, how the deck
/// stays fair, and the host's "End game now"), whose turn it is and what just happened. All on solid crockery
/// (no glass over the table). Every line has a fixed height (one line of text, scaled down rather than wrapped),
/// so the table below never jumps.
struct HoldEmHeader: View {
    let context: GameViewContext<HoldEm>
    let badge: (text: String, symbol: String, isGood: Bool?)?
    let onHistory: () -> Void
    let onHelp: () -> Void
    let onSettings: () -> Void
    let onEndGame: () -> Void

    private var view: HoldEm.PublicView { context.publicView }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                // The blinds capsule is the table settings' one-tap door during play (the full card sits on the
                // cloth only before the first hand): blinds, ante, the clock and rebuys, read-only once dealt.
                Button(action: onSettings) {
                    HStack(spacing: 8) {
                        Text(headerTitle)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Image(systemName: "slider.horizontal.3")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(AppTheme.Ink.secondary)
                    }
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .padding(.leading, 14)
                    .padding(.trailing, 12)
                    .frame(minHeight: 40)
                    .hudSolid(in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(.capsule)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(Text("\(headerTitle). \(riseText)"))
                .accessibilityHint(Text("Shows the table settings"))
                .layoutPriority(1)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    if let badge {
                        // Icon only: sage shield when the last deal checked out, tomato when it didn't. The words
                        // are in the history sheet it opens, and in its VoiceOver label.
                        Button(action: onHistory) {
                            TableIconLabel(systemImage: shieldSymbol(badge), tint: badgeTint(badge.isGood) ?? AppTheme.Ink.secondary)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel(Text(badge.text))
                        .accessibilityHint(Text("Shows the last hands"))
                        .transition(.scale.combined(with: .opacity))
                    }
                    Menu {
                        Button("Table settings", systemImage: "slider.horizontal.3", action: onSettings)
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
                        TableIconLabel(systemImage: "ellipsis")
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(Text("More"))
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            TableTurnLine(text: bannerText, isMyTurn: view.actor == context.me,
                          tint: context.player(context.me).map { Color(buttonPaletteIndex: $0.colorIndex) } ?? AppTheme.accent,
                          systemImage: bannerSymbol)
                .padding(.horizontal, 12)
            // Swapped by id: the old line goes at once and the new one fades in, never two lines on top of each other.
            // Left blank when it would only repeat the banner ("Shuffling…" twice).
            ZStack {
                Text(subline)
                    .font(.footnote.weight(.medium))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .id(subline)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            .frame(height: 18)
            .padding(.horizontal, 16)
            .animation(.snappy, value: view.headline)
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
    }

    /// What just happened, under the banner. Left blank when it would only repeat the banner ("Shuffling…"
    /// twice), and before the first hand while its countdown runs: the banner already says it is coming up.
    private var subline: String {
        if view.headline == bannerText { return " " }
        if view.handNumber == 0 && view.phase == .waiting && view.timer != nil { return " " }
        return view.headline
    }

    /// During a hand: its number, blinds and ante. Between hands: the blinds the next hand is played at.
    private var headerTitle: String {
        let ante = view.ante ?? 0
        let blinds = "Blinds \(view.blinds.small)/\(view.blinds.big)" + (ante > 0 ? " · Ante \(ante)" : "")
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
        case true?: return AppTheme.Accent.sage
        case false?: return AppTheme.Accent.tomato
        case nil: return nil
        }
    }

    /// For VoiceOver: when the blinds next go up.
    private var riseText: String {
        guard view.tableSettings.blindsRise, view.handsUntilBlindsRise > 0 else { return "Blinds stay the same" }
        return view.handsUntilBlindsRise == 1 ? "Blinds go up after this hand" : "Blinds go up in \(view.handsUntilBlindsRise) hands"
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

/// My placemat, at the near edge of the table: my two hole cards lying on it (read from LocalState — they never
/// travel in a view), what they make so far, my stack, the jar lids for the dealer and blinds, and my bet. On my
/// turn the mat lifts and its band, in my colour, thickens and runs down like a clock if the table has a turn
/// timer. Before my cards arrive it shows face-down cards (or empty places) in the same spot, and it always has the
/// same height, so dealing never shifts the table. A medium tap when my stakes go in, a success tap when I win.
struct MyHandRow: View {
    let context: GameViewContext<HoldEm>
    let cards: [Card]?
    /// Winning cards while the hand's result is up.
    let highlight: Set<Card>
    let showsResult: Bool
    /// When the current turn's clock started on this phone.
    var timerStart = Date()

    static let cardSize = CardSize.medium
    static let height: CGFloat = CardSize.medium.height + 20

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var view: HoldEm.PublicView { context.publicView }
    private var seat: HoldEm.SeatView? { view.seat(context.me) }
    private var isMyTurn: Bool { view.actor == context.me }
    private var iWon: Bool { showsResult && (seat?.won ?? 0) > 0 }

    var body: some View {
        HStack(spacing: 12) {
            cardsView
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text("You")
                        .font(.subheadline.weight(.heavy))
                        .fontDesign(.rounded)
                        .foregroundStyle(HoldEmLook.ink.color)
                    if seat?.isDealer == true { JarLidView(kind: .dealer, diameter: 20) }
                    if seat?.isBigBlind == true { JarLidView(kind: .bigBlind, diameter: 20) }
                    else if seat?.isSmallBlind == true { JarLidView(kind: .smallBlind, diameter: 20) }
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        if let seat, seat.chips > 0 {
                            StakeStackView(amount: seat.chips, width: 13)
                                .equatable()
                        }
                        Text(chipText)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(seat?.chips ?? 0)))
                    }
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(HoldEmLook.ink.color)
                    .lineLimit(1)
                }
                ZStack(alignment: .topLeading) {
                    Text(hint)
                        .font(.headline)
                        .fontDesign(.rounded)
                        .foregroundStyle(HoldEmLook.ink.color)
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
                        .foregroundStyle(iWon ? HoldEmLook.winInk.color : HoldEmLook.inkSecondary.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .contentTransition(.numericText())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(height: Self.height)
        .background { mat }
        .selectionOutline(iWon ? AppTheme.Accent.butter : nil, radius: 18)
        .shadow(color: HoldEmLook.contact.color.opacity(isMyTurn ? 0.2 : 0), radius: 10, y: 6)
        .scaleEffect(isMyTurn && !reduceMotion ? 1.01 : 1)
        .padding(.horizontal, 10)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: isMyTurn)
        .animation(.snappy, value: hint)
        // My stakes set down on the table (a bet, a call, a blind), and the pot coming my way.
        .sensoryFeedback(.impact(weight: .medium), trigger: seat?.betThisRound ?? 0) { old, new in new > old }
        .sensoryFeedback(.success, trigger: iWon) { _, new in new }
        .accessibilityElement(children: .combine)
    }

    private var myTint: Color { context.player(context.me).map { Color(buttonPaletteIndex: $0.colorIndex) } ?? AppTheme.accent }

    /// My placemat; on my timed turn its band runs down.
    @ViewBuilder private var mat: some View {
        if isMyTurn, let timer = view.timer, timer.seconds > 0 {
            TimelineView(.periodic(from: timerStart, by: 0.25)) { timeline in
                let left = max(0, timer.seconds - timeline.date.timeIntervalSince(timerStart))
                PlacematBackground(band: myTint, bandWidth: 4.5, drain: left / timer.seconds, radius: 18)
                    .animation(.linear(duration: 0.25), value: left)
            }
        } else {
            PlacematBackground(band: myTint, bandWidth: isMyTurn ? 4.5 : 3, radius: 18)
        }
    }

    @ViewBuilder private var cardsView: some View {
        HStack(spacing: 6) {
            if let cards {
                ForEach(Array(cards.enumerated()), id: \.element) { i, card in
                    // Dealt from the deck up the table, each lying a little crooked on the mat.
                    HighlightedCard(card: card, size: Self.cardSize, isHighlighted: showsResult && highlight.contains(card),
                                    isDimmed: seat?.status == .folded
                                        || (showsResult && !highlight.isEmpty && !highlight.contains(card)))
                        .rotationEffect(.degrees(i == 0 ? -3 : 2.5))
                        .transition(.asymmetric(
                            insertion: AnyTransition.laidDown(from: CGSize(width: 40, height: -150), tilt: -14,
                                                              reduceMotion: reduceMotion)
                                .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)
                                    .delay(reduceMotion ? 0 : Double(i) * 0.1)),
                            removal: .opacity))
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
                ForEach(0..<2, id: \.self) { _ in MatCardPlace(size: Self.cardSize) }
            }
        }
        .frame(width: Self.cardSize.width * 2 + 6, alignment: .leading)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: cards)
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
                // The banner above already says the first hand is coming up; say something else here.
                return view.timer == nil ? "Cards are dealt when the host starts" : "Your cards will appear here"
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
}

/// An empty place on my placemat where a hole card will lie: a faint pressed outline in the weave.
struct MatCardPlace: View {
    let size: CardSize

    var body: some View {
        RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
            .fill(HoldEmLook.placematWeave.color.opacity(0.35))
            .overlay {
                RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
                    .strokeBorder(HoldEmLook.placematWeave.mixed(with: KitchenPalette.contact, amount: 0.2).color.opacity(0.7),
                                  style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
            }
            .frame(width: size.width, height: size.height)
            .accessibilityHidden(true)
    }
}

/// What I can do now, in a zone of fixed height so the table never moves. It sits on the tablecloth, so any words
/// written straight on it are in the table's fixed ink (the buttons are crockery and follow the shell):
/// - my turn: one-tap quick raises (min, half pot, pot, all-in with a confirmation) above one-tap fold and
///   check/call; the slider button swaps the quick raises for the stack slider (a stack pushed forward that grows
///   as it goes) and its own confirm button;
/// - someone else's turn while I'm in the hand: "Check/Fold" or "Check" chosen in advance (played on my turn);
/// - between hands: the host's Deal button and the countdown; when sat out, "Sit back in".
struct HoldEmActionBar: View {
    let context: GameViewContext<HoldEm>
    let timerStart: Date
    /// Opens the table settings (the host, before the first hand).
    var onSettings: (() -> Void)? = nil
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
                Button { context.send(.sitIn) } label: {
                    Label("Sit back in", systemImage: "arrow.uturn.backward.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.hudCapsule(fill: AppTheme.Accent.terracotta, minHeight: Self.rowHeight))
            } else if let legal = myLegal {
                myTurn(legal)
                    .allowsHitTesting(!turnJustArrived)
            } else if view.phase == .waiting {
                waiting
            } else if canPreAct {
                preActions
            } else if let soFar = HoldEmPresentation.handSoFar(view) {
                // Nothing to press (folded, out, or the deal is running): the status on top and the hand so far
                // written large under it, so the bottom of the screen still follows the hand. Same two-row height
                // as the buttons, so nothing moves when they come back.
                VStack(spacing: 8) {
                    status.frame(height: Self.rowHeight)
                    HandSoFarRow(soFar: soFar)
                        .frame(height: Self.rowHeight)
                }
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

    /// The button's title, with a spinner in front while its action is on the way to the host. Fills the button's
    /// width (the solid capsules size to their label).
    @ViewBuilder
    private func sendingLabel(_ title: String, button: String) -> some View {
        Group {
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
        .frame(maxWidth: .infinity)
    }

    /// Button colours: tokens, never player colours (the player's own colour is their seat outline).
    private static let callFill = AppTheme.Accent.sage
    private static let raiseFill = AppTheme.Accent.terracotta
    private static let allInFill = AppTheme.Accent.tomato

    // MARK: My turn

    private func myTurn(_ legal: LegalActions) -> some View {
        VStack(spacing: 8) {
            Group {
                if sizing && legal.canRaise {
                    StackSlider(legal: legal, bigBlind: view.blinds.big, value: $raiseValue)
                } else if let amount = confirmingAllIn {
                    Text("Go all-in for \(amount)?")
                        .font(.headline)
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(HoldEmLook.ink.color)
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
                        .foregroundStyle(HoldEmLook.ink.color)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: Self.rowHeight)
            .transition(.opacity)
            HStack(spacing: 10) {
                if sizing && legal.canRaise {
                    let amount = HoldEmPresentation.snapRaise(raiseValue, legal: legal, bigBlind: view.blinds.big)
                    Button { sizing = false } label: { Text("Back").frame(maxWidth: .infinity) }
                        .buttonStyle(.hudCapsule(minHeight: Self.rowHeight))
                        .frame(maxWidth: 110)
                    Button { raise(amount, legal: legal) } label: {
                        sendingLabel(HoldEmPresentation.raiseTitle(legal, amount: amount), button: "raise")
                    }
                    .buttonStyle(.hudCapsule(fill: amount >= legal.maxRaiseTo ? Self.allInFill : Self.raiseFill,
                                             minHeight: Self.rowHeight))
                    .contentTransition(.numericText(value: Double(amount)))
                    .disabled(isSending)
                } else if let amount = confirmingAllIn {
                    Button { confirmingAllIn = nil } label: { Text("Cancel").frame(maxWidth: .infinity) }
                        .buttonStyle(.hudCapsule(minHeight: Self.rowHeight))
                        .frame(maxWidth: 110)
                    Button { send(.allIn, button: "raise") } label: {
                        sendingLabel("All-in \(amount)", button: "raise")
                    }
                    .buttonStyle(.hudCapsule(fill: Self.allInFill, minHeight: Self.rowHeight))
                    .disabled(isSending)
                } else {
                    if let timer = view.timer {
                        clock(timer, size: 44)
                    } else {
                        // Keep Fold and Call in the same place whether or not a countdown is running.
                        Color.clear.frame(width: 50, height: 50)
                    }
                    Button { send(.fold, button: "fold") } label: { sendingLabel("Fold", button: "fold") }
                        .buttonStyle(.hudCapsule(minHeight: Self.rowHeight))
                        .disabled(isSending)
                    Button { send(legal.canCheck ? .check : .call, button: "call") } label: {
                        sendingLabel(callTitle(legal), button: "call")
                    }
                    .buttonStyle(.hudCapsule(fill: legal.callIsAllIn ? Self.allInFill : Self.callFill,
                                             minHeight: Self.rowHeight))
                    .disabled(isSending)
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
                .padding(3)
                .background(AppTheme.Surface.card, in: .circle)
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
                            .contentTransition(.symbolEffect(.replace))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.hudCapsule(fill: isOn ? Self.callFill : nil, minHeight: Self.rowHeight))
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
        .foregroundStyle(HoldEmLook.ink.color)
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
                    .foregroundStyle(HoldEmLook.ink.color)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if context.isHost {
                if view.handNumber == 0, let onSettings {
                    // Before the first hand: the table settings, next to the deal.
                    Button(action: onSettings) {
                        Label("Settings", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.hudCapsule(minHeight: Self.rowHeight))
                    .frame(maxWidth: 150)
                }
                Button { send(.deal, button: "deal") } label: {
                    sendingLabel(view.handNumber == 0 ? "Deal first hand" : "Deal now", button: "deal")
                }
                .buttonStyle(.hudCapsule(fill: Self.raiseFill, minHeight: Self.rowHeight))
                .disabled(isSending)
            } else if view.timer != nil {
                Text(view.handNumber == 0 ? "Cards when the ring runs out" : "Next hand starting…")
                    .font(.headline)
                    .fontDesign(.rounded)
                    .foregroundStyle(HoldEmLook.ink.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if view.handNumber == 0 {
                Text("\(context.name(view.hostID)) deals when everyone is ready")
                    .font(.headline)
                    .fontDesign(.rounded)
                    .foregroundStyle(HoldEmLook.ink.color)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// The hand so far in three short columns written on the cloth (street, pot, players still in), shown in the action
/// bar's lower row while I have nothing to press. Plain words on the table's fixed ink, no crockery, so it never
/// reads as a button.
struct HandSoFarRow: View {
    let soFar: HoldEmPresentation.HandSoFar

    var body: some View {
        HStack(spacing: 0) {
            column(soFar.street, caption: "Street")
            divider
            column("\(soFar.pot)", caption: "Pot")
                .contentTransition(.numericText(value: Double(soFar.pot)))
            divider
            column("\(soFar.stillIn)", caption: soFar.stillIn == 1 ? "Player in" : "Players in")
        }
        .animation(.snappy, value: soFar)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(soFar.street), pot \(soFar.pot), \(soFar.stillIn) still in"))
    }

    private func column(_ value: String, caption: String) -> some View {
        VStack(spacing: 0) {
            Text(value)
                .font(.title3.weight(.heavy))
                .monospacedDigit()
                .foregroundStyle(HoldEmLook.ink.color)
            Text(caption)
                .font(.caption.weight(.semibold))
                .foregroundStyle(HoldEmLook.inkSecondary.color)
        }
        .fontDesign(.rounded)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
    }

    private var divider: some View {
        Rectangle()
            .fill(HoldEmLook.inkSecondary.color.opacity(0.3))
            .frame(width: 1, height: 30)
    }
}
#endif
