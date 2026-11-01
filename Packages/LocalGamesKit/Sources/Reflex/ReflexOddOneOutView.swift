#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Odd One Out: a 5 × 5 grid of look-alike symbols. Tap the one that's different.
struct ReflexOddOneOutView: View {
    let grid: Reflex.OddOneOutGrid
    let status: Reflex.RoundStatus
    let onChoose: (Int) -> Void
    @State private var picked: Int?

    var body: some View {
        VStack(spacing: 14) {
            Text("Which one is different?")
                .font(.title2.weight(.heavy))
                .fontDesign(.rounded)
            // The grid is as big a square as the space under the prompt allows (capped for iPad), sized
            // explicitly: a LazyVGrid of aspect-fit cells inside an aspect-fit frame collapsed to a thumbnail.
            GeometryReader { geo in
                grid(side: min(geo.size.width, geo.size.height, 620))
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func grid(side: CGFloat) -> some View {
        let cells = grid.cells
        let columns = Reflex.gridColumns
        let rows = (cells.count + columns - 1) / columns
        let padding: CGFloat = 10
        let spacing: CGFloat = side > 400 ? 8 : 6
        let cell = max(0, (side - padding * 2 - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let radius = min(18, cell * 0.24)
        return VStack(spacing: spacing) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < cells.count {
                            cellView(index, symbol: cells[index], side: cell, radius: radius)
                        }
                    }
                }
            }
        }
        .padding(padding)
        .glassEffect(.regular.tint(Color(paletteIndex: Reflex.MicroGame.oddOneOut.paletteIndex).opacity(0.2)),
                     in: .rect(cornerRadius: radius + padding))
    }

    private func cellView(_ index: Int, symbol: String, side: CGFloat, radius: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: side * 0.5, weight: .semibold))
            .foregroundStyle(Color(paletteIndex: Reflex.MicroGame.oddOneOut.paletteIndex))
            .frame(width: side, height: side)
            .background(.regularMaterial, in: .rect(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(highlight(index), lineWidth: 3)
            }
            .contentShape(.rect(cornerRadius: radius))
            // Answers on touch-down. One per round: a second quick tap would only earn a
            // "you already answered" toast.
            .modifier(ReflexTouchDown(isEnabled: status == .waiting && picked == nil, pressedScale: 0.9) {
                picked = index
                onChoose(index)
            })
            .accessibilityLabel(Text("Picture \(index + 1)"))
    }

    private func highlight(_ index: Int) -> Color {
        guard index == picked else { return .clear }
        switch status {
        case .answered: return Color(paletteIndex: 2)
        case .out: return Color(paletteIndex: 0)
        case .waiting: return .white
        }
    }
}
#endif
