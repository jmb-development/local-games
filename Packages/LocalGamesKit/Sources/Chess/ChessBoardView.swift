#if os(iOS)
import SwiftUI
import AppUI

/// The 8x8 board: a wooden board in its frame (`ChessBoardSurface`), a marks layer (last move, selection, legal
/// moves, check), the turned pieces, and touch. Tap a piece then a square, or drag a piece onto a square. Flipped
/// for Black.
///
/// Every mark has a shape as well as a colour: legal moves are dots, captures are corner wedges, the last move's
/// square has corner brackets, the selected square a terracotta outline with its piece lifted, and a king in check
/// a ring and an exclamation badge (a cross on the king that lost, once the game is over). When a move arrives the
/// piece is lifted, carried across and set down (`Motion.setDown`), a castling rook travels with its king, and a
/// taken piece tips over and fades under the arriving one. A piece I let go of settles from where it was in the air:
/// on its new square when the move stands, otherwise back on its own. Under Reduce Motion pieces appear in place.
struct ChessBoardView: View {
    let position: Position
    /// Draw from Black's side.
    let flipped: Bool
    /// The colour this device may pick up (nil: look only).
    let myColor: PieceColor?
    /// Whether the player can move now.
    let interactive: Bool
    let selected: Square?
    /// Legal moves from `selected`.
    let targets: [Move]
    let lastMove: Move?
    /// The king that lost, once the game is over with a winner.
    let lostKing: Square?
    let onTap: (Square) -> Void
    /// A piece was dragged from the first square and dropped on the second.
    let onDrop: (Square, Square) -> Void
    /// A drag started on one of my pieces.
    let onDragBegan: (Square) -> Void

    @State private var dragFrom: Square?
    @State private var dragPoint: CGPoint = .zero
    @State private var dragOver: Square?
    /// The move being shown arriving, and a counter so each arrival is a fresh animation.
    @State private var motion: ChessPresentation.MoveMotion?
    @State private var motionToken = 0
    /// Where I last dropped a dragged piece, until the next position change.
    @State private var droppedOn: Square?
    /// The arriving piece I dropped there myself: it settles from where I let go of it.
    @State private var settleOn: Square?
    /// Where the finger was when I dropped it (in the squares' coordinates, like `dragPoint`).
    @State private var dropPoint: CGPoint = .zero
    /// A dragged piece that didn't move, on its way back to its own square (kept until the next position change).
    @State private var homecoming: Homecoming?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How far above the finger a dragged piece is drawn (in squares), so it stays visible. The hover and drop
    /// square come from where the piece is drawn, not from the finger.
    private static let dragLift: CGFloat = 0.45
    /// Size of a dragged piece against one on its square.
    private static let dragScale: CGFloat = 1.35

    /// A piece going back to `square` from where the finger let go of it.
    private struct Homecoming {
        let square: Square
        let finger: CGPoint
        /// So each trip back is a fresh animation.
        let token: Int
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let frame = ChessLook.frameWidth(side: side)
            let inner = max(0, side - frame * 2)
            let cell = inner / 8
            ZStack(alignment: .topLeading) {
                ChessBoardSurface(flipped: flipped)
                    .frame(width: side, height: side)
                    .elevation(.lifted)
                playArea(cell: cell)
                    .frame(width: inner, height: inner)
                    .padding(frame)
            }
            .frame(width: side, height: side)
            .contentShape(.rect)
            .gesture(gesture(cell: cell, frame: frame))
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        // A cancelled drag (Control Center, a call, the app going to the background) never reaches `onEnded`:
        // the lifted piece goes home, or is dropped at once when the board changes underneath it.
        .onChange(of: interactive) { cancelDrag() }
        .onChange(of: scenePhase) { cancelDrag() }
        .onChange(of: position.fen) { old, new in
            dragFrom = nil
            dragOver = nil
            homecoming = nil
            arrive(from: old, to: new)
        }
    }

    // MARK: Layers

