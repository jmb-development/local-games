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

extension TicTacToe {
    /// The banner line for `me`: whose turn it is, or how the game ended. A computer player on the move
    /// "is thinking…". Plain logic so it is unit-tested off iOS.
    public static func statusText(_ view: PublicView, me: PlayerID, name: (PlayerID) -> String,
                                  isComputer: (PlayerID) -> Bool = { _ in false }) -> String {
        if let winner = view.winner { return winner == me ? "You win!" : "\(name(winner)) wins" }
        if view.isDraw { return "It's a draw" }
        guard let current = view.currentPlayer else { return "" }
        if current == me { return "Your turn \u{2014} tap a square" }
        return isComputer(current) ? "\(name(current)) is thinking\u{2026}" : "\(name(current))'s turn"
    }
}

#if os(iOS)
/// The Tic-Tac-Toe screen: a turn banner, a capsule for each player (X and O in their colours), and the 3×3
/// grid of glass cells. The winning line lights up in the winner's colour, with confetti if it was me.
struct TicTacToeView: View {
    @Bindable var context: GameViewContext<TicTacToe>
    /// The move sent but not yet answered, keyed by how many marks were on the board when it was sent.
    @State private var pending = PendingAction<Int>()
    @State private var pendingCell: Int?
    @State private var taps = 0

    private var view: TicTacToe.PublicView { context.publicView }

    var body: some View {
        let myTurn = view.currentPlayer == context.me && !pending.isPending(at: TicTacToe.marksPlaced(view))
        VStack(spacing: 16) {
            banner
            players
            Spacer(minLength: 0)
            grid(myTurn: myTurn)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .overlay {
            if let winner = view.winner, winner == context.me {
                ConfettiView(count: 140, seed: UInt64(TicTacToe.marksPlaced(view)))
                    .ignoresSafeArea()
            }
        }
        .animation(.snappy, value: view)
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        .releasesPending($pending, error: context.lastError)
    }

    // MARK: Pieces of the screen

    private func isComputer(_ id: PlayerID) -> Bool { context.player(id)?.isBot == true }

    private var banner: some View {
        let text = TicTacToe.statusText(view, me: context.me, name: context.name, isComputer: isComputer)
        let mine = view.currentPlayer == context.me || view.winner == context.me
        let symbol: String? = view.winner != nil ? "trophy.fill"
            : view.isDraw ? "equal.circle.fill"
            : view.currentPlayer.map(isComputer) == true ? "cpu" : nil
        return TurnBanner(text: text, isMyTurn: mine, tint: color(of: context.me), systemImage: symbol)
    }

    /// X on the left, O on the right; stacked when the text is too big to share a row.
    private var players: some View {
        let seats = Array(view.seats.prefix(2))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { capsules(seats) }
            VStack(spacing: 8) { capsules(seats) }
        }
    }

    @ViewBuilder
    private func capsules(_ seats: [PlayerID]) -> some View {
        ForEach(Array(seats.enumerated()), id: \.offset) { index, id in
            TicTacToePlayerCapsule(player: context.player(id), name: context.name(id),
                                   mark: index == 0 ? .x : .o, color: color(of: id),
                                   isTurn: view.currentPlayer == id, isMe: id == context.me,
                                   isWinner: view.winner == id)
        }
    }

    private func grid(myTurn: Bool) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
        return GlassEffectContainer(spacing: 12) {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(0..<9, id: \.self) { cell in
                    TicTacToeCell(index: cell, mark: shownMark(cell),
                                  color: shownMark(cell).map { color(of: owner(of: $0.mark)) } ?? .secondary,
                                  isWinning: view.winningLine?.contains(cell) == true,
                                  isEnabled: myTurn && view.board[cell] == nil) {
                        place(cell)
                    }
                }
            }
        }
        .frame(maxWidth: 380)
    }

    // MARK: Helpers

    /// The player who plays `mark` (seat 0 is X).
    private func owner(of mark: TicTacToe.Mark) -> PlayerID? {
        let seat = mark == .x ? 0 : 1
        return view.seats.indices.contains(seat) ? view.seats[seat] : nil
    }

    private func color(of id: PlayerID?) -> Color {
        id.flatMap(context.player).map { Color(player: $0) } ?? AppTheme.accent
    }

    /// The mark shown in `cell`: the board's, or mine (faded) while my move there is on its way to the host.
    private func shownMark(_ cell: Int) -> (mark: TicTacToe.Mark, isPending: Bool)? {
        if let mark = view.board[cell] { return (mark, false) }
        if pendingCell == cell, pending.isPending(at: TicTacToe.marksPlaced(view)), let mine = context.privateView.mark {
            return (mine, true)
        }
        return nil
    }

    private func place(_ cell: Int) {
        guard view.currentPlayer == context.me, view.board[cell] == nil,
              pending.begin(at: TicTacToe.marksPlaced(view)) else { return }
        pendingCell = cell
        taps += 1
        context.send(.place(cell))
    }
}

/// One square: a glass tile with an X or O symbol in its owner's colour that bounces in when placed.
private struct TicTacToeCell: View {
    let index: Int
    let mark: (mark: TicTacToe.Mark, isPending: Bool)?
    let color: Color
    let isWinning: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Color.clear
                if let mark {
                    Image(systemName: mark.mark == .x ? "xmark" : "circle")
                        .font(.system(size: 56, weight: .heavy))
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(color)
                        .opacity(mark.isPending ? 0.45 : 1)
                        .transition(.symbolEffect(.appear))
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .glassEffect(isWinning ? Glass.regular.tint(color.opacity(0.45)) : Glass.regular.interactive(isEnabled),
                     in: .rect(cornerRadius: 20))
        .symbolEffect(.bounce, value: mark?.mark)
        .disabled(!isEnabled)
        .accessibilityLabel(Text(label))
        .accessibilityHint(isEnabled ? Text("Places your mark") : Text(""))
    }

    private var label: String {
        let row = index / 3 + 1, column = index % 3 + 1
        let content = mark.map { $0.mark.rawValue } ?? "empty"
        return "Row \(row), column \(column), \(content)\(isWinning ? ", winning line" : "")"
    }
}

/// A player's capsule: avatar (glowing on their turn), name, and their mark in their colour.
private struct TicTacToePlayerCapsule: View {
    let player: PlayerInfo?
    let name: String
    let mark: TicTacToe.Mark
    let color: Color
    let isTurn: Bool
    let isMe: Bool
    let isWinner: Bool

    var body: some View {
        HStack(spacing: 8) {
            if let player {
                PlayerAvatarView(player: player, size: 32, isHighlighted: isTurn)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if isMe {
                    Text("You")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: mark == .x ? "xmark" : "circle")
                .font(.system(size: 20, weight: .heavy))
                .foregroundStyle(color)
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 48)
        .glassEffect(isTurn || isWinner ? Glass.regular.tint(color.opacity(0.35)) : Glass.regular, in: .capsule)
        .animation(.snappy, value: isTurn)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
    }

    private var spoken: String {
        var parts = [isMe ? "You, \(name)" : name, "plays \(mark.rawValue)"]
        if isTurn { parts.append("their turn") }
        if isWinner { parts.append("winner") }
        return parts.joined(separator: ", ")
    }
}
#endif
