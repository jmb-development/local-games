#if os(iOS)
import SwiftUI
import AppUI

// MARK: - Chalk on a slate
//
// The simplest game in the app, drawn as a child's school slate: a pine frame round a blue-grey slate with the
// smudges of old rubbing-out, a hand-drawn chalk grid, and marks drawn in coloured chalk that write themselves on
// stroke by stroke. A short stick of chalk rests on the frame. The slate and frame are world colours mixed from
// `KitchenPalette`, so they look the same in dark mode. Every Canvas here has fixed inputs and draws once.

enum SlateLook {
    /// The slate.
    static let slate = KitchenPalette.castIron.mixed(with: KitchenPalette.ginghamBlue, amount: 0.2)
    /// Old rubbed-out chalk on the slate.
    static let smudge = slate.mixed(with: KitchenPalette.chalk, amount: 0.14)
    /// The slate's edge, in the frame's shadow.
    static let slateShade = slate.mixed(with: KitchenPalette.contact, amount: 0.45)
    /// The pine frame.
    static let frame = KitchenPalette.woodLight
    static let frameLight = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodRaw, amount: 0.55)
    static let frameShade = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.6)
    /// White chalk.
    static let chalk = KitchenPalette.chalk

    /// A player's coloured chalk: their bright colour softened with white chalk, so even the deepest palette
    /// colour stands out on the dark slate.
    static func playerChalk(paletteIndex: Int) -> Color {
        let t = PlayerTint(index: paletteIndex)
        return HexColor(red: t.red, green: t.green, blue: t.blue).mixed(with: KitchenPalette.chalk, amount: 0.3).color
    }

    /// The frame's width for a slate of `side` points.
    static func frameWidth(side: CGFloat) -> CGFloat { max(14, (side * 0.06).rounded()) }

    /// Chalk line width for a cell of `cell` points.
    static func lineWidth(cell: CGFloat) -> CGFloat { max(4, cell * 0.075) }

    /// A small, stable wobble in -1...1 for hand-drawn lines (the same every time for the same seed).
    static func wobble(_ seed: Int) -> CGFloat {
        let x = sin(Double(seed) * 12.9898 + 78.233) * 43758.5453
        return CGFloat((x - x.rounded(.down)) * 2 - 1)
    }
}

// MARK: - Slate and grid

/// The slate in its frame, the hand-drawn grid and the chalk stick. Static.
struct SlateBoard: View {
    var body: some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            let f = SlateLook.frameWidth(side: side)
            let outer = CGRect(x: 0, y: 0, width: side, height: side)
            let radius = AppTheme.Radius.small

            // Pine frame, lit from the top left, with grain running round it.
            let framePath = Path(roundedRect: outer, cornerRadius: radius, style: .continuous)
            ctx.fill(framePath, with: .linearGradient(Gradient(colors: [SlateLook.frameLight.color, SlateLook.frame.color,
                                                                        SlateLook.frameShade.color]),
                                                      startPoint: .zero, endPoint: CGPoint(x: side, y: side)))
            var grain = ctx
            grain.clip(to: framePath)
            var lines = Path()
            var y: CGFloat = 3
            var k = 0
            while y < side {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                var x: CGFloat = 0
                while x <= side + 10 {
                    line.addLine(to: CGPoint(x: x, y: y + CGFloat(sin(Double(x) / 37 + Double(k)) * 1.2)))
                    x += 10
                }
                lines.addPath(line)
                y += 4 + CGFloat(k % 3) * 1.5
                k += 1
            }
            grain.stroke(lines, with: .color(KitchenPalette.woodDark.color.opacity(0.14)), lineWidth: 0.7)
            ctx.stroke(Path(roundedRect: outer.insetBy(dx: 1, dy: 1), cornerRadius: radius - 1, style: .continuous),
                       with: .linearGradient(Gradient(colors: [KitchenPalette.chalk.color.opacity(0.5),
                                                               KitchenPalette.contact.color.opacity(0.3)]),
                                             startPoint: .zero, endPoint: CGPoint(x: side, y: side)),
                       lineWidth: 1.5)