    private func playArea(cell: CGFloat) -> some View {
        let check = checkedKing
        let markedKing = check ?? lostKing
        return ZStack(alignment: .topLeading) {
            ChessBoardMarks(flipped: flipped, lastMove: lastMove, selected: selected,
                            targets: targets.map { ChessBoardMarks.Target(square: $0.to, isCapture: isCapture($0)) },
                            check: markedKing, hover: hoverTarget, reduceMotion: reduceMotion)
            accessibilityGrid(cell: cell, check: check)
            if let motion, let at = motion.capturedAt, let taken = motion.captured, !reduceMotion {
                CapturedPieceFall(piece: taken, size: cell)
                    .position(center(at, cell: cell))
                    .id(motionToken)
                    .allowsHitTesting(false)
            }
            ForEach(placedPieces(cell: cell)) { placed in
                ArrivingPiece(piece: placed.piece, size: cell, travel: placed.travel, settles: placed.settles,
                              liftScale: placed.settles ? Self.dragScale : 1.14,
                              lifted: selected == placed.square && dragFrom == nil,
                              dimmed: dragFrom == placed.square)
                    .position(center(placed.square, cell: cell))
                    // Pieces never fade in or out with the screen's implicit animations (a move that ends the
                    // game also changes the outcome): arrivals animate themselves, a piece that left is gone.
                    .transition(.identity)
                    .zIndex(placed.travel == .zero && !placed.settles ? 0 : 1)
                    .allowsHitTesting(false)
            }
            if let king = markedKing {
                CheckBadge(systemImage: lostKing == nil ? "exclamationmark" : "xmark", size: cell * 0.38)
                    .position(x: center(king, cell: cell).x + cell * 0.34, y: center(king, cell: cell).y - cell * 0.34)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
            if let from = dragFrom, let piece = position.piece(at: from) {
                // Lifted above the finger so it stays visible, with the long soft shadow of a held piece.
                ChessPieceView(piece: piece, size: cell * Self.dragScale, shadow: false)
                    .elevation(.lifted)
                    .position(x: dragPoint.x, y: dragPoint.y - cell * Self.dragLift)
                    // Gone the moment it is let go: the piece that settles takes over from exactly there.
                    .transition(.identity)
                    .allowsHitTesting(false)
            }
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: markedKing)
    }

    /// Invisible squares that carry the VoiceOver labels and actions (touch goes to the board's gesture).
    private func accessibilityGrid(cell: CGFloat, check: Square?) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<8, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<8, id: \.self) { column in
                        let sq = square(row: row, column: column)
                        let isSelected = selected == sq
                        Color.clear
                            .frame(width: cell, height: cell)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(ChessPresentation.squareLabel(sq, in: position)))
                            .accessibilityValue(Text(accessibilityValue(
                                isSelected: isSelected, isTarget: targets.contains { $0.to == sq },
                                isLast: lastMove?.from == sq || lastMove?.to == sq, inCheck: check == sq,
                                isLost: lostKing == sq)))
                            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { onTap(sq) }
                    }
                }
            }
        }
    }

    private func accessibilityValue(isSelected: Bool, isTarget: Bool, isLast: Bool, inCheck: Bool,
                                    isLost: Bool) -> String {
        var parts: [String] = []
        if isSelected { parts.append("selected") }
        if isTarget { parts.append("legal move") }
        if inCheck { parts.append("in check") }
        if isLost { parts.append("lost the game") }
        if isLast { parts.append("last move") }
        return parts.joined(separator: ", ")
    }

    // MARK: Pieces and motion

    private struct PlacedPiece: Identifiable {
        let id: String
        let square: Square
        let piece: Piece
        /// Offset from the piece's square back to where it starts its journey (zero: already in place).
        let travel: CGSize
        /// Let go of by my finger: it starts at the size it was dragged at.
        let settles: Bool
    }

    private func placedPieces(cell: CGFloat) -> [PlacedPiece] {
        let slides = reduceMotion ? [] : (motion?.slides ?? [])
        return Square.all.compactMap { sq in
            guard let piece = position.piece(at: sq) else { return nil }
            if !reduceMotion, let home = homecoming, home.square == sq {
                return PlacedPiece(id: "\(sq.index)-\(piece.fenCharacter)-home\(home.token)", square: sq, piece: piece,
                                   travel: release(home.finger, to: sq, cell: cell), settles: true)
            }
            guard let slide = slides.first(where: { $0.to == sq }) else {
                return PlacedPiece(id: "\(sq.index)-\(piece.fenCharacter)", square: sq, piece: piece, travel: .zero,
                                   settles: false)
            }
            let start = center(slide.from, cell: cell), end = center(sq, cell: cell)
            let dropped = settleOn == sq
            // A fresh identity per arrival, so the arriving view starts at the old square and animates in.
            return PlacedPiece(id: "\(sq.index)-\(piece.fenCharacter)-\(motionToken)", square: sq, piece: piece,
                               travel: dropped ? release(dropPoint, to: sq, cell: cell)
                                   : CGSize(width: start.x - end.x, height: start.y - end.y),
                               settles: dropped)
        }
    }

    /// The way back from `sq` to where a piece dragged by `finger` was drawn. The piece is scaled about its foot, so
    /// at `dragScale` its middle sits that much higher.
    private func release(_ finger: CGPoint, to sq: Square, cell: CGFloat) -> CGSize {
        let end = center(sq, cell: cell)
        return CGSize(width: finger.x - end.x,
                      height: finger.y - cell * Self.dragLift - end.y + cell * (Self.dragScale - 1) / 2)
    }

    /// Sends a dragged piece that didn't move back to its square from under `finger`.
    private func goHome(_ sq: Square, from finger: CGPoint) {
        // If this piece also arrived by the last move, that journey is over (it would play again once it is home).
        motion?.slides.removeAll { $0.to == sq }
        homecoming = Homecoming(square: sq, finger: finger, token: (homecoming?.token ?? 0) + 1)
    }

    /// Works out what to animate for a position change (nothing unless it is exactly `lastMove` being played).
    private func arrive(from oldFEN: String, to newFEN: String) {
        guard let old = try? Position(fen: oldFEN), let new = try? Position(fen: newFEN),
              let next = ChessPresentation.motion(from: old, to: new, move: lastMove) else {
            motion = nil
            droppedOn = nil
            settleOn = nil
            return
        }
        if let to = next.slides.first?.to, droppedOn == to, new.piece(at: to)?.color == myColor {
            settleOn = to
        } else {
            settleOn = nil
        }
        droppedOn = nil
        motion = next
        motionToken += 1
    }

    private func isCapture(_ move: Move) -> Bool {
        ChessPresentation.isCapture(move, in: position)
    }

    /// The legal square under a dragged piece, if any.
    private var hoverTarget: Square? {
        guard dragFrom != nil, let over = dragOver, targets.contains(where: { $0.to == over }) else { return nil }
        return over
    }

    private var checkedKing: Square? {
        position.isInCheck ? position.kingSquare(of: position.sideToMove) : nil
    }

    /// Ends a drag that will never reach `onEnded`: the piece goes back to its square.
    private func cancelDrag() {
        guard let from = dragFrom else { return }
        dragFrom = nil
        dragOver = nil
        goHome(from, from: dragPoint)
    }

    // MARK: Geometry

    private func square(row: Int, column: Int) -> Square {
        flipped ? Square(file: 7 - column, rank: row) : Square(file: column, rank: 7 - row)
    }

    private func center(_ sq: Square, cell: CGFloat) -> CGPoint {
        let column = flipped ? 7 - sq.file : sq.file
        let row = flipped ? sq.rank : 7 - sq.rank
        return CGPoint(x: (CGFloat(column) + 0.5) * cell, y: (CGFloat(row) + 0.5) * cell)
    }

    /// The square under `point` (in the squares' own coordinates, frame excluded).
    private func square(at point: CGPoint, cell: CGFloat) -> Square? {
        guard cell > 0 else { return nil }
        let column = Int((point.x / cell).rounded(.down)), row = Int((point.y / cell).rounded(.down))
        guard (0..<8).contains(column), (0..<8).contains(row) else { return nil }
        return square(row: row, column: column)
    }

    /// The point under the lifted piece for a finger at `location`. While the finger is on the board the point
    /// stays on it too, so the top rank is still reachable; a finger off the board stays off (cancels the drop).
    private func liftedPoint(_ location: CGPoint, cell: CGFloat) -> CGPoint {
        let side = cell * 8
        // The piece is drawn above the finger, so a finger just below the board still holds it over the board.
        guard (0..<side).contains(location.x), (0..<(side + cell * Self.dragLift)).contains(location.y) else {
            return location
        }
        return CGPoint(x: location.x, y: max(location.y - cell * Self.dragLift, 0))
    }

    // MARK: Touch

    /// One gesture for both styles: a short touch is a tap; moving a finger that started on my piece drags it.
    /// Locations arrive in the board's coordinates and are moved into the squares' (inside the frame).
    private func gesture(cell: CGFloat, frame: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = CGPoint(x: value.startLocation.x - frame, y: value.startLocation.y - frame)
                let location = CGPoint(x: value.location.x - frame, y: value.location.y - frame)
                if dragFrom == nil {
                    let distance = hypot(value.translation.width, value.translation.height)
                    guard distance > cell * 0.2, interactive,
                          let from = square(at: start, cell: cell),
                          let piece = position.piece(at: from), piece.color == myColor else { return }
                    dragFrom = from
                    onDragBegan(from)
                }
                dragPoint = location
                dragOver = square(at: liftedPoint(location, cell: cell), cell: cell)
            }
            .onEnded { value in
                let start = CGPoint(x: value.startLocation.x - frame, y: value.startLocation.y - frame)
                let location = CGPoint(x: value.location.x - frame, y: value.location.y - frame)
                if let from = dragFrom {
                    dragFrom = nil
                    dragOver = nil
                    let to = square(at: liftedPoint(location, cell: cell), cell: cell)
                    if ChessPresentation.dropStays(from: from, to: to, in: position) {
                        droppedOn = to
                        dropPoint = location
                    } else {
                        droppedOn = nil
                        goHome(from, from: location)
                    }
                    if let to, to != from { onDrop(from, to) }
                } else if hypot(value.translation.width, value.translation.height) < cell * 0.4,
                          let sq = square(at: start, cell: cell) {
                    droppedOn = nil
                    onTap(sq)
                }
            }
    }
}

