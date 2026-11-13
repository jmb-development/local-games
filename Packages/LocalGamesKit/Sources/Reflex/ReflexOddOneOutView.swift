#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Odd One Out: 25 glazed chalk tiles laid out on the board, each with a picture in ink. Tap the one that's
/// different. The tile I tap sinks at once and keeps a ring in my colour; the host's verdict adds a check or a
/// cross to it.
struct ReflexOddOneOutView: View {
    let grid: Reflex.OddOneOutGrid
    let status: Reflex.RoundStatus
    /// My palette index (the ring round the tile I picked).
    let myColor: Int
    let onChoose: (Int) -> Void
    @State private var picked: Int?

    var body: some View {
        VStack(spacing: AppTheme.Spacing.s) {
            ReflexTag(text: "Which one is different?", systemImage: "magnifyingglass")
            // The grid is as big a square as the space under the prompt allows (capped for iPad), sized
            // explicitly: a LazyVGrid of aspect-fit cells inside an aspect-fit frame collapsed to a thumbnail.
            GeometryReader { geo in
                grid(side: min(geo.size.width, geo.size.height, 620))
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .frame(maxHeight: .infinity)
        .animation(AppTheme.Motion.setDown, value: status)
    }

    private func grid(side: CGFloat) -> some View {
        let cells = grid.cells
        let columns = Reflex.gridColumns
        let rows = (cells.count + columns - 1) / columns
        let spacing: CGFloat = side > 400 ? 10 : 7
        let lift: CGFloat = side > 400 ? 5 : 4
        let cell = max(0, (side - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let radius = max(AppTheme.Radius.tiny, min(AppTheme.Radius.tile, cell * 0.22))
        return VStack(spacing: spacing) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < cells.count {
                            cellView(index, symbol: cells[index], side: cell, radius: radius, lift: lift)
                        }
                    }
                }
            }
        }
    }

    private func cellView(_ index: Int, symbol: String, side: CGFloat, radius: CGFloat, lift: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let isPicked = picked == index
        let isEnabled = status == .waiting && picked == nil
        return ReflexTile(fill: ReflexLook.tile.color, edge: ReflexLook.tileEdge.color, shape: shape,
                          pressed: isPicked, lift: lift) {
            Image(systemName: symbol)
                .font(.system(size: side * 0.46, weight: .semibold))
                .foregroundStyle(AppTheme.Ink.onFill)
        }
        // The cell is the face plus its edge: `lift` of its height is the tile's side.
        .frame(width: side, height: side)
        .overlay {
            if isPicked {
                RoundedRectangle(cornerRadius: radius + AppTheme.Stroke.selectedOffset, style: .continuous)
                    .strokeBorder(Color(buttonPaletteIndex: myColor), lineWidth: AppTheme.Stroke.selected + 1)
                    .padding(-(AppTheme.Stroke.selectedOffset + AppTheme.Stroke.selected))
            }
        }
        .overlay(alignment: .topTrailing) {
            if isPicked, status != .waiting {
                ReflexVerdictBadge(correct: status != .out, size: max(18, side * 0.42))
                    .offset(x: side * 0.14, y: -side * 0.1)
            }
        }
        .opacity(isEnabled || isPicked ? 1 : 0.75)
        .contentShape(.rect)
        // Answers on touch-down. One per round: a second quick tap would only earn a "you already answered" toast.
        .modifier(ReflexTouchDown(isEnabled: isEnabled) {
            picked = index
            onChoose(index)
        })
        .accessibilityLabel(Text("Picture \(index + 1)"))
    }
}
#endif
