#if os(iOS)
import SwiftUI
import AppUI

// MARK: - The kitchen table, drawn in code
//
// Hold'em is a home game at the kitchen table: a blue gingham cloth on the wooden table under warm lamp light, the
// community cards on a chopping board, the pot in a mixing bowl (side pots on saucers), and the game played for
// kitchen things: buttons, bottle caps, biscuits and squares of chocolate. A mug of tea and a plate of biscuits sit
// at the near corners. Everything here is world colour (`KitchenPalette`), the same in dark mode like the 3D
// scenes, and drawn in a `Canvas` whose inputs only change when the thing itself changes (a stack's amount, the
// bowl's fill), so a bet or a turn elsewhere never redraws it.

enum HoldEmLook {
    // The table and cloth.
    static let wood = KitchenPalette.woodLight
    static let woodShade = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.55)
    static let grain = KitchenPalette.woodDark
    static let cloth = KitchenPalette.linen
    static let check = KitchenPalette.ginghamBlue
    /// Each gingham band; where two cross the check doubles, as in the weave.
    static let checkOpacity = 0.10
    static let clothShade = KitchenPalette.linen.mixed(with: KitchenPalette.woodRaw, amount: 0.55)
    static let lamp = KitchenPalette.keyLight

    // Fixed ink for writing on world surfaces (placemats, the recipe card): the light-mode tokens, since the table
    // stays light in dark mode.
    static let ink = HexColor(0x2B211C)
    static let inkSecondary = HexColor(0x6E6158)
    /// Winnings written on a placemat: sage deepened to 4.5:1 on the placemat.
    static let winInk = HexColor(0x4F7D5C).mixed(with: HexColor(0x2B211C), amount: 0.3)

    // Crockery and placemats.
    static let placemat = KitchenPalette.chalk
    static let placematWeave = KitchenPalette.linen.mixed(with: KitchenPalette.woodRaw, amount: 0.4)
    static let ceramic = KitchenPalette.ceramic
    static let ceramicShade = KitchenPalette.ceramic.mixed(with: KitchenPalette.woodRaw, amount: 0.55)
    static let bowlBand = KitchenPalette.glazes[1]
    static let saucerRing = KitchenPalette.glazes[2]
    static let mugGlaze = KitchenPalette.glazes[3]
    static let tea = KitchenPalette.syrup.mixed(with: KitchenPalette.chocolate, amount: 0.45)
    static let contact = KitchenPalette.contact

    // Board.
    static let boardTop = KitchenPalette.woodRaw.mixed(with: KitchenPalette.woodLight, amount: 0.35)
    static let boardEdge = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.35)

    // Lids (the dealer and blind markers).
    static let goldLid = KitchenPalette.butter.mixed(with: KitchenPalette.crust, amount: 0.25)
    static let steelLid = KitchenPalette.steel
}

// MARK: - Shapes

private func ellipse(_ c: CGPoint, _ w: CGFloat, _ h: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h))
}

/// A stable 0...1 value for (seed, i, salt), so props and grain never change between renders.
func kitchenHash(_ seed: Int, _ i: Int, _ salt: Int) -> Double {
    var x = UInt64(bitPattern: Int64(seed &* 73_856_093 ^ i &* 19_349_663 ^ salt &* 83_492_791))
    x ^= x >> 33
    x = x &* 0xff51afd7ed558ccd
    x ^= x >> 33
    x = x &* 0xc4ceb9fe1a85ec53
    x ^= x >> 33
    return Double(x % 10_000) / 10_000
}

private func softShadow(_ ctx: GraphicsContext, _ path: Path, opacity: Double, blur: CGFloat) {
    var s = ctx
    s.addFilter(.blur(radius: blur))
    s.fill(path, with: .color(HoldEmLook.contact.color.opacity(opacity)))
}

// MARK: - Table and cloth