// MARK: - Marks

/// Everything drawn on the squares between the wood and the pieces, one Canvas per kind of mark so each fades in and
/// out by itself (the selection also grows into its square) and only a mark that changed redraws. Shapes carry the
/// meaning; colour only supports it. Under Reduce Motion the marks only cross-fade.
struct ChessBoardMarks: View {
    struct Target: Hashable {
        let square: Square
        let isCapture: Bool
    }

    let flipped: Bool
    let lastMove: Move?
    let selected: Square?
    let targets: [Target]
    /// The king in check, or the one that lost.
    let check: Square?
    /// The legal square under a dragged piece.
    let hover: Square?
    let reduceMotion: Bool

    var body: some View {
        let fade = AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion)
        ZStack {
            if let lastMove {
                ChessMarkCanvas(flipped: flipped, mark: .lastMove(lastMove))
                    .id(lastMove)
                    .transition(.opacity)
            }
            if let selected {
                ChessMarkCanvas(flipped: flipped, mark: .selection(selected))
                    .id(selected)
                    .transition(reduceMotion ? AnyTransition.opacity
                                             : AnyTransition.scale(scale: 0.8, anchor: anchor(selected)).combined(with: .opacity))
            }
            if let check {
                ChessMarkCanvas(flipped: flipped, mark: .check(check))
                    .id(check)
                    .transition(.opacity)
            }
            if !targets.isEmpty {
                ChessMarkCanvas(flipped: flipped, mark: .targets(targets))
                    .id(targets)
                    .transition(.opacity)
            }
            if let hover {
                // Follows the finger, so it never fades.
                ChessMarkCanvas(flipped: flipped, mark: .hover(hover))
                    .transition(.identity)
            }
        }
        .animation(fade, value: lastMove)
        .animation(fade, value: selected)
        .animation(fade, value: check)
        .animation(fade, value: targets)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The middle of a square as a point of the whole board.
    private func anchor(_ sq: Square) -> UnitPoint {
        let column = flipped ? 7 - sq.file : sq.file
        let row = flipped ? sq.rank : 7 - sq.rank
        return UnitPoint(x: (CGFloat(column) + 0.5) / 8, y: (CGFloat(row) + 0.5) / 8)
    }
}

