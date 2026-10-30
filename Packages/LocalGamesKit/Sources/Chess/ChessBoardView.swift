#if os(iOS)
import SwiftUI
import AppUI

/// Board colours: cream and slate blue, so the app accent and palette highlights read on both.
enum ChessBoardTheme {
    static let light = Color(red: 0.93, green: 0.91, blue: 0.85)
    static let dark = Color(red: 0.47, green: 0.59, blue: 0.72)
    static let lastMove = Color(red: 0.99, green: 0.83, blue: 0.27)
    static let check = Color(red: 0.93, green: 0.22, blue: 0.20)
    static let marker = Color(red: 0.10, green: 0.16, blue: 0.24)
}

/// A chess piece drawn from the solid Unicode chess glyph (forced to text presentation with U+FE0E, never an
/// emoji), filled white or near-black with a rim of the opposite tone so both sides read on both square colours.
struct ChessPieceView: View {
    let piece: Piece
    /// Side of the square the piece sits in.
    let size: CGFloat

    var body: some View {
        let glyph = Text(Self.glyph(piece.kind))
        let rimWidth = max(1, size * 0.028)
        let isWhite = piece.color == .white
        ZStack {
            // Eight offset copies make an outline that follows the glyph exactly.
            ForEach(0..<8, id: \.self) { k in
                let angle = Double(k) * .pi / 4
                glyph
                    .foregroundStyle(isWhite ? Color(white: 0.1) : Color(white: 0.9))
                    .offset(x: cos(angle) * rimWidth, y: sin(angle) * rimWidth)
            }
            glyph.foregroundStyle(isWhite ? Color.white : Color(white: 0.12))
        }
        .font(.system(size: size * 0.8))
        .shadow(color: .black.opacity(0.3), radius: size * 0.03, y: size * 0.03)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// The solid glyph for `kind` with the text-presentation selector.
    static func glyph(_ kind: PieceKind) -> String {
        let scalar: String
        switch kind {
        case .king: scalar = "\u{265A}"
        case .queen: scalar = "\u{265B}"
        case .rook: scalar = "\u{265C}"
        case .bishop: scalar = "\u{265D}"
        case .knight: scalar = "\u{265E}"
        case .pawn: scalar = "\u{265F}"
        }
        return scalar + "\u{FE0E}"
    }
}

/// The 8x8 board. Tap a piece then a square, or drag a piece onto a square. Shows legal-move dots (rings on
/// captures), the last move, the selected square, and a red glow on a king in check. Flipped for Black.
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
    let onTap: (Square) -> Void
    /// A piece was dragged from the first square and dropped on the second.
    let onDrop: (Square, Square) -> Void
    /// A drag started on one of my pieces.
    let onDragBegan: (Square) -> Void

    @State private var dragFrom: Square?
    @State private var dragPoint: CGPoint = .zero
    @State private var dragOver: Square?
    @Environment(\.scenePhase) private var scenePhase

