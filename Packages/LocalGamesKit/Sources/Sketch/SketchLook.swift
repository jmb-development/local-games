#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// MARK: - Warm Kitchen sketch pad
//
// A pad of cream drawing paper on a wooden kitchen table: the top sheet with two loose sheets under it, a soft
// shadow on the wood, and felt-tip ink. The paper and the table are world colours (`KitchenPalette`), so they
// stay the same in dark mode, and a drawing looks the same on every phone; the shell around them follows the
// system. The table and the paper are drawn once per size; the ink is split in two layers (finished strokes and
// the line in progress) so drawing never redraws the whole page (see `SketchPresentation.inkLayers`).

enum SketchLook {
    /// The paper (the eraser paints this colour, see `SketchInk.rgb`).
    static let paper = KitchenPalette.cardStock
    /// The loose sheets under the top one, a shade warmer and older.
    static let underSheet = KitchenPalette.cardStock.mixed(with: KitchenPalette.woodRaw, amount: 0.22)
    /// The table.
    static let wood = KitchenPalette.woodLight
    static let woodShade = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.55)
    static let grain = KitchenPalette.woodDark
    /// A sheet of paper has a barely rounded corner.
    static let paperRadius: CGFloat = 3
}

extension SketchInk {
    /// The ink as a fixed colour (paper and ink never follow dark mode).
    var color: Color { Color(red: rgb.r, green: rgb.g, blue: rgb.b) }
}

// MARK: - Table

/// The wooden kitchen table under the pad: lengthwise boards with seams, slow grain and a little window light on
/// the far side. No inputs, so it is drawn once per size.
struct SketchDesk: View, Equatable {
    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [SketchLook.wood.color, SketchLook.wood.mixed(with: SketchLook.woodShade, amount: 0.5).color]),
                startPoint: .zero, endPoint: CGPoint(x: size.width * 0.3, y: size.height)))
            let plank: CGFloat = 70
            var top: CGFloat = -22
            var board = 0
            while top < size.height {
                for k in 0..<7 {
                    let y0 = top + 6 + CGFloat(k) * (plank - 12) / 6
                    let phase = Double(board * 7 + k) * 1.37
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y0))
                    var x: CGFloat = 0
                    while x <= size.width + 12 {
                        let wave = sin(Double(x) / 70 + phase) * 1.6 + sin(Double(x) / 23 + phase * 2) * 0.5
                        line.addLine(to: CGPoint(x: x, y: y0 + CGFloat(wave)))
                        x += 12
                    }
                    ctx.stroke(line, with: .color(SketchLook.grain.color.opacity(k % 3 == 0 ? 0.16 : 0.09)),
                               lineWidth: k % 3 == 0 ? 1.2 : 0.7)
                }
                let seam = top + plank
                ctx.fill(Path(CGRect(x: 0, y: seam - 1, width: size.width, height: 1.5)),
                         with: .color(SketchLook.grain.color.opacity(0.45)))
                ctx.fill(Path(CGRect(x: 0, y: seam + 0.5, width: size.width, height: 1)),
                         with: .color(KitchenPalette.woodRaw.color.opacity(0.35)))
                top = seam
                board += 1
            }
            // Window light falling across the far end of the table.
            ctx.fill(Path(rect), with: .radialGradient(
                Gradient(colors: [KitchenPalette.window.color.opacity(0.28), KitchenPalette.window.color.opacity(0)]),
                center: CGPoint(x: size.width * 0.2, y: 0), startRadius: 0, endRadius: max(size.width, size.height) * 0.8))
        }
        .accessibilityHidden(true)
    }
}

/// The table filling a stage, its corners rounded where it meets the shell, a little wider than the screen so
/// its edges sit just outside it.
struct SketchTableBackground: View {
    var body: some View {
        SketchDesk()
            .equatable()
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
            .padding(.horizontal, -6)
            .ignoresSafeArea(edges: .horizontal)
    }
}

// MARK: - Paper

