import GameCore
import AppUI
import Cards

extension Cheat: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Cheat>) -> some View {
        CheatView(context: context)
    }
    #endif
}

#if os(iOS)
import SwiftUI

/// The Cheat screen: everyone's card counts on top, the pile and the challenge in the middle, your hand at
/// the bottom. Rejected moves and game haptics are shown globally by the session container.
struct CheatView: View {
    let context: GameViewContext<Cheat>
    @State private var picked: Set<Card> = []
    /// A play, call or pass sent to the host and not yet answered. Keyed by my private view, which every one of
    /// those changes (hand, `canCall`, `canPass`), so other players' moves don't end it early.
    @State private var pending = PendingAction<Cheat.PrivateView>()

    private var view: Cheat.PublicView { context.publicView }
    private var mine: Cheat.PrivateView { context.privateView }

    var body: some View {
        let names = displayNames
        GameScaffold {
            PlayerStrip(players: seatedPlayers, current: view.currentPlayer, badges: badges, me: context.me)
        } table: {
            CheatTableView(context: context, names: names, isWaiting: isWaiting, send: send)
        } hand: {
            HandView(cards: mine.hand,
                     selected: picked,
                     title: CheatText.handTitle(hand: mine.hand, view: view, me: context.me,
                                                isMyPlay: mine.isMyPlay, canCall: mine.canCall),
                     actionTitle: CheatText.playButton(selected: picked.count, rank: view.currentRank,
                                                       isMyPlay: mine.isMyPlay),
                     actionEnabled: CheatText.canPlay(selected: picked.count, isMyPlay: mine.isMyPlay) && !isWaiting,
                     onAction: { play() },
                     onTap: { card in
                         picked = HandSelection.toggle(card, in: picked, limit: Cheat.maxCardsPerPlay)
                     })
                .allowsHitTesting(!isWaiting)
        }
        .releasesPending($pending, error: context.lastError)
        .onChange(of: mine.hand) { _, hand in
            // Cards that left the hand (played, or the hand changed) can't stay selected.
            picked.formIntersection(hand)
        }
        .animation(.snappy, value: view.seats)
        .animation(.snappy, value: view.currentPlayer)
    }

    private var isWaiting: Bool { pending.isPending(at: mine) }

    /// Sends a move once: further taps are ignored until the host answers, refuses, or 1.5 s pass.
    private func send(_ action: Cheat.Action) {
        guard pending.begin(at: mine) else { return }
        context.send(action)
    }

    /// Players still at the table, in seat order.
    private var seatedPlayers: [PlayerInfo] {
        let seated = Set(view.seats.map(\.id))
        return context.players.filter { seated.contains($0.id) }
    }

    private var badges: [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        let believers = Set(view.passed)
        for seat in view.seats {
            out[seat.id] = CheatText.badge(cards: seat.cards, believes: believers.contains(seat.id))
        }
        return out
    }

    private var displayNames: [PlayerID: String] {
        Dictionary(context.players.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private func play() {
        let cards = mine.hand.filter { picked.contains($0) }
        guard CheatText.canPlay(selected: cards.count, isMyPlay: mine.isMyPlay) else { return }
        send(.play(cards))
        withAnimation(.snappy) { picked = [] }
    }
}
#endif
