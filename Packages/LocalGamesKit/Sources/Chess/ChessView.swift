import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension Chess: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Chess>) -> some View {
        ChessView(context: context)
    }
    #endif
}

#if os(iOS)

/// The chess screen: a status banner, the opponent's bar, the board (from your side), your bar, the move list
/// and resign / draw controls. In landscape the board sits on the left and everything else in a side column.
/// Move haptics come from the game's effects; rejected moves are toasted by the session container.
struct ChessView: View {
    @Bindable var context: GameViewContext<Chess>
    @State private var selected: Square?
    /// My move on its way to the host, keyed by the move number it was sent at.
    @State private var pending = PendingAction<Int>()
    @State private var pendingMove: Move?
    @State private var promotion: PromotionRequest?
    @State private var confirmingResign = false
    @State private var confirmingDraw = false

    struct PromotionRequest: Equatable {
        var from: Square
        var to: Square
    }

    private var view: Chess.PublicView { context.publicView }
    private var myColor: PieceColor? { context.privateView.color }
    private var isWaiting: Bool { pending.isPending(at: view.moveNumber) }
    private var canMove: Bool { view.currentPlayer == context.me && !isWaiting && view.outcome == nil }
    private var shownMove: Move? { isWaiting ? pendingMove : nil }
    private var position: Position { ChessPresentation.displayed(view, pending: shownMove) }
    private var opponentColor: PieceColor { (myColor ?? .white).opponent }
    private var tint: Color { AppTheme.color(for: Chess.info) }