            // The slate, set into the frame: shaded at its top and left inside edges.
            let slateRect = outer.insetBy(dx: f, dy: f)
            let slatePath = Path(roundedRect: slateRect, cornerRadius: max(3, radius - f / 2), style: .continuous)
            ctx.fill(slatePath, with: .color(SlateLook.slate.color))
            var slate = ctx
            slate.clip(to: slatePath)
            // Old rubbing-out: a few broad soft smudges and the arcs a cloth leaves.
            var smudges = slate
            smudges.addFilter(.blur(radius: slateRect.width * 0.05))
            for i in 0..<5 {
                let cx = slateRect.minX + slateRect.width * (0.2 + 0.6 * (SlateLook.wobble(i * 3) + 1) / 2)
                let cy = slateRect.minY + slateRect.height * (0.15 + 0.7 * (SlateLook.wobble(i * 3 + 1) + 1) / 2)
                let r = slateRect.width * (0.12 + 0.08 * (SlateLook.wobble(i * 3 + 2) + 1) / 2)
                smudges.fill(Path(ellipseIn: CGRect(x: cx - r * 1.4, y: cy - r, width: r * 2.8, height: r * 2)),
                             with: .color(SlateLook.smudge.color.opacity(0.5)))
            }
            for i in 0..<4 {
                var arc = Path()
                let c = CGPoint(x: slateRect.minX + slateRect.width * (0.25 + 0.17 * CGFloat(i)),
                                y: slateRect.minY + slateRect.height * (0.3 + 0.12 * CGFloat(i % 3)))
                arc.addArc(center: c, radius: slateRect.width * 0.22, startAngle: .degrees(200 + Double(i) * 25),
                           endAngle: .degrees(290 + Double(i) * 25), clockwise: false)
                smudges.stroke(arc, with: .color(KitchenPalette.chalk.color.opacity(0.06)), lineWidth: slateRect.width * 0.06)
            }
            // Inner shadow of the frame's lip.
            slate.stroke(slatePath.offsetBy(dx: 1.5, dy: 2), with: .color(SlateLook.slateShade.color.opacity(0.9)),
                         lineWidth: 5)

            // The grid: two chalk lines each way, a little uneven, as if drawn freehand.
            let cell = slateRect.width / 3
            let width = SlateLook.lineWidth(cell: cell)
            for i in 1...2 {
                let at = CGFloat(i) * cell
                let a = SlateLook.wobble(i), b = SlateLook.wobble(i + 10), c = SlateLook.wobble(i + 20)
                var vertical = Path()
                vertical.move(to: CGPoint(x: slateRect.minX + at + a * 2, y: slateRect.minY + cell * 0.12))
                vertical.addQuadCurve(to: CGPoint(x: slateRect.minX + at - b * 2, y: slateRect.maxY - cell * 0.12),
                                      control: CGPoint(x: slateRect.minX + at + c * 4, y: slateRect.midY))
                var horizontal = Path()
                horizontal.move(to: CGPoint(x: slateRect.minX + cell * 0.12, y: slateRect.minY + at + b * 2))
                horizontal.addQuadCurve(to: CGPoint(x: slateRect.maxX - cell * 0.12, y: slateRect.minY + at - c * 2),
                                        control: CGPoint(x: slateRect.midX, y: slateRect.minY + at + a * 4))
                for line in [vertical, horizontal] {
                    ChalkStyle.draw(line, in: &slate, colour: SlateLook.chalk.color.opacity(0.88), width: width)
                }
            }

            // A short stick of chalk resting on the bottom of the frame, off to the right.
            let stickLength = max(24, side * 0.13)
            let stickHeight = max(5, f * 0.42)
            let stick = CGRect(x: outer.maxX - f - stickLength - side * 0.04, y: outer.maxY - f / 2 - stickHeight / 2,
                               width: stickLength, height: stickHeight)
            var stickShadow = ctx
            stickShadow.addFilter(.blur(radius: 1.5))
            stickShadow.fill(Path(roundedRect: stick.offsetBy(dx: 0, dy: 1.5), cornerRadius: stickHeight / 2),
                             with: .color(AppTheme.Shadow.warm.opacity(0.4)))
            ctx.fill(Path(roundedRect: stick, cornerRadius: stickHeight / 2), with: .linearGradient(
                Gradient(colors: [KitchenPalette.chalk.color, KitchenPalette.stoneware.color]),
                startPoint: CGPoint(x: stick.midX, y: stick.minY), endPoint: CGPoint(x: stick.midX, y: stick.maxY)))
            ctx.stroke(Path(roundedRect: stick, cornerRadius: stickHeight / 2),
                       with: .color(KitchenPalette.stoneFleck.color.opacity(0.6)), lineWidth: 0.75)
        }
        .accessibilityHidden(true)
    }
}

