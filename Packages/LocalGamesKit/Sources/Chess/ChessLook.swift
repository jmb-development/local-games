#if os(iOS)
import SwiftUI
import AppUI

// MARK: - Warm Kitchen chess set
//
// A wooden board and a turned wooden set, the kind kept in a kitchen drawer: a walnut frame with the coordinates
// on it, maple and walnut squares whose grain runs across on one colour and along on the other, and pieces turned
// on a lathe (foot, plinth, waisted body, collar, head) in pale boxwood and dark stained wood. Every colour is
// mixed from `KitchenPalette`, and the board and pieces are world colours, so they stay the same in dark mode
// while the shell around them goes dark. The board and each piece are a Canvas with fixed inputs, so a move only
// redraws the marks layer, never the wood.

enum ChessLook {
    /// Maple: the light squares.
    static let lightSquare = KitchenPalette.woodRaw
    /// Walnut-stained oak: the dark squares.
    static let darkSquare = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.2)
    /// The frame round the squares.
    static let frame = KitchenPalette.woodDark.mixed(with: KitchenPalette.chocolate, amount: 0.25)
    /// Light catching the frame's near edge.
    static let frameLight = KitchenPalette.woodDark.mixed(with: KitchenPalette.woodLight, amount: 0.45)
    /// Grain lines.
    static let grain = KitchenPalette.woodDark
    /// The thin pale inlay between the frame and the squares.
    static let inlay = KitchenPalette.woodRaw

    /// Last move: a butter wash on both squares.
    static let lastMove = KitchenPalette.butter
    /// Legal-move dots and capture corners: dark wood stain.
    static let marker = KitchenPalette.contact
    /// The selected square's outline (fixed terracotta: the board never follows dark mode).
    static let selection = DesignTokens.Accent.terracotta.light
    /// A king in check.
    static let check = KitchenPalette.tomato

    /// The frame's width for a board of `side` points: room for the coordinates, at least 14 pt.
    static func frameWidth(side: CGFloat) -> CGFloat { max(14, (side * 0.05).rounded()) }

    /// Tones of one side's wood: `base` body, `light` where the lathe-turned curve faces the window, `shade` at
    /// the turned edges, `outline` the 32 pt silhouette line.
    struct PieceWood {
        let base: Color
        let light: Color
        let shade: Color
        let outline: Color
        let detail: Color
    }

    /// Pale boxwood for White, a dark stained wood for Black.
    static func wood(_ color: PieceColor) -> PieceWood {
        switch color {
        case .white:
            return PieceWood(base: KitchenPalette.chalk.mixed(with: KitchenPalette.woodRaw, amount: 0.3).color,
                             light: KitchenPalette.chalk.color,
                             shade: KitchenPalette.woodRaw.mixed(with: KitchenPalette.woodLight, amount: 0.35).color,
                             outline: KitchenPalette.woodDark.mixed(with: KitchenPalette.contact, amount: 0.5).color,
                             detail: KitchenPalette.woodDark.color)
        case .black:
            return PieceWood(base: KitchenPalette.chocolate.mixed(with: KitchenPalette.woodDark, amount: 0.12).color,
                             light: KitchenPalette.chocolate.mixed(with: KitchenPalette.woodLight, amount: 0.55).color,
                             shade: KitchenPalette.rubber.color,
                             outline: KitchenPalette.rubber.mixed(with: KitchenPalette.contact, amount: 0.4).color,
                             detail: KitchenPalette.woodLight.color)
        }
    }
}

// MARK: - Board

/// The board's wood: a walnut frame with a bevel and grain, the coordinates in chalk on the frame, a pale inlay
/// line, and 64 inlaid squares with their own grain, under a faint varnish sheen. Drawn once per size.
struct ChessBoardSurface: View {
    /// Coordinates from Black's side.
    let flipped: Bool

    var body: some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            let frame = ChessLook.frameWidth(side: side)
            let outer = CGRect(x: 0, y: 0, width: side, height: side)
            let radius = AppTheme.Radius.small
            let outerPath = Path(roundedRect: outer, cornerRadius: radius, style: .continuous)

