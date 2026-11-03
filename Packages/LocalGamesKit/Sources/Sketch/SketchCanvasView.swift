#if os(iOS)
import SwiftUI
import GameCore
import AppUI

extension SketchInk {
    var color: Color { Color(red: rgb.r, green: rgb.g, blue: rgb.b) }
}

/// Draws strokes on white paper. The paper is square and every coordinate is a fraction of its side, so the
/// drawing looks the same on every phone, whatever its size.
struct SketchPaper: View {
    let strokes: [SketchStroke]

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            for stroke in strokes { Self.draw(stroke, in: &context, side: side) }
        }
        .background(Color.white)
        .clipShape(.rect(cornerRadius: AppTheme.Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.card).strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    static func draw(_ stroke: SketchStroke, in context: inout GraphicsContext, side: CGFloat) {
        let points = stroke.points.points.map { p -> CGPoint in
            let u = SketchCanvas.unit(p)
            return CGPoint(x: u.x * side, y: u.y * side)
        }
        guard let first = points.first else { return }
        let width = max(1.5, stroke.brush.width(for: stroke.ink) * side)
        let shading = GraphicsContext.Shading.color(stroke.ink.color)
        if points.count == 1 || points.allSatisfy({ $0 == first }) {
            context.fill(Path(ellipseIn: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width)),
                         with: shading)
            return
        }
        context.stroke(smoothPath(points, cornerRadius: max(width, side * 0.025)), with: shading,
                       style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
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

/// The paper plus a one-finger drawing gesture (drawer only).
struct SketchDrawingSurface: View {
    let strokes: [SketchStroke]
    let canDraw: Bool
    let onBegin: (SketchPoint) -> Void
    let onMove: (SketchPoint) -> Void
    let onEnd: () -> Void
    @State private var side: CGFloat = 1
    @State private var drawing = false

    var body: some View {
        SketchPaper(strokes: strokes)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { side = max(1, $0) }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        let point = SketchCanvas.quantise(x: value.location.x / side, y: value.location.y / side)
                        if drawing {
                            onMove(point)
                        } else {
                            drawing = true
                            onBegin(point)
                        }
                    }
                    .onEnded { _ in
                        guard drawing else { return }
                        drawing = false
                        onEnd()
                    },
                isEnabled: canDraw || drawing)
    }
}

/// Colours, eraser, brush sizes, undo and clear, on a glass shelf.
struct SketchToolbar: View {
    @Binding var pad: SketchPad
    let inkLeft: Int
    let canUndo: Bool
    let onUndo: () -> Void
    let onClear: () -> Void
    let onGiveUp: () -> Void

    var body: some View {
        // Both rows fit 375 pt phones with room to spare (8 colours + eraser; 3 brushes + ink + 3 circles).
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(SketchInk.colours, id: \.self) { ink in
                    let selected = !pad.erasing && pad.ink == ink
                    Button {
                        pad.ink = ink
                        pad.erasing = false
                    } label: {
                        Circle()
                            .fill(ink.color)
                            .frame(width: 26, height: 26)
                            .overlay { Circle().strokeBorder(Color.primary.opacity(selected ? 0.9 : 0.15), lineWidth: selected ? 3 : 1) }
                            .padding(selected ? 0 : 2)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(ink.name))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Button {
                    pad.erasing = true
                } label: {
                    Image(systemName: "eraser.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(pad.erasing ? Color.primary.opacity(0.15) : .clear, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Eraser"))
                .accessibilityAddTraits(pad.erasing ? .isSelected : [])
            }
            HStack(spacing: 6) {
                ForEach(SketchBrush.allCases, id: \.self) { brush in
                    let selected = pad.brush == brush
                    Button {
                        pad.brush = brush
                    } label: {
                        Circle()
                            .fill(pad.erasing ? Color.secondary : pad.ink.color)
                            .frame(width: 6 + CGFloat(brush.rawValue) * 6, height: 6 + CGFloat(brush.rawValue) * 6)
                            .frame(width: 36, height: 36)
                            .background(selected ? Color.primary.opacity(0.14) : .clear, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(brush.name) brush"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                inkMeter
                Spacer(minLength: 0)
                Button(action: onUndo) {
                    Image(systemName: "arrow.uturn.backward").frame(width: 22, height: 22)
                }
                .disabled(!canUndo)
                .accessibilityLabel(Text("Undo"))
                Button(action: onClear) {
                    Image(systemName: "trash").frame(width: 22, height: 22)
                }
                .disabled(!canUndo)
                .accessibilityLabel(Text("Clear the page"))
                Button(action: onGiveUp) {
                    Image(systemName: "eye.fill").frame(width: 22, height: 22)
                }
                .accessibilityLabel(Text("Give up and show the word"))
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .font(.system(size: 16, weight: .semibold))
        }
        .sensoryFeedback(.selection, trigger: pad.ink)
        .sensoryFeedback(.selection, trigger: pad.brush)
        .sensoryFeedback(.selection, trigger: pad.erasing)
    }

    @ViewBuilder
    private var inkMeter: some View {
        if inkLeft < 60 {
            VStack(spacing: 2) {
                Capsule()
                    .fill(Color.secondary.opacity(0.2))
                    .frame(width: 34, height: 6)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(inkLeft < 15 ? Color(paletteIndex: 0) : AppTheme.accent)
                            .frame(width: 34 * CGFloat(inkLeft) / 100, height: 6)
                    }
                Text(inkLeft == 0 ? "No ink" : "Ink")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(inkLeft == 0 ? "Out of ink. Undo or clear to keep drawing." : "\(inkLeft) percent ink left"))
        }
    }
}
#endif