/// How chalk is drawn: a soft halo of dust, the solid line, then two irregular dashes of slate through it, set
/// either side of its middle, where the chalk skipped on the slate's grain.
enum ChalkStyle {
    /// Dust round a line of `width`.
    static let dustOpacity = 0.22

    /// The skips: thin, uneven dashes with butt ends (round ends would read as a row of beads), each a little off
    /// the line's centre. Returned as (style, sideways offset as a fraction of the width).
    static func skips(width: CGFloat) -> [(style: StrokeStyle, offset: CGFloat)] {
        let w = width
        return [(StrokeStyle(lineWidth: w * 0.28, lineCap: .butt,
                             dash: [w * 0.5, w * 1.3, w * 0.2, w * 2.1, w * 0.8, w * 0.9]), -0.2),
                (StrokeStyle(lineWidth: w * 0.22, lineCap: .butt,
                             dash: [w * 0.3, w * 1.9, w * 0.6, w * 1.1], dashPhase: w * 0.7), 0.25)]
    }

    static func draw(_ path: Path, in ctx: inout GraphicsContext, colour: Color, width: CGFloat) {
        var dust = ctx
        dust.addFilter(.blur(radius: width * 0.35))
        dust.stroke(path, with: .color(colour.opacity(dustOpacity)), style: StrokeStyle(lineWidth: width * 1.5, lineCap: .round))
        ctx.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        for skip in skips(width: width) {
            let shift = skip.offset * width
            ctx.stroke(path.offsetBy(dx: shift * 0.7, dy: shift), with: .color(SlateLook.slate.color.opacity(0.26)),
                       style: skip.style)
        }
    }
}

// MARK: - Chalk shapes

/// One stroke of an X in the unit square of a cell (y down), with a little hand-drawn curve.
struct ChalkXStroke: Shape {
    /// 0: top left to bottom right; 1: top right to bottom left.
    let index: Int
    /// Stable wobble seed (the cell).
    let seed: Int

    func path(in rect: CGRect) -> Path {
        let w = SlateLook.wobble(seed * 7 + index) * 0.03
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
        var path = Path()
        if index == 0 {
            path.move(to: p(0.23 + w, 0.22))
            path.addQuadCurve(to: p(0.78, 0.79 - w), control: p(0.53 - w, 0.47 + w))
        } else {
            path.move(to: p(0.77, 0.21 + w))
            path.addQuadCurve(to: p(0.22 - w, 0.78), control: p(0.48 + w, 0.52))
        }
        return path
    }
}

/// An O drawn in one loop that runs a little past where it began, slightly uneven like a child's circle.
struct ChalkOLoop: Shape {
    let seed: Int

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let base = min(rect.width, rect.height) * 0.29
        let start = -100.0 + Double(SlateLook.wobble(seed) * 20)
        var path = Path()
        var angle = start
        var first = true
        while angle <= start + 385 {
            let t = (angle - start) / 385
            let r = base * (1 + 0.05 * CGFloat(sin(angle * .pi / 90 + Double(seed))) - 0.06 * CGFloat(t))
            let a = angle * .pi / 180
            let pt = CGPoint(x: c.x + r * CGFloat(cos(a)) * 1.04, y: c.y + r * CGFloat(sin(a)))
            if first { path.move(to: pt); first = false } else { path.addLine(to: pt) }
            angle += 8
        }
        return path
    }
}

/// A chalk mark that writes itself on: the X's two strokes one after the other, or the O in one loop. Pending
/// (my move on its way to the host) it is drawn fainter. Winning, it gives one small pop when the strike line
/// reaches it; on a finished board that it is not part of, it fades back.
struct ChalkMark: View {
    let mark: TicTacToe.Mark
    let colour: Color
    let seed: Int
    let isPending: Bool
    let isWinning: Bool
    let isFaded: Bool
    let cell: CGFloat

