#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// The three tables (Warm Kitchen art direction): the wooden table round the cloth, each theme's cloth, and the
// clutter drawn top-down as crockery, glass, wood and card. Every piece of cover shares one cue so it reads as
// solid at a glance: a warm contact shadow down and to the right and a darker outline. Colours come from
// `KitchenPalette`; players own the saturated colours, so props stay cream, wood, steel and pastel glaze.

/// Fixed colours of the table pieces (a table looks the same day or night).
enum TablePaint {
    static let wood = KitchenPalette.woodLight.color
    static let woodGrain = KitchenPalette.woodDark.color.opacity(0.22)
    static let woodEdge = KitchenPalette.woodDark.color
    static let shadow = KitchenPalette.contact.color.opacity(0.22)
    static let outline = KitchenPalette.contact.color.opacity(0.5)
    static let ceramic = KitchenPalette.ceramic.color
    static let stoneware = KitchenPalette.stoneware.color
    static let chalk = KitchenPalette.chalk.color
    static let steel = KitchenPalette.steel.color
    static let steelDark = KitchenPalette.steelBrushed.color
    static let glass = KitchenPalette.glass.color
    static let crust = KitchenPalette.crust.color
    static let cookie = KitchenPalette.cookie.color
    static let tomato = KitchenPalette.tomato.color
    static let leaf = KitchenPalette.leaf.color
    static let butter = KitchenPalette.butter.color
    static let chocolate = KitchenPalette.chocolate.color
    static let syrup = KitchenPalette.syrup.color
    static let rubber = KitchenPalette.rubber.color
    static let rawWood = KitchenPalette.woodRaw.color
    static func glaze(_ k: Int) -> Color { KitchenPalette.glazes[((k % 4) + 4) % 4].color }

    /// Each theme's cloth: base, check colour and strength (0 = no checks), check size.
    static func cloth(_ theme: PerkDuel.TableTheme) -> (base: Color, check: Color, opacity: Double, cell: Double) {
        switch theme {
        case .breakfast:
            return (KitchenPalette.linen.color, KitchenPalette.ginghamBlue.color, KitchenPalette.ginghamOpacity2D, 24)
        case .picnic:
            return (KitchenPalette.linen.color, KitchenPalette.ginghamRed.color, 0.13, 36)
        case .party:
            return (KitchenPalette.linen.mixed(with: KitchenPalette.glazes[2], amount: 0.14).color, .clear, 0, 0)
        }
    }
}

extension DuelRenderer {
    // MARK: The table

    /// The wooden table under everything in `visible` (table units), with a soft grain.
    static func drawWood(_ ctx: inout GraphicsContext, visible: AABB) {
        let rect = CGRect(x: visible.min.x, y: visible.min.y, width: visible.max.x - visible.min.x,
                          height: visible.max.y - visible.min.y)
        ctx.fill(Path(rect), with: .color(TablePaint.wood))
        var grain = Path()
        var y = (visible.min.y / 18).rounded(.down) * 18
        while y < visible.max.y {
            let wobble = sin(y * 0.37) * 3
            grain.move(to: CGPoint(x: rect.minX, y: y + wobble))
            grain.addCurve(to: CGPoint(x: rect.maxX, y: y - wobble),
                           control1: CGPoint(x: rect.minX + rect.width * 0.33, y: y + wobble * 2),
                           control2: CGPoint(x: rect.minX + rect.width * 0.66, y: y - wobble * 2))
            y += 18
        }
        ctx.stroke(grain, with: .color(TablePaint.woodGrain), lineWidth: 1.2)
    }

