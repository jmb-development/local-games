#if canImport(CoreGraphics)
import Foundation
import CoreGraphics
import AppUI
import RealtimeKit

// Bitmaps the arena draws every frame but builds once (spec 7.3): the paint helpers every painter shares
// (`DuelPaint`, CoreGraphics in world units, y down), the kitchen's material colours (`DuelMaterial`), the sprites
// for moving pieces (`DuelSprites`, keyed by `DuelSpriteKey`) and the thread-safe cache that holds every bitmap
// (`DuelAssets`). Plain CoreGraphics, so it builds and is tested on a Mac; the canvas wraps the images for SwiftUI.
// Light comes from the upper left (the window), so every piece is lit on its left and top and shaded on its right.

/// A built bitmap and the rectangle it covers, in world units (sprites: relative to the piece's anchor).
public struct DuelBitmap: @unchecked Sendable {
    public let image: CGImage
    public let rect: AABB

    public init(image: CGImage, rect: AABB) {
        self.image = image
        self.rect = rect
    }
}

/// The kitchen's set-dressing colours (cream, wood, steel, muted glaze), all from `KitchenPalette`. Players own
/// the saturated colours, so food and props are muted toward the wall.
enum DuelMaterial {
    static let wood = KitchenPalette.woodLight
    static let woodDeep = KitchenPalette.woodDark
    static let woodPale = KitchenPalette.woodRaw
    static let ceramic = KitchenPalette.ceramic
    static let steel = KitchenPalette.steel
    static let steelDeep = KitchenPalette.steelBrushed.mixed(with: KitchenPalette.contact, amount: 0.35)
    static let iron = KitchenPalette.castIron
    static let glass = KitchenPalette.glass
    static let cabinet = KitchenPalette.cabinet
    static let cabinetCream = KitchenPalette.cabinetCream
    static let stone = KitchenPalette.stone
    static let ink = KitchenPalette.contact
    static let chalk = KitchenPalette.chalk
    static let butter = KitchenPalette.butter.mixed(with: KitchenPalette.chalk, amount: 0.25)
    static let crust = KitchenPalette.crust
    static let cookie = KitchenPalette.cookie
    static let tomato = KitchenPalette.tomato.mixed(with: KitchenPalette.crust, amount: 0.3)
    static let apple = KitchenPalette.leaf.mixed(with: KitchenPalette.butter, amount: 0.35)
    static let leaf = KitchenPalette.leaf.mixed(with: KitchenPalette.chocolate, amount: 0.25)
    static let sponge = KitchenPalette.butter.mixed(with: KitchenPalette.cookie, amount: 0.2)
    static let scourer = KitchenPalette.felt.mixed(with: KitchenPalette.leaf, amount: 0.4)
    static let soap = KitchenPalette.glazes[2].mixed(with: KitchenPalette.chalk, amount: 0.35)
    static let mug = KitchenPalette.glazes[1].mixed(with: KitchenPalette.stoneware, amount: 0.35)
    static let jam = KitchenPalette.syrup.mixed(with: KitchenPalette.tomato, amount: 0.3)
    static let glaze = KitchenPalette.glazes[0].mixed(with: KitchenPalette.stoneware, amount: 0.4)
    static let silicone = KitchenPalette.glazes[3].mixed(with: KitchenPalette.felt, amount: 0.25)
    static let rubber = KitchenPalette.rubber
    static let cork = KitchenPalette.cookie.mixed(with: KitchenPalette.woodRaw, amount: 0.5)

    /// `hex` a little lighter (toward chalk) or darker (toward the warm contact brown). Never pure white or black.
    static func light(_ hex: HexColor, _ amount: Double) -> HexColor { hex.mixed(with: chalk, amount: amount) }
    static func dark(_ hex: HexColor, _ amount: Double) -> HexColor { hex.mixed(with: ink, amount: amount) }
}

