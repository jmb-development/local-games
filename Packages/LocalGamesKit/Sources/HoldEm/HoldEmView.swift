import GameCore
import AppUI

extension HoldEm: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<HoldEm>) -> some View {
        HoldEmTableView(context: context)
    }
    #endif
}

#if os(iOS)
import SwiftUI
import Cards
import MentalPoker

/// The poker table: header (hand, blinds, whose turn, what just happened, fairness badge), the oval table with
/// every seat and the board, and at the bottom this player's hole cards and betting controls.
/// Rejected actions and announcements are shown as toasts by the session, so this view never shows `lastError`.
struct HoldEmTableView: View {
    @Bindable var context: GameViewContext<HoldEm>
    @State private var showingHistory = false
    @State private var showingHelp = false
    @State private var confirmingEnd = false
    /// This phone's own audit of each finished hand, by hand id.
    @State private var audits: [String: HoldEm.VerificationStatus] = [:]
    /// When the current timed phase began on this phone (drives the countdown ring).
    @State private var timerStart = Date()

    private var view: HoldEm.PublicView { context.publicView }
    private var myHole: [Card]? { context.localState.holeCards(for: view.handID) }
    /// Restarts the local countdown whenever the host starts a new timer (new phase, or a new player to act).
    private var timerKey: String { "\(view.handNumber)-\(view.phase.rawValue)-\(view.actor?.rawValue ?? "")-\(view.timer?.label ?? "")" }

    var body: some View {
        GameScaffold {
            HoldEmHeader(context: context, badge: lastHandBadge,
                         onHistory: { showingHistory = true }, onHelp: { showingHelp = true },
                         onEndGame: { confirmingEnd = true })
        } table: {
            ZStack {
                PokerTableView(view: view, players: context.players, me: context.me)
                if let record = showdownRecord {
                    ShowdownOverlay(record: record, players: context.players, me: context.me)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 6)
        } hand: {
            VStack(spacing: 8) {
                MyCardsShelf(context: context, cards: myHole)
                HoldEmActionBar(context: context, timerStart: timerStart)
            }
        }
        .overlay {
            if let record = showdownRecord, record.lines.contains(where: { $0.playerID == context.me && $0.won > 0 }) {
                ConfettiView(count: 90, seed: UInt64(truncatingIfNeeded: record.handNumber))
                    .ignoresSafeArea()
                    .id(record.handID)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: view.phase)
        .animation(.snappy, value: view.community)
        .animation(.snappy, value: view.actor)
        .onChange(of: timerKey, initial: true) { _, _ in timerStart = Date() }
        .onAppear { [context] in
            // Shuffle and lock rounds are computed in the background from now on; when one is done, run the
            // protocol step again so it is sent (see "OFF THE MAIN THREAD" in Dealing.swift).
            context.localState.rounds.computeInBackground { [weak context] in
                guard let context else { return }
                for action in context.runAutoActions() { context.send(action) }
            }
        }
        // The transcript is captured into LocalState by autoActions, so the audit starts even if the view that
        // carried it was coalesced with the next one before this body ran.
        .task(id: context.localState.auditDeck?.handID) { await audit(context.localState.auditDeck) }
        .sheet(isPresented: $showingHistory) {
            HandHistorySheet(history: view.history, audits: audits, players: context.players)
        }
        .sheet(isPresented: $showingHelp) { MentalPokerHelpSheet() }
        .confirmationDialog("End the tournament now?", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button("End and rank by chips", role: .destructive) { context.send(.endGame) }
            Button("Keep playing", role: .cancel) {}
        } message: {
            Text("Bets in the current hand go back to their owners. The biggest stack wins.")
        }
    }

    /// The finished hand to show in the showdown overlay (only while its summary is on screen).
    private var showdownRecord: HoldEm.HandRecord? {
        guard view.phase == .handComplete, let record = view.lastHand, record.handNumber == view.handNumber,
              !record.cancelled else { return nil }
        return record
    }

    /// The fairness badge for the most recent hand: this phone's own audit wins over the host's record.
    private var lastHandBadge: (text: String, symbol: String, isGood: Bool?)? {
        guard let record = view.lastHand else { return nil }
        let status = audits[record.handID] ?? record.verification
        if record.cancelled, case .skipped = status { return nil }
        return HoldEmPresentation.badge(status, cancelled: record.cancelled, name: { context.name($0) })
    }

    /// Audits a finished hand off the main actor (≈1.5 s for six players in release), then tells the host.
    private func audit(_ deck: DeckProtocolState?) async {
        guard let deck, audits[deck.handID] == nil else { return }
        let handID = deck.handID
        let status = await Task.detached(priority: .utility) { HoldEm.audit(deck) }.value
        audits[handID] = status
        guard !context.publicView.isOver else { return }
        switch status {
        case .verified:
            context.send(.verificationReport(handID: handID, ok: true, culprits: []))
        case let .failed(culprits):
            context.send(.verificationReport(handID: handID, ok: false, culprits: culprits))
        default:
            break
        }
    }
}
#endif
