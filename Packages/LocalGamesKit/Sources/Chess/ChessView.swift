import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension Chess: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Chess>) -> some View {
        // Portrait (the default) said out loud so that on an iPad the game gets its column (`gameOrientation`).
        ChessView(context: context)
            .gameOrientation(.portrait)
    }
    #endif
}

#if os(iOS)

/// The chess screen: a status line, the opponent's card, the wooden board (from your side), your card, the move
/// list and resign / draw controls, all opaque crockery on the linen base (no glass: it is all content). In
/// landscape the board sits on the left and everything else in a side column. Move haptics come from the game's
/// effects (light for a move, medium for a capture, heavy for check); rejected moves are toasted by the session
/// container.
struct ChessView: View {
    @Bindable var context: GameViewContext<Chess>
    @State private var selected: Square?
    /// My move on its way to the host, keyed by the move number it was sent at.
    @State private var pending = PendingAction<Int>()
    @State private var pendingMove: Move?
    @State private var promotion: PromotionRequest?
    @State private var confirmingResign = false
    @State private var confirmingDraw = false
    /// First-time hints (how to move), on this phone's first match only.
    @Environment(\.gameHints) private var hints
    /// Room for the hint's two lines under my card, growing with the text size as the hint does.
    @ScaledMetric(relativeTo: .subheadline) private var firstHintLines: CGFloat = 54
    @Environment(\.dynamicTypeSize) private var textSize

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
    /// My deep colour: my turn line and my primary buttons.
    private var myTint: Color {
        context.player(context.me).map { Color(buttonPaletteIndex: $0.colorIndex) } ?? AppTheme.accent
    }