/// CoreGraphics drawing in world units, y down. `begin` makes a context covering `rect` at `pixelsPerUnit`.
struct DuelPaint {
    let ctx: CGContext
    static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// Draws into a new bitmap covering `rect` (world units) and returns it, nil if it could not be made.
    static func render(_ rect: AABB, pixelsPerUnit ppu: Double, _ body: (DuelPaint) -> Void) -> DuelBitmap? {
        guard rect.width > 0, rect.height > 0, ppu.isFinite, ppu > 0 else { return nil }
        let w = max(Int((rect.width * ppu).rounded(.up)), 1), h = max(Int((rect.height * ppu).rounded(.up)), 1)
        guard w <= 8192, h <= 8192,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
        // y down, world units.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: CGFloat(ppu), y: CGFloat(-ppu))
        ctx.translateBy(x: CGFloat(-rect.min.x), y: CGFloat(-rect.min.y))
        body(DuelPaint(ctx: ctx))
        guard let image = ctx.makeImage() else { return nil }
        // The bitmap covers whole pixels, a hair more than `rect`.
        let covered = AABB(min: rect.min, max: rect.min + Vec2(Double(w), Double(h)) / ppu)
        return DuelBitmap(image: image, rect: covered)
    }

    func color(_ hex: HexColor, _ alpha: Double = 1) -> CGColor {
        CGColor(colorSpace: Self.space, components: [CGFloat(hex.red), CGFloat(hex.green), CGFloat(hex.blue), CGFloat(alpha)])
            ?? CGColor(gray: 0.5, alpha: CGFloat(alpha))
    }

    // MARK: Shapes

    static func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> CGRect {
        CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
    }

    static func round(_ r: CGRect, _ corner: Double) -> CGPath {
        let c = CGFloat(max(0, min(corner, Double(min(r.width, r.height)) / 2)))
        return CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
    }

    func fill(_ path: CGPath, _ hex: HexColor, _ alpha: Double = 1) {
        ctx.addPath(path)
        ctx.setFillColor(color(hex, alpha))
        ctx.fillPath()
    }

    func fill(_ r: CGRect, _ hex: HexColor, _ alpha: Double = 1) {
        ctx.setFillColor(color(hex, alpha))
        ctx.fill(r)
    }

    func fillEllipse(_ r: CGRect, _ hex: HexColor, _ alpha: Double = 1) {
        ctx.setFillColor(color(hex, alpha))
        ctx.fillEllipse(in: r)
    }

    func stroke(_ path: CGPath, _ hex: HexColor, _ alpha: Double = 1, width: Double) {
        ctx.addPath(path)
        ctx.setStrokeColor(color(hex, alpha))
        ctx.setLineWidth(CGFloat(width))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
    }

    func line(_ a: Vec2, _ b: Vec2, _ hex: HexColor, _ alpha: Double = 1, width: Double) {
        let p = CGMutablePath()
        p.move(to: a.cgPoint)
        p.addLine(to: b.cgPoint)
        stroke(p, hex, alpha, width: width)
    }

    /// Fills `path` with a gradient from `a` at `from` to `b` at `to`.
    func gradient(_ path: CGPath, _ stops: [(HexColor, Double, Double)], from: Vec2, to: Vec2) {
        guard let g = CGGradient(colorsSpace: Self.space, colors: stops.map { color($0.0, $0.1) } as CFArray,
                                 locations: stops.map { CGFloat($0.2) }) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(g, start: from.cgPoint, end: to.cgPoint, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    /// A soft round falloff of `hex` at `alpha` in the middle to nothing at `radius` (squashed by `squash` in y).
    func glow(at c: Vec2, radius: Double, _ hex: HexColor, _ alpha: Double, squash: Double = 1) {
        guard radius > 0, let g = CGGradient(colorsSpace: Self.space, colors: [color(hex, alpha), color(hex, alpha * 0.45), color(hex, 0)] as CFArray,
                                             locations: [0, 0.45, 1]) else { return }
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(c.x), y: CGFloat(c.y))
        ctx.scaleBy(x: 1, y: CGFloat(squash))
        ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: CGFloat(radius), options: [])
        ctx.restoreGState()
    }