    @State private var first: CGFloat = 0
    @State private var second: CGFloat = 0
    @State private var pop = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let width = SlateLook.lineWidth(cell: cell) * 1.25
        ZStack {
            if mark == .x {
                chalk(ChalkXStroke(index: 0, seed: seed), progress: first, width: width)
                chalk(ChalkXStroke(index: 1, seed: seed), progress: second, width: width)
            } else {
                chalk(ChalkOLoop(seed: seed), progress: first, width: width)
            }
        }
        .frame(width: cell, height: cell)
        .scaleEffect(pop ? 1.14 : 1)
        .opacity(isPending ? 0.45 : (isFaded ? 0.4 : 1))
        .animation(AppTheme.Motion.state, value: isPending)
        .animation(AppTheme.Motion.screen, value: isFaded)
        .onAppear {
            write()
            // The winning move's own mark arrives already winning.
            if isWinning { popWhenStruck() }
        }
        .onChange(of: isWinning) { _, winning in
            if winning { popWhenStruck() }
        }
    }

    /// The strike line takes about 0.65 s to reach across: pop as it lands, then set down.
    private func popWhenStruck() {
        guard !reduceMotion else { return }
        withAnimation(.snappy(duration: 0.16).delay(0.55)) { pop = true } completion: {
            withAnimation(AppTheme.Motion.setDown) { pop = false }
        }
    }

    private func chalk<S: Shape>(_ shape: S, progress: CGFloat, width: CGFloat) -> some View {
        let skips = ChalkStyle.skips(width: width)
        return ZStack {
            shape.trim(from: 0, to: progress)
                .stroke(colour.opacity(ChalkStyle.dustOpacity),
                        style: StrokeStyle(lineWidth: width * 1.5, lineCap: .round, lineJoin: .round))
                .blur(radius: width * 0.35)
            shape.trim(from: 0, to: progress)
                .stroke(colour, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            ForEach(skips.indices, id: \.self) { i in
                shape.trim(from: 0, to: progress)
                    .stroke(SlateLook.slate.color.opacity(0.26), style: skips[i].style)
                    .offset(x: skips[i].offset * width * 0.7, y: skips[i].offset * width)
            }
        }
    }

    private func write() {
        guard !reduceMotion else {
            first = 1
            second = 1
            return
        }
        if mark == .x {
            withAnimation(.easeOut(duration: 0.16)) { first = 1 }
            withAnimation(.easeOut(duration: 0.16).delay(0.13)) { second = 1 }
        } else {
            withAnimation(.easeInOut(duration: 0.32)) { first = 1 }
        }
    }
}

/// The chalk line struck through three in a row, drawn from end to end a moment after the last mark, in the
/// winner's chalk.
struct ChalkStrike: View {
    /// Cell centres of the line's ends, in the grid's coordinates.
    let from: CGPoint
    let to: CGPoint
    let colour: Color
    let width: CGFloat

    @State private var progress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        StrikePath(from: from, to: to)
            .trim(from: 0, to: progress)
            .stroke(colour, style: StrokeStyle(lineWidth: width, lineCap: .round))
            .overlay {
                let skips = ChalkStyle.skips(width: width)
                ForEach(skips.indices, id: \.self) { i in
                    StrikePath(from: from, to: to)
                        .trim(from: 0, to: progress)
                        .stroke(SlateLook.slate.color.opacity(0.26), style: skips[i].style)
                        .offset(x: skips[i].offset * width * 0.7, y: skips[i].offset * width)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                if reduceMotion {
                    progress = 1
                } else {
                    withAnimation(.easeInOut(duration: 0.42).delay(0.25)) { progress = 1 }
                }
            }
    }

    /// The line, run a little past both end cells' centres, with a slight bow.
    private struct StrikePath: Shape {
        let from: CGPoint
        let to: CGPoint

        func path(in rect: CGRect) -> Path {
            let dx = to.x - from.x, dy = to.y - from.y
            let length = max(1, hypot(dx, dy))
            let ux = dx / length, uy = dy / length
            let over = length * 0.22
            let a = CGPoint(x: from.x - ux * over, y: from.y - uy * over)
            let b = CGPoint(x: to.x + ux * over, y: to.y + uy * over)
            let bow = length * 0.03
            var p = Path()
            p.move(to: a)
            p.addQuadCurve(to: b, control: CGPoint(x: (a.x + b.x) / 2 - uy * bow, y: (a.y + b.y) / 2 + ux * bow))
            return p
        }
    }
}
#endif