    var body: some View {
        GeometryReader { geo in
            let position = position
            if geo.size.width > geo.size.height * 1.05 {
                HStack(alignment: .center, spacing: 16) {
                    board(position)
                    VStack(spacing: 10) {
                        banner
                        playerBar(opponentColor, position: position)
                        moveHint
                        ChessMoveList(san: view.sanMoves, vertical: true)
                            .frame(maxHeight: .infinity)
                        playerBar(myColor ?? .white, position: position)
                        controls
                    }
                    .frame(maxWidth: 360)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 8) {
                    banner
                    playerBar(opponentColor, position: position)
                    board(position)
                        .layoutPriority(1)
                    playerBar(myColor ?? .white, position: position)
                    moveHint
                    ChessMoveList(san: view.sanMoves, vertical: false)
                    controls
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .overlay {
            if let promotion {
                PromotionPicker(color: myColor ?? .white) { kind in
                    self.promotion = nil
                    send(Move(from: promotion.from, to: promotion.to, promotion: kind))
                } onCancel: {
                    self.promotion = nil
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .overlay {
            if let winner = view.outcome?.winner, winner == myColor {
                ConfettiView(count: 140, seed: UInt64(view.moveNumber))
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .animation(.snappy, value: promotion)
        .animation(.snappy, value: view.drawOfferBy)
        .animation(.snappy, value: view.outcome)
        .confirmationDialog("Resign this game?", isPresented: $confirmingResign, titleVisibility: .visible) {
            Button("Resign", role: .destructive) { context.send(.resign) }
            Button("Keep playing", role: .cancel) {}
        } message: {
            Text("\(opponentName) wins.")
        }
        .confirmationDialog("Offer a draw?", isPresented: $confirmingDraw, titleVisibility: .visible) {
            Button("Offer draw") { context.send(.offerDraw) }
            Button("Keep playing", role: .cancel) {}
        } message: {
            Text("If \(opponentName) accepts, the game ends in a draw. Their next move declines it.")
        }
        .onChange(of: view.moveNumber) { _, _ in
            selected = nil
            promotion = nil
        }
        .onChange(of: view.outcome) { _, outcome in
            if outcome != nil {
                confirmingResign = false
                confirmingDraw = false
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
        .releasesPending($pending, error: context.lastError)
    }

    // MARK: Pieces of the screen

    /// True for a computer player's seat.
    private func isComputer(_ id: PlayerID) -> Bool { context.player(id)?.isBot == true }

    /// A computer opponent is choosing its move.
    private var computerThinking: Bool {
        view.outcome == nil && view.currentPlayer.map { $0 != context.me && isComputer($0) } == true
    }

    private var opponentName: String {
        view.player(for: opponentColor).map(context.name) ?? "Your opponent"
    }

    private var banner: some View {
        let myTurn = view.currentPlayer == context.me
        let text = ChessPresentation.status(view, me: context.me, name: context.name, isComputer: isComputer)
        let symbol: String? = view.outcome != nil ? "flag.checkered"
            : view.inCheck ? "exclamationmark.shield.fill"
            : computerThinking ? "cpu" : nil
        return TurnBanner(text: text, isMyTurn: myTurn || view.outcome?.winner == myColor && myColor != nil,
                          tint: view.inCheck && myTurn ? ChessBoardTheme.check : tint, systemImage: symbol)
    }

    /// "Tap a piece to see where it can go" for the first few moves, swapped in place as the step changes.
    @ViewBuilder
    private var moveHint: some View {
        if let hint = ChessPresentation.moveHint(movesPlayed: view.sanMoves.count, canMove: canMove,
                                                 hasSelection: selected != nil) {
            Label(hint, systemImage: selected == nil ? "hand.tap.fill" : "circle.fill")
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .id(hint)
                .transition(.opacity)
                .frame(maxWidth: .infinity)
                .animation(.snappy, value: hint)
        }
    }

    private func board(_ position: Position) -> some View {
        let targets = selected.map { position.legalMoves(from: $0) } ?? []
        return ChessBoardView(position: position, flipped: myColor == .black, myColor: myColor,
                              interactive: canMove, selected: selected, targets: canMove ? targets : [],
                              lastMove: shownMove ?? view.lastMove,
                              onTap: tap, onDrop: drop, onDragBegan: { selected = $0 })
            .padding(5)
            .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.small))
    }

    private func playerBar(_ color: PieceColor, position: Position) -> some View {
        let id = view.player(for: color)
        return ChessPlayerBar(player: id.flatMap(context.player),
                              name: id.map(context.name) ?? color.name,
                              color: color,
                              isTurn: view.outcome == nil && position.sideToMove == color,
                              isMe: id == context.me,
                              isThinking: id.map { view.outcome == nil && view.currentPlayer == $0 && isComputer($0) } ?? false,
                              captured: ChessPresentation.captured(color.opponent, in: position),
                              advantage: ChessPresentation.advantage(of: color, in: position))
    }

    @ViewBuilder
    private var controls: some View {
        if view.outcome != nil {
            EmptyView()
        } else if let offer = view.drawOfferBy, offer != context.me, myColor != nil {
            VStack(spacing: 8) {
                Label("\(context.name(offer)) offers a draw", systemImage: "equal.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                // Side by side, or stacked when large text would push them past the edge.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { drawOfferButtons }
                    VStack(spacing: 8) { drawOfferButtons }
                }
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity)
            .padding(12)
            .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        } else if myColor != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { resignAndDraw }
                VStack(spacing: 8) { resignAndDraw }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .fontDesign(.rounded)
        }
    }

    @ViewBuilder
    private var drawOfferButtons: some View {
        Button("Decline", systemImage: "xmark") { context.send(.declineDraw) }
            .buttonStyle(.glass)
        Button("Accept draw", systemImage: "checkmark") { context.send(.acceptDraw) }
            .buttonStyle(.glassProminent)
            .tint(tint)
    }

    @ViewBuilder
    private var resignAndDraw: some View {
        Button("Resign", systemImage: "flag.fill") { confirmingResign = true }
        if view.drawOfferBy == context.me {
            Label("Draw offered", systemImage: "hourglass")
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        } else {
            Button("Offer draw", systemImage: "equal.circle") { confirmingDraw = true }
                .disabled(view.canOfferDraw[context.me] != true)
        }
    }

    // MARK: Moving

    private func tap(_ sq: Square) {
        guard canMove else { selected = nil; return }
        let position = position
        if let from = selected {
            if from == sq { selected = nil; return }
            if !ChessPresentation.moves(from: from, to: sq, in: position).isEmpty {
                attempt(from: from, to: sq, in: position)
                return
            }
        }
        if let piece = position.piece(at: sq), piece.color == myColor {
            selected = sq
        } else {
            selected = nil
        }
    }

    private func drop(from: Square, to: Square) {
        guard canMove else { return }
        let position = position
        if ChessPresentation.moves(from: from, to: to, in: position).isEmpty {
            // Not a legal square: keep the piece picked up so its moves stay visible.
            selected = from
        } else {
            attempt(from: from, to: to, in: position)
        }
    }

    private func attempt(from: Square, to: Square, in position: Position) {
        let moves = ChessPresentation.moves(from: from, to: to, in: position)
        if moves.count > 1 {
            selected = from
            promotion = PromotionRequest(from: from, to: to)
        } else if let move = moves.first {
            send(move)
        }
    }

    /// Sends a move once; further taps wait until the host answers, refuses, or 1.5 s pass.
    private func send(_ move: Move) {
        guard canMove, pending.begin(at: view.moveNumber) else { return }
        pendingMove = move
        selected = nil
        context.send(.move(move))
    }
}

#endif
