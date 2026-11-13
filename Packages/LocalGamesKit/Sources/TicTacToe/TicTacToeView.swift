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
        if let winner = view.winner { return winner == me ? "You win" : "\(name(winner)) wins" }
        if view.isDraw { return "It's a draw" }
        guard let current = view.currentPlayer else { return "" }
        if current == me { return "Your turn. Tap a square" }
        return isComputer(current) ? "\(name(current)) is thinking\u{2026}" : "\(name(current))'s turn"
    }
}

#if os(iOS)
/// The Tic-Tac-Toe screen: a turn line, a card for each player (their mark in their chalk), and the slate. Marks
/// write themselves on in coloured chalk; on my turn the empty squares show a faint chalk dot. A win strikes a
/// chalk line through the three, the three give a small pop as it lands and the rest fade back, with paper
/// confetti if it was me (and the success haptic from the game's effects).
struct TicTacToeView: View {
    @Bindable var context: GameViewContext<TicTacToe>
    /// The move sent but not yet answered, keyed by how many marks were on the board when it was sent.
    @State private var pending = PendingAction<Int>()
    @State private var pendingCell: Int?
    @State private var taps = 0

    private var view: TicTacToe.PublicView { context.publicView }

    var body: some View {
        let myTurn = view.currentPlayer == context.me && !pending.isPending(at: TicTacToe.marksPlaced(view))
        VStack(spacing: AppTheme.Spacing.m) {
            turnLine
            players
            Spacer(minLength: 0)
            slate(myTurn: myTurn)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.vertical, AppTheme.Spacing.xs)
        .background { AppBackground() }
        .overlay {
            if let winner = view.winner, winner == context.me {
                ConfettiView(count: 60, seed: UInt64(TicTacToe.marksPlaced(view)),
                             colors: [color(of: winner), AppTheme.Accent.butter, KitchenPalette.chalk.color])
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .animation(AppTheme.Motion.state, value: view)
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        .releasesPending($pending, error: context.lastError)
    }

    // MARK: Pieces of the screen

    private func isComputer(_ id: PlayerID) -> Bool { context.player(id)?.isBot == true }

    private var turnLine: some View {
        let text = TicTacToe.statusText(view, me: context.me, name: context.name, isComputer: isComputer)
        let mine = view.currentPlayer == context.me || view.winner == context.me
        let symbol: String? = view.winner != nil ? "trophy.fill"
            : view.isDraw ? "equal.circle.fill"
            : view.currentPlayer.map(isComputer) == true ? "cpu" : nil
        return SlateTurnLine(text: text, isMyTurn: mine, tint: color(of: context.me), systemImage: symbol)
    }

    /// X on the left, O on the right; stacked when the text is too big to share a row.
    private var players: some View {
        let seats = Array(view.seats.prefix(2))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: AppTheme.Spacing.s) { cards(seats) }
            VStack(spacing: AppTheme.Spacing.xs) { cards(seats) }
        }
    }

    @ViewBuilder
    private func cards(_ seats: [PlayerID]) -> some View {
        ForEach(Array(seats.enumerated()), id: \.offset) { index, id in
            TicTacToePlayerCard(player: context.player(id), name: context.name(id),
                                mark: index == 0 ? .x : .o, chalk: chalk(of: id),
                                isTurn: view.currentPlayer == id, isMe: id == context.me,
                                isWinner: view.winner == id)
        }
    }