            // Frame: walnut lit from the window (top left).
            ctx.fill(outerPath, with: .linearGradient(
                Gradient(colors: [ChessLook.frameLight.color, ChessLook.frame.color]),
                startPoint: .zero, endPoint: CGPoint(x: side * 0.6, y: side)))
            var frameGrain = ctx
            frameGrain.clip(to: outerPath)
            Self.grain(in: &frameGrain, rect: outer, spacing: max(3, frame / 4), vertical: false,
                       seed: 3, opacity: 0.22, colour: KitchenPalette.contact.color)
            // Outer bevel: light on the top and left edges, a darker lip on the bottom and right.
            ctx.stroke(Path(roundedRect: outer.insetBy(dx: 1, dy: 1), cornerRadius: radius - 1, style: .continuous),
                       with: .linearGradient(Gradient(colors: [KitchenPalette.chalk.color.opacity(0.45),
                                                               KitchenPalette.contact.color.opacity(0.35)]),
                                             startPoint: .zero, endPoint: CGPoint(x: side, y: side)),
                       lineWidth: 2)

            // Squares.
            let inner = outer.insetBy(dx: frame, dy: frame)
            let cell = inner.width / 8
            for row in 0..<8 {
                for column in 0..<8 {
                    let rect = CGRect(x: inner.minX + CGFloat(column) * cell, y: inner.minY + CGFloat(row) * cell,
                                      width: cell, height: cell)
                    // a1 (bottom left from White's side) is dark; the pattern is the same from Black's side.
                    let dark = (row + column) % 2 == 1
                    ctx.fill(Path(rect), with: .color((dark ? ChessLook.darkSquare : ChessLook.lightSquare).color))
                    var square = ctx
                    square.clip(to: Path(rect))
                    Self.grain(in: &square, rect: rect, spacing: max(2.5, cell / 7), vertical: dark,
                               seed: row * 8 + column, opacity: dark ? 0.16 : 0.11, colour: ChessLook.grain.color)
                }
            }
            // Varnish: a soft window sheen across the top left of the squares.
            ctx.fill(Path(inner), with: .radialGradient(
                Gradient(colors: [KitchenPalette.chalk.color.opacity(0.16), KitchenPalette.chalk.color.opacity(0)]),
                center: CGPoint(x: inner.minX + inner.width * 0.28, y: inner.minY + inner.height * 0.22),
                startRadius: 0, endRadius: inner.width * 0.75))
            // The squares sit a hair below the frame: a shadow line on the top and left inside edges, light on
            // the bottom and right, then the pale inlay round them.
            var top = Path()
            top.move(to: CGPoint(x: inner.minX, y: inner.maxY))
            top.addLine(to: CGPoint(x: inner.minX, y: inner.minY))
            top.addLine(to: CGPoint(x: inner.maxX, y: inner.minY))
            ctx.stroke(top, with: .color(KitchenPalette.contact.color.opacity(0.4)), lineWidth: 1.5)
            var bottom = Path()
            bottom.move(to: CGPoint(x: inner.maxX, y: inner.minY))
            bottom.addLine(to: CGPoint(x: inner.maxX, y: inner.maxY))
            bottom.addLine(to: CGPoint(x: inner.minX, y: inner.maxY))
            ctx.stroke(bottom, with: .color(KitchenPalette.chalk.color.opacity(0.25)), lineWidth: 1)
            ctx.stroke(Path(inner.insetBy(dx: -frame * 0.22, dy: -frame * 0.22)),
                       with: .color(ChessLook.inlay.color.opacity(0.55)), lineWidth: 1)

