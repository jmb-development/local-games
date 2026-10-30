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
        let cells = grid.cells
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: Reflex.gridColumns)
        VStack(spacing: 14) {
            Text("Which one is different?")
                .font(.title3.weight(.heavy))
                .fontDesign(.rounded)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(cells.indices, id: \.self) { index in
                    Image(systemName: cells[index])
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(Color(paletteIndex: Reflex.MicroGame.oddOneOut.paletteIndex))
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1, contentMode: .fit)
                        .background(.regularMaterial, in: .rect(cornerRadius: 14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(highlight(index), lineWidth: 3)
                        }
                        .contentShape(.rect(cornerRadius: 14))
                        // Answers on touch-down. One per round: a second quick tap would only earn a
                        // "you already answered" toast.
                        .modifier(ReflexTouchDown(isEnabled: status == .waiting && picked == nil, pressedScale: 0.9) {
                            picked = index
                            onChoose(index)
                        })
                        .accessibilityLabel(Text("Picture \(index + 1)"))
                }
            }
            .padding(10)
            .glassEffect(.regular.tint(Color(paletteIndex: Reflex.MicroGame.oddOneOut.paletteIndex).opacity(0.2)),
                         in: .rect(cornerRadius: 24))
            // Square and no bigger than the space left, so all five rows fit on smaller phones too.
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 440)
        }
        .frame(maxHeight: .infinity)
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