/// One kind of mark, drawn over the whole board.
private struct ChessMarkCanvas: View {
    enum Mark {
        case lastMove(Move)
        case selection(Square)
        case check(Square)
        case targets([ChessBoardMarks.Target])
        case hover(Square)
    }

    let flipped: Bool
    let mark: Mark

    var body: some View {
        Canvas { ctx, size in
            let cell = min(size.width, size.height) / 8
            guard cell > 0 else { return }
            func rect(_ sq: Square) -> CGRect {
                let column = flipped ? 7 - sq.file : sq.file
                let row = flipped ? sq.rank : 7 - sq.rank
                return CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
            }
            let ink = ChessLook.marker.color

            switch mark {
            // A butter wash on both squares, corner brackets on the square the piece went to.
            case let .lastMove(lastMove):
                for sq in [lastMove.from, lastMove.to] {
                    ctx.fill(Path(rect(sq)), with: .color(ChessLook.lastMove.color.opacity(0.5)))
                }
                let r = rect(lastMove.to).insetBy(dx: cell * 0.07, dy: cell * 0.07)
                let arm = cell * 0.2
                var brackets = Path()
                let corners: [(CGPoint, CGFloat, CGFloat)] = [
                    (CGPoint(x: r.minX, y: r.minY), 1, 1), (CGPoint(x: r.maxX, y: r.minY), -1, 1),
                    (CGPoint(x: r.minX, y: r.maxY), 1, -1), (CGPoint(x: r.maxX, y: r.maxY), -1, -1)]
                for (corner, dx, dy) in corners {
                    brackets.move(to: CGPoint(x: corner.x + arm * dx, y: corner.y))
                    brackets.addLine(to: corner)
                    brackets.addLine(to: CGPoint(x: corner.x, y: corner.y + arm * dy))
                }
                ctx.stroke(brackets, with: .color(ink.opacity(0.45)),
                           style: StrokeStyle(lineWidth: max(1.5, cell * 0.05), lineCap: .round, lineJoin: .round))

            // A chalk wash and a terracotta outline inside the square.
            case let .selection(selected):
                let r = rect(selected)
                ctx.fill(Path(r), with: .color(KitchenPalette.chalk.color.opacity(0.28)))
                let w = max(2, cell * 0.06)
                ctx.stroke(Path(roundedRect: r.insetBy(dx: w / 2 + 1, dy: w / 2 + 1), cornerRadius: cell * 0.08),
                           with: .color(ChessLook.selection.color), lineWidth: w)

            // A warm red glow under the king and a ring round it.
            case let .check(check):
                let r = rect(check)
                ctx.fill(Path(r), with: .radialGradient(
                    Gradient(colors: [ChessLook.check.color.opacity(0.85), ChessLook.check.color.opacity(0)]),
                    center: CGPoint(x: r.midX, y: r.midY), startRadius: 0, endRadius: cell * 0.62))
                ctx.stroke(Path(ellipseIn: r.insetBy(dx: cell * 0.06, dy: cell * 0.06)),
                           with: .color(ChessLook.check.color), lineWidth: max(2, cell * 0.06))

            // Legal moves: a dot on an empty square, four corner wedges round a piece that can be taken.
            case let .targets(targets):
                for target in targets {
                    let r = rect(target.square)
                    if target.isCapture {
                        let k = cell * 0.26
                        var wedges = Path()
                        wedges.addLines([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX + k, y: r.minY), CGPoint(x: r.minX, y: r.minY + k)])
                        wedges.closeSubpath()
                        wedges.addLines([CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX - k, y: r.minY), CGPoint(x: r.maxX, y: r.minY + k)])
                        wedges.closeSubpath()
                        wedges.addLines([CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX + k, y: r.maxY), CGPoint(x: r.minX, y: r.maxY - k)])
                        wedges.closeSubpath()
                        wedges.addLines([CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.maxX - k, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY - k)])
                        wedges.closeSubpath()
                        ctx.fill(wedges, with: .color(ink.opacity(0.42)))
                    } else {
                        let d = cell * 0.3
                        let dot = CGRect(x: r.midX - d / 2, y: r.midY - d / 2, width: d, height: d)
                        ctx.fill(Path(ellipseIn: dot), with: .color(ink.opacity(0.32)))
                        // A pressed-in look: a light lip on the dot's lower edge.
                        ctx.stroke(Path(ellipseIn: dot.offsetBy(dx: 0, dy: 0.75)),
                                   with: .color(KitchenPalette.chalk.color.opacity(0.25)), lineWidth: 0.75)
                    }
                }

            // The legal square under a dragged piece.
            case let .hover(hover):
                ctx.stroke(Path(rect(hover).insetBy(dx: 1.5, dy: 1.5)), with: .color(KitchenPalette.chalk.color.opacity(0.95)),
                           lineWidth: max(2.5, cell * 0.07))
            }
        }
    }
}

