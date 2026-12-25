import GameCore

/// Which drawn box art a game has (Game Box look). Each featured game has its own flat, printed composition drawn in
/// code; every other game gets the plain printed field with its symbol until its art is drawn. Platform independent
/// so the catalog can be checked against it.
public enum BoxArtKind: String, CaseIterable, Sendable {
    /// Racing: an oval track, a chequered flag, two karts.
    case racing
    /// Splat Pack: peas on a plate, one flying off the edge.
    case splatPack = "splat-pack"
    /// Placemat Party: a winding trail of spaces, a die and two pawns.
    case partyBoard = "party-board"
    /// Bumper Pan: two wind-up toys on a frying pan.
    case bumper
    /// Spoon Ball: a tablecloth diamond, a cherry tomato and a wooden spoon.
    case baseball
    /// Table Kickabout: gingham, two fry-basket goals and a cherry tomato.
    case football

    /// The art for a game id, or nil for the plain field.
    public static func forGame(id: String) -> BoxArtKind? { BoxArtKind(rawValue: id) }
}

#if os(iOS)
import SwiftUI

/// A game's box art filling its frame: the drawn composition for a featured game (`BoxArtKind`), otherwise the
/// plain printed field in the game's deep colour with its symbol. Flat colour, ink outlines, no images. Fixed
/// colours: printed art looks the same in light and dark mode. Decorative; hidden from VoiceOver.
///
///     BoxArt(info: game.info).frame(height: 150)
struct BoxArt: View {
    let info: GameInfo

    var body: some View {
        Group {
            if let kind = BoxArtKind.forGame(id: info.id) {
                Canvas { context, size in BoxArtPainter.paint(kind, in: &context, size: size) }
            } else {
                PlainBoxArt(info: info)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The fallback: the game's deep colour with a fine printed diagonal hatch and its symbol in a paper roundel.
private struct PlainBoxArt: View {
    let info: GameInfo

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let fill = AppTheme.buttonColor(for: info)
            ZStack {
                fill
                Canvas { context, size in
                    let step: CGFloat = 9
                    var path = Path()
                    var x: CGFloat = -size.height
                    while x < size.width {
                        path.move(to: CGPoint(x: x, y: size.height))
                        path.addLine(to: CGPoint(x: x + size.height, y: 0))
                        x += step
                    }
                    context.stroke(path, with: .color(.black.opacity(0.10)), lineWidth: 2)
                }
                Image(systemName: info.symbol)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: side * 0.3, weight: .bold))
                    .foregroundStyle(fill)
                    .frame(width: side * 0.56, height: side * 0.56)
                    .background(BoxArtPainter.paper.color, in: .circle)
                    .overlay { Circle().strokeBorder(BoxArtPainter.ink.color, lineWidth: max(1.5, side * 0.02)) }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

/// Draws the featured games' box art. Everything is placed in a unit square centred in the frame (`Unit`), so the
/// same art reads on a 56 pt spine thumbnail and a full-width lid; the field fills the whole frame.
enum BoxArtPainter {
    static let ink = BoxPalette.ink
    static let paper = BoxPalette.paper

    /// Maps 0...1 coordinates into the largest centred square of the frame.
    struct Unit {
        let origin: CGPoint
        let side: CGFloat
        init(_ size: CGSize) {
            side = min(size.width, size.height)
            origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
        }
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * side, y: origin.y + y * side) }
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: origin.x + x * side, y: origin.y + y * side, width: w * side, height: h * side)
        }
        func l(_ v: CGFloat) -> CGFloat { v * side }
        /// The outline width: thin on a thumbnail, never under 1.2 pt.
        var line: CGFloat { max(1.2, side * 0.018) }
    }

    static func paint(_ kind: BoxArtKind, in context: inout GraphicsContext, size: CGSize) {
        let u = Unit(size)
        switch kind {
        case .racing: racing(&context, size, u)
        case .splatPack: splatPack(&context, size, u)
        case .partyBoard: partyBoard(&context, size, u)
        case .bumper: bumper(&context, size, u)
        case .baseball: baseball(&context, size, u)
        case .football: football(&context, size, u)
        }
    }

    // MARK: Helpers

