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

/// The poker table, in the portrait template (`GameScaffold`): header on top (hand, blinds, whose turn, what just
/// happened, fairness badge), then the kitchen table (a gingham cloth on wood, `KitchenTableBackdrop`) from there
/// to the bottom of the screen: every opponent's placemat, the chopping board and the pot bowl in the middle, and
/// docked at the bottom (a safe-area inset, so the table reflows above it) my own placemat and the betting controls.
/// Nothing is drawn over the table: results, raise sizing and the computer's "thinking" all live in fixed slots, so
/// community cards and hole cards are always visible. The host sets the table up (`TableSettingsSheet`) before
/// the first hand; everyone can read the settings from the menu.
/// Rejected actions and announcements are shown as toasts by the session, so this view never shows `lastError`.
struct HoldEmTableView: View {
    @Bindable var context: GameViewContext<HoldEm>
    /// Previews only: hole cards to show (a real phone reads them from LocalState once they decrypt).
    var previewHole: [Card]?
    @State private var showingHistory = false
    @State private var showingHelp = false
    @State private var confirmingEnd = false
    @State private var showingSettings = false
    /// This phone's own audit of each finished hand, by hand id.
    @State private var audits: [String: HoldEm.VerificationStatus] = [:]
    /// When the current timed phase began on this phone (drives the countdown ring and the placemat clock).
    @State private var timerStart = Date()
    /// The header's height: the table's cloth starts under it.
    @State private var headerHeight: CGFloat = 122

    private var view: HoldEm.PublicView { context.publicView }
    private var myHole: [Card]? { previewHole ?? context.localState.holeCards(for: view.handID) }
    /// Restarts the local countdown whenever the host starts a new timer (new phase, or a new player to act).
    private var timerKey: String { "\(view.handNumber)-\(view.phase.rawValue)-\(view.actor?.rawValue ?? "")-\(view.timer?.label ?? "")" }

    var body: some View {
        GameScaffold {
            HoldEmHeader(context: context, badge: lastHandBadge,
                         onHistory: { showingHistory = true }, onHelp: { showingHelp = true },
                         onSettings: openSettings, onEndGame: { confirmingEnd = true })
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
        } table: {
            PokerTableView(view: view, players: context.players, me: context.me, isHost: context.isHost,
                           timerStart: timerStart, onSettings: openSettings)
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
        } hand: {
            VStack(spacing: 8) {
                MyHandRow(context: context, cards: myHole, highlight: winningCards, showsResult: showsResult,
                          timerStart: timerStart)
                HoldEmActionBar(context: context, timerStart: timerStart, onSettings: openSettings)
            }
        }
        // The kitchen table runs from under the header to the bottom of the screen, so my placemat and the
        // buttons lie on the same cloth as everyone else's (it is drawn once per size: nothing in it changes).
        .background(alignment: .top) {
            KitchenTableBackdrop()
                .padding(.top, headerHeight)
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .background { AppBackground() }
        .overlay(alignment: .top) {
            // Kept to the header band, so the celebration never covers the board or the gold winning cards.
            if let record = showdownRecord, record.lines.contains(where: { $0.playerID == context.me && $0.won > 0 }) {
                ConfettiView(count: 60, seed: UInt64(truncatingIfNeeded: record.handNumber))
                    .frame(height: 170)
                    .ignoresSafeArea(edges: .top)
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
        .sheet(isPresented: $showingSettings) {
            TableSettingsSheet(settings: view.tableSettings, editable: canEditSettings) { [context] settings in
                context.send(.configure(settings))
            }
        }
        .onChange(of: view.handNumber) { _, hand in
            // The first hand was dealt while the host had the sheet open: it is read-only from now on.
            if hand > 0 && showingSettings && context.isHost { showingSettings = false }
        }
        .confirmationDialog("End the tournament now?", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button("End and rank by chips", role: .destructive) { context.send(.endGame) }
            Button("Keep playing", role: .cancel) {}
        } message: {
            Text("Bets in the current hand go back to their owners. The biggest stack wins.")
        }
    }

    /// The host may still change the settings: nothing has been dealt yet.
    private var canEditSettings: Bool {
        context.isHost && view.phase == .waiting && view.handNumber == 0 && !view.isOver
    }

    /// Opens the settings. When the host opens them to edit, the first-hand countdown stops (sending the settings
    /// as they are), so the first hand is never dealt in the middle of choosing.
    private func openSettings() {
        if canEditSettings && view.timer != nil { context.send(.configure(view.tableSettings)) }
        showingSettings = true
    }

    /// The hand's result is on the table (winning hand highlighted, winnings moving to the winners).
    private var showsResult: Bool { view.phase == .handComplete || view.phase == .verifying }

    private var winningCards: Set<Card> {
        showsResult ? HoldEmPresentation.winningCards(seats: view.seats, board: view.community) : []
    }

    /// The finished hand whose summary is on screen (for the confetti when I won).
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