/// A square sheet of drawing paper lying on the table, with `ink` on it. The coordinates of everything on it
/// are fractions of its side, so a drawing looks the same on every phone.
struct SketchSheet<Ink: View>: View {
    /// Show the loose sheets under the top one (off for small copies).
    var showsStack = true
    @ViewBuilder var ink: Ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SketchLook.paperRadius, style: .continuous)
        ZStack {
            if showsStack {
                shape.fill(SketchLook.underSheet.color)
                    .overlay { shape.strokeBorder(KitchenPalette.contact.color.opacity(0.10), lineWidth: 0.5) }
                    .rotationEffect(.degrees(2.2))
                    .offset(x: 4, y: 5)
                    .shadow(color: AppTheme.Shadow.warm.opacity(0.25), radius: 3, y: 2)
                shape.fill(SketchLook.paper.mixed(with: SketchLook.underSheet, amount: 0.5).color)
                    .overlay { shape.strokeBorder(KitchenPalette.contact.color.opacity(0.10), lineWidth: 0.5) }
                    .rotationEffect(.degrees(-1.3))
                    .offset(x: -3, y: 3)
            }
            shape.fill(SketchLook.paper.color)
                .shadow(color: AppTheme.Shadow.warm.opacity(0.38), radius: 7, y: 5)
                .shadow(color: AppTheme.Shadow.warm.opacity(0.18), radius: 1, y: 1)
            ink
                .clipShape(shape)
            // Window light across the sheet, and its cut edge.
            shape.fill(LinearGradient(colors: [KitchenPalette.window.color.opacity(0.0), KitchenPalette.contact.color.opacity(0.035)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .allowsHitTesting(false)
            shape.strokeBorder(KitchenPalette.contact.color.opacity(0.14), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The paper with strokes on it, for everyone who is watching (and the reveal). The line still being drawn is on
/// its own layer: when the next chunk of it arrives only that layer redraws.
struct SketchPaper: View {
    let strokes: [SketchStroke]
    /// The line still being drawn, if any.
    var liveStrokeID: Int?
    var showsStack = true

    var body: some View {
        let layers = SketchPresentation.inkLayers(strokes, live: liveStrokeID)
        SketchSheet(showsStack: showsStack) {
            ZStack {
                SketchInkLayer(strokes: layers.finished).equatable()
                if let live = layers.live {
                    SketchInkLayer(strokes: [live])
                }
            }
        }
    }
}

/// Strokes drawn into one Canvas. Equatable: wrapped in `.equatable()` it is not redrawn while its strokes are
/// unchanged (comparing them is cheap: unchanged point lists share storage).
struct SketchInkLayer: View, Equatable {
    let strokes: [SketchStroke]

    var body: some View {
        let strokes = strokes
        Canvas { context, size in
            let side = min(size.width, size.height)
            for stroke in strokes { Self.draw(stroke, in: &context, side: side) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func width(_ ink: SketchInk, _ brush: SketchBrush, side: CGFloat) -> CGFloat {
        max(1.5, brush.width(for: ink) * side)
    }

    static func draw(_ stroke: SketchStroke, in context: inout GraphicsContext, side: CGFloat) {
        let points = stroke.points.points.map { p -> CGPoint in
            let u = SketchCanvas.unit(p)
            return CGPoint(x: u.x * side, y: u.y * side)
        }
        guard let first = points.first else { return }
        let width = width(stroke.ink, stroke.brush, side: side)
        let shading = GraphicsContext.Shading.color(stroke.ink.color)
        if points.count == 1 || points.allSatisfy({ $0 == first }) {
            context.fill(Path(ellipseIn: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width)),
                         with: shading)
            return
        }
        context.stroke(smoothPath(points, cornerRadius: max(width, side * 0.025)), with: shading,
                       style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    /// The line under the drawer's finger, from raw touch points in fractions of the side. Midpoint curves, so
    /// the line is smooth however the touches are spaced.
    static func drawLive(_ unitPoints: [CGPoint], ink: SketchInk, brush: SketchBrush,
                         in context: inout GraphicsContext, side: CGFloat) {
        guard !unitPoints.isEmpty else { return }
        let points = unitPoints.map { CGPoint(x: $0.x * side, y: $0.y * side) }
        let width = width(ink, brush, side: side)
        let shading = GraphicsContext.Shading.color(ink.color)
        let start = points[0]
        if points.count == 1 || points.allSatisfy({ $0 == start }) {
            context.fill(Path(ellipseIn: CGRect(x: start.x - width / 2, y: start.y - width / 2, width: width, height: width)),
                         with: shading)
            return
        }
        var path = Path()
        path.move(to: start)
        if points.count == 2 {
            path.addLine(to: points[1])
        } else {
            for i in 1..<(points.count - 1) {
                let mid = CGPoint(x: (points[i].x + points[i + 1].x) / 2, y: (points[i].y + points[i + 1].y) / 2)
                path.addQuadCurve(to: mid, control: points[i])
            }
            path.addLine(to: points[points.count - 1])
        }
        context.stroke(path, with: shading, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    /// Straight runs joined by small rounded corners. Each corner is rounded over at most `cornerRadius` (or half
    /// the shorter neighbouring segment), so a densely sampled curve stays smooth while a few simplified points
    /// (the host simplifies strokes) keep their shape: a square stays a square, it doesn't melt into a blob.
    static func smoothPath(_ points: [CGPoint], cornerRadius: CGFloat = 10) -> Path {
        var path = Path()
        path.move(to: points[0])
        guard points.count > 2 else {
            path.addLine(to: points[points.count - 1])
            return path
        }
        func toward(_ from: CGPoint, _ to: CGPoint, _ distance: CGFloat) -> CGPoint {
            let dx = to.x - from.x, dy = to.y - from.y
            let length = max((dx * dx + dy * dy).squareRoot(), 0.0001)
            let t = min(distance, length / 2) / length
            return CGPoint(x: from.x + dx * t, y: from.y + dy * t)
        }
        for i in 1..<(points.count - 1) {
            let corner = points[i]
            path.addLine(to: toward(corner, points[i - 1], cornerRadius))
            path.addQuadCurve(to: toward(corner, points[i + 1], cornerRadius), control: corner)
        }
        path.addLine(to: points[points.count - 1])
        return path
    }
}

// MARK: - Small shared pieces

/// A cream crockery plate for text that sits on the table (the wood is never behind small text).
struct SketchPlate<Content: View>: View {
    var radius: CGFloat = AppTheme.Radius.tile
    var padding: CGFloat = AppTheme.Spacing.s
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity)
            .cardSurface(radius: radius)
    }
}
#endif