    /// A soft contact shade on a surface at `y`, centred on `x`, `width` across.
    func contactShade(x: Double, y: Double, width: Double, strength: Double = 1) {
        glow(at: Vec2(x, y - 0.5), radius: width * 0.62, DuelMaterial.ink, 0.30 * strength, squash: 0.16)
    }

    // MARK: Materials

    /// A lit solid: a top-to-bottom shade, the window's light down its left side, shade on its right, a highlight
    /// along the top and an edge in a deep shade of its own colour.
    func solid(_ path: CGPath, _ base: HexColor, bounds r: CGRect, edge: Double = 0.9, gloss: Double = 0.3) {
        let top = Vec2(Double(r.midX), Double(r.minY)), bottom = Vec2(Double(r.midX), Double(r.maxY))
        gradient(path, [(DuelMaterial.light(base, 0.16), 1, 0), (base, 1, 0.45), (DuelMaterial.dark(base, 0.16), 1, 1)],
                 from: top, to: bottom)
        let left = Vec2(Double(r.minX), Double(r.midY)), right = Vec2(Double(r.maxX), Double(r.midY))
        gradient(path, [(DuelMaterial.chalk, gloss, 0), (DuelMaterial.chalk, 0, 0.32), (DuelMaterial.ink, 0, 0.7),
                        (DuelMaterial.ink, 0.12, 1)], from: left, to: right)
        if edge > 0 { stroke(path, DuelMaterial.dark(base, 0.42), 0.9, width: edge) }
    }

    /// A lit cylinder seen from the side: shaded across, with a narrow window highlight a quarter of the way in.
    func cylinder(_ path: CGPath, _ base: HexColor, bounds r: CGRect, shine: Double = 0.55, edge: Double = 0.9) {
        let left = Vec2(Double(r.minX), Double(r.midY)), right = Vec2(Double(r.maxX), Double(r.midY))
        gradient(path, [(DuelMaterial.light(base, 0.1), 1, 0), (DuelMaterial.light(base, 0.32), 1, 0.24),
                        (base, 1, 0.5), (DuelMaterial.dark(base, 0.28), 1, 1)], from: left, to: right)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let w = Double(r.width)
        fill(Self.round(Self.rect(Double(r.minX) + w * 0.17, Double(r.minY) + 1.5, Double(r.minX) + w * 0.27,
                                  Double(r.maxY) - 1.5), w * 0.05), DuelMaterial.chalk, shine)
        ctx.restoreGState()
        if edge > 0 { stroke(path, DuelMaterial.dark(base, 0.45), 0.9, width: edge) }
    }

    /// A lit ball: a radial shade from the upper left and a small highlight.
    func ball(at c: Vec2, radius r: Double, _ base: HexColor, edge: Double = 0.9) {
        let path = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil)
        guard let g = CGGradient(colorsSpace: Self.space,
                                 colors: [color(DuelMaterial.light(base, 0.42)), color(base), color(DuelMaterial.dark(base, 0.3))] as CFArray,
                                 locations: [0, 0.5, 1]) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let hot = c + Vec2(-r * 0.38, -r * 0.42)
        ctx.drawRadialGradient(g, startCenter: hot.cgPoint, startRadius: 0, endCenter: c.cgPoint, endRadius: CGFloat(r * 1.05),
                               options: [.drawsAfterEndLocation])
        ctx.restoreGState()
        fillEllipse(CGRect(x: c.x - r * 0.55, y: c.y - r * 0.62, width: r * 0.42, height: r * 0.3), DuelMaterial.chalk, 0.6)
        if edge > 0 { stroke(path, DuelMaterial.dark(base, 0.45), 0.85, width: edge) }
    }

    /// A seeded pseudo-random number in 0..<1 (bitmaps are the same on every build).
    static func noise(_ i: Int, _ salt: Int = 0) -> Double {
        var x = UInt64(bitPattern: Int64(i &* 73_856_093 ^ salt &* 19_349_663)) &+ 0x9E37_79B9_7F4A_7C15
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x >> 11) / Double(1 << 53)
    }
}

