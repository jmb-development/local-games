#if canImport(CoreGraphics)
import CoreGraphics
import Foundation
import AppUI

/// The Midnight Snack Cup's road surfaces drawn with depth, as `RaceSceneSurfaces` draws the others: a frosted
/// fridge shelf, packed freezer snow, a pool of spilled milk and a field of spilled cereal. Plain CoreGraphics (no
/// UIKit), so the same drawing runs in the unit tests on a Mac, where they check every pattern tiles without a
/// seam (`RaceSurfacePatternsTests`).
///
/// Each one is meant to read from the chase camera as what it is, not as a tint: frost has crystals and rime with
/// the shelf's moulded ribs under it, snow has granules, footprint-sized hollows and sparkle, milk has ripple rings
/// and a skin of light, cereal is a heap of flakes and rings, each lit on one side with a shadow on the other.
/// Every mark is drawn wrapped round the tile's edges, so the texture repeats with no seam.
enum RaceSurfacePatterns {
    /// The looks drawn here.
    static let looks: [RaceScene.Surface.Look] = [.frost, .snow, .milk, .cereal]

    /// The colour each is drawn on (what `RaceSceneKit.colour` returns for it).
    static func base(_ look: RaceScene.Surface.Look) -> HexColor {
        switch look {
        case .frost: return HexColor(0xDCE8F2)
        case .snow: return HexColor(0xEDF2F7)
        case .milk: return HexColor(0xF5F2EA)
        case .cereal: return HexColor(0xD6A05A)
        default: return HexColor(0xCCCCCC)
        }
    }

    /// Draws `look` over a square `s` points across in `ctx` (already filled with `base`). Returns false for a
    /// look this doesn't draw.
    @discardableResult
    static func draw(_ look: RaceScene.Surface.Look, in ctx: CGContext, size s: CGFloat, base: HexColor) -> Bool {
        var pen = Pen(ctx: ctx, s: s, seed: UInt32(truncatingIfNeeded: 0x7A3D_11C5 &+ look.rawValue &* 104_729))
        switch look {
        case .frost: frost(&pen, base)
        case .snow: snow(&pen, base)
        case .milk: milk(&pen, base)
        case .cereal: cereal(&pen, base)
        default: return false
        }
        return true
    }

    /// The whole texture as an RGBA bitmap context `pixels` across (filled with the base, then drawn), or nil.
    static func image(_ look: RaceScene.Surface.Look, pixels: Int, base: HexColor? = nil) -> CGContext? {
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let colour = base ?? self.base(look)
        let s = CGFloat(pixels)
        ctx.setFillColor(cg(colour))
        ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        draw(look, in: ctx, size: s, base: colour)
        return ctx
    }

    // MARK: Frost