    private static func field(_ c: inout GraphicsContext, _ size: CGSize, _ colour: HexColor) {
        c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(colour.color))
    }

    /// Fill and ink outline.
    private static func shape(_ c: inout GraphicsContext, _ path: Path, _ colour: HexColor, _ u: Unit,
                              line: CGFloat? = nil) {
        c.fill(path, with: .color(colour.color))
        c.stroke(path, with: .color(ink.color), style: StrokeStyle(lineWidth: line ?? u.line, lineJoin: .round))
    }

    /// A ball with a printed highlight.
    private static func ball(_ c: inout GraphicsContext, _ u: Unit, _ x: CGFloat, _ y: CGFloat, _ d: CGFloat,
                             _ colour: HexColor, leaf: Bool = false) {
        let rect = u.r(x - d / 2, y - d / 2, d, d)
        shape(&c, Path(ellipseIn: rect), colour, u)
        c.fill(Path(ellipseIn: u.r(x - d * 0.28, y - d * 0.3, d * 0.22, d * 0.16)), with: .color(.white.opacity(0.55)))
        if leaf {
            var stalk = Path()
            stalk.addEllipse(in: u.r(x - d * 0.08, y - d * 0.62, d * 0.32, d * 0.18))
            shape(&c, stalk, KitchenPalette.leaf, u, line: u.line * 0.8)
        }
    }

    /// A few short speed lines behind a moving thing.
    private static func motion(_ c: inout GraphicsContext, _ u: Unit, from x: CGFloat, _ y: CGFloat, dx: CGFloat,
                               colour: HexColor) {
        for k in 0..<3 {
            var p = Path()
            let yy = y + CGFloat(k - 1) * 0.035
            p.move(to: u.p(x, yy))
            p.addLine(to: u.p(x + dx * (1 - CGFloat(abs(k - 1)) * 0.35), yy))
            c.stroke(p, with: .color(colour.color), style: StrokeStyle(lineWidth: u.line * 1.2, lineCap: .round))
        }
    }

    // MARK: Racing

    private static func racing(_ c: inout GraphicsContext, _ size: CGSize, _ u: Unit) {
        field(&c, size, BoxPalette.red)
        // The track: a cream oval band with a dashed centre line, the infield the field colour.
        let outer = Path(roundedRect: u.r(0.06, 0.2, 0.88, 0.62), cornerRadius: u.l(0.31))
        let inner = Path(roundedRect: u.r(0.24, 0.38, 0.52, 0.26), cornerRadius: u.l(0.13))
        var band = outer
        band.addPath(inner)
        c.fill(band, with: .color(paper.color), style: FillStyle(eoFill: true))
        c.stroke(outer, with: .color(ink.color), lineWidth: u.line)
        c.stroke(inner, with: .color(ink.color), lineWidth: u.line)
        let mid = Path(roundedRect: u.r(0.15, 0.29, 0.7, 0.44), cornerRadius: u.l(0.22))
        c.stroke(mid, with: .color(ink.color.opacity(0.35)),
                 style: StrokeStyle(lineWidth: u.line * 0.8, dash: [u.l(0.03), u.l(0.03)]))
        // Chequered flag on a pole in the infield.
        var pole = Path()
        pole.move(to: u.p(0.44, 0.62))
        pole.addLine(to: u.p(0.44, 0.4))
        c.stroke(pole, with: .color(ink.color), style: StrokeStyle(lineWidth: u.line * 1.2, lineCap: .round))
        let flag = u.r(0.44, 0.4, 0.14, 0.09)
        let cell = flag.width / 4
        for row in 0..<3 {
            for col in 0..<4 where (row + col) % 2 == 0 {
                c.fill(Path(CGRect(x: flag.minX + CGFloat(col) * cell, y: flag.minY + CGFloat(row) * flag.height / 3,
                                   width: cell, height: flag.height / 3)), with: .color(ink.color))
            }
        }
        c.stroke(Path(flag), with: .color(ink.color), lineWidth: u.line)
        // Two karts on the near straight, a blue one leading a yellow one.
        kart(&c, u, x: 0.52, y: 0.73, colour: BoxPalette.cobalt)
        kart(&c, u, x: 0.3, y: 0.73, colour: BoxPalette.yolk)
        motion(&c, u, from: 0.2, 0.73, dx: -0.08, colour: ink)
    }

    private static func kart(_ c: inout GraphicsContext, _ u: Unit, x: CGFloat, y: CGFloat, colour: HexColor) {
        for wx in [x - 0.055, x + 0.055] {
            c.fill(Path(ellipseIn: u.r(wx - 0.025, y + 0.005, 0.05, 0.05)), with: .color(ink.color))
        }
        shape(&c, Path(roundedRect: u.r(x - 0.08, y - 0.04, 0.16, 0.06), cornerRadius: u.l(0.02)), colour, u)
        ball(&c, u, x - 0.01, y - 0.06, 0.06, KitchenPalette.skin)
    }

    // MARK: Splat Pack

    private static func splatPack(_ c: inout GraphicsContext, _ size: CGSize, _ u: Unit) {
        field(&c, size, BoxPalette.pea)
        // A plate seen from above: rim and well.
        shape(&c, Path(ellipseIn: u.r(0.14, 0.14, 0.72, 0.72)), paper, u)
        c.stroke(Path(ellipseIn: u.r(0.25, 0.25, 0.5, 0.5)), with: .color(ink.color.opacity(0.25)), lineWidth: u.line)
        let pea = BoxPalette.peaDeep
        ball(&c, u, 0.42, 0.45, 0.12, pea)
        ball(&c, u, 0.57, 0.56, 0.12, BoxPalette.yolk)
        ball(&c, u, 0.47, 0.62, 0.1, pea)
        // One pea knocked off the rim, flying out.
        ball(&c, u, 0.86, 0.24, 0.11, pea)
        motion(&c, u, from: 0.79, 0.29, dx: -0.12, colour: ink)
        // A splat mark where one landed.
        var splat = Path()
        let centre = u.p(0.2, 0.8)
        for k in 0..<10 {
            let a = CGFloat(k) / 10 * .pi * 2
            let r = u.l(k.isMultiple(of: 2) ? 0.07 : 0.04)
            let point = CGPoint(x: centre.x + cos(a) * r, y: centre.y + sin(a) * r)
            if k == 0 { splat.move(to: point) } else { splat.addLine(to: point) }
        }
        splat.closeSubpath()
        shape(&c, splat, BoxPalette.peaLight, u)
    }

    // MARK: Placemat Party

    private static func partyBoard(_ c: inout GraphicsContext, _ size: CGSize, _ u: Unit) {
        field(&c, size, BoxPalette.yolk)
        // A winding trail of round spaces, some coloured.
        let spaces: [(CGFloat, CGFloat, HexColor)] = [
            (0.12, 0.78, paper), (0.24, 0.7, BoxPalette.red), (0.36, 0.76, paper), (0.48, 0.68, BoxPalette.cobalt),
            (0.52, 0.54, paper), (0.42, 0.42, BoxPalette.pea), (0.3, 0.32, paper), (0.38, 0.19, paper),
            (0.52, 0.14, BoxPalette.red), (0.66, 0.2, paper),
        ]
        var trail = Path()
        for (i, s) in spaces.enumerated() {
            if i == 0 { trail.move(to: u.p(s.0, s.1)) } else { trail.addLine(to: u.p(s.0, s.1)) }
        }
        c.stroke(trail, with: .color(ink.color.opacity(0.3)),
                 style: StrokeStyle(lineWidth: u.l(0.05), lineCap: .round, lineJoin: .round))
        for s in spaces { shape(&c, Path(ellipseIn: u.r(s.0 - 0.05, s.1 - 0.05, 0.1, 0.1)), s.2, u) }
        // Two pawns on the trail.
        pawn(&c, u, x: 0.48, y: 0.62, colour: BoxPalette.plum)
        pawn(&c, u, x: 0.3, y: 0.26, colour: BoxPalette.teal)
        // A die, tipped, with three pips.
        var die = c
        die.translateBy(x: u.p(0.76, 0.64).x, y: u.p(0.76, 0.64).y)
        die.rotate(by: .degrees(-12))
        let d = u.l(0.2)
        shape(&die, Path(roundedRect: CGRect(x: -d / 2, y: -d / 2, width: d, height: d), cornerRadius: d * 0.18), paper, u)
        for k in -1...1 {
            let pip = CGFloat(k) * d * 0.27
            die.fill(Path(ellipseIn: CGRect(x: pip - d * 0.07, y: pip - d * 0.07, width: d * 0.14, height: d * 0.14)),
                     with: .color(ink.color))
        }
    }

    private static func pawn(_ c: inout GraphicsContext, _ u: Unit, x: CGFloat, y: CGFloat, colour: HexColor) {
        var body = Path()
        body.move(to: u.p(x - 0.05, y + 0.04))
        body.addQuadCurve(to: u.p(x + 0.05, y + 0.04), control: u.p(x, y - 0.1))
        body.closeSubpath()
        shape(&c, body, colour, u)
        ball(&c, u, x, y - 0.06, 0.07, colour)
    }

    // MARK: Bumper Pan

    private static func bumper(_ c: inout GraphicsContext, _ size: CGSize, _ u: Unit) {
        field(&c, size, BoxPalette.cobalt)
        // The frying pan: handle, then the pan and its inner floor.
        var handle = c
        handle.translateBy(x: u.p(0.5, 0.5).x, y: u.p(0.5, 0.5).y)
        handle.rotate(by: .degrees(35))
        shape(&handle, Path(roundedRect: CGRect(x: u.l(0.3), y: -u.l(0.045), width: u.l(0.32), height: u.l(0.09)),
                            cornerRadius: u.l(0.045)), KitchenPalette.woodDark, u)
        shape(&c, Path(ellipseIn: u.r(0.14, 0.14, 0.72, 0.72)), KitchenPalette.castIron, u)
        c.fill(Path(ellipseIn: u.r(0.21, 0.21, 0.58, 0.58)), with: .color(BoxPalette.panFloor.color))
        // Melted butter in the middle.
        shape(&c, Path(ellipseIn: u.r(0.42, 0.44, 0.16, 0.12)), KitchenPalette.butter, u, line: u.line * 0.6)
        // Two wind-up toys bumping, one tipping toward the edge.
        toy(&c, u, x: 0.38, y: 0.4, colour: BoxPalette.red, keyLeft: true)
        toy(&c, u, x: 0.64, y: 0.6, colour: BoxPalette.yolk, keyLeft: false)
        motion(&c, u, from: 0.27, 0.36, dx: -0.08, colour: paper)
    }

    private static func toy(_ c: inout GraphicsContext, _ u: Unit, x: CGFloat, y: CGFloat, colour: HexColor,
                            keyLeft: Bool) {
        let kx = keyLeft ? x - 0.13 : x + 0.13
        var key = Path()
        key.move(to: u.p(x, y))
        key.addLine(to: u.p(kx, y))
        c.stroke(key, with: .color(paper.color), style: StrokeStyle(lineWidth: u.line * 1.6, lineCap: .round))
        shape(&c, Path(ellipseIn: u.r(kx - 0.035, y - 0.05, 0.07, 0.1)), paper, u)
        ball(&c, u, x, y, 0.18, colour)
        c.fill(Path(ellipseIn: u.r(x - 0.035, y - 0.02, 0.03, 0.03)), with: .color(ink.color))
        c.fill(Path(ellipseIn: u.r(x + 0.01, y - 0.02, 0.03, 0.03)), with: .color(ink.color))
    }

    // MARK: Spoon Ball

    private static func baseball(_ c: inout GraphicsContext, _ size: CGSize, _ u: Unit) {
        field(&c, size, BoxPalette.baize)
        // The diamond, chalked on the cloth, and the bases.
        let home = u.p(0.5, 0.86), first = u.p(0.8, 0.56), second = u.p(0.5, 0.26), third = u.p(0.2, 0.56)
        var diamond = Path()
        diamond.move(to: home)
        for point in [first, second, third] { diamond.addLine(to: point) }
        diamond.closeSubpath()
        c.stroke(diamond, with: .color(paper.color), style: StrokeStyle(lineWidth: u.line * 1.8, lineJoin: .round))
        for base in [first, second, third, home] {
            let b = u.l(0.07)
            var square = c
            square.translateBy(x: base.x, y: base.y)
            square.rotate(by: .degrees(45))
            shape(&square, Path(CGRect(x: -b / 2, y: -b / 2, width: b, height: b)), paper, u)
        }
        // A wooden spoon swung from beside home plate at a cherry tomato coming in.
        var handle = Path()
        handle.move(to: u.p(0.72, 0.92))
        handle.addLine(to: u.p(0.47, 0.7))
        c.stroke(handle, with: .color(ink.color), style: StrokeStyle(lineWidth: u.l(0.05) + u.line * 2, lineCap: .round))
        c.stroke(handle, with: .color(KitchenPalette.crust.color), style: StrokeStyle(lineWidth: u.l(0.05), lineCap: .round))
        var bowl = c
        let tip = u.p(0.43, 0.665)
        bowl.translateBy(x: tip.x, y: tip.y)
        bowl.rotate(by: .degrees(-48))
        shape(&bowl, Path(ellipseIn: CGRect(x: -u.l(0.1), y: -u.l(0.065), width: u.l(0.17), height: u.l(0.13))),
              KitchenPalette.cookie, u)
        ball(&c, u, 0.31, 0.5, 0.13, KitchenPalette.tomato, leaf: true)
        motion(&c, u, from: 0.4, 0.44, dx: 0.1, colour: paper)
    }

    // MARK: Table Kickabout

    private static func football(_ c: inout GraphicsContext, _ size: CGSize, _ u: Unit) {
        // Gingham across the whole field.
        field(&c, size, KitchenPalette.linen)
        let cell = max(6, u.l(0.08))
        let check = BoxPalette.cobalt.color.opacity(0.32)
        var x: CGFloat = 0
        while x < size.width {
            c.fill(Path(CGRect(x: x, y: 0, width: cell, height: size.height)), with: .color(check))
            x += cell * 2
        }
        var y: CGFloat = 0
        while y < size.height {
            c.fill(Path(CGRect(x: 0, y: y, width: size.width, height: cell)), with: .color(check))
            y += cell * 2
        }
        // Halfway line and centre circle in chalk.
        var line = Path()
        line.move(to: CGPoint(x: size.width / 2, y: 0))
        line.addLine(to: CGPoint(x: size.width / 2, y: size.height))
        c.stroke(line, with: .color(paper.color), lineWidth: u.line * 2)
        c.stroke(Path(ellipseIn: u.r(0.32, 0.32, 0.36, 0.36)), with: .color(paper.color), lineWidth: u.line * 2)
        // Fry-basket goals at each side: steel mesh in an ink frame.
        for gx: CGFloat in [0.0, 0.84] {
            let goal = CGRect(x: gx == 0 ? 0 : size.width - u.l(0.16), y: u.p(0, 0.32).y,
                              width: u.l(0.16), height: u.l(0.36))
            c.fill(Path(goal), with: .color(KitchenPalette.steel.color))
            var mesh = Path()
            var mx = goal.minX + u.l(0.03)
            while mx < goal.maxX {
                mesh.move(to: CGPoint(x: mx, y: goal.minY))
                mesh.addLine(to: CGPoint(x: mx, y: goal.maxY))
                mx += u.l(0.03)
            }
            var my = goal.minY + u.l(0.03)
            while my < goal.maxY {
                mesh.move(to: CGPoint(x: goal.minX, y: my))
                mesh.addLine(to: CGPoint(x: goal.maxX, y: my))
                my += u.l(0.03)
            }
            c.stroke(mesh, with: .color(ink.color.opacity(0.3)), lineWidth: max(0.6, u.line * 0.5))
            c.stroke(Path(goal), with: .color(ink.color), lineWidth: u.line)
        }
        ball(&c, u, 0.62, 0.46, 0.15, KitchenPalette.tomato, leaf: true)
        motion(&c, u, from: 0.52, 0.48, dx: -0.1, colour: ink)
    }
}