// MARK: - Sprites for moving pieces

/// Sprites for every moving piece and perk object (spec 7.3 layer 6), drawn about their anchor: a plank's pivot or
/// middle with its standing line at y 0, a ball's or box's centre.
public enum DuelSprites {
    /// Extra room round a sprite for its edge and highlight, world units.
    static let margin: Double = 3

    /// Builds the sprite for `key` (nil if it cannot be drawn).
    public static func render(_ key: DuelSpriteKey) -> DuelBitmap? {
        let ppu = Double(key.quarterPixels) / 4
        let length = Double(key.length)
        switch key.kind {
        case .plate:
            let l = length > 0 ? length : 80
            return DuelPaint.render(local(l, up: 3, down: 8), pixelsPerUnit: ppu) { plate($0, length: l) }
        case .potLid:
            let l = length > 0 ? length : 92
            return DuelPaint.render(local(l, up: 12, down: 4), pixelsPerUnit: ppu) { lid($0, length: l) }
        case .spoon:
            let l = length > 0 ? length : 104
            return DuelPaint.render(local(l, up: 4, down: 6), pixelsPerUnit: ppu) { spoon($0, length: l) }
        case .board:
            let l = length > 0 ? length : WorldObject.boardHalfLength * 2
            return DuelPaint.render(local(l, up: 2, down: 8), pixelsPerUnit: ppu) { board($0, length: l) }
        case .cracker:
            let l = length > 0 ? length : 56
            return DuelPaint.render(local(l, up: 2, down: 8), pixelsPerUnit: ppu) { cracker($0, length: l, hp: key.state) }
        case .apple:
            return DuelPaint.render(square(17 + 6), pixelsPerUnit: ppu) { apple($0) }
        case .tomato:
            return DuelPaint.render(square(12 + 5), pixelsPerUnit: ppu) { tomato($0, radius: 12) }
        case .soap:
            return DuelPaint.render(AABB(min: Vec2(-23, -11), max: Vec2(23, 11)), pixelsPerUnit: ppu) { soap($0) }
        case .sugarCubes:
            return DuelPaint.render(square(17), pixelsPerUnit: ppu) { sugar($0, hp: key.state) }
        case .toast:
            return DuelPaint.render(square(23), pixelsPerUnit: ppu) { toast($0, hp: key.state) }
        case .pin:
            return DuelPaint.render(square(12), pixelsPerUnit: ppu) { pinEnd($0, radius: 9) }
        case .crumb:
            return DuelPaint.render(square(7), pixelsPerUnit: ppu) { crumb($0) }
        }
    }

    static func local(_ length: Double, up: Double, down: Double) -> AABB {
        AABB(min: Vec2(-length / 2 - margin, -up - margin), max: Vec2(length / 2 + margin, down + margin))
    }

    static func square(_ half: Double) -> AABB { AABB(min: Vec2(-half, -half), max: Vec2(half, half)) }