    /// A frosted fridge shelf: cold white plastic with faint moulded ribs across it, big soft patches of rime
    /// (whiter, thicker frost), clusters of six-armed frost crystals with little side branches, and fine
    /// sparkle where the light catches the ice.
    private static func frost(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        let ice = base.mixed(with: HexColor(0xFFFFFF), amount: 0.75)
        let cold = base.mixed(with: HexColor(0x7C9CC0), amount: 0.35)
        // The shelf's moulded ribs, across the road: a light edge and its shadow.
        let ribs = 8
        for k in 0..<ribs {
            let x = s * (CGFloat(k) + 0.5) / CGFloat(ribs)
            pen.fillRect(CGRect(x: x, y: 0, width: s * 0.012, height: s), colour: ice, alpha: 0.2)
            pen.fillRect(CGRect(x: x + s * 0.012, y: 0, width: s * 0.008, height: s), colour: cold, alpha: 0.14)
        }
        pen.mottle(light: ice, dark: cold, count: 18, alpha: 0.5, size: 0.08...0.22)
        // Rime: soft heaps of thick white frost.
        for _ in 0..<22 {
            let p = pen.point()
            pen.blotch(p, r: pen.range(0.04, 0.09) * s, colour: ice, alpha: 0.55, stretch: pen.range(0.7, 1.6))
        }
        // Crystals: six arms, each with two side branches, a soft blue shade beside each arm.
        for _ in 0..<40 {
            let c = pen.point()
            let r = pen.range(0.02, 0.055) * s
            let turn = pen.range(0, .pi / 3)
            let alpha = pen.range(0.5, 0.9)
            for arm in 0..<6 {
                let a = turn + CGFloat(arm) * .pi / 3
                let tip = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                pen.line(CGPoint(x: c.x + 1.2, y: c.y + 1.2), CGPoint(x: tip.x + 1.2, y: tip.y + 1.2), colour: cold,
                         alpha: alpha * 0.6, width: 1.8)
                pen.line(c, tip, colour: HexColor(0xFFFFFF), alpha: alpha, width: 1.6)
                for side in [-1.0, 1.0] as [CGFloat] {
                    let mid = CGPoint(x: c.x + cos(a) * r * 0.55, y: c.y + sin(a) * r * 0.55)
                    let b = a + side * 0.75
                    pen.line(mid, CGPoint(x: mid.x + cos(b) * r * 0.32, y: mid.y + sin(b) * r * 0.32),
                             colour: HexColor(0xFFFFFF), alpha: alpha * 0.85, width: 1.2)
                }
            }
        }
        // Feathers of frost: short curving strokes with fine barbs, as frost grows over a cold surface.
        for _ in 0..<26 {
            var p = pen.point()
            var a = pen.range(0, 2 * .pi)
            for _ in 0..<7 {
                let step = pen.range(0.012, 0.022) * s
                let q = CGPoint(x: p.x + cos(a) * step, y: p.y + sin(a) * step)
                pen.line(p, q, colour: ice, alpha: 0.55, width: 1.3)
                for side in [-1.0, 1.0] as [CGFloat] {
                    let b = a + side * 1.0
                    pen.line(q, CGPoint(x: q.x + cos(b) * step * 0.45, y: q.y + sin(b) * step * 0.45), colour: ice,
                             alpha: 0.4, width: 0.8)
                }
                p = q
                a += pen.range(-0.35, 0.35)
            }
        }
        // Sparkle.
        for _ in 0..<260 {
            let r = pen.range(0.6, 1.5)
            pen.dot(pen.point(), w: r, h: r, colour: HexColor(0xFFFFFF), alpha: pen.range(0.5, 0.95))
        }
    }

    // MARK: Snow

    /// Packed freezer snow: big soft drifts of light and blue shade, shallow hollows (each with a lit rim on one
    /// side and its shadow on the other), granules of every size and fine sparkle.
    private static func snow(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        let lit = base.mixed(with: HexColor(0xFFFFFF), amount: 0.8)
        let shade = base.mixed(with: HexColor(0x7F98BC), amount: 0.6)
        pen.mottle(light: lit, dark: shade, count: 22, alpha: 0.6, size: 0.08...0.24, stretch: 1.4)
        // Hollows packed into it: shadow toward the top-left, lit rim toward the bottom-right.
        for _ in 0..<40 {
            let p = pen.point()
            let r = pen.range(0.02, 0.05) * s
            pen.blotch(CGPoint(x: p.x - r * 0.25, y: p.y - r * 0.25), r: r, colour: shade, alpha: 0.6)
            pen.blotch(CGPoint(x: p.x + r * 0.45, y: p.y + r * 0.45), r: r * 0.7, colour: lit, alpha: 0.45)
        }
        // Granules: a light top and a shaded foot.
        for _ in 0..<900 {
            let p = pen.point()
            let r = pen.range(0.8, 2.6)
            pen.dot(CGPoint(x: p.x + r * 0.3, y: p.y + r * 0.3), w: r, h: r * 0.6, colour: shade, alpha: 0.22)
            pen.dot(p, w: r, h: r, colour: lit, alpha: pen.range(0.4, 0.8))
        }
        for _ in 0..<220 {
            let r = pen.range(0.6, 1.3)
            pen.dot(pen.point(), w: r, h: r, colour: HexColor(0xFFFFFF), alpha: 0.95)
        }
    }