// MARK: - Box lid (featured game)

/// A featured game as a printed box lid: the box art on top, then a paper strip with the title in condensed
/// capitals, the tagline, and the facts printed like the side of a box (players, minutes, ages, computer). Ink
/// outline and a hard shadow; a press pushes the lid down onto it (`PressableButtonStyle`).
struct BoxLid: View {
    let info: GameInfo
    var artHeight: CGFloat = 150
    /// The lid's least height, so lids side by side line up (the strip grows with the text).
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 300

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            BoxArt(info: info)
                .frame(height: artHeight)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) { Rectangle().fill(AppTheme.Line.ink).frame(height: AppTheme.Stroke.ink) }
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                Text(info.title)
                    .textRole(.boxTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(info.tagline)
                    .textRole(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                BoxSideFacts(info: info)
            }
            .padding(AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .top)
        .background(AppTheme.Surface.card)
        .printedEdge(shape)
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(GameCardText.label(info)))
        .accessibilityAddTraits(.isButton)
    }
}

/// The facts printed along a box's side: joined cells with ink rules, wrapping onto two rows when narrow.
struct BoxSideFacts: View {
    let info: GameInfo

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { cells }
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                HStack(spacing: 0) {
                    cell(info.playersText, first: true)
                    cell(info.minutesText)
                }
                HStack(spacing: 0) {
                    cell("Ages \(info.ageText)", first: true)
                    if info.supportsBots { cell("vs Computer") }
                }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var cells: some View {
        cell(info.playersText, first: true)
        cell(info.minutesText)
        cell("Ages \(info.ageText)")
        if info.supportsBots { cell("vs Computer") }
    }