    /// The slate, sized to fit (at most 380 pt), with the nine squares laid exactly over its chalk grid.
    private func slate(myTurn: Bool) -> some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height, 380)
            let frame = SlateLook.frameWidth(side: side)
            let cell = max(0, side - frame * 2) / 3
            ZStack(alignment: .topLeading) {
                SlateBoard()
                    .frame(width: side, height: side)
                    .elevation(.lifted)
                ZStack(alignment: .topLeading) {
                    ForEach(0..<9, id: \.self) { index in
                        square(index, cell: cell, myTurn: myTurn)
                            .position(center(index, cell: cell))
                    }
                    if let line = view.winningLine, line.count == 3, let mark = view.board[line[0]] {
                        ChalkStrike(from: center(line[0], cell: cell), to: center(line[2], cell: cell),
                                    colour: chalk(of: owner(of: mark)), width: SlateLook.lineWidth(cell: cell) * 1.5)
                            .id(line)
                    }
                }
                .frame(width: cell * 3, height: cell * 3)
                .padding(frame)
            }
            .frame(width: side, height: side)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 380)
    }

    private func square(_ index: Int, cell: CGFloat, myTurn: Bool) -> some View {
        let shown = shownMark(index)
        let isEnabled = myTurn && view.board[index] == nil
        let isWinning = view.winningLine?.contains(index) == true
        return Button { place(index) } label: {
            ZStack {
                Color.clear
                if isEnabled && shown == nil {
                    // What I can do now: a faint chalk dot in every free square.
                    Circle()
                        .fill(SlateLook.chalk.color.opacity(0.28))
                        .frame(width: max(5, cell * 0.07), height: max(5, cell * 0.07))
                        .transition(.opacity)
                }
                if let shown {
                    ChalkMark(mark: shown.mark, colour: chalk(of: owner(of: shown.mark)), seed: index,
                              isPending: shown.isPending, isWinning: isWinning,
                              isFaded: view.winner != nil && !isWinning, cell: cell)
                }
            }
            .frame(width: cell, height: cell)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .disabled(!isEnabled)
        .accessibilityLabel(Text(label(index, mark: shown?.mark, isWinning: isWinning)))
        .accessibilityHint(isEnabled ? Text("Places your mark") : Text(""))
    }

    // MARK: Helpers

    private func center(_ index: Int, cell: CGFloat) -> CGPoint {
        CGPoint(x: (CGFloat(index % 3) + 0.5) * cell, y: (CGFloat(index / 3) + 0.5) * cell)
    }

    private func label(_ index: Int, mark: TicTacToe.Mark?, isWinning: Bool) -> String {
        let row = index / 3 + 1, column = index % 3 + 1
        let content = mark.map { $0.rawValue } ?? "empty"
        return "Row \(row), column \(column), \(content)\(isWinning ? ", winning line" : "")"
    }

    /// The player who plays `mark` (seat 0 is X).
    private func owner(of mark: TicTacToe.Mark) -> PlayerID? {
        let seat = mark == .x ? 0 : 1
        return view.seats.indices.contains(seat) ? view.seats[seat] : nil
    }

    /// A player's deep colour (turn line, card outline, confetti).
    private func color(of id: PlayerID?) -> Color {
        id.flatMap(context.player).map { Color(buttonPaletteIndex: $0.colorIndex) } ?? AppTheme.accent
    }

    /// A player's coloured chalk on the slate (white chalk if unknown).
    private func chalk(of id: PlayerID?) -> Color {
        id.flatMap(context.player).map { SlateLook.playerChalk(paletteIndex: $0.colorIndex) } ?? SlateLook.chalk.color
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

/// The one-line status on solid crockery: cream with ink, painted in my deep colour when it is about me.
private struct SlateTurnLine: View {
    let text: String
    let isMyTurn: Bool
    let tint: Color
    let systemImage: String?

    @Environment(\.self) private var environment

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: systemImage ?? (isMyTurn ? "hand.point.down.fill" : "hourglass"))
                .symbolEffect(.bounce, value: isMyTurn)
                .contentTransition(.symbolEffect(.replace))
            SwapText(text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(isMyTurn ? Color.readableLabel(on: tint, in: environment) : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .frame(minHeight: 44)
        .hudSolid(in: Capsule(), tint: isMyTurn ? tint : nil)
        .animation(AppTheme.Motion.state, value: isMyTurn)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A player's card: avatar (butter ring on their turn) with their colour mark, name, a line saying what they are
/// doing, and their mark in their chalk on a little square of slate. On their turn, or as the winner, the card is
/// raised with a 2 pt outline (their deep colour, or butter for the winner).
private struct TicTacToePlayerCard: View {
    let player: PlayerInfo?
    let name: String
    let mark: TicTacToe.Mark
    let chalk: Color
    let isTurn: Bool
    let isMe: Bool
    let isWinner: Bool

    private static let radius = AppTheme.Radius.tile

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            if let player {
                PlayerAvatarView(player: player, size: 36, isHighlighted: isTurn)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 36)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(stateText)
                    .font(.caption.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: AppTheme.Spacing.xxs)
            ChalkMark(mark: mark, colour: chalk, seed: mark == .x ? 3 : 5, isPending: false, isWinning: false,
                      isFaded: false, cell: 34)
                .background(SlateLook.slate.color, in: .rect(cornerRadius: AppTheme.Radius.tiny, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppTheme.Radius.tiny, style: .continuous)
                        .strokeBorder(SlateLook.frame.color, lineWidth: 2)
                }
                .accessibilityHidden(true)
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(maxWidth: .infinity, minHeight: 56)
        .cardSurface(radius: Self.radius, raised: isTurn || isWinner, elevation: .contact)
        .selectionOutline(outline, radius: Self.radius)
        .scaleEffect(isWinner ? 1.03 : 1)
        .animation(AppTheme.Motion.state, value: isTurn)
        .animation(AppTheme.Motion.setDown, value: isWinner)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
    }

    private var outline: Color? {
        if isWinner { return AppTheme.Accent.butter }
        guard isTurn, let player else { return nil }
        return Color(buttonPaletteIndex: player.colorIndex)
    }

    private var stateText: String {
        if isWinner { return "Winner" }
        if isTurn { return isMe ? "Your turn" : "Their turn" }
        return isMe ? "You play \(mark.rawValue)" : "Plays \(mark.rawValue)"
    }

    private var spoken: String {
        var parts = [isMe ? "You, \(name)" : name, "plays \(mark.rawValue)"]
        if isTurn { parts.append("their turn") }
        if isWinner { parts.append("winner") }
        return parts.joined(separator: ", ")
    }
}
#endif