// MARK: - Piece motion

/// A piece on its square. With a `travel` offset it starts there, lifted to `liftScale`, and is carried to its square
/// and set down (`Motion.setDown`: one small overshoot); with `settles` (let go of by my finger) it does so however
/// short the way is. The selected piece stands a little lifted.
private struct ArrivingPiece: View {
    let piece: Piece
    let size: CGFloat
    let travel: CGSize
    let settles: Bool
    let liftScale: CGFloat
    let lifted: Bool
    let dimmed: Bool
    @State private var landed = false

    var body: some View {
        let moving = (travel != .zero || settles) && !landed
        ChessPieceView(piece: piece, size: size)
            .scaleEffect(moving ? liftScale : (lifted ? 1.08 : 1), anchor: .bottom)
            .offset(y: lifted && !moving ? -size * 0.05 : 0)
            .offset(moving ? travel : .zero)
            .shadow(color: AppTheme.Shadow.warm.opacity(moving || lifted ? 0.28 : 0), radius: size * 0.12, y: size * 0.1)
            .opacity(dimmed ? 0.3 : 1)
            .animation(AppTheme.Motion.state, value: lifted)
            .onAppear {
                guard travel != .zero || settles else { return }
                withAnimation(AppTheme.Motion.setDown) { landed = true }
            }
    }
}