    /// The cloth for this round's table, drawn only where it is on screen.
    static func drawCloth(_ ctx: inout GraphicsContext, arena: PerkDuel.Arena, theme: PerkDuel.TableTheme,
                          visible: AABB) {
        let w = arena.width, h = arena.height
        let table = CGRect(x: 0, y: 0, width: w, height: h)
        // The cloth's own shadow on the wood, then the cloth.
        ctx.fill(Path(roundedRect: table.offsetBy(dx: 2, dy: 5), cornerRadius: 10), with: .color(TablePaint.shadow))
        let paint = TablePaint.cloth(theme)
        ctx.fill(Path(roundedRect: table, cornerRadius: 10), with: .color(paint.base))
        let x0 = max(0, visible.min.x), x1 = min(w, visible.max.x)
        let y0 = max(0, visible.min.y), y1 = min(h, visible.max.y)
        guard x1 > x0, y1 > y0 else { return }
        if paint.opacity > 0 {
            // Gingham: two sets of see-through bands; where they cross the check is darker.
            let band = paint.cell
            var stripes = Path()
            var x = (x0 / (band * 2)).rounded(.down) * band * 2
            while x < x1 {
                stripes.addRect(CGRect(x: x, y: y0, width: min(band, w - x), height: y1 - y0))
                x += band * 2
            }
            var y = (y0 / (band * 2)).rounded(.down) * band * 2
            while y < y1 {
                stripes.addRect(CGRect(x: x0, y: y, width: x1 - x0, height: min(band, h - y)))
                y += band * 2
            }
            ctx.fill(stripes, with: .color(paint.check.opacity(paint.opacity)))
        }
        switch theme {
        case .breakfast:
            // A pressed fold down the middle of a laundered cloth.
            var fold = Path()
            fold.move(to: CGPoint(x: w / 2, y: 6))
            fold.addLine(to: CGPoint(x: w / 2, y: h - 6))
            ctx.stroke(fold, with: .color(.white.opacity(0.35)), lineWidth: 2)
        case .picnic:
            // A blanket: a stitched hem and short fringe on the two short ends.
            ctx.stroke(Path(roundedRect: table.insetBy(dx: 9, dy: 9), cornerRadius: 6),
                       with: .color(KitchenPalette.ginghamRed.color.opacity(0.35)),
                       style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            var fringe = Path()
            for y in stride(from: 6.0, to: h - 4, by: 7) {
                fringe.move(to: CGPoint(x: 0, y: y)); fringe.addLine(to: CGPoint(x: -7, y: y + 1))
                fringe.move(to: CGPoint(x: w, y: y)); fringe.addLine(to: CGPoint(x: w + 7, y: y + 1))
            }
            ctx.stroke(fringe, with: .color(KitchenPalette.linen.color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        case .party:
            // Two pastel bands round the hem, like a party tablecloth's border.
            ctx.stroke(Path(roundedRect: table.insetBy(dx: 12, dy: 12), cornerRadius: 6),
                       with: .color(TablePaint.glaze(0).opacity(0.55)), lineWidth: 4)
            ctx.stroke(Path(roundedRect: table.insetBy(dx: 20, dy: 20), cornerRadius: 4),
                       with: .color(TablePaint.glaze(3).opacity(0.55)), lineWidth: 2)
        }
        // A soft hem line so the cloth's edge reads against the wood.
        ctx.stroke(Path(roundedRect: table.insetBy(dx: 1, dy: 1), cornerRadius: 10),
                   with: .color(KitchenPalette.contact.color.opacity(0.18)), lineWidth: 2)
    }

    // MARK: Props

    /// One piece of clutter, top-down: contact shadow, the piece, then a darker outline (the "this is solid" cue).
    static func drawObstacle(_ ctx: inout GraphicsContext, _ o: PerkDuel.Obstacle) {
        let c = o.center
        let variety = Int((c.x * 0.37 + c.y * 0.61).rounded())
        if o.isCircle && !o.isCapsule {
            let r = o.radius
            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: rect.offsetBy(dx: 3, dy: 5)), with: .color(TablePaint.shadow))
            drawRoundProp(&ctx, o.kind, c, r, rect, variety: variety)
            ctx.stroke(Path(ellipseIn: rect), with: .color(TablePaint.outline), lineWidth: 1.5)
        } else if !o.isCapsule {
            let rect = CGRect(x: c.x - o.half.x, y: c.y - o.half.y, width: o.half.x * 2, height: o.half.y * 2)
            let corner = min(4, min(o.half.x, o.half.y) * 0.4)
            ctx.fill(Path(roundedRect: rect.offsetBy(dx: 3, dy: 5), cornerRadius: corner), with: .color(TablePaint.shadow))
            drawBoxProp(&ctx, o.kind, rect, variety: variety)
            ctx.stroke(Path(roundedRect: rect, cornerRadius: corner), with: .color(TablePaint.outline), lineWidth: 1.5)
        }
    }

    private static func disc(_ c: Vec2, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    /// A white crescent on the top-left of a round glazed piece.
    private static func gloss(_ ctx: inout GraphicsContext, _ c: Vec2, _ r: Double, strength: Double = 0.45) {
        var g = ctx
        g.clip(to: disc(c, r))
        g.fill(disc(c + Vec2(-r * 0.35, -r * 0.4), r * 0.55), with: .color(.white.opacity(strength)))
    }

    private static func drawRoundProp(_ ctx: inout GraphicsContext, _ kind: PerkDuel.ObstacleKind, _ c: Vec2,
                                      _ r: Double, _ rect: CGRect, variety: Int) {
        switch kind {
        case .plateStack:
            // A few plates, the lower ones peeking out, with a glazed rim.
            ctx.fill(disc(c + Vec2(2, 2.5), r), with: .color(TablePaint.stoneware))
            ctx.fill(disc(c, r), with: .color(TablePaint.ceramic))
            ctx.stroke(disc(c, r - 3), with: .color(TablePaint.glaze(variety + 1).opacity(0.85)), lineWidth: 2.5)
            ctx.stroke(disc(c, r * 0.55), with: .color(TablePaint.stoneware), lineWidth: 1.2)
            gloss(&ctx, c, r, strength: 0.35)
        case .glass:
            // A tumbler: clear glass, a disc of lemonade, a bright rim.
            ctx.fill(disc(c, r), with: .color(TablePaint.glass.opacity(0.9)))
            ctx.fill(disc(c, r * 0.72), with: .color(TablePaint.glaze(variety).opacity(0.55)))
            ctx.stroke(disc(c, r - 1), with: .color(.white.opacity(0.95)), lineWidth: 1.5)
            gloss(&ctx, c, r, strength: 0.55)
        case .cakeStand:
            // A cake on a stand: the stand's rim, frosting, a ring of berries and a few candles.
            ctx.fill(disc(c, r), with: .color(TablePaint.ceramic))
            ctx.stroke(disc(c, r - 2.5), with: .color(TablePaint.glaze(2)), lineWidth: 2)
            let cake = r * 0.78
            ctx.fill(disc(c, cake), with: .color(TablePaint.chalk))
            ctx.stroke(disc(c, cake * 0.82), with: .color(TablePaint.glaze(2).opacity(0.8)),
                       style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [4, 4]))
            for k in 0..<10 {
                let p = c + Vec2(angle: Double(k) * .pi / 5, length: cake * 0.93)
                ctx.fill(disc(p, 2.4), with: .color(TablePaint.tomato))
            }
            for k in 0..<5 {
                let p = c + Vec2(angle: Double(k) * 2 * .pi / 5 - .pi / 2, length: cake * 0.4)
                ctx.fill(disc(p, 2.2), with: .color(TablePaint.glaze(k)))
                ctx.fill(disc(p + Vec2(0, -1.5), 1.1), with: .color(TablePaint.butter))
            }
        case .teapot:
            // Spout to the right, handle to the left, lid and knob on top.
            var spout = Path()
            spout.move(to: (c + Vec2(r * 0.7, -r * 0.2)).cgPoint)
            spout.addLine(to: (c + Vec2(r * 1.35, -r * 0.35)).cgPoint)
            ctx.stroke(spout, with: .color(TablePaint.glaze(1)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            ctx.stroke(disc(c + Vec2(-r * 1.0, 0), r * 0.35), with: .color(TablePaint.glaze(1)), lineWidth: 3.5)
            ctx.fill(disc(c, r), with: .color(TablePaint.glaze(1)))
            ctx.stroke(disc(c, r * 0.55), with: .color(.white.opacity(0.6)), lineWidth: 1.5)
            ctx.fill(disc(c, r * 0.2), with: .color(TablePaint.ceramic))
            gloss(&ctx, c, r)
        case .jamJar:
            ctx.fill(disc(c, r), with: .color(TablePaint.syrup.opacity(0.85)))
            ctx.fill(disc(c, r * 0.8), with: .color(TablePaint.tomato))
            // A checked lid cover.
            var checks = Path()
            for k in stride(from: -r, through: r, by: r / 2) {
                checks.addRect(CGRect(x: c.x + k, y: c.y - r, width: r / 4, height: r * 2))
            }
            var lid = ctx
            lid.clip(to: disc(c, r * 0.8))
            lid.fill(checks, with: .color(TablePaint.chalk.opacity(0.4)))
            ctx.stroke(disc(c, r * 0.8), with: .color(TablePaint.chalk.opacity(0.8)), lineWidth: 1)
        case .flask:
            ctx.fill(disc(c, r), with: .color(TablePaint.steel))
            ctx.stroke(disc(c, r * 0.72), with: .color(TablePaint.steelDark), lineWidth: 2)
            ctx.fill(disc(c, r * 0.5), with: .color(TablePaint.glaze(3)))
            gloss(&ctx, c, r, strength: 0.6)
        case .jug:
            var spout = Path()
            spout.move(to: (c + Vec2(r * 0.6, -r * 0.55)).cgPoint)
            spout.addLine(to: (c + Vec2(r * 1.25, -r * 0.2)).cgPoint)
            spout.addLine(to: (c + Vec2(r * 0.8, r * 0.1)).cgPoint)
            spout.closeSubpath()
            ctx.fill(spout, with: .color(TablePaint.ceramic))
            ctx.stroke(disc(c + Vec2(-r * 0.95, 0), r * 0.38), with: .color(TablePaint.ceramic), lineWidth: 4)
            ctx.fill(disc(c, r), with: .color(TablePaint.ceramic))
            ctx.stroke(disc(c, r * 0.82), with: .color(TablePaint.glaze(1)), lineWidth: 2.5)
            ctx.fill(disc(c, r * 0.6), with: .color(TablePaint.butter.opacity(0.75)))
            gloss(&ctx, c, r, strength: 0.35)
        case .saltShaker:
            ctx.fill(disc(c, r), with: .color(TablePaint.chalk))
            ctx.stroke(disc(c, r * 0.75), with: .color(TablePaint.steel), lineWidth: 1.5)
            for k in 0..<5 {
                ctx.fill(disc(c + Vec2(angle: Double(k) * 2 * .pi / 5, length: r * 0.4), 1.1),
                         with: .color(TablePaint.steelDark))
            }
        case .pepperMill:
            ctx.fill(disc(c, r), with: .color(TablePaint.woodEdge))
            ctx.fill(disc(c, r * 0.5), with: .color(TablePaint.steel))
            gloss(&ctx, c, r, strength: 0.25)
        case .mug:
            ctx.stroke(disc(c + Vec2(r * 1.0, 0), r * 0.38), with: .color(TablePaint.glaze(variety)), lineWidth: 4)
            ctx.fill(disc(c, r), with: .color(TablePaint.glaze(variety)))
            ctx.fill(disc(c, r - 3.5), with: .color(TablePaint.chocolate))
            ctx.fill(disc(c + Vec2(-r * 0.2, -r * 0.2), r * 0.25), with: .color(TablePaint.cookie.opacity(0.45)))
        case .sugarBowl:
            ctx.fill(disc(c, r), with: .color(TablePaint.glaze(1)))
            ctx.fill(disc(c, r - 3), with: .color(TablePaint.chalk))
            gloss(&ctx, c, r, strength: 0.3)
        default:
            ctx.fill(disc(c, r), with: .color(TablePaint.stoneware))
        }
    }

    private static func drawBoxProp(_ ctx: inout GraphicsContext, _ kind: PerkDuel.ObstacleKind, _ rect: CGRect,
                                    variety: Int) {
        let corner = min(4, min(rect.width, rect.height) * 0.2)
        let shape = Path(roundedRect: rect, cornerRadius: corner)
        switch kind {
        case .cerealBox:
            // The top of a box: card in butter with a tomato band and an open flap line.
            ctx.fill(shape, with: .color(TablePaint.butter))
            let long = rect.height > rect.width
            let band = long ? rect.insetBy(dx: 0, dy: rect.height * 0.32) : rect.insetBy(dx: rect.width * 0.32, dy: 0)
            ctx.fill(Path(band), with: .color(TablePaint.tomato.opacity(0.85)))
            var flap = Path()
            if long {
                flap.move(to: CGPoint(x: rect.midX, y: rect.minY + 3)); flap.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 3))
            } else {
                flap.move(to: CGPoint(x: rect.minX + 3, y: rect.midY)); flap.addLine(to: CGPoint(x: rect.maxX - 3, y: rect.midY))
            }
            ctx.stroke(flap, with: .color(TablePaint.crust), lineWidth: 1.5)
        case .butterDish:
            ctx.fill(Path(roundedRect: rect.insetBy(dx: -5, dy: -5), cornerRadius: 9), with: .color(TablePaint.ceramic))
            ctx.stroke(Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 7),
                       with: .color(TablePaint.glaze(1).opacity(0.7)), lineWidth: 1.5)
            ctx.fill(shape, with: .color(TablePaint.butter))
            ctx.fill(Path(rect.insetBy(dx: rect.width * 0.1, dy: rect.height * 0.25).offsetBy(dx: 0, dy: -rect.height * 0.12)),
                     with: .color(.white.opacity(0.3)))
        case .juiceCarton:
            ctx.fill(shape, with: .color(KitchenPalette.cardStock.color))
            ctx.fill(Path(rect.insetBy(dx: 0, dy: rect.height * 0.32)), with: .color(TablePaint.leaf))
            ctx.fill(Path(ellipseIn: CGRect(x: rect.midX - 3, y: rect.minY + 3, width: 6, height: 6)),
                     with: .color(TablePaint.tomato))
        case .napkinHolder:
            ctx.fill(shape, with: .color(TablePaint.wood))
            let napkins = rect.width < rect.height ? rect.insetBy(dx: rect.width * 0.3, dy: 3)
                                                   : rect.insetBy(dx: 3, dy: rect.height * 0.3)
            ctx.fill(Path(napkins), with: .color(TablePaint.chalk))
        case .toastRack:
            // Steel rails with slices of toast standing across them.
            ctx.fill(shape, with: .color(TablePaint.steel))
            let slices = 4
            for k in 0..<slices {
                let w = rect.width / Double(slices)
                let slice = CGRect(x: rect.minX + w * Double(k) + w * 0.18, y: rect.minY - 3, width: w * 0.64,
                                   height: rect.height + 6)
                ctx.fill(Path(roundedRect: slice, cornerRadius: 2.5), with: .color(TablePaint.crust))
                ctx.fill(Path(roundedRect: slice.insetBy(dx: 1.6, dy: 2), cornerRadius: 2), with: .color(TablePaint.cookie))
            }
        case .picnicBasket:
            // Woven wicker, a lid seam and the handle across.
            ctx.fill(shape, with: .color(TablePaint.crust))
            var weave = Path()
            for x in stride(from: rect.minX + 6, to: rect.maxX, by: 6) {
                weave.move(to: CGPoint(x: x, y: rect.minY + 2)); weave.addLine(to: CGPoint(x: x, y: rect.maxY - 2))
            }
            for y in stride(from: rect.minY + 6, to: rect.maxY, by: 6) {
                weave.move(to: CGPoint(x: rect.minX + 2, y: y)); weave.addLine(to: CGPoint(x: rect.maxX - 2, y: y))
            }
            ctx.stroke(weave, with: .color(TablePaint.woodEdge.opacity(0.3)), lineWidth: 1)
            var seam = Path()
            seam.move(to: CGPoint(x: rect.midX, y: rect.minY + 2)); seam.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 2))
            ctx.stroke(seam, with: .color(TablePaint.woodEdge.opacity(0.6)), lineWidth: 2)
            var handle = Path()
            handle.move(to: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.midY))
            handle.addQuadCurve(to: CGPoint(x: rect.maxX - rect.width * 0.2, y: rect.midY),
                                control: CGPoint(x: rect.midX, y: rect.midY - rect.height * 0.55))
            ctx.stroke(handle, with: .color(TablePaint.woodEdge), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            // A gingham cloth peeking out of the lid.
            ctx.fill(Path(CGRect(x: rect.midX - 5, y: rect.maxY - 6, width: 10, height: 5)),
                     with: .color(KitchenPalette.ginghamRed.color.opacity(0.7)))
        case .giftBox:
            ctx.fill(shape, with: .color(TablePaint.glaze(variety)))
            let ribbon = variety.isMultiple(of: 2) ? TablePaint.tomato : TablePaint.chalk
            ctx.fill(Path(CGRect(x: rect.midX - 2.5, y: rect.minY, width: 5, height: rect.height)), with: .color(ribbon))
            ctx.fill(Path(CGRect(x: rect.minX, y: rect.midY - 2.5, width: rect.width, height: 5)), with: .color(ribbon))
            let bow = min(rect.width, rect.height) * 0.22
            ctx.fill(Path(ellipseIn: CGRect(x: rect.midX - bow * 1.9, y: rect.midY - bow * 0.6, width: bow * 1.8, height: bow * 1.2)),
                     with: .color(ribbon))
            ctx.fill(Path(ellipseIn: CGRect(x: rect.midX + bow * 0.1, y: rect.midY - bow * 0.6, width: bow * 1.8, height: bow * 1.2)),
                     with: .color(ribbon))
            ctx.fill(Path(ellipseIn: CGRect(x: rect.midX - 3, y: rect.midY - 3, width: 6, height: 6)),
                     with: .color(TablePaint.outline))
        default:
            ctx.fill(shape, with: .color(TablePaint.stoneware))
        }
        // Box tops catch the window light along their top edge.
        ctx.fill(Path(CGRect(x: rect.minX + 2, y: rect.minY + 1, width: rect.width - 4, height: 1.5)),
                 with: .color(.white.opacity(0.4)))
    }

    // MARK: Paint on the cloth

    /// The splats left where peas burst: soft blobs in the shooter's colour with a few droplets, fading out.
    static func drawStains(_ ctx: inout GraphicsContext, _ stains: [DuelStains.Stain], colors: [Int: Color],
                           time: Double, visible: AABB) {
        for s in stains {
            let a = DuelStains.opacity(s, at: time)
            guard a > 0.01 else { continue }
            let p = s.position
            guard p.x > visible.min.x - 30, p.x < visible.max.x + 30, p.y > visible.min.y - 30, p.y < visible.max.y + 30
            else { continue }
            let color = (s.seat.flatMap { colors[$0] } ?? DuelColors.pea).opacity(0.5 * a)
            var blob = Path()
            let lobes = 7
            for k in 0...lobes {
                let ang = Double(k) / Double(lobes) * 2 * .pi
                let wob = 0.75 + 0.3 * Double((s.seed >> (k % 12)) & 3) / 3
                let q = p + Vec2(angle: ang + Double(s.seed % 7) * 0.3, length: s.size * wob)
                if k == 0 { blob.move(to: q.cgPoint) } else { blob.addLine(to: q.cgPoint) }
            }
            blob.closeSubpath()
            ctx.fill(blob, with: .color(color))
            ctx.fill(disc(p, s.size * 0.45), with: .color(color))
            for k in 0..<3 {
                let ang = Double((s.seed >> (k * 3)) & 31) / 31 * 2 * .pi
                let q = p + Vec2(angle: ang, length: s.size * (1.35 + 0.25 * Double(k)))
                ctx.fill(disc(q, max(1.2, s.size * 0.14)), with: .color(color))
            }
        }
    }
}
#endif