            // Coordinates on the frame: files along the near edge, ranks up the left.
            let font = Font.system(size: max(9, frame * 0.6), weight: .bold, design: .rounded)
            let ink = KitchenPalette.chalk.color.opacity(0.85)
            for i in 0..<8 {
                let file = flipped ? 7 - i : i
                let rank = flipped ? i : 7 - i
                let centre = inner.minX + (CGFloat(i) + 0.5) * cell
                ctx.draw(Text(String(Square.fileNames[file])).font(font).foregroundStyle(ink),
                         at: CGPoint(x: centre, y: inner.maxY + frame / 2))
                ctx.draw(Text(String(rank + 1)).font(font).foregroundStyle(ink),
                         at: CGPoint(x: inner.minX - frame / 2, y: inner.minY + (CGFloat(i) + 0.5) * cell))
            }
        }
        .accessibilityHidden(true)
    }

    /// Slow wavy grain lines across `rect` (or along it with `vertical`), each square a little different.
    static func grain(in ctx: inout GraphicsContext, rect: CGRect, spacing: CGFloat, vertical: Bool, seed: Int,
                      opacity: Double, colour: Color) {
        let length = vertical ? rect.height : rect.width
        let across = vertical ? rect.width : rect.height
        var lines = Path()
        var faint = Path()
        var offset = spacing * CGFloat((seed * 37) % 5) / 5
        var k = 0
        while offset < across {
            var line = Path()
            let phase = Double(seed) * 1.9 + Double(k) * 0.83
            let step = max(4, length / 10)
            var t: CGFloat = 0
            while t <= length + step {
                let wave = CGFloat(sin(Double(t) / Double(length) * 4.2 + phase)) * spacing * 0.35
                let p = vertical ? CGPoint(x: rect.minX + offset + wave, y: rect.minY + t)
                                 : CGPoint(x: rect.minX + t, y: rect.minY + offset + wave)
                if t == 0 { line.move(to: p) } else { line.addLine(to: p) }
                t += step
            }
            if k % 3 == 0 { lines.addPath(line) } else { faint.addPath(line) }
            offset += spacing * (0.8 + 0.4 * CGFloat((seed + k * 7) % 3) / 2)
            k += 1
        }
        ctx.stroke(lines, with: .color(colour.opacity(opacity)), lineWidth: 0.9)
        ctx.stroke(faint, with: .color(colour.opacity(opacity * 0.55)), lineWidth: 0.6)
    }
}

// MARK: - Pieces

/// A turned wooden chess piece drawn in code: a contact shadow on the board, then each turned part (body, head or
/// crown, collar, plinth, foot) filled with a lathe-shaded gradient and outlined, back to front, so the outline of
/// each part reads as the groove a lathe leaves. Every piece keeps a distinct silhouette at 16 pt.
struct ChessPieceView: View {
    let piece: Piece
    /// Side of the square the piece sits in.
    let size: CGFloat
    /// Draw the contact shadow (off when the piece is drawn lifted with its own shadow).
    var shadow = true