    /// A ceramic plate on its edge: a shallow lens with a glazed rim band; its top is the standing line.
    static func plate(_ p: DuelPaint, length l: Double) {
        let h = l / 2
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -h, y: 0))
        path.addLine(to: CGPoint(x: h, y: 0))
        path.addQuadCurve(to: CGPoint(x: h * 0.62, y: 5.5), control: CGPoint(x: h * 0.98, y: 4.5))
        path.addLine(to: CGPoint(x: -h * 0.62, y: 5.5))
        path.addQuadCurve(to: CGPoint(x: -h, y: 0), control: CGPoint(x: -h * 0.98, y: 4.5))
        path.closeSubpath()
        p.solid(path, DuelMaterial.ceramic, bounds: path.boundingBox, edge: 0.7, gloss: 0.45)
        // The foot ring under the plate and a glaze band along the rim.
        p.fill(DuelPaint.round(DuelPaint.rect(-h * 0.3, 5.2, h * 0.3, 7.2), 1), DuelMaterial.dark(DuelMaterial.ceramic, 0.18))
        p.line(Vec2(-h + 2, 1.4), Vec2(h - 2, 1.4), DuelMaterial.glaze, 0.9, width: 1.2)
        p.line(Vec2(-h + 4, 0.2), Vec2(h - 4, 0.2), DuelMaterial.chalk, 0.8, width: 0.6)
    }

    /// A steel pot lid: a low dome under the standing line, a knob above its middle.
    static func lid(_ p: DuelPaint, length l: Double) {
        let h = l / 2
        let dome = CGMutablePath()
        dome.move(to: CGPoint(x: -h, y: 2.5))
        dome.addQuadCurve(to: CGPoint(x: h, y: 2.5), control: CGPoint(x: 0, y: -7))
        dome.addLine(to: CGPoint(x: h, y: 3.5))
        dome.addLine(to: CGPoint(x: -h, y: 3.5))
        dome.closeSubpath()
        p.cylinder(dome, DuelMaterial.steel, bounds: dome.boundingBox, shine: 0.6, edge: 0.7)
        p.fill(DuelPaint.round(DuelPaint.rect(-h - 1, 2, h + 1, 4), 1), DuelMaterial.steelDeep)
        let knob = DuelPaint.round(DuelPaint.rect(-6, -10, 6, -3), 2.5)
        p.solid(knob, DuelMaterial.rubber, bounds: knob.boundingBox, edge: 0.6, gloss: 0.18)
        p.fill(DuelPaint.round(DuelPaint.rect(-2, -4, 2, -1.5), 0.8), DuelMaterial.steelDeep)
    }

    /// A wooden spoon lying on its back: the bowl on the right, the handle on the left; steel-bright where it rings.
    static func spoon(_ p: DuelPaint, length l: Double) {
        let h = l / 2
        let handle = DuelPaint.round(DuelPaint.rect(-h, -0.5, h * 0.36, 4), 2.2)
        p.solid(handle, DuelMaterial.wood, bounds: handle.boundingBox, edge: 0.7)
        let bowl = CGMutablePath()
        bowl.addEllipse(in: DuelPaint.rect(h * 0.22, -1.5, h, 6.5))
        p.solid(bowl, DuelMaterial.light(DuelMaterial.wood, 0.08), bounds: bowl.boundingBox, edge: 0.7, gloss: 0.35)
        p.fillEllipse(DuelPaint.rect(h * 0.32, -0.5, h * 0.9, 2.5), DuelMaterial.dark(DuelMaterial.wood, 0.25), 0.5)
        // Grain along the handle.
        for k in 0..<3 {
            let y = 0.6 + Double(k) * 1.1
            p.line(Vec2(-h + 3, y), Vec2(h * 0.3, y + 0.2), DuelMaterial.woodDeep, 0.25, width: 0.35)
        }
        p.fillEllipse(DuelPaint.rect(-h + 2, 0.6, -h + 4.5, 2.6), DuelMaterial.woodDeep, 0.6)   // the hanging hole
    }

    /// A small cutting board: a plank with a rounded end and a hanging hole.
    static func board(_ p: DuelPaint, length l: Double) {
        let h = l / 2
        let path = DuelPaint.round(DuelPaint.rect(-h, 0, h, 6), 2.4)
        p.solid(path, DuelMaterial.woodPale, bounds: path.boundingBox, edge: 0.7, gloss: 0.35)
        for k in 0..<3 {
            let y = 1.6 + Double(k) * 1.5
            p.line(Vec2(-h + 2, y), Vec2(h - 3, y + 0.3 * Double(k % 2)), DuelMaterial.wood, 0.45, width: 0.4)
        }
        p.fillEllipse(DuelPaint.rect(h - 7, 1.8, h - 3.5, 4.2), DuelMaterial.dark(DuelMaterial.woodPale, 0.4), 0.8)
    }

    /// A cracker bridge: a long biscuit with docking holes; more cracks the fewer hit points it has left.
    static func cracker(_ p: DuelPaint, length l: Double, hp: Int) {
        let h = l / 2
        let path = DuelPaint.round(DuelPaint.rect(-h, 0, h, 6), 1.2)
        p.solid(path, DuelMaterial.cookie, bounds: path.boundingBox, edge: 0.7, gloss: 0.25)
        var x = -h + 4
        var i = 0
        while x < h - 2 {
            p.fillEllipse(CGRect(x: x - 0.7, y: 2.3, width: 1.4, height: 1.4), DuelMaterial.dark(DuelMaterial.cookie, 0.45), 0.8)
            x += 7
            i += 1
        }
        let cracks = max(0, 3 - hp)
        for k in 0..<cracks {
            let cx = -h + l * (0.3 + 0.22 * Double(k))
            let path = CGMutablePath()
            path.move(to: CGPoint(x: cx, y: 0))
            path.addLine(to: CGPoint(x: cx + 1.5, y: 2.5))
            path.addLine(to: CGPoint(x: cx - 1, y: 4))
            path.addLine(to: CGPoint(x: cx + 0.8, y: 6))
            p.stroke(path, DuelMaterial.dark(DuelMaterial.cookie, 0.6), 0.9, width: 0.8)
        }
    }

    static func apple(_ p: DuelPaint) {
        let r = 17.0
        p.ball(at: .zero, radius: r, DuelMaterial.apple)
        // A blush on the lit side, the dimple, the stalk and a leaf.
        p.glow(at: Vec2(-5, -3), radius: 10, DuelMaterial.tomato, 0.22)
        p.fillEllipse(DuelPaint.rect(-3, -r - 0.5, 3, -r + 2.5), DuelMaterial.dark(DuelMaterial.apple, 0.35), 0.8)
        p.line(Vec2(0, -r + 1), Vec2(1.5, -r - 4.5), DuelMaterial.woodDeep, 1, width: 1.6)
        let leaf = CGMutablePath()
        leaf.move(to: CGPoint(x: 1.5, y: -r - 3))
        leaf.addQuadCurve(to: CGPoint(x: 9, y: -r - 5.5), control: CGPoint(x: 5, y: -r - 8))
        leaf.addQuadCurve(to: CGPoint(x: 1.5, y: -r - 3), control: CGPoint(x: 5, y: -r - 1))
        p.fill(leaf, DuelMaterial.leaf)
    }

    static func tomato(_ p: DuelPaint, radius r: Double) {
        p.ball(at: .zero, radius: r, DuelMaterial.tomato)
        // The green calyx: five small points round the top.
        let star = CGMutablePath()
        for k in 0..<10 {
            let a = Double(k) / 10 * 2 * .pi - .pi / 2
            let len = k.isMultiple(of: 2) ? r * 0.42 : r * 0.14
            let q = Vec2(0, -r + 1.2) + Vec2(cos(a) * len, sin(a) * len * 0.45)
            if k == 0 { star.move(to: q.cgPoint) } else { star.addLine(to: q.cgPoint) }
        }
        star.closeSubpath()
        p.fill(star, DuelMaterial.leaf)
    }

    static func soap(_ p: DuelPaint) {
        let path = DuelPaint.round(DuelPaint.rect(-20, -8, 20, 8), 6)
        p.solid(path, DuelMaterial.soap, bounds: path.boundingBox, edge: 0.7, gloss: 0.5)
        p.fill(DuelPaint.round(DuelPaint.rect(-12, -3.5, 12, 1), 2.4), DuelMaterial.light(DuelMaterial.soap, 0.35), 0.8)
        p.fillEllipse(DuelPaint.rect(-15, -6.5, -6, -4.5), DuelMaterial.chalk, 0.7)
    }

    /// A stack of four sugar cubes (2 x 2); one goes missing for each hit point lost.
    static func sugar(_ p: DuelPaint, hp: Int) {
        let cells = [Vec2(-7, 7), Vec2(7, 7), Vec2(-7, -7), Vec2(7, -7)]
        let keep = hp >= 2 ? 4 : (hp == 1 ? 3 : 0)
        for (k, c) in cells.enumerated() where k < keep {
            let path = DuelPaint.round(DuelPaint.rect(c.x - 6.6, c.y - 6.6, c.x + 6.6, c.y + 6.6), 1.4)
            p.solid(path, DuelMaterial.chalk.mixed(with: DuelMaterial.stone, amount: 0.25), bounds: path.boundingBox,
                    edge: 0.6, gloss: 0.4)
            for g in 0..<5 {
                let q = c + Vec2(DuelPaint.noise(k * 7 + g, 3) * 10 - 5, DuelPaint.noise(k * 7 + g, 5) * 10 - 5)
                p.fillEllipse(CGRect(x: q.x - 0.5, y: q.y - 0.5, width: 1, height: 1), DuelMaterial.stone, 0.9)
            }
        }
    }

    /// A slice of toast standing up: crust edge, crumb face, toasting; bites out of it as it is broken.
    static func toast(_ p: DuelPaint, hp: Int) {
        let slice = CGMutablePath()
        slice.move(to: CGPoint(x: -20, y: 20))
        slice.addLine(to: CGPoint(x: -20, y: -10))
        slice.addQuadCurve(to: CGPoint(x: 0, y: -20), control: CGPoint(x: -21, y: -21))
        slice.addQuadCurve(to: CGPoint(x: 20, y: -10), control: CGPoint(x: 21, y: -21))
        slice.addLine(to: CGPoint(x: 20, y: 20))
        slice.closeSubpath()
        p.solid(slice, DuelMaterial.crust, bounds: slice.boundingBox, edge: 0.8, gloss: 0.2)
        let face = CGMutablePath()
        face.move(to: CGPoint(x: -16.5, y: 17))
        face.addLine(to: CGPoint(x: -16.5, y: -9))
        face.addQuadCurve(to: CGPoint(x: 0, y: -16.5), control: CGPoint(x: -17, y: -17.5))
        face.addQuadCurve(to: CGPoint(x: 16.5, y: -9), control: CGPoint(x: 17, y: -17.5))
        face.addLine(to: CGPoint(x: 16.5, y: 17))
        face.closeSubpath()
        p.gradient(face, [(DuelMaterial.light(DuelMaterial.cookie, 0.35), 1, 0), (DuelMaterial.cookie, 1, 1)],
                   from: Vec2(0, -16), to: Vec2(0, 17))
        for g in 0..<22 {
            let q = Vec2(DuelPaint.noise(g, 11) * 30 - 15, DuelPaint.noise(g, 13) * 30 - 14)
            p.fillEllipse(CGRect(x: q.x - 0.7, y: q.y - 0.5, width: 1.4, height: 1), DuelMaterial.crust, 0.5)
        }
        // Bites: a scalloped notch per hit point lost, in the crust colour of the wall behind (cut out).
        let lost = max(0, 3 - hp)
        p.ctx.saveGState()
        p.ctx.setBlendMode(.clear)
        let bites = [Vec2(20, -6), Vec2(-20, 4), Vec2(14, 16)]
        for k in 0..<min(lost, bites.count) {
            let c = bites[k]
            p.ctx.fillEllipse(in: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12))
            p.ctx.fillEllipse(in: CGRect(x: c.x - 3, y: c.y - 9, width: 9, height: 9))
        }
        p.ctx.restoreGState()
    }

    /// A rolling pin seen end on (it rolls across the counter, so its axis points into the room): wood with rings
    /// and a handle stub.
    static func pinEnd(_ p: DuelPaint, radius r: Double) {
        p.ball(at: .zero, radius: r, DuelMaterial.woodPale, edge: 0.8)
        for k in 1...2 {
            let rr = r * Double(k) / 3
            p.stroke(CGPath(ellipseIn: CGRect(x: -rr, y: -rr, width: rr * 2, height: rr * 2), transform: nil),
                     DuelMaterial.wood, 0.55, width: 0.5)
        }
        p.fillEllipse(CGRect(x: -2.6, y: -2.6, width: 5.2, height: 5.2), DuelMaterial.wood)
        p.line(Vec2(0, -r + 1.5), Vec2(0, -r * 0.4), DuelMaterial.woodDeep, 0.5, width: 0.6)
    }

    static func crumb(_ p: DuelPaint) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -5, y: 1))
        path.addLine(to: CGPoint(x: -2, y: -4))
        path.addLine(to: CGPoint(x: 4, y: -3))
        path.addLine(to: CGPoint(x: 5, y: 2.5))
        path.addLine(to: CGPoint(x: -1, y: 4.5))
        path.closeSubpath()
        p.solid(path, DuelMaterial.cookie, bounds: path.boundingBox, edge: 0.6, gloss: 0.3)
    }
}