/// The kitchen table under the game: wooden planks, and on them a blue gingham cloth with a turned hem, lit by a
/// warm lamp over the middle. The cloth starts `clothTop` from the top and runs off the bottom edge (it hangs over
/// the near side of the table, under my placemat). Under Increase Contrast or Reduce Transparency the check is left
/// off and the cloth is plain linen.
struct KitchenTableBackdrop: View {
    var clothTop: CGFloat = 8
    var clothSide: CGFloat = 5
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let showsCheck = contrast != .increased && !reduceTransparency
        let top = clothTop, side = clothSide
        Canvas { ctx, size in
            KitchenTableBackdrop.drawWood(ctx, size: size)
            let cloth = CGRect(x: side, y: top, width: size.width - side * 2, height: size.height - top + 30)
            let shape = Path(roundedRect: cloth, cornerRadius: 14, style: .continuous)
            softShadow(ctx, shape.offsetBy(dx: 0, dy: 2), opacity: 0.32, blur: 4)
            ctx.fill(shape, with: .color(HoldEmLook.cloth.color))
            var c = ctx
            c.clip(to: shape)
            if showsCheck {
                // Gingham: bands both ways, offset so a full check sits in each top corner.
                let cell: CGFloat = 16
                var bands = Path()
                var x = cloth.minX + 6
                while x < cloth.maxX { bands.addRect(CGRect(x: x, y: cloth.minY, width: cell, height: cloth.height)); x += cell * 2 }
                c.fill(bands, with: .color(HoldEmLook.check.color.opacity(HoldEmLook.checkOpacity)))
                var rows = Path()
                var y = cloth.minY + 6
                while y < cloth.maxY { rows.addRect(CGRect(x: cloth.minX, y: y, width: cloth.width, height: cell)); y += cell * 2 }
                c.fill(rows, with: .color(HoldEmLook.check.color.opacity(HoldEmLook.checkOpacity)))
            }
            // The weave: fine threads, light and shade.
            var warp = Path()
            var tx = cloth.minX + 1
            while tx < cloth.maxX { warp.addRect(CGRect(x: tx, y: cloth.minY, width: 0.6, height: cloth.height)); tx += 3 }
            c.fill(warp, with: .color(KitchenPalette.chalk.color.opacity(0.18)))
            var weft = Path()
            var ty = cloth.minY
            while ty < cloth.maxY { weft.addRect(CGRect(x: cloth.minX, y: ty, width: cloth.width, height: 0.6)); ty += 3 }
            c.fill(weft, with: .color(HoldEmLook.clothShade.color.opacity(0.12)))
            // The lamp: warm light pooled over the middle of the table, falling off toward the edges.
            c.fill(Path(cloth), with: .radialGradient(
                Gradient(colors: [HoldEmLook.lamp.color.opacity(0.38), HoldEmLook.lamp.color.opacity(0.12),
                                  HoldEmLook.contact.color.opacity(0.0), HoldEmLook.contact.color.opacity(0.10)]),
                center: CGPoint(x: size.width * 0.5, y: size.height * 0.36), startRadius: 0,
                endRadius: max(size.width, size.height) * 0.72))
            // One fold crease down the middle, from the drawer.
            let midX = (cloth.midX).rounded()
            c.fill(Path(CGRect(x: midX - 0.5, y: cloth.minY, width: 1, height: cloth.height)),
                   with: .color(KitchenPalette.chalk.color.opacity(0.35)))
            c.fill(Path(CGRect(x: midX + 0.5, y: cloth.minY, width: 2.5, height: cloth.height)),
                   with: .color(HoldEmLook.clothShade.color.opacity(0.14)))
            // The hem: a turned-over band with a running stitch.
            c.stroke(shape, with: .color(HoldEmLook.clothShade.color.opacity(0.45)), lineWidth: 8)
            let hem = Path(roundedRect: cloth.insetBy(dx: 6.5, dy: 6.5), cornerRadius: 9, style: .continuous)
            c.stroke(hem, with: .color(HoldEmLook.check.color.opacity(0.32)),
                     style: StrokeStyle(lineWidth: 1.1, lineCap: .round, dash: [4, 3.5]))
        }
        .accessibilityHidden(true)
    }

    /// Lengthwise planks with seams and slow grain.
    static func drawWood(_ ctx: GraphicsContext, size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        ctx.fill(Path(rect), with: .linearGradient(
            Gradient(colors: [HoldEmLook.woodShade.color, HoldEmLook.wood.color, HoldEmLook.wood.color]),
            startPoint: CGPoint(x: size.width * 0.2, y: 0), endPoint: CGPoint(x: size.width * 0.5, y: size.height)))
        let plank: CGFloat = 60
        var top: CGFloat = -16
        var board = 0
        while top < size.height {
            for k in 0..<6 {
                let y0 = top + 6 + CGFloat(k) * (plank - 12) / 5
                let phase = Double(board * 6 + k) * 1.41
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y0))
                var x: CGFloat = 0
                while x <= size.width + 12 {
                    let wave = sin(Double(x) / 64 + phase) * 1.5 + sin(Double(x) / 21 + phase * 2) * 0.5
                    line.addLine(to: CGPoint(x: x, y: y0 + CGFloat(wave)))
                    x += 12
                }
                ctx.stroke(line, with: .color(HoldEmLook.grain.color.opacity(k % 3 == 0 ? 0.16 : 0.08)),
                           lineWidth: k % 3 == 0 ? 1.2 : 0.7)
            }
            let seam = top + plank
            ctx.fill(Path(CGRect(x: 0, y: seam - 1, width: size.width, height: 1.5)),
                     with: .color(HoldEmLook.grain.color.opacity(0.42)))
            ctx.fill(Path(CGRect(x: 0, y: seam + 0.5, width: size.width, height: 1)),
                     with: .color(KitchenPalette.woodRaw.color.opacity(0.35)))
            top = seam
            board += 1
        }
    }
}

// MARK: - Chopping board

/// The chopping board the community cards are laid on: end-grain light wood with long grain, a darker front edge
/// (its thickness), a hanging hole at the right end, a soft shadow on the cloth and five faint pressed places where
/// the cards go. Sized by `HoldEmPresentation.boardWidth(cardWidth:)` and `boardHeight(cardWidth:)`.
struct ChoppingBoard: View {
    let cardWidth: CGFloat

