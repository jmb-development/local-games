#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The card grid, sized so every card is square and the whole grid fits the space it is given.
struct MemoryGridView: View {
    let view: MemoryMatch.PublicView
    let players: [PlayerInfo]
    let me: PlayerID
    /// Cards tapped but not yet confirmed by the host.
    let inFlight: [Int]
    let onFlip: (Int) -> Void

    private let spacing: CGFloat = 8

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
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    private func card(at index: Int, side: CGFloat) -> some View {
        let cell = view.cells[index]
        let matcher = cell.matchedBy.flatMap { player($0) }
        return MemoryCardView(
            cell: cell,
            side: side,
            matcher: matcher,
            showsMatcherBadge: players.count > 1,
            flipTint: flipTint,
            backPaletteIndex: MemoryMatch.info.accentIndex,
            isEnabled: MemoryMatchPresentation.canFlip(view, index: index, me: me, inFlight: inFlight),
            isPending: inFlight.contains(index),
            label: MemoryMatchPresentation.cardLabel(cell, index: index, columns: view.columns, name: { id in
                player(id)?.name ?? "a player"
            }),
            onTap: { onFlip(index) }
        )
    }

    /// Outline colour of face-up cards: the colour of the player whose turn it is.
    private var flipTint: Color {
        guard let id = view.currentPlayer, let current = player(id) else { return AppTheme.accent }
        return Color(player: current)
    }

    private func player(_ id: PlayerID) -> PlayerInfo? { players.first { $0.id == id } }
}
#endif