// MARK: - The cache

/// Every bitmap the arena uses, built once and kept. Safe to read from the main thread while a builder fills it
/// from a background queue (`NSLock`).
public final class DuelAssets: @unchecked Sendable {
    public struct MapKey: Hashable, Sendable {
        public var map: MapID
        public var mirror: Bool
        public var tier: GraphicsTier
        public init(map: MapID, mirror: Bool, tier: GraphicsTier) {
            self.map = map
            self.mirror = mirror
            self.tier = tier
        }
    }

    /// What one map needs: the wall, the far kitchen (high tier only), the static terrain.
    public struct MapSet: @unchecked Sendable {
        public var wall: DuelBitmap?
        public var far: DuelBitmap?
        public var terrain: DuelBitmap?
    }

    public static let shared = DuelAssets()

    private let lock = NSLock()
    private var maps: [MapKey: MapSet] = [:]
    private var sprites: [DuelSpriteKey: DuelBitmap] = [:]
    private var building: Set<MapKey> = []

    public init() {}

    /// The bitmaps for a map if they are built.
    public func mapSet(_ key: MapKey) -> MapSet? {
        lock.lock()
        defer { lock.unlock() }
        return maps[key]
    }

    /// Builds a map's bitmaps on a background queue unless they exist or are being built. `done` runs on the
    /// main queue afterwards.
    public func prepare(_ key: MapKey, done: (@Sendable () -> Void)? = nil) {
        lock.lock()
        if maps[key] != nil || building.contains(key) {
            lock.unlock()
            return
        }
        building.insert(key)
        // Keep at most the current and the next map round: drop other maps' bitmaps.
        if maps.count > 2 { maps = maps.filter { $0.key.map == key.map } }
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let set = Self.build(key)
            lock.lock()
            maps[key] = set
            building.remove(key)
            lock.unlock()
            if let done { DispatchQueue.main.async { done() } }
        }
    }

    /// Builds a map's bitmaps now, on this thread.
    public func buildNow(_ key: MapKey) -> MapSet {
        if let hit = mapSet(key) { return hit }
        let set = Self.build(key)
        lock.lock()
        maps[key] = set
        lock.unlock()
        return set
    }

    static func build(_ key: MapKey) -> MapSet {
        let map = MapBuild.cached(key.map, mirror: key.mirror)
        let detail = DuelDetail(tier: key.tier)
        let wall = DuelBackdrop.render(map: map, detail: detail, layer: detail.backdropLayers > 1 ? .wall : .both)
        let far = detail.backdropLayers > 1 ? DuelBackdrop.render(map: map, detail: detail, layer: .far) : nil
        let terrain = DuelTerrainArt.render(map: map, detail: detail)
        return MapSet(wall: wall, far: far, terrain: terrain)
    }

    /// The sprite for `key`, built on first use (small: a few milliseconds at most).
    public func sprite(_ key: DuelSpriteKey) -> DuelBitmap? {
        lock.lock()
        if let hit = sprites[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        guard let made = DuelSprites.render(key) else { return nil }
        lock.lock()
        if sprites.count > 96 { sprites.removeAll(keepingCapacity: true) }
        sprites[key] = made
        lock.unlock()
        return made
    }
}
#endif
