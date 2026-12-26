#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The cards laid out on the tea towel, sized so every card is square and the whole grid fits the space it is
/// given. Each card is `.equatable()`: when one card turns, only the cards whose inputs changed redraw.
/// Positions never move (cells are row-major and fixed for the game), so the index is a stable identity.
struct MemoryGridView: View {
    /// What to draw (an outcome may still be waiting for its card to land, `MemoryOutcomeHold`).
    let view: MemoryMatch.PublicView
    /// The host's newest view, which says what may be tapped.
    let live: MemoryMatch.PublicView
    let players: [PlayerInfo]
    let me: PlayerID
    /// Cards tapped but not yet confirmed by the host.
    let inFlight: [Int]
    let onFlip: (Int) -> Void

    private let spacing: CGFloat = AppTheme.Spacing.xs

    var body: some View {
        let columns = max(1, view.columns)
        let rows = max(1, view.rows)
        GeometryReader { geo in
            let side = CGFloat(MemoryMatchPresentation.cardSide(width: Double(geo.size.width),
                                                                height: Double(geo.size.height),
                                                                columns: columns, rows: rows,
                                                                spacing: Double(spacing)))
            let items = Array(repeating: GridItem(.fixed(side), spacing: spacing), count: columns)
            // The first layout pass can offer no space at all; draw nothing rather than zero-sized cards.
            if side > 0 {
                LazyVGrid(columns: items, spacing: spacing) {
                    ForEach(view.cells.indices, id: \.self) { index in
                        card(at: index, side: side)
                            .equatable()
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    private func card(at index: Int, side: CGFloat) -> MemoryCardView {
        let cell = view.cells[index]
        let look = MemoryMatchPresentation.cardLook(cell, in: view)
        return MemoryCardView(
            cell: cell,
            look: look,
            index: index,
            side: side,
            matcher: cell.matchedBy.flatMap { player($0) },
            showsMatcherBadge: players.count > 1,
            // Only a card turned up this turn wears the turner's colour, so a new turn redraws just those.
            flipperIndex: look == .faceUp ? currentPlayerIndex : nil,
            isEnabled: MemoryMatchPresentation.canFlip(live, index: index, me: me, inFlight: inFlight),
            isPending: inFlight.contains(index),
            waveDelay: MemoryMatchPresentation.waveDelay(index: index, columns: view.columns),
            celebrate: view.isComplete,
            label: MemoryMatchPresentation.cardLabel(cell, index: index, columns: view.columns, name: { id in
                player(id)?.name ?? "a player"
            }),
            onTap: { onFlip(index) }
        )
    }

    /// Palette index of the player whose turn it is.
    private var currentPlayerIndex: Int? {
        guard let id = view.currentPlayer else { return nil }
        return player(id)?.colorIndex
    }

    private func player(_ id: PlayerID) -> PlayerInfo? { players.first { $0.id == id } }
}
#endif