    // MARK: Milk

    /// A pool of spilled milk: a creamy body with soft thicker and thinner patches, rings of ripples (each a
    /// bright crest with a faint shade inside it), long streaks of light across the top, and a few bubbles.
    private static func milk(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        let cream = base.mixed(with: HexColor(0xF2E2C4), amount: 0.4)
        let shade = base.mixed(with: HexColor(0x9AAAC0), amount: 0.55)
        let shine = HexColor(0xFFFFFF)
        pen.mottle(light: shine, dark: cream, count: 16, alpha: 0.5, size: 0.1...0.26, stretch: 1.6)
        pen.mottle(light: cream, dark: shade, count: 10, alpha: 0.35, size: 0.06...0.16, stretch: 1.2)
        // Ripples: sets of rings round where drips landed.
        for _ in 0..<5 {
            let c = pen.point()
            let rings = 3 + Int(pen.range(0, 2))
            var r = pen.range(0.015, 0.03) * s
            let gap = pen.range(0.035, 0.055) * s
            let squash = pen.range(0.75, 1)
            for k in 0..<rings {
                let fade = 1 - CGFloat(k) / CGFloat(rings + 1)
                pen.ellipseRing(CGPoint(x: c.x, y: c.y + 2), rx: r, ry: r * squash, colour: shade, alpha: 0.4 * fade,
                                width: 4)
                pen.ellipseRing(c, rx: r, ry: r * squash, colour: shine, alpha: 0.75 * fade, width: 2.4)
                r += gap
            }
        }
        // Long streaks of reflected light.
        for _ in 0..<40 {
            let a = pen.point()
            let length = pen.range(0.06, 0.2) * s
            pen.line(a, CGPoint(x: a.x + length, y: a.y + pen.range(-3, 3)), colour: shine, alpha: pen.range(0.25, 0.5),
                     width: pen.range(1, 2.4))
        }
        // A few bubbles.
        for _ in 0..<30 {
            let p = pen.point()
            let r = pen.range(1.2, 3.2)
            pen.ring(p, r: r, colour: shade, alpha: 0.35, width: 0.8)
            pen.dot(CGPoint(x: p.x - r * 0.3, y: p.y - r * 0.3), w: r * 0.6, h: r * 0.6, colour: shine, alpha: 0.85)
        }
    }

    // MARK: Cereal

    /// Spilled cereal: a deep heap of curled flakes in toasted tones (each lit on one edge with a darker rim
    /// and a shadow beside it), oat rings scattered among them, and crumbs in the gaps.
    private static func cereal(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        let toasted = base.mixed(with: HexColor(0x8A4E1E), amount: 0.4)
        let pale = base.mixed(with: HexColor(0xF6DFA8), amount: 0.45)
        let gap = base.mixed(with: HexColor(0x5A3418), amount: 0.55)
        pen.fill(gap, alpha: 0.55)
        pen.mottle(light: pale, dark: toasted, count: 12, alpha: 0.25, size: 0.1...0.24)
        // Flakes: irregular curled shapes, three layers deep.
        for layer in 0..<3 {
            for _ in 0..<(330 - layer * 60) {
                let c = pen.point()
                let r = pen.range(0.026, 0.05) * s
                let tone = base.mixed(with: pen.next() < 0.5 ? toasted : pale, amount: Double(pen.range(0.05, 0.45)))
                let corners = (0..<6).map { k -> CGPoint in
                    let a = CGFloat(k) / 6 * 2 * .pi + pen.range(-0.35, 0.35)
                    let d = r * pen.range(0.65, 1)
                    return CGPoint(x: cos(a) * d, y: sin(a) * d * 0.8)
                }
                pen.polygon(c, corners.map { CGPoint(x: $0.x + 1.6, y: $0.y + 1.6) }, colour: gap, alpha: 0.45)
                pen.polygon(c, corners, colour: tone, alpha: 1)
                // The curl: a lit crest across it and a toasted rim.
                pen.line(CGPoint(x: c.x - r * 0.5, y: c.y - r * 0.2), CGPoint(x: c.x + r * 0.4, y: c.y - r * 0.35),
                         colour: pale.mixed(with: HexColor(0xFFFFFF), amount: 0.3), alpha: 0.7, width: 1.4)
                pen.outline(c, corners, colour: toasted, alpha: 0.6, width: 0.9)
            }
        }
        // Oat rings: a ring with a hole, lit on top.
        for _ in 0..<70 {
            let c = pen.point()
            let r = pen.range(0.016, 0.024) * s
            let tone = HexColor(0xE2C48C).mixed(with: toasted, amount: Double(pen.range(0, 0.3)))
            pen.ring(CGPoint(x: c.x + 1.2, y: c.y + 1.2), r: r, colour: gap, alpha: 0.45, width: r * 0.7)
            pen.ring(c, r: r, colour: tone, alpha: 1, width: r * 0.85)
            pen.ring(CGPoint(x: c.x - 0.6, y: c.y - 0.6), r: r * 1.05, colour: pale, alpha: 0.55, width: r * 0.2)
        }
        // Crumbs.
        for _ in 0..<260 {
            let r = pen.range(0.8, 2)
            pen.dot(pen.point(), w: r, h: r, colour: pen.next() < 0.5 ? toasted : pale, alpha: 0.75)
        }
    }

