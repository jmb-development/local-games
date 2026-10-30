#if os(iOS) && DEBUG
import SwiftUI
import GameCore
import AppUI
import Cards

/// A context frozen at the start of a seeded game, seen by whoever plays first.
@MainActor
private func previewContext(players count: Int, seed: UInt64) -> GameViewContext<CrazyEights> {
    let players = [PlayerInfo].sample(count)
    let state = CrazyEights.initialState(players: players, seed: seed)
    let me = state.seats.indices.contains(state.turn) ? state.seats[state.turn] : players[0].id
    return GameViewContext<CrazyEights>(me: me, players: players, isHost: true,
                                        publicView: CrazyEights.publicView(state),
                                        privateView: CrazyEights.privateView(state, for: me))
}

#Preview("My turn, 4 players") {
    NavigationStack {
        CrazyEightsView(context: previewContext(players: 4, seed: 3))
            .background { AppBackground(subtle: true) }
    }
}

#Preview("2 players") {
    NavigationStack {
        CrazyEightsView(context: previewContext(players: 2, seed: 11))
            .background { AppBackground(subtle: true) }
    }
}

#Preview("Suit picker") {
    SuitPickerSheet(eight: Card(.eight, .spades), hand: Card.list("8S 2H 5H KH 3C 9D")!,
                    onPick: { _ in }, onCancel: {})
}
#endif