    /// How far above the finger a dragged piece is drawn (in squares), so it stays visible. The hover and drop
    /// square come from where the piece is drawn, not from the finger.
    private static let dragLift: CGFloat = 0.45

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let cell = side / 8
            ZStack(alignment: .topLeading) {
                grid(cell: cell)
                if let from = dragFrom, let piece = position.piece(at: from) {
                    // Lifted above the finger so it stays visible.
                    ChessPieceView(piece: piece, size: cell * 1.35)
                        .position(x: dragPoint.x, y: dragPoint.y - cell * Self.dragLift)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: 10))
            .contentShape(.rect)
            .gesture(gesture(cell: cell))
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        // A cancelled drag (Control Center, a call, the app going to the background) never reaches `onEnded`:
        // drop the lifted piece whenever the board changes underneath it.
        .onChange(of: interactive) { cancelDrag() }
        .onChange(of: position.fen) { cancelDrag() }
        .onChange(of: scenePhase) { cancelDrag() }
    }

    private func cancelDrag() {
        dragFrom = nil
        dragOver = nil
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

    // MARK: Squares

    private func square(row: Int, column: Int) -> Square {
        flipped ? Square(file: 7 - column, rank: row) : Square(file: column, rank: 7 - row)
    }

    private func square(at point: CGPoint, cell: CGFloat) -> Square? {
        let column = Int((point.x / cell).rounded(.down)), row = Int((point.y / cell).rounded(.down))
        guard (0..<8).contains(column), (0..<8).contains(row) else { return nil }
        return square(row: row, column: column)
    }

    private var checkedKing: Square? {
        position.isInCheck ? position.kingSquare(of: position.sideToMove) : nil
    }

    private func grid(cell: CGFloat) -> some View {
        let check = checkedKing
        return VStack(spacing: 0) {
            ForEach(0..<8, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<8, id: \.self) { column in
                        squareView(square(row: row, column: column), row: row, column: column, cell: cell,
                                   inCheck: check == square(row: row, column: column))
                    }
                }
            }
        }
    }

    private func squareView(_ sq: Square, row: Int, column: Int, cell: CGFloat, inCheck: Bool) -> some View {
        let piece = position.piece(at: sq)
        let isTarget = targets.contains { $0.to == sq }
        let isSelected = selected == sq
        let isLast = lastMove?.from == sq || lastMove?.to == sq
        let coordinateColor = sq.isDark ? ChessBoardTheme.light : ChessBoardTheme.dark
        return ZStack {
            Rectangle().fill(sq.isDark ? ChessBoardTheme.dark : ChessBoardTheme.light)
            if isLast { Rectangle().fill(ChessBoardTheme.lastMove.opacity(0.45)) }
            if isSelected { Rectangle().fill(AppTheme.accent.opacity(0.55)) }
            if inCheck {
                RadialGradient(colors: [ChessBoardTheme.check, ChessBoardTheme.check.opacity(0)],
                               center: .center, startRadius: 0, endRadius: cell * 0.62)
            }
            if dragFrom != nil && dragOver == sq && isTarget {
                Rectangle().strokeBorder(Color.white.opacity(0.9), lineWidth: max(2, cell * 0.06))
            }
            if column == 0 {
                Text(String(sq.rank + 1))
                    .font(.system(size: cell * 0.2, weight: .bold, design: .rounded))
                    .foregroundStyle(coordinateColor)
                    .padding(cell * 0.05)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if row == 7 {
                Text(String(Square.fileNames[sq.file]))
                    .font(.system(size: cell * 0.2, weight: .bold, design: .rounded))
                    .foregroundStyle(coordinateColor)
                    .padding(cell * 0.05)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            if let piece {
                ChessPieceView(piece: piece, size: cell)
                    .opacity(dragFrom == sq ? 0.3 : 1)
            }
            if isTarget {
                if piece != nil {
                    Circle()
                        .strokeBorder(ChessBoardTheme.marker.opacity(0.35), lineWidth: cell * 0.09)
                        .padding(cell * 0.03)
                } else {
                    Circle()
                        .fill(ChessBoardTheme.marker.opacity(0.3))
                        .frame(width: cell * 0.3, height: cell * 0.3)
                }
            }
        }
        .frame(width: cell, height: cell)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(ChessPresentation.squareLabel(sq, in: position)))
        .accessibilityValue(Text(accessibilityValue(isSelected: isSelected, isTarget: isTarget, isLast: isLast,
                                                    inCheck: inCheck)))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onTap(sq) }
    }

    private func accessibilityValue(isSelected: Bool, isTarget: Bool, isLast: Bool, inCheck: Bool) -> String {
        var parts: [String] = []
        if isSelected { parts.append("selected") }
        if isTarget { parts.append("legal move") }
        if inCheck { parts.append("in check") }
        if isLast { parts.append("last move") }
        return parts.joined(separator: ", ")
    }

    // MARK: Touch

    /// One gesture for both styles: a short touch is a tap; moving a finger that started on my piece drags it.
    private func gesture(cell: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragFrom == nil {
                    let distance = hypot(value.translation.width, value.translation.height)
                    guard distance > cell * 0.2, interactive,
                          let from = square(at: value.startLocation, cell: cell),
                          let piece = position.piece(at: from), piece.color == myColor else { return }
                    dragFrom = from
                    onDragBegan(from)
                }
                dragPoint = value.location
                dragOver = square(at: liftedPoint(value.location, cell: cell), cell: cell)
            }
            .onEnded { value in
                if let from = dragFrom {
                    dragFrom = nil
                    dragOver = nil
                    if let to = square(at: liftedPoint(value.location, cell: cell), cell: cell), to != from {
                        onDrop(from, to)
                    }
                } else if hypot(value.translation.width, value.translation.height) < cell * 0.4,
                          let sq = square(at: value.startLocation, cell: cell) {
                    onTap(sq)
                }
            }
    }
}
#endif
