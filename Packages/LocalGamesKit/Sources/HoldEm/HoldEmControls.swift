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
                Text(view.handNumber == 0 ? "Blinds \(view.blinds.small)/\(view.blinds.big)"
                     : "Hand \(view.handNumber) · \(view.blinds.small)/\(view.blinds.big)")
                    .font(.caption.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityLabel(Text("Hand \(view.handNumber), blinds \(view.blinds.small) and \(view.blinds.big), they rise in \(view.handsUntilBlindsRise) hands"))
                if let badge {
                    Button(action: onHistory) {
                        Label(badge.text, systemImage: badge.symbol)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .buttonStyle(.glass)
                    .tint(badge.isGood == true ? Color(paletteIndex: 2) : badge.isGood == false ? Color(paletteIndex: 0) : nil)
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
        if let seat, seat.isGone { return "You left the table" }
        if let seat, seat.status == .out, view.handNumber > 0 {
            return seat.eliminatedInHand.map { "You're out (hand \($0)). Enjoy the show!" } ?? "You're watching this hand"
        }
        if isBeingDealt { return view.progressText ?? "Shuffling the deck…" }
        if view.phase == .waiting { return view.handNumber == 0 ? "Cards are dealt when the host starts" : "Waiting for the next hand" }
        return "Waiting for the next hand"
    }
}

/// What I can do now: fold / check or call / raise (with slider and quick sizes) on my turn, or deal for the host.
struct HoldEmActionBar: View {
    let context: GameViewContext<HoldEm>
    let timerStart: Date
    @State private var raising = false
    @State private var raiseValue: Double = 0

    private var view: HoldEm.PublicView { context.publicView }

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
        .onChange(of: view.actor) { _, _ in raising = false }
    }

    private func myTurn(_ legal: LegalActions) -> some View {
        VStack(spacing: 10) {
            if raising && legal.canRaise {
                RaisePanel(legal: legal, pot: view.pot, bigBlind: view.blinds.big, value: $raiseValue) { amount in
                    raising = false
                    context.send(amount >= legal.maxRaiseTo ? .allIn : .raise(to: amount))
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button("Fold") { context.send(.fold) }
                        .buttonStyle(.bigSecondary)
                    Button(callTitle(legal)) { context.send(legal.canCheck ? .check : .call) }
                        .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 2)))
                    if legal.canRaise {
                        Button(raising ? "Close" : (legal.isOpening ? "Bet…" : "Raise…")) {
                            if !raising { raiseValue = Double(legal.minRaiseTo) }
                            raising.toggle()
                        }
                        .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 5)))
                    }
                }
            }
        }
    }

    private func callTitle(_ legal: LegalActions) -> String {
        if legal.canCheck { return "Check" }
        return legal.callIsAllIn ? "All-in \(legal.callAmount)" : "Call \(legal.callAmount)"
    }

    private var waiting: some View {
        HStack(spacing: 12) {
            if let timer = view.timer {
                TimelineView(.periodic(from: timerStart, by: 0.25)) { timeline in
                    CountdownRing(remaining: timer.seconds - timeline.date.timeIntervalSince(timerStart),
                                  total: timer.seconds, size: 52)
                }
                .accessibilityLabel(Text(timer.label))
            }
            if context.isHost {
                Button(view.handNumber == 0 ? "Deal first hand" : "Deal now") { context.send(.deal) }
                    .buttonStyle(.bigPrimary)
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

/// Raise sizing: quick buttons, a slider from the minimum raise to all-in, and the confirm button.
struct RaisePanel: View {
    let legal: LegalActions
    let pot: Int
    let bigBlind: Int
    @Binding var value: Double
    let onConfirm: (Int) -> Void

    var body: some View {
        let amount = HoldEmPresentation.snapRaise(value, legal: legal, bigBlind: bigBlind)
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(HoldEmPresentation.quickRaises(legal, pot: pot), id: \.self) { option in
                    Button(option.label) { value = Double(option.amount) }
                        .buttonStyle(.glass)
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
            }
            if legal.maxRaiseTo > legal.minRaiseTo {
                Slider(value: $value, in: Double(legal.minRaiseTo)...Double(legal.maxRaiseTo)) {
                    Text("Raise amount")
                } minimumValueLabel: {
                    Text("\(legal.minRaiseTo)").font(.caption2).monospacedDigit()
                } maximumValueLabel: {
                    Text("\(legal.maxRaiseTo)").font(.caption2).monospacedDigit()
                }
                .tint(Color(paletteIndex: 5))
            }
            Button(HoldEmPresentation.raiseTitle(legal, amount: amount)) { onConfirm(amount) }
                .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 5)))
                .contentTransition(.numericText(value: Double(amount)))
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .sensoryFeedback(.selection, trigger: amount)
    }
}
#endif