    var body: some View {
        let cw = cardWidth
        Canvas { ctx, size in
            let edge: CGFloat = 4
            let body = CGRect(x: 0, y: 0, width: size.width, height: size.height - 1)
            let radius = min(12, size.height * 0.16)
            let outline = Path(roundedRect: body, cornerRadius: radius, style: .continuous)
            softShadow(ctx, outline.offsetBy(dx: 0, dy: 3), opacity: 0.38, blur: 4)
            // The front edge (thickness), then the top face.
            ctx.fill(outline, with: .color(HoldEmLook.boardEdge.color))
            let face = Path(roundedRect: CGRect(x: 0, y: 0, width: size.width, height: body.height - edge),
                            cornerRadius: radius, style: .continuous)
            ctx.fill(face, with: .linearGradient(
                Gradient(colors: [HoldEmLook.boardTop.mixed(with: KitchenPalette.chalk, amount: 0.18).color,
                                  HoldEmLook.boardTop.color]),
                startPoint: .zero, endPoint: CGPoint(x: size.width * 0.3, y: size.height)))
            var grain = ctx
            grain.clip(to: face)
            let lines = Int(size.height / 5) + 2
            for i in 0..<lines {
                let r1 = kitchenHash(11, i, 1), r2 = kitchenHash(11, i, 2), r3 = kitchenHash(11, i, 3)
                let y = CGFloat(i) * 5 + CGFloat(r1) * 2.5 - 1
                var path = Path()
                for k in 0...20 {
                    let x = size.width * CGFloat(k) / 20
                    let yy = y + sin(x / size.width * .pi * 2.4 + CGFloat(r3) * 6.28) * (1 + CGFloat(r2) * 1.8)
                    if k == 0 { path.move(to: CGPoint(x: x, y: yy)) } else { path.addLine(to: CGPoint(x: x, y: yy)) }
                }
                grain.stroke(path, with: .color(KitchenPalette.woodDark.color.opacity(0.07 + r2 * 0.08)),
                             style: StrokeStyle(lineWidth: 0.6 + CGFloat(r1) * 0.7, lineCap: .round))
            }
            // Knife marks: a few faint short scores.
            for k in 0..<5 {
                let x = size.width * CGFloat(0.1 + 0.8 * kitchenHash(5, k, 1))
                let y = (size.height - edge) * CGFloat(0.15 + 0.7 * kitchenHash(5, k, 2))
                var cut = Path()
                cut.move(to: CGPoint(x: x, y: y))
                cut.addLine(to: CGPoint(x: x + 10 + CGFloat(kitchenHash(5, k, 3)) * 10, y: y - 3))
                grain.stroke(cut, with: .color(KitchenPalette.woodDark.color.opacity(0.10)), lineWidth: 0.7)
            }
            // Top lip catching the lamp, and the end grain round the rim.
            ctx.stroke(face, with: .linearGradient(
                Gradient(colors: [KitchenPalette.chalk.color.opacity(0.7), KitchenPalette.chalk.color.opacity(0)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.35)), lineWidth: 1.5)
            ctx.stroke(outline, with: .color(KitchenPalette.woodDark.color.opacity(0.5)), lineWidth: 1)
            // The hanging hole at the right end: the cloth shows through, with the bore's shadow.
            let hole = CGPoint(x: size.width - HoldEmPresentation.boardPadTrailing / 2 - 0.5,
                               y: (size.height - edge) / 2)
            ctx.fill(ellipse(hole, 7, 7), with: .color(HoldEmLook.boardEdge.color))
            ctx.fill(ellipse(CGPoint(x: hole.x, y: hole.y + 0.8), 5.5, 5.5), with: .color(HoldEmLook.cloth.color.opacity(0.9)))
            // The five places, pressed into the board.
            let ch = (cw * 1.4).rounded()
            let r = (cw * 0.1).rounded()
            for i in 0..<5 {
                let x = HoldEmPresentation.boardPadLeading + CGFloat(i) * (cw + HoldEmPresentation.boardCardSpacing)
                let slot = Path(roundedRect: CGRect(x: x, y: HoldEmPresentation.boardPadTop, width: cw, height: ch),
                                cornerRadius: r, style: .continuous)
                ctx.fill(slot, with: .color(KitchenPalette.woodDark.color.opacity(0.07)))
                ctx.stroke(slot, with: .color(KitchenPalette.woodDark.color.opacity(0.22)), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Stakes

/// Drawing the stakes (`HoldEmPresentation.Stake`): each has its own colour and its own shape or marking.
enum StakeArt {
    struct Colours {
        let face: HexColor
        let side: HexColor
        let edge: HexColor
    }

    static func colours(_ stake: HoldEmPresentation.Stake) -> Colours {
        switch stake {
        case .button:
            let face = KitchenPalette.ceramic.mixed(with: KitchenPalette.chalk, amount: 0.4)
            return Colours(face: face, side: face.mixed(with: KitchenPalette.stoneFleck, amount: 0.45),
                           edge: KitchenPalette.stoneFleck.mixed(with: KitchenPalette.contact, amount: 0.25))
        case .cap:
            let face = KitchenPalette.glazes[1].mixed(with: KitchenPalette.ginghamBlue, amount: 0.3)
            return Colours(face: face, side: face.mixed(with: KitchenPalette.contact, amount: 0.25),
                           edge: face.mixed(with: KitchenPalette.contact, amount: 0.5))
        case .biscuit:
            return Colours(face: KitchenPalette.cookie.mixed(with: KitchenPalette.butter, amount: 0.25),
                           side: KitchenPalette.crust.mixed(with: KitchenPalette.syrup, amount: 0.2),
                           edge: KitchenPalette.syrup)
        case .chocolate:
            let face = KitchenPalette.chocolate.mixed(with: KitchenPalette.syrup, amount: 0.3)
            return Colours(face: face, side: KitchenPalette.chocolate,
                           edge: KitchenPalette.chocolate.mixed(with: KitchenPalette.contact, amount: 0.5))
        }
    }

    /// The face's height for a piece `width` wide, seen from the player's side.
    static func faceHeight(_ width: CGFloat) -> CGFloat { width * 0.46 }

    /// The outline of a piece's top face centred on `c`: a disc, a crimped disc (the cap) or a rounded square.
    static func facePath(_ stake: HoldEmPresentation.Stake, _ c: CGPoint, _ w: CGFloat) -> Path {
        let h = faceHeight(w)
        switch stake {
        case .chocolate:
            return Path(roundedRect: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h),
                        cornerRadius: max(1.5, w * 0.12), style: .continuous)
        case .cap:
            var p = Path()
            let teeth = 21
            for k in 0...(teeth * 4) {
                let a = Double(k) / Double(teeth * 4) * 2 * .pi
                let r = 1 - 0.07 * (0.5 + 0.5 * cos(Double(teeth) * a))
                let pt = CGPoint(x: c.x + w / 2 * CGFloat(r * cos(a)), y: c.y + h / 2 * CGFloat(r * sin(a)))
                if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            return p
        case .button, .biscuit:
            return ellipse(c, w, h)
        }
    }

    /// One piece: its side (from `topY` down by its thickness) and its face with the marking.
    static func drawPiece(_ ctx: GraphicsContext, _ stake: HoldEmPresentation.Stake, centerX: CGFloat, topY: CGFloat,
                          width w: CGFloat) {
        let col = colours(stake)
        let h = faceHeight(w)
        let t = w * CGFloat(stake.thickness)
        let left = centerX - w / 2
        // The side: a band from the face down to the bottom outline.
        var side = Path()
        if stake.isSquare {
            side.addRoundedRect(in: CGRect(x: left, y: topY - h / 2, width: w, height: h + t),
                                cornerSize: CGSize(width: max(1.5, w * 0.12), height: max(1.5, w * 0.12)))
        } else {
            side.addRect(CGRect(x: left, y: topY, width: w, height: t))
            side.addEllipse(in: CGRect(x: left, y: topY + t - h / 2, width: w, height: h))
        }
        ctx.fill(side, with: .color(col.side.color))
        var band = ctx
        band.clip(to: side)
        switch stake {
        case .cap:
            // The crimp shows as ridges round the side.
            for k in 0..<10 {
                let x = left + w * (0.05 + 0.1 * CGFloat(k))
                band.fill(Path(CGRect(x: x, y: topY, width: max(0.6, w * 0.035), height: t + h / 2)),
                          with: .color(col.edge.color.opacity(0.55)))
            }
        case .biscuit:
            for k in 0..<4 {
                let x = left + w * CGFloat(0.15 + 0.22 * Double(k) + 0.05 * kitchenHash(3, k, 1))
                band.fill(ellipse(CGPoint(x: x, y: topY + t * 0.6), max(0.8, w * 0.05), max(0.8, w * 0.05)),
                          with: .color(col.edge.color.opacity(0.45)))
            }
        case .button, .chocolate:
            break
        }
        // A darker underside line to separate pieces in a stack (a square's front face ends lower).
        let underside = stake.isSquare ? topY + h / 2 + t - max(0.8, w * 0.04) : topY + t - max(0.6, w * 0.03)
        band.fill(Path(CGRect(x: left, y: underside, width: w, height: h)),
                  with: .color(col.edge.color.opacity(stake.isSquare ? 0.8 : 0.35)))
        if stake.isSquare {
            // The front face catches a little light along its top.
            band.fill(Path(CGRect(x: left, y: topY + h / 2, width: w, height: max(0.6, w * 0.03))),
                      with: .color(KitchenPalette.syrup.color.opacity(0.35)))
        }
        ctx.stroke(side, with: .color(col.edge.color.opacity(0.7)), lineWidth: max(0.5, w * 0.03))
        drawFace(ctx, stake, CGPoint(x: centerX, y: topY), w)
    }

    /// The top face with its marking, as seen on the top of a stack or lying in the bowl.
    static func drawFace(_ ctx: GraphicsContext, _ stake: HoldEmPresentation.Stake, _ c: CGPoint, _ w: CGFloat) {
        let col = colours(stake)
        let h = faceHeight(w)
        let face = facePath(stake, c, w)
        ctx.fill(face, with: .color(col.face.color))
        let line = max(0.5, w * 0.035)
        switch stake {
        case .button:
            // A raised rim and four thread holes.
            ctx.stroke(ellipse(c, w * 0.74, h * 0.74), with: .color(col.edge.color.opacity(0.45)), lineWidth: line)
            for (dx, dy) in [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)] {
                let p = CGPoint(x: c.x + CGFloat(dx) * w * 0.11, y: c.y + CGFloat(dy) * h * 0.13)
                ctx.fill(ellipse(p, max(1, w * 0.1), max(0.8, h * 0.13)), with: .color(col.edge.color.opacity(0.85)))
            }
        case .cap:
            // The crimped skirt round a flat crown.
            ctx.fill(ellipse(c, w * 0.7, h * 0.7), with: .color(col.face.mixed(with: KitchenPalette.chalk, amount: 0.22).color))
            ctx.stroke(ellipse(c, w * 0.7, h * 0.7), with: .color(col.edge.color.opacity(0.4)), lineWidth: line)
        case .biscuit:
            // Baked darker at the rim, pricked in the middle.
            ctx.stroke(ellipse(c, w * 0.86, h * 0.84), with: .color(col.side.color.opacity(0.55)), lineWidth: max(0.8, w * 0.07))
            for (dx, dy) in [(0.0, 0.0), (-0.2, -0.05), (0.2, 0.05), (-0.06, 0.24), (0.07, -0.25)] {
                let p = CGPoint(x: c.x + CGFloat(dx) * w, y: c.y + CGFloat(dy) * h)
                ctx.fill(ellipse(p, max(0.9, w * 0.07), max(0.7, h * 0.09)), with: .color(col.edge.color.opacity(0.75)))
            }
        case .chocolate:
            // Scored into four, with a lighter bevel.
            var score = Path()
            score.move(to: CGPoint(x: c.x, y: c.y - h * 0.42))
            score.addLine(to: CGPoint(x: c.x, y: c.y + h * 0.42))
            score.move(to: CGPoint(x: c.x - w * 0.42, y: c.y))
            score.addLine(to: CGPoint(x: c.x + w * 0.42, y: c.y))
            ctx.stroke(score, with: .color(col.edge.color.opacity(0.9)), lineWidth: max(0.7, w * 0.05))
            ctx.stroke(score.offsetBy(dx: 0.4, dy: 0.5), with: .color(KitchenPalette.syrup.color.opacity(0.6)), lineWidth: max(0.4, w * 0.025))
        }
        // The lamp on the near-top of each face.
        var gloss = ctx
        gloss.clip(to: face)
        gloss.fill(Path(CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h * 0.42)),
                   with: .color(KitchenPalette.chalk.color.opacity(stake == .chocolate ? 0.14 : 0.28)))
        ctx.stroke(face, with: .color(col.edge.color.opacity(0.75)), lineWidth: line)
    }

    /// Height of a stack of `values` pieces `width` wide, including room for its contact shadow.
    static func stackHeight(_ values: [Int], width: CGFloat) -> CGFloat {
        let t = values.reduce(CGFloat(0)) { $0 + width * CGFloat(HoldEmPresentation.Stake(value: $1).thickness) }
        return faceHeight(width) + t + 3
    }

    /// A stack, bottom to top, standing on `base` (the bottom face's centre), with a contact shadow.
    static func drawStack(_ ctx: GraphicsContext, _ values: [Int], base: CGPoint, width w: CGFloat) {
        guard !values.isEmpty else { return }
        let h = faceHeight(w)
        softShadow(ctx, ellipse(CGPoint(x: base.x + 1, y: base.y + 1.5), w * 1.1, h * 0.95), opacity: 0.4, blur: 1.6)
        var y = base.y
        for value in values {
            let stake = HoldEmPresentation.Stake(value: value)
            y -= w * CGFloat(stake.thickness)
            drawPiece(ctx, stake, centerX: base.x, topY: y, width: w)
        }
    }
}

/// A stack of stakes for an amount (`HoldEmPresentation.chipStack`), or for exact pieces (the raise slider's thumb).
struct StakeStackView: View, Equatable {
    let values: [Int]
    var width: CGFloat = 20

    init(amount: Int, width: CGFloat = 20) {
        values = HoldEmPresentation.chipStack(amount)
        self.width = width
    }

    init(pieces: [Int], width: CGFloat) {
        values = pieces
        self.width = width
    }

    var body: some View {
        let values = self.values, w = width
        Canvas { ctx, size in
            StakeArt.drawStack(ctx, values, base: CGPoint(x: size.width / 2, y: size.height - 3 - StakeArt.faceHeight(w) / 2), width: w)
        }
        .frame(width: w + 4, height: StakeArt.stackHeight(values, width: w))
        .accessibilityHidden(true)
    }
}

// MARK: - The pot bowl and the side-pot saucers

/// The pot: a cream mixing bowl with a blue band, the stakes heaped inside it. `level` is how many pieces lie in it
/// (`HoldEmPresentation.potFill`); it animates, so the bowl visibly fills piece by piece as bets are swept in and
/// empties when the pot is pushed to the winner.
struct PotBowlView: View, Animatable {
    var level: Double
    static let size = CGSize(width: HoldEmPresentation.bowlWidth, height: HoldEmPresentation.potRowHeight)

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    /// Where the pieces lie in the bowl, in the opening's unit circle (x, y) plus a lift for the heap: the floor
    /// first, then rising toward the middle.
    private static let slots: [(Double, Double, Double)] = {
        var out: [(Double, Double, Double)] = []
        for k in 0..<18 {
            let ring = k < 7 ? 0 : (k < 13 ? 1 : 2)
            let inRing = ring == 0 ? k : (ring == 1 ? k - 7 : k - 13)
            let count = ring == 0 ? 7 : (ring == 1 ? 6 : 5)
            let a = (Double(inRing) + 0.5 * Double(ring)) / Double(count) * 2 * .pi + kitchenHash(2, k, 1) * 0.4
            let r = ring == 0 ? 0.55 : (ring == 1 ? 0.32 : 0.12)
            out.append((r * cos(a), r * sin(a) * 0.9, Double(ring)))
        }
        return out
    }()

    var body: some View {
        let level = self.level
        Canvas { ctx, size in
            let w = size.width, rimH = w * 0.4
            let rim = CGRect(x: 0, y: 2, width: w, height: rimH)
            let bottomY = size.height - 3
            // Shadow, then the outside of the bowl under the rim.
            softShadow(ctx, ellipse(CGPoint(x: w / 2 + 1, y: bottomY - 1), w * 0.72, 8), opacity: 0.4, blur: 2.5)
            var outside = Path()
            outside.move(to: CGPoint(x: 0, y: rim.midY))
            outside.addCurve(to: CGPoint(x: w * 0.5, y: bottomY),
                             control1: CGPoint(x: 0, y: rim.midY + (bottomY - rim.midY) * 0.8),
                             control2: CGPoint(x: w * 0.18, y: bottomY))
            outside.addCurve(to: CGPoint(x: w, y: rim.midY),
                             control1: CGPoint(x: w * 0.82, y: bottomY),
                             control2: CGPoint(x: w, y: rim.midY + (bottomY - rim.midY) * 0.8))
            outside.closeSubpath()
            ctx.fill(outside, with: .linearGradient(
                Gradient(colors: [HoldEmLook.ceramic.mixed(with: KitchenPalette.chalk, amount: 0.5).color,
                                  HoldEmLook.ceramic.color, HoldEmLook.ceramicShade.color]),
                startPoint: CGPoint(x: w * 0.15, y: rim.midY), endPoint: CGPoint(x: w * 0.9, y: bottomY)))
            // The blue band round the belly.
            var belly = ctx
            belly.clip(to: outside)
            // An ellipse round the rim's centre whose lower arc follows the belly, parallel to the rim.
            let k = (bottomY - rim.midY) * 0.5
            let bandPath = Path(ellipseIn: CGRect(x: -3, y: rim.midY - k, width: w + 6, height: k * 2))
            belly.stroke(bandPath, with: .color(HoldEmLook.bowlBand.color), lineWidth: 3.5)
            ctx.stroke(outside, with: .color(HoldEmLook.ceramicShade.mixed(with: KitchenPalette.contact, amount: 0.2).color.opacity(0.6)),
                       lineWidth: 0.8)
            // The opening: the bowl's inside in shade, then the stakes heaped in it.
            let inner = rim.insetBy(dx: 3, dy: 2)
            ctx.fill(Path(ellipseIn: rim), with: .color(HoldEmLook.ceramic.mixed(with: KitchenPalette.chalk, amount: 0.3).color))
            ctx.fill(Path(ellipseIn: inner), with: .linearGradient(
                Gradient(colors: [HoldEmLook.ceramicShade.mixed(with: KitchenPalette.contact, amount: 0.12).color,
                                  HoldEmLook.ceramic.color]),
                startPoint: CGPoint(x: 0, y: inner.minY), endPoint: CGPoint(x: 0, y: inner.maxY)))
            let full = Int(level.rounded(.down)), part = level - Double(full)
            let pieceW = w * 0.24
            var heap = ctx
            // Pieces may rise above the rim at the back, but never spill over the front lip.
            var clip = Path()
            clip.addRect(CGRect(x: 0, y: -20, width: w, height: inner.midY + 20))
            clip.addEllipse(in: inner)
            heap.clip(to: clip)
            let order = (0..<min(18, full + (part > 0.02 ? 1 : 0))).sorted { a, b in
                let sa = PotBowlView.slots[a], sb = PotBowlView.slots[b]
                return (sa.1 - sa.2 * 0.3) < (sb.1 - sb.2 * 0.3)
            }
            for k in order {
                let s = PotBowlView.slots[k]
                let stake = HoldEmPresentation.Stake.allCases[k % 4]
                let c = CGPoint(x: inner.midX + CGFloat(s.0) * inner.width * 0.42,
                                y: inner.midY + CGFloat(s.1) * inner.height * 0.36 - CGFloat(s.2) * 3.2 + 1)
                var piece = heap
                if k == full { piece.opacity = part }
                StakeArt.drawPiece(piece, stake, centerX: c.x, topY: c.y - 1, width: pieceW)
            }
            // The rim's lit lip.
            ctx.stroke(Path(ellipseIn: rim), with: .color(HoldEmLook.ceramicShade.color.opacity(0.9)), lineWidth: 1)
            ctx.stroke(Path(ellipseIn: rim.insetBy(dx: 1.2, dy: 1)), with: .color(KitchenPalette.chalk.color.opacity(0.8)), lineWidth: 0.8)
        }
        .frame(width: PotBowlView.size.width, height: PotBowlView.size.height)
        .accessibilityHidden(true)
    }
}

/// A side pot: a small saucer with a rose ring, its amount written in the well.
struct SaucerShape: View {
    var body: some View {
        Canvas { ctx, size in
            let plate = CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 4)
            softShadow(ctx, Path(ellipseIn: plate.offsetBy(dx: 0.5, dy: 2)), opacity: 0.35, blur: 2)
            ctx.fill(Path(ellipseIn: plate), with: .color(HoldEmLook.ceramic.color))
            ctx.stroke(Path(ellipseIn: plate.insetBy(dx: 2.5, dy: 1.8)), with: .color(HoldEmLook.saucerRing.color), lineWidth: 1.6)
            ctx.fill(Path(ellipseIn: plate.insetBy(dx: plate.width * 0.2, dy: plate.height * 0.2)),
                     with: .color(HoldEmLook.ceramicShade.color.opacity(0.35)))
            ctx.stroke(Path(ellipseIn: plate), with: .color(HoldEmLook.ceramicShade.color), lineWidth: 0.8)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Props at the edges

/// A mug of tea seen from above the near-left corner: a mint glaze, the handle out to the left, tea with a lighter
/// ring where it meets the cup.
struct MugProp: View {
    var body: some View {
        Canvas { ctx, size in
            let d = min(size.width, size.height) * 0.8
            let c = CGPoint(x: size.width - d / 2 - 2, y: size.height / 2)
            // Handle first (under the cup), then the cup.
            let handle = Path(roundedRect: CGRect(x: c.x - d / 2 - d * 0.28, y: c.y - d * 0.14, width: d * 0.4, height: d * 0.28),
                              cornerRadius: d * 0.14, style: .continuous)
            softShadow(ctx, ellipse(CGPoint(x: c.x + 2, y: c.y + 4), d * 1.02, d * 0.98), opacity: 0.32, blur: 3)
            ctx.fill(handle, with: .color(HoldEmLook.mugGlaze.mixed(with: KitchenPalette.contact, amount: 0.12).color))
            ctx.fill(Path(roundedRect: CGRect(x: c.x - d / 2 - d * 0.2, y: c.y - d * 0.06, width: d * 0.22, height: d * 0.12),
                          cornerRadius: d * 0.06, style: .continuous), with: .color(HoldEmLook.cloth.color))
            ctx.fill(ellipse(c, d, d), with: .color(HoldEmLook.mugGlaze.color))
            ctx.stroke(ellipse(c, d, d), with: .color(HoldEmLook.mugGlaze.mixed(with: KitchenPalette.contact, amount: 0.3).color), lineWidth: 1)
            ctx.fill(ellipse(c, d * 0.8, d * 0.8), with: .color(KitchenPalette.ceramic.color))
            ctx.fill(ellipse(CGPoint(x: c.x, y: c.y + 0.5), d * 0.72, d * 0.72), with: .color(HoldEmLook.tea.color))
            ctx.stroke(ellipse(CGPoint(x: c.x, y: c.y + 0.5), d * 0.66, d * 0.66),
                       with: .color(KitchenPalette.cookie.color.opacity(0.45)), lineWidth: 1.2)
            ctx.fill(ellipse(CGPoint(x: c.x - d * 0.12, y: c.y - d * 0.14), d * 0.18, d * 0.08),
                     with: .color(KitchenPalette.chalk.color.opacity(0.35)))
        }
        .accessibilityHidden(true)
    }
}

/// A plate of biscuits at the near-right corner: a cream plate with a blue rim line and the same round biscuits
/// that are played for, one with a bite of crumbs beside it.
struct BiscuitPlateProp: View {
    var body: some View {
        Canvas { ctx, size in
            let plate = CGRect(x: 2, y: 2, width: size.width - 4, height: size.height - 6)
            softShadow(ctx, Path(ellipseIn: plate.offsetBy(dx: 1, dy: 3)), opacity: 0.32, blur: 3)
            ctx.fill(Path(ellipseIn: plate), with: .color(HoldEmLook.ceramic.color))
            ctx.stroke(Path(ellipseIn: plate.insetBy(dx: 4, dy: 3)), with: .color(HoldEmLook.bowlBand.color.opacity(0.85)), lineWidth: 1.4)
            ctx.fill(Path(ellipseIn: plate.insetBy(dx: plate.width * 0.17, dy: plate.height * 0.17)),
                     with: .color(HoldEmLook.ceramicShade.color.opacity(0.3)))
            ctx.stroke(Path(ellipseIn: plate), with: .color(HoldEmLook.ceramicShade.color), lineWidth: 0.8)
            let w = plate.width * 0.36
            let spots: [CGPoint] = [CGPoint(x: plate.midX - w * 0.55, y: plate.midY + 2),
                                    CGPoint(x: plate.midX + w * 0.5, y: plate.midY + 4),
                                    CGPoint(x: plate.midX - w * 0.05, y: plate.midY - w * 0.22)]
            for (i, p) in spots.enumerated() {
                StakeArt.drawPiece(ctx, .biscuit, centerX: p.x, topY: p.y - CGFloat(i) * 1.5, width: w)
            }
            for k in 0..<4 {
                let p = CGPoint(x: plate.midX + w * CGFloat(0.2 + 0.25 * kitchenHash(9, k, 1)),
                                y: plate.midY + w * CGFloat(0.35 + 0.15 * kitchenHash(9, k, 2)))
                ctx.fill(ellipse(p, 1.6, 1.2), with: .color(KitchenPalette.crust.color.opacity(0.8)))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Dealer and blind markers

/// The dealer button and the blinds: jar lids lying on the table, gold for the dealer and steel for the blinds,
/// with the letters stamped in ink. The letters are the cue, the metal only helps.
struct JarLidView: View {
    enum Kind { case dealer, smallBlind, bigBlind }
    let kind: Kind
    var diameter: CGFloat = 22

    var body: some View {
        let metal = kind == .dealer ? HoldEmLook.goldLid : HoldEmLook.steelLid
        Canvas { ctx, size in
            let d = min(size.width, size.height) - 3
            let c = CGPoint(x: size.width / 2, y: (size.height - 2) / 2)
            softShadow(ctx, ellipse(CGPoint(x: c.x + 0.5, y: c.y + 1.5), d, d), opacity: 0.45, blur: 1.4)
            ctx.fill(ellipse(c, d, d), with: .color(metal.mixed(with: KitchenPalette.contact, amount: 0.18).color))
            // The knurled skirt.
            for k in 0..<28 {
                let a = Double(k) / 28 * 2 * .pi
                var tick = Path()
                tick.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * d * 0.43, y: c.y + CGFloat(sin(a)) * d * 0.43))
                tick.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * d * 0.5, y: c.y + CGFloat(sin(a)) * d * 0.5))
                ctx.stroke(tick, with: .color(KitchenPalette.contact.color.opacity(0.22)), lineWidth: 0.6)
            }
            ctx.fill(ellipse(c, d * 0.82, d * 0.82), with: .radialGradient(
                Gradient(colors: [metal.mixed(with: KitchenPalette.chalk, amount: 0.55).color, metal.color]),
                center: CGPoint(x: c.x - d * 0.15, y: c.y - d * 0.18), startRadius: 0, endRadius: d * 0.5))
            ctx.stroke(ellipse(c, d * 0.82, d * 0.82), with: .color(metal.mixed(with: KitchenPalette.contact, amount: 0.35).color.opacity(0.7)),
                       lineWidth: 0.7)
        }
        .overlay {
            Text(label)
                .font(.system(size: diameter * (kind == .dealer ? 0.5 : 0.38), weight: .heavy, design: .rounded))
                .foregroundStyle(HoldEmLook.ink.color)
                .offset(y: -1)
        }
        .frame(width: diameter + 3, height: diameter + 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
    }

    private var label: String {
        switch kind {
        case .dealer: return "D"
        case .smallBlind: return "SB"
        case .bigBlind: return "BB"
        }
    }

    private var spoken: String {
        switch kind {
        case .dealer: return "Dealer"
        case .smallBlind: return "Small blind"
        case .bigBlind: return "Big blind"
        }
    }
}

// MARK: - Placemats

/// A woven placemat: cream cotton with fine rows, a hem band in the player's colour and a soft shadow on the cloth.
/// `drain` (0...1) is how much of the band is left: on a timed turn it runs down like a clock round the mat.
struct PlacematBackground: View {
    let band: Color
    var bandWidth: CGFloat = 3
    var drain: Double = 1
    var radius: CGFloat = 12

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill(HoldEmLook.placemat.color)
            Canvas { ctx, size in
                var rows = Path()
                var y: CGFloat = 2
                while y < size.height { rows.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.7)); y += 2.6 }
                ctx.fill(rows, with: .color(HoldEmLook.placematWeave.color.opacity(0.35)))
            }
            .clipShape(shape)
            // The track the band runs in, then the band itself, running from 12 o'clock round clockwise.
            PlacematBand(radius: max(4, radius - 4))
                .stroke(band.opacity(0.18), lineWidth: bandWidth)
                .padding(4)
            PlacematBand(radius: max(4, radius - 4))
                .trim(from: 0, to: max(0, min(1, drain)))
                .stroke(band, style: StrokeStyle(lineWidth: bandWidth, lineCap: drain < 1 ? .round : .butt))
                .padding(4)
        }
        .overlay { shape.strokeBorder(HoldEmLook.placematWeave.mixed(with: KitchenPalette.contact, amount: 0.15).color.opacity(0.7), lineWidth: 0.8) }
        .shadow(color: HoldEmLook.contact.color.opacity(0.22), radius: 2.5, x: 0, y: 2)
        .accessibilityHidden(true)
    }
}
/// A rounded rectangle traced clockwise from the middle of its top edge, so a trimmed band reads like a clock.
struct PlacematBand: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r,
                 startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r,
                 startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}
#endif