    var body: some View {
        Canvas { ctx, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize)
            let wood = ChessLook.wood(piece.color)
            let unit = rect.width
            if shadow {
                var s = ctx
                s.addFilter(.blur(radius: max(0.8, unit * 0.03)))
                s.fill(Path(ellipseIn: ChessPieceShape.rect(0.17, 0.85, 0.83, 0.95, in: rect)),
                       with: .color(AppTheme.Shadow.warm.opacity(0.4)))
            }
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(stops: [.init(color: wood.shade, location: 0), .init(color: wood.base, location: 0.2),
                                 .init(color: wood.light, location: 0.4), .init(color: wood.base, location: 0.62),
                                 .init(color: wood.shade, location: 1)]),
                startPoint: CGPoint(x: rect.minX + unit * 0.2, y: 0), endPoint: CGPoint(x: rect.minX + unit * 0.8, y: 0))
            let line = max(0.9, unit * 0.032)
            for part in ChessPieceShape.parts(piece.kind, in: rect) {
                ctx.fill(part, with: shading)
                ctx.stroke(part, with: .color(wood.outline), style: StrokeStyle(lineWidth: line, lineJoin: .round))
            }
            for detail in ChessPieceShape.details(piece.kind, in: rect) {
                ctx.stroke(detail, with: .color(wood.outline.opacity(0.85)),
                           style: StrokeStyle(lineWidth: line * 1.1, lineCap: .round))
            }
            for dot in ChessPieceShape.dots(piece.kind, in: rect) {
                ctx.fill(dot, with: .color(wood.outline))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The silhouettes of the set, in a unit square (y down), scaled into a rect.
enum ChessPieceShape {
    static func point(_ x: CGFloat, _ y: CGFloat, in r: CGRect) -> CGPoint {
        CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
    }

    static func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, in r: CGRect) -> CGRect {
        CGRect(x: r.minX + x0 * r.width, y: r.minY + y0 * r.height, width: (x1 - x0) * r.width, height: (y1 - y0) * r.height)
    }

    private static func rounded(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, radius: CGFloat,
                                in r: CGRect) -> Path {
        Path(roundedRect: rect(x0, y0, x1, y1, in: r), cornerRadius: radius * r.width, style: .continuous)
    }

    private static func ellipse(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, in r: CGRect) -> Path {
        Path(ellipseIn: rect(x0, y0, x1, y1, in: r))
    }

    private static func circle(_ cx: CGFloat, _ cy: CGFloat, _ radius: CGFloat, in r: CGRect) -> Path {
        ellipse(cx - radius, cy - radius, cx + radius, cy + radius, in: r)
    }

    /// A waisted, lathe-turned body from the plinth (y 0.78) up to `top`, `topHalf` wide at the top.
    private static func body(top: CGFloat, topHalf: CGFloat, baseHalf: CGFloat = 0.2, in r: CGRect) -> Path {
        var p = Path()
        p.move(to: point(0.5 - baseHalf, 0.78, in: r))
        p.addQuadCurve(to: point(0.5 - topHalf, top, in: r), control: point(0.5 - topHalf + 0.01, 0.72, in: r))
        p.addLine(to: point(0.5 + topHalf, top, in: r))
        p.addQuadCurve(to: point(0.5 + baseHalf, 0.78, in: r), control: point(0.5 + topHalf - 0.01, 0.72, in: r))
        p.closeSubpath()
        return p
    }

    /// The plinth and foot every piece stands on, drawn last so they sit in front of the body.
    private static func base(in r: CGRect) -> [Path] {
        [rounded(0.26, 0.755, 0.74, 0.835, radius: 0.025, in: r),
         rounded(0.19, 0.815, 0.81, 0.915, radius: 0.04, in: r)]
    }

    /// Filled, outlined parts, back to front.
    static func parts(_ kind: PieceKind, in r: CGRect) -> [Path] {
        switch kind {
        case .pawn:
            return [body(top: 0.58, topHalf: 0.075, baseHalf: 0.19, in: r),
                    circle(0.5, 0.43, 0.125, in: r),
                    ellipse(0.34, 0.545, 0.66, 0.615, in: r)] + base(in: r)
        case .rook:
            var tower = Path()
            tower.move(to: point(0.29, 0.78, in: r))
            tower.addLine(to: point(0.35, 0.70, in: r))
            tower.addLine(to: point(0.36, 0.40, in: r))
            tower.addLine(to: point(0.64, 0.40, in: r))
            tower.addLine(to: point(0.65, 0.70, in: r))
            tower.addLine(to: point(0.71, 0.78, in: r))
            tower.closeSubpath()
            var crown = Path()
            crown.addLines([point(0.30, 0.37, in: r), point(0.285, 0.18, in: r), point(0.375, 0.18, in: r),
                            point(0.375, 0.245, in: r), point(0.455, 0.245, in: r), point(0.455, 0.18, in: r),
                            point(0.545, 0.18, in: r), point(0.545, 0.245, in: r), point(0.625, 0.245, in: r),
                            point(0.625, 0.18, in: r), point(0.715, 0.18, in: r), point(0.70, 0.37, in: r)])
            crown.closeSubpath()
            return [tower, crown, rounded(0.30, 0.35, 0.70, 0.415, radius: 0.02, in: r)] + base(in: r)
        case .knight:
            var head = Path()
            head.move(to: point(0.31, 0.78, in: r))
            head.addQuadCurve(to: point(0.42, 0.53, in: r), control: point(0.30, 0.60, in: r))
            head.addLine(to: point(0.30, 0.535, in: r))
            head.addQuadCurve(to: point(0.205, 0.435, in: r), control: point(0.19, 0.52, in: r))
            head.addQuadCurve(to: point(0.30, 0.33, in: r), control: point(0.215, 0.37, in: r))
            head.addLine(to: point(0.40, 0.225, in: r))
            head.addLine(to: point(0.425, 0.115, in: r))
            head.addLine(to: point(0.495, 0.19, in: r))
            head.addQuadCurve(to: point(0.715, 0.45, in: r), control: point(0.69, 0.22, in: r))
            head.addQuadCurve(to: point(0.69, 0.78, in: r), control: point(0.735, 0.64, in: r))
            head.closeSubpath()
            return [head] + base(in: r)
        case .bishop:
            var mitre = Path()
            mitre.move(to: point(0.5, 0.2, in: r))
            mitre.addCurve(to: point(0.645, 0.395, in: r), control1: point(0.58, 0.25, in: r), control2: point(0.66, 0.33, in: r))
            mitre.addCurve(to: point(0.5, 0.535, in: r), control1: point(0.63, 0.48, in: r), control2: point(0.57, 0.535, in: r))
            mitre.addCurve(to: point(0.355, 0.395, in: r), control1: point(0.43, 0.535, in: r), control2: point(0.34, 0.48, in: r))
            mitre.addCurve(to: point(0.5, 0.2, in: r), control1: point(0.34, 0.33, in: r), control2: point(0.42, 0.25, in: r))
            mitre.closeSubpath()
            return [body(top: 0.55, topHalf: 0.07, in: r), mitre, circle(0.5, 0.165, 0.045, in: r),
                    ellipse(0.35, 0.515, 0.65, 0.585, in: r)] + base(in: r)
        case .queen:
            var crown = Path()
            crown.addLines([point(0.385, 0.455, in: r), point(0.265, 0.255, in: r), point(0.35, 0.32, in: r),
                            point(0.395, 0.2, in: r), point(0.455, 0.3, in: r), point(0.5, 0.165, in: r),
                            point(0.545, 0.3, in: r), point(0.605, 0.2, in: r), point(0.65, 0.32, in: r),
                            point(0.735, 0.255, in: r), point(0.615, 0.455, in: r)])
            crown.closeSubpath()
            let tips: [(CGFloat, CGFloat)] = [(0.265, 0.25), (0.395, 0.195), (0.5, 0.155), (0.605, 0.195), (0.735, 0.25)]
            let balls = tips.map { circle($0.0, $0.1, 0.034, in: r) }
            return [body(top: 0.47, topHalf: 0.08, baseHalf: 0.21, in: r), crown] + balls
                + [ellipse(0.335, 0.435, 0.665, 0.5, in: r)] + base(in: r)
        case .king:
            var cup = Path()
            cup.move(to: point(0.385, 0.455, in: r))
            cup.addCurve(to: point(0.5, 0.255, in: r), control1: point(0.27, 0.36, in: r), control2: point(0.33, 0.255, in: r))
            cup.addCurve(to: point(0.615, 0.455, in: r), control1: point(0.67, 0.255, in: r), control2: point(0.73, 0.36, in: r))
            cup.closeSubpath()
            var cross = Path()
            cross.addRoundedRect(in: rect(0.462, 0.055, 0.538, 0.275, in: r), cornerSize: CGSize(width: 0.012 * r.width, height: 0.012 * r.width))
            cross.addRoundedRect(in: rect(0.4, 0.11, 0.6, 0.18, in: r), cornerSize: CGSize(width: 0.012 * r.width, height: 0.012 * r.width))
            return [body(top: 0.47, topHalf: 0.08, baseHalf: 0.21, in: r), cross, cup,
                    ellipse(0.335, 0.435, 0.665, 0.5, in: r)] + base(in: r)
        }
    }

    /// Carved lines drawn over the parts (the bishop's slit, the knight's mane, the king's crown band).
    static func details(_ kind: PieceKind, in r: CGRect) -> [Path] {
        switch kind {
        case .bishop:
            var slit = Path()
            slit.move(to: point(0.56, 0.285, in: r))
            slit.addLine(to: point(0.47, 0.385, in: r))
            return [slit]
        case .knight:
            var mane = Path()
            mane.move(to: point(0.50, 0.215, in: r))
            mane.addQuadCurve(to: point(0.645, 0.47, in: r), control: point(0.64, 0.27, in: r))
            return [mane]
        default:
            return []
        }
    }

    /// Small filled marks (the knight's eye and nostril).
    static func dots(_ kind: PieceKind, in r: CGRect) -> [Path] {
        guard kind == .knight else { return [] }
        return [circle(0.395, 0.315, 0.028, in: r), circle(0.245, 0.43, 0.014, in: r)]
    }
}
#endif