    private func cell(_ text: String, first: Bool = false) -> some View {
        Text(text)
            .font(.ktg(.caption, weight: .bold))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(.horizontal, AppTheme.Spacing.xs)
            .padding(.vertical, 3)
            .overlay { Rectangle().strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.inkFine) }
            .padding(.leading, first ? 0 : -AppTheme.Stroke.inkFine)
    }
}

// MARK: - Box spine (the shelf)

/// A game on the shelf as a box spine: a band in the game's deep colour with its art (or symbol) at the end, the
/// title in condensed capitals, the tagline, and the player count printed on the side. The whole tagline shows
/// (the band grows); at accessibility sizes the count moves under the title.
struct BoxSpine: View {
    let info: GameInfo
    @Environment(\.self) private var environment
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var thumb: CGFloat = 64

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous)
        let fill = AppTheme.buttonColor(for: info)
        let label = Color.readableLabel(on: fill, in: environment)
        HStack(alignment: .center, spacing: 0) {
            thumbnail
                .frame(width: min(thumb, 96))
                .frame(minHeight: min(thumb, 96), maxHeight: .infinity)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(AppTheme.Line.ink).frame(width: AppTheme.Stroke.ink)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                    .textRole(.spineTitle)
                    .fixedSize(horizontal: false, vertical: true)
                Text(info.tagline)
                    .font(.ktg(.footnote))
                    .fixedSize(horizontal: false, vertical: true)
                if dynamicTypeSize.isAccessibilitySize {
                    Text(info.playersShortText).font(.ktg(.footnote, weight: .bold))
                }
            }
            .foregroundStyle(label)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !dynamicTypeSize.isAccessibilitySize {
                // The player count printed on the side, under a rule.
                Text(info.playersShortText)
                    .font(.ktgDisplay(.subheadline))
                    .monospacedDigit()
                    .foregroundStyle(label)
                    .padding(.horizontal, AppTheme.Spacing.s)
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(label.opacity(0.45)).frame(width: 1).padding(.vertical, AppTheme.Spacing.s)
                    }
            }
        }
        // Every part takes the tallest part's height: the art and the side count run the spine's full height.
        .fixedSize(horizontal: false, vertical: true)
        .background(fill)
        .printedEdge(shape)
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(GameCardText.label(info)))
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if BoxArtKind.forGame(id: info.id) != nil {
            BoxArt(info: info)
        } else {
            Image(systemName: info.symbol)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(AppTheme.buttonColor(for: info))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(BoxArtPainter.paper.color)
                .accessibilityHidden(true)
        }
    }
}

/// VoiceOver text for a game's lid or spine.
enum GameCardText {
    static func label(_ info: GameInfo) -> String {
        "\(info.title). \(info.tagline). \(info.playersText), \(info.minutesText), ages \(info.ageText)"
            + (info.supportsBots ? ". Play against the computer" : "")
    }
}
#endif