    var body: some View {
        GeometryReader { geo in
            let position = position
            if geo.size.width > geo.size.height * 1.05 {
                HStack(alignment: .center, spacing: AppTheme.Spacing.m) {
                    board(position)
                    VStack(spacing: AppTheme.Spacing.xs) {
                        banner
                        playerBar(opponentColor, position: position)
                        moveHint
                        ChessMoveList(san: view.sanMoves, vertical: true)
                            .frame(maxHeight: .infinity)
                            // Learn's coach card: over the move list, clear of the board and the buttons.
                            .gameHintSlot(.center)
                        playerBar(myColor ?? .white, position: position)
                        controls
                    }
                    .frame(maxWidth: 360)
                }
                .padding(.horizontal, AppTheme.Spacing.gutter)
                .padding(.vertical, AppTheme.Spacing.xs)
            } else {
                VStack(spacing: AppTheme.Spacing.xs) {
                    if hints?.isLesson == true {
                        // Learn: room for the coach card over the status line and their card (the board gives
                        // up a little height until the lesson ends).
                        Color.clear.frame(height: CGFloat(ChessPresentation.lessonCardRoom))
                    }
                    banner
                    playerBar(opponentColor, position: position)
                    board(position)
                        .layoutPriority(1)
                        // Learn's coach card stands on top of the board, never over it or the buttons.
                        .lessonHintSlot(.above)
                    myBar(position)
                    moveHint
                    // The first-time hint takes the move list's row (there is next to nothing in it yet), so it
                    // covers neither player's card, the board nor the buttons.
                    ChessMoveList(san: view.sanMoves, vertical: false)
                        .opacity(firstHintUp ? 0 : 1)
                        .frame(minHeight: firstHintUp ? firstHintRoom : nil)
                    controls
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, AppTheme.Spacing.gutter)
                .padding(.vertical, AppTheme.Spacing.xs)
                // iPad: keep the bars, move list and buttons about as wide as the board (whole width on a phone).
                .readableColumn(maxWidth: ChessPresentation.columnWidth(width: Double(geo.size.width),
                                                                        height: Double(geo.size.height)))
            }
        }
        .background { AppBackground() }
        .overlay {
            if let promotion {
                PromotionPicker(color: myColor ?? .white) { kind in
                    self.promotion = nil
                    send(Move(from: promotion.from, to: promotion.to, promotion: kind))
                } onCancel: {
                    self.promotion = nil
                }
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .overlay {
            if let winner = view.outcome?.winner, winner == myColor {
                // Paper cuts in my colour, butter and cream (the results celebration's colours).
                ConfettiView(count: 60, seed: UInt64(view.moveNumber),
                             colors: [myTint, AppTheme.Accent.butter, KitchenPalette.chalk.color])
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .animation(AppTheme.Motion.setDown, value: promotion)
        .onChange(of: canMove, initial: true) { _, mine in hints?.cue(GameHintCatalog.ID.chessMove, mine) }
        .animation(AppTheme.Motion.state, value: view.drawOfferBy)
        .animation(AppTheme.Motion.screen, value: view.outcome)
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
                // Nothing may cover the final position while it is up.
                confirmingResign = false
                confirmingDraw = false
                selected = nil
                promotion = nil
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
        return ChessTurnLine(text: text, isMyTurn: myTurn || view.outcome?.winner == myColor && myColor != nil,
                             tint: view.inCheck && myTurn ? AppTheme.Accent.tomato : myTint, systemImage: symbol)
    }

    /// My card in the upright layout. In a match the first-time hint hangs just under it, where the move list is.
    @ViewBuilder
    private func myBar(_ position: Position) -> some View {
        if hints?.lesson == nil {
            playerBar(myColor ?? .white, position: position)
                .gameHintSlot(.below)
        } else {
            playerBar(myColor ?? .white, position: position)
        }
    }

    /// The hint stops growing at the first accessibility size, where it takes three lines.
    private var firstHintRoom: CGFloat { textSize.isAccessibilitySize ? 110 : firstHintLines }

    /// The first-time hint is on (or about to be).
    private var firstHintUp: Bool { hints?.current?.id == GameHintCatalog.ID.chessMove }

    /// "Tap a piece to see where it can go" for the first few moves, swapped in place as the step changes.
    @ViewBuilder
    private var moveHint: some View {
        // Not while the first-time hint or a Learn lesson says it (one instruction at a time).
        if !firstHintUp, hints?.isLesson != true,
           let hint = ChessPresentation.moveHint(movesPlayed: view.sanMoves.count, canMove: canMove,
                                                 hasSelection: selected != nil) {
            Label(hint, systemImage: selected == nil ? "hand.tap.fill" : "circle.fill")
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.secondary)
                .id(hint)
                .transition(.opacity)
                .frame(maxWidth: .infinity)
                .animation(AppTheme.Motion.state, value: hint)
        }
    }

    private func board(_ position: Position) -> some View {
        let targets = selected.map { position.legalMoves(from: $0) } ?? []
        return ChessBoardView(position: position, flipped: myColor == .black, myColor: myColor,
                              interactive: canMove, selected: selected, targets: canMove ? targets : [],
                              lastMove: shownMove ?? view.lastMove,
                              lostKing: ChessPresentation.lostKing(view, in: position),
                              onTap: tap, onDrop: drop, onDragBegan: { selected = $0 })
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
        if let offer = view.drawOfferBy, offer != context.me, myColor != nil {
            VStack(spacing: AppTheme.Spacing.xs) {
                Label("\(context.name(offer)) offers a draw", systemImage: "equal.circle.fill")
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                // Side by side, or stacked when large text would push them past the edge.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AppTheme.Spacing.s) { drawOfferButtons }
                    VStack(spacing: AppTheme.Spacing.xs) { drawOfferButtons }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(AppTheme.Spacing.s)
            .cardSurface(radius: AppTheme.Radius.card, raised: true)
            .transition(.offset(y: AppTheme.Motion.entranceRise).combined(with: .opacity))
        } else if myColor != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AppTheme.Spacing.s) { resignAndDraw }
                VStack(spacing: AppTheme.Spacing.xs) { resignAndDraw }
            }
            // Over the final position the buttons are gone but keep their room, so the board stays where it is.
            .opacity(view.outcome == nil ? 1 : 0)
            .disabled(view.outcome != nil)
            .accessibilityHidden(view.outcome != nil)
        }
    }

    @ViewBuilder
    private var drawOfferButtons: some View {
        Button("Decline", systemImage: "xmark") { context.send(.declineDraw) }
            .buttonStyle(CapsuleButtonStyle(fill: nil, fullWidth: true))
        Button("Accept draw", systemImage: "checkmark") { context.send(.acceptDraw) }
            .buttonStyle(.capsulePrimary(tint: AppTheme.Accent.sage, label: AppTheme.Label.onSage, fullWidth: true))
    }

    @ViewBuilder
    private var resignAndDraw: some View {
        Button("Resign", systemImage: "flag.fill") { confirmingResign = true }
            .buttonStyle(CapsuleButtonStyle(fill: nil, fullWidth: true))
        if view.drawOfferBy == context.me {
            Label("Draw offered", systemImage: "hourglass")
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44)
        } else {
            Button("Offer draw", systemImage: "equal.circle") { confirmingDraw = true }
                .buttonStyle(CapsuleButtonStyle(fill: nil, fullWidth: true))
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
        let capture = ChessPresentation.isCapture(move, in: position)
        pendingMove = move
        selected = nil
        hints?.complete(GameHintCatalog.ID.chessMove)
        hints?.complete(LessonCatalog.ChessStep.move)
        if capture { hints?.complete(LessonCatalog.ChessStep.capture) }
        context.send(.move(move))
    }
}

#endif
