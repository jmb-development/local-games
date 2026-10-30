import GameCore
import AppUI

extension TicTacToe: GameUI {
    #if canImport(SwiftUI)
    @MainActor public static func makeView(_ context: GameViewContext<TicTacToe>) -> some View {
        TicTacToeView(context: context)
    }
    #endif
}

#if canImport(SwiftUI)
import SwiftUI

struct TicTacToeView: View {
    @Bindable var context: GameViewContext<TicTacToe>

    var body: some View {
        let view = context.publicView
        let myTurn = view.currentPlayer == context.me
        VStack(spacing: 24) {
            status(view: view, myTurn: myTurn)
            grid(view: view, myTurn: myTurn)
            if let mark = context.privateView.mark {
                Text("You are \(mark.rawValue)").font(.headline).foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    @ViewBuilder
    private func status(view: TicTacToe.PublicView, myTurn: Bool) -> some View {
        if let winner = view.winner {
            Text(winner == context.me ? "You win! 🎉" : "\(context.name(winner)) wins").font(.title.bold())
        } else if view.isDraw {
            Text("Draw").font(.title.bold())
        } else if let current = view.currentPlayer {
            Text(myTurn ? "Your turn" : "\(context.name(current))'s turn").font(.title2.bold())
        }
    }

    private func grid(view: TicTacToe.PublicView, myTurn: Bool) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(0..<9, id: \.self) { cell in
                Button {
                    context.send(.place(cell))
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(view.winningLine?.contains(cell) == true ? Color.green.opacity(0.35) : Color.secondary.opacity(0.15))
                        Text(view.board[cell]?.rawValue ?? "")
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                    }
                    .aspectRatio(1, contentMode: .fit)
                }
                .buttonStyle(.plain)
                .disabled(!myTurn || view.board[cell] != nil)
            }
        }
        .frame(maxWidth: 360)
    }
}
#endif