/// A taken piece: it tips over and shrinks away under the arriving piece, starting as the attacker gets there.
private struct CapturedPieceFall: View {
    let piece: Piece
    let size: CGFloat
    @State private var gone = false

    var body: some View {
        ChessPieceView(piece: piece, size: size)
            .rotationEffect(.degrees(gone ? -28 : 0), anchor: .bottom)
            .scaleEffect(gone ? 0.6 : 1, anchor: .bottom)
            .offset(x: gone ? -size * 0.18 : 0, y: gone ? size * 0.08 : 0)
            .opacity(gone ? 0 : 1)
            .onAppear {
                withAnimation(.easeIn(duration: 0.3).delay(0.16)) { gone = true }
            }
            .accessibilityHidden(true)
    }
}

/// The badge on a king's square: a tomato disc with a chalk rim and an exclamation mark (in check) or a cross (the
/// game is lost), so neither relies on the red glow alone.
private struct CheckBadge: View {
    let systemImage: String
    let size: CGFloat

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.6, weight: .heavy))
            .foregroundStyle(KitchenPalette.chalk.color)
            .frame(width: size, height: size)
            .background(ChessLook.check.color, in: .circle)
            .overlay { Circle().strokeBorder(KitchenPalette.chalk.color, lineWidth: max(1, size * 0.08)) }
            .elevation(.contact)
            .accessibilityHidden(true)
    }
}
#endif
