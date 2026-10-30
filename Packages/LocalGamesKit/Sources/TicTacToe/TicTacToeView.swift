import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension TicTacToe: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<TicTacToe>) -> some View {
        TicTacToeView(context: context)
    }
    #endif
}

#if os(iOS)
struct TicTacToeView: View {
    @Bindable var context: GameViewContext<TicTacToe>
    /// The move sent but not yet answered, keyed by how many marks were on the board when it was sent.
    @State private var pending = PendingAction<Int>()
    @State private var pendingCell: Int?
    @State private var taps = 0

    var body: some View {
        let view = context.publicView
        let myTurn = view.currentPlayer == context.me && !pending.isPending(at: TicTacToe.marksPlaced(view))
        VStack(spacing: 24) {
            status(view: view, myTurn: view.currentPlayer == context.me)
            grid(view: view, myTurn: myTurn)
            if let mark = context.privateView.mark {
                Text("You are \(mark.rawValue)").font(.headline).foregroundStyle(.secondary)
            }
        }
        .padding()
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        .releasesPending($pending, error: context.lastError)
    }

    private func place(_ cell: Int) {
        let view = context.publicView
        guard view.currentPlayer == context.me, view.board[cell] == nil,
              pending.begin(at: TicTacToe.marksPlaced(view)) else { return }
        pendingCell = cell
        taps += 1
        context.send(.place(cell))
    }

    /// The mark shown in `cell`: the board's, or mine (faded) while my move there is on its way to the host.
    private func shownMark(_ cell: Int, view: TicTacToe.PublicView) -> (text: String, isPending: Bool) {
        if let mark = view.board[cell] { return (mark.rawValue, false) }
        if pendingCell == cell, pending.isPending(at: TicTacToe.marksPlaced(view)), let mine = context.privateView.mark {
            return (mine.rawValue, true)
        }
        return ("", false)
    }

    @ViewBuilder
    private func status(view: TicTacToe.PublicView, myTurn: Bool) -> some View {
        if let winner = view.winner {
            Text(winner == context.me ? "You win!" : "\(context.name(winner)) wins").font(.title.bold())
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
                let mark = shownMark(cell, view: view)
                Button {
                    place(cell)
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(view.winningLine?.contains(cell) == true ? Color.green.opacity(0.35) : Color.secondary.opacity(0.15))
                        Text(mark.text)
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .opacity(mark.isPending ? 0.45 : 1)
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