    // MARK: Drawing

    static func cg(_ c: HexColor, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: alpha)
    }

    /// A seeded pen whose every mark wraps round the tile's edges (drawn again one tile over wherever it would
    /// cross one), so the texture tiles exactly.
    struct Pen {
        let ctx: CGContext
        let s: CGFloat
        var seed: UInt32

        init(ctx: CGContext, s: CGFloat, seed: UInt32) {
            self.ctx = ctx
            self.s = s
            self.seed = seed == 0 ? 0x9E37_79B9 : seed
        }

        mutating func next() -> CGFloat {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            return CGFloat(seed % 100_000) / 100_000
        }

        mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * next() }

        mutating func point() -> CGPoint { CGPoint(x: next() * s, y: next() * s) }

        func fill(_ c: HexColor, alpha: CGFloat = 1) {
            ctx.setFillColor(cg(c, alpha: alpha))
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        }

        /// A rectangle, wrapped across the tile's edges.
        func fillRect(_ r: CGRect, colour: HexColor, alpha: CGFloat) {
            ctx.setFillColor(cg(colour, alpha: alpha))
            wrapped(CGPoint(x: r.midX, y: r.midY), reach: max(r.width, r.height)) { q in
                ctx.fill(CGRect(x: q.x - r.width / 2, y: q.y - r.height / 2, width: r.width, height: r.height))
            }
        }

        /// Runs `draw` at the point and at its copies one tile over, wherever a mark `reach` across could cross an
        /// edge.
        func wrapped(_ p: CGPoint, reach: CGFloat, _ draw: (CGPoint) -> Void) {
            for dx in [-s, 0, s] where p.x + dx > -reach && p.x + dx < s + reach {
                for dy in [-s, 0, s] where p.y + dy > -reach && p.y + dy < s + reach {
                    draw(CGPoint(x: p.x + dx, y: p.y + dy))
                }
            }
        }

        /// A soft round (or stretched) blotch fading to clear at radius `r`.
        func blotch(_ p: CGPoint, r: CGFloat, colour: HexColor, alpha: CGFloat, stretch: CGFloat = 1) {
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let gradient = CGGradient(colorsSpace: space,
                                            colors: [cg(colour, alpha: alpha), cg(colour, alpha: alpha * 0.45),
                                                     cg(colour, alpha: 0)] as CFArray,
                                            locations: [0, 0.5, 1]) else { return }
            wrapped(p, reach: r * max(1, stretch)) { q in
                ctx.saveGState()
                ctx.translateBy(x: q.x, y: q.y)
                ctx.scaleBy(x: stretch, y: 1)
                ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: r,
                                       options: [])
                ctx.restoreGState()
            }
        }

        /// `count` large soft blotches, half lighter and half darker.
        mutating func mottle(light: HexColor, dark: HexColor, count: Int, alpha: CGFloat, size: ClosedRange<CGFloat>,
                             stretch: CGFloat = 1) {
            for k in 0..<count {
                let p = point()
                let r = range(size.lowerBound, size.upperBound) * s
                let a = alpha * range(0.6, 1)
                blotch(p, r: r, colour: k % 2 == 0 ? light : dark, alpha: a, stretch: stretch)
            }
        }

        func line(_ a: CGPoint, _ b: CGPoint, colour: HexColor, alpha: CGFloat, width: CGFloat) {
            let reach = max(abs(b.x - a.x), abs(b.y - a.y)) + width
            ctx.setStrokeColor(cg(colour, alpha: alpha))
            ctx.setLineWidth(width)
            ctx.setLineCap(.round)
            wrapped(a, reach: reach) { q in
                ctx.move(to: q)
                ctx.addLine(to: CGPoint(x: q.x + b.x - a.x, y: q.y + b.y - a.y))
                ctx.strokePath()
            }
        }

        func dot(_ p: CGPoint, w: CGFloat, h: CGFloat, colour: HexColor, alpha: CGFloat) {
            ctx.setFillColor(cg(colour, alpha: alpha))
            wrapped(p, reach: max(w, h)) { q in
                ctx.fillEllipse(in: CGRect(x: q.x - w / 2, y: q.y - h / 2, width: w, height: h))
            }
        }

        func ring(_ p: CGPoint, r: CGFloat, colour: HexColor, alpha: CGFloat, width: CGFloat) {
            ctx.setStrokeColor(cg(colour, alpha: alpha))
            ctx.setLineWidth(width)
            wrapped(p, reach: r + width) { q in
                ctx.strokeEllipse(in: CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2))
            }
        }

        /// An ellipse's outline, `rx` by `ry`.
        func ellipseRing(_ p: CGPoint, rx: CGFloat, ry: CGFloat, colour: HexColor, alpha: CGFloat, width: CGFloat) {
            ctx.setStrokeColor(cg(colour, alpha: alpha))
            ctx.setLineWidth(width)
            wrapped(p, reach: max(rx, ry) + width) { q in
                ctx.strokeEllipse(in: CGRect(x: q.x - rx, y: q.y - ry, width: rx * 2, height: ry * 2))
            }
        }

        /// A filled polygon round `c` (corners relative to it).
        func polygon(_ c: CGPoint, _ corners: [CGPoint], colour: HexColor, alpha: CGFloat) {
            guard let first = corners.first else { return }
            let reach = corners.map { max(abs($0.x), abs($0.y)) }.max() ?? 0
            ctx.setFillColor(cg(colour, alpha: alpha))
            wrapped(c, reach: reach + 2) { q in
                ctx.beginPath()
                ctx.move(to: CGPoint(x: q.x + first.x, y: q.y + first.y))
                for p in corners.dropFirst() { ctx.addLine(to: CGPoint(x: q.x + p.x, y: q.y + p.y)) }
                ctx.closePath()
                ctx.fillPath()
            }
        }

        /// A polygon's outline round `c`.
        func outline(_ c: CGPoint, _ corners: [CGPoint], colour: HexColor, alpha: CGFloat, width: CGFloat) {
            guard let first = corners.first else { return }
            let reach = corners.map { max(abs($0.x), abs($0.y)) }.max() ?? 0
            ctx.setStrokeColor(cg(colour, alpha: alpha))
            ctx.setLineWidth(width)
            wrapped(c, reach: reach + width) { q in
                ctx.beginPath()
                ctx.move(to: CGPoint(x: q.x + first.x, y: q.y + first.y))
                for p in corners.dropFirst() { ctx.addLine(to: CGPoint(x: q.x + p.x, y: q.y + p.y)) }
                ctx.closePath()
                ctx.strokePath()
            }
        }
    }
}
#endif
