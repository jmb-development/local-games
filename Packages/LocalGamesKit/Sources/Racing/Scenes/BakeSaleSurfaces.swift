import Foundation
import AppUI

/// The Bake Sale Cup's road surfaces as colour fields: flour dunes, rolled dough, poured icing, a field of
/// sprinkles and a cooling rack's wires. `RaceSceneSurfaces` turns them into textures (`pixels`); here they are
/// plain maths with no platform drawing at all, so the tests check on any machine that every one tiles with no
/// seam (`BakeSaleSurfacePatternTests`).
///
/// Every field is a function of where it is sampled with period 1 in both directions, built only from things
/// that repeat exactly across the tile: lattice noise whose lattice wraps (`noise`), waves with a whole number of
/// cycles across the tile, and marks scattered one per cell of a grid that wraps. So `colour(u, v)` equals
/// `colour(u + 1, v)` and `colour(u, v + 1)` exactly, and a road paved with it never shows a join.
///
/// Each is drawn to read from the chase camera as what it is (the owner: "you drive through syrup and it's really
/// just a different coloured ground"): flour lies in soft ripples lit on one side and shadowed on the other with a
/// fine powdery grain; dough is smooth and pale with soft folds, pores and a dusting of flour; icing is glossy, with
/// broad smooth swirls and bright streaks where the light runs along it; sprinkles cover a cream base in little rods
/// of muted colours, each with a highlight and a shadow; the rack is bright wires over the dark gap beneath.
enum BakeSaleSurfaces {
    /// The looks drawn here.
    static let looks: [RaceScene.Surface.Look] = [.flour, .dough, .icing, .sprinkles, .rack]

    /// The colour each is drawn on (what `RaceSceneKit.colour` returns for it).
    static func base(_ look: RaceScene.Surface.Look) -> HexColor {
        switch look {
        case .flour: return HexColor(0xF3EDE1)
        case .dough: return HexColor(0xEACFA0)
        case .icing: return HexColor(0xF8EEEE)
        case .sprinkles: return HexColor(0xF2E4D2)
        case .rack: return HexColor(0x9EA3A8)
        default: return HexColor(0xCCCCCC)
        }
    }

    /// A colour as (r, g, b), 0...1.
    typealias RGB = SIMD3<Double>

    static func rgb(_ c: HexColor) -> RGB { RGB(c.red, c.green, c.blue) }

    // MARK: Sampling

    /// The colour of `look` at (`u`, `v`) (any real numbers; one tile is 0..<1 in each), drawn on `base`. Nil for a
    /// look not drawn here.
    static func colour(_ look: RaceScene.Surface.Look, u: Double, v: Double, base: HexColor? = nil) -> RGB? {
        let b = rgb(base ?? self.base(look))
        switch look {
        case .flour: return flour(u, v, b)
        case .dough: return dough(u, v, b)
        case .icing: return icing(u, v, b)
        case .sprinkles: return sprinkles(u, v, b)
        case .rack: return rack(u, v, b)
        default: return nil
        }
    }

    /// The whole tile, `size` pixels square, as RGBA bytes (row by row from the top, alpha opaque), or nil for a look
    /// not drawn here. Pixel (x, y) is sampled at its middle.
    static func pixels(_ look: RaceScene.Surface.Look, size: Int, base: HexColor? = nil) -> [UInt8]? {
        guard looks.contains(look), size > 0 else { return nil }
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        let n = Double(size)
        for y in 0..<size {
            let v = (Double(y) + 0.5) / n
            for x in 0..<size {
                guard let c = colour(look, u: (Double(x) + 0.5) / n, v: v, base: base) else { return nil }
                let i = (y * size + x) * 4
                bytes[i] = byte(c.x)
                bytes[i + 1] = byte(c.y)
                bytes[i + 2] = byte(c.z)
            }
        }
        return bytes
    }

    private static func byte(_ v: Double) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }

    // MARK: Tiling helpers

    /// `a` wrapped into 0..<n.
    private static func wrap(_ a: Int, _ n: Int) -> Int { ((a % n) + n) % n }

    /// A fixed pseudo-random number in 0..<1 for lattice point (`x`, `y`) and `seed`.
    static func hash(_ x: Int, _ y: Int, _ seed: UInt32) -> Double {
        var h = UInt32(truncatingIfNeeded: x) &* 0x8DA6_B343 ^ UInt32(truncatingIfNeeded: y) &* 0xD816_3841
            ^ seed &* 0xCB1A_B31F
        h ^= h >> 13; h &*= 0x5BD1_E995; h ^= h >> 15
        return Double(h % 1_000_003) / 1_000_003
    }

    /// Smooth lattice noise in 0...1 with `cells` lattice cells across the tile; the lattice wraps, so it repeats
    /// exactly every 1 in u and v.
    static func noise(_ u: Double, _ v: Double, cells: Int, seed: UInt32) -> Double {
        let x = u * Double(cells), y = v * Double(cells)
        let fx = x - floor(x), fy = y - floor(y)
        let x0 = wrap(Int(floor(x)), cells), y0 = wrap(Int(floor(y)), cells)
        let x1 = wrap(x0 + 1, cells), y1 = wrap(y0 + 1, cells)
        let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
        let a = hash(x0, y0, seed), b = hash(x1, y0, seed), c = hash(x0, y1, seed), d = hash(x1, y1, seed)
        return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy
    }

    /// A few octaves of `noise`, each with twice the cells of the last, in about 0...1.
    static func layered(_ u: Double, _ v: Double, cells: Int, octaves: Int, seed: UInt32) -> Double {
        var total = 0.0, weight = 0.5, sum = 0.0
        for k in 0..<octaves {
            total += noise(u, v, cells: cells << k, seed: seed &+ UInt32(k) &* 977) * weight
            sum += weight
            weight *= 0.5
        }
        return total / max(sum, 1e-9)
    }

    /// For each grid cell (`cells` across, wrapping) round (`u`, `v`), the cell's own point (jittered inside it)
    /// and its random draws; `visit` gets the offset from the point to (`u`, `v`) in tile units and the cell's seed.
    private static func cellsAround(_ u: Double, _ v: Double, cells: Int, seed: UInt32,
                                    _ visit: (_ dx: Double, _ dy: Double, _ cx: Int, _ cy: Int) -> Void) {
        let n = Double(cells)
        let gx = Int(floor(u * n)), gy = Int(floor(v * n))
        for oy in -1...1 {
            for ox in -1...1 {
                let cx = gx + ox, cy = gy + oy
                let wx = wrap(cx, cells), wy = wrap(cy, cells)
                let px = (Double(cx) + 0.15 + 0.7 * hash(wx, wy, seed)) / n
                let py = (Double(cy) + 0.15 + 0.7 * hash(wx, wy, seed &+ 1)) / n
                visit(u - px, v - py, wx, wy)
            }
        }
    }

    private static func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { a + (b - a) * min(max(t, 0), 1) }
    private static func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = min(max((x - e0) / (e1 - e0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private static let shadow = rgb(KitchenPalette.contact)
    private static let white = rgb(KitchenPalette.chalk)
    private static let warm = rgb(KitchenPalette.crust)

    // MARK: Flour

    /// Flour dunes: soft ripples a kart length apart across the road, wandering, each lit on the window side and
    /// shadowed on the other; big soft patches where it heaps thicker (whiter) or lies thin (the board showing
    /// warm through it); a fine powdery grain and the odd lump.
    private static func flour(_ u: Double, _ v: Double, _ b: RGB) -> RGB {
        let warp = layered(u, v, cells: 3, octaves: 2, seed: 11) - 0.5
        // Ripples: 9 across the tile in u, wandering with the warp (whole cycles, so they wrap).
        let phase = 2 * Double.pi * (9 * u + 0.9 * warp + 0.25 * sin(2 * .pi * v))
        let slope = cos(phase)
        var c = b
        c = mix(c, white, 0.55 * max(0, slope) * 0.6)
        c = mix(c, shadow, 0.16 * max(0, -slope))
        // Thick and thin patches.
        let heap = layered(u, v, cells: 4, octaves: 3, seed: 23)
        c = mix(c, white, smooth(0.55, 0.8, heap) * 0.5)
        c = mix(c, warm, smooth(0.42, 0.18, heap) * 0.22)
        // Powdery grain.
        let grain = noise(u, v, cells: 128, seed: 31) - 0.5
        c = c + RGB(repeating: grain * 0.07)
        // The odd lump: a soft round with a shadow on its far side.
        cellsAround(u, v, cells: 10, seed: 41) { dx, dy, cx, cy in
            guard hash(cx, cy, 43) < 0.45 else { return }
            let r = 0.008 + 0.01 * hash(cx, cy, 44)
            let d = (dx * dx + dy * dy).squareRoot()
            if d < r { c = mix(c, white, 0.6 * (1 - d / r)) }
            let ds = ((dx - r * 0.5) * (dx - r * 0.5) + (dy - r * 0.5) * (dy - r * 0.5)).squareRoot()
            if d >= r * 0.8 && ds < r * 1.1 { c = mix(c, shadow, 0.14) }
        }
        return c
    }

    // MARK: Dough

    /// Rolled dough: pale and smooth, broad soft tone patches, the gentle ridges the rolling pin left across it,
    /// pores (tiny darker dimples, each with a light rim) and patches of flour dusted over it.
    private static func dough(_ u: Double, _ v: Double, _ b: RGB) -> RGB {
        let tone = layered(u, v, cells: 3, octaves: 3, seed: 51)
        var c = mix(b, warm, (tone - 0.5) * 0.5)
        c = mix(c, white, max(0, 0.5 - tone) * 0.3)
        // Ridges across, from the pin (4 across the tile), soft.
        let ridge = sin(2 * .pi * (4 * u + 0.4 * (noise(u, v, cells: 2, seed: 53) - 0.5)))
        c = mix(c, white, max(0, ridge) * 0.1)
        c = mix(c, shadow, max(0, -ridge) * 0.06)
        // Folds: a few long soft creases.
        let fold = abs(sin(2 * .pi * (2 * v + 0.6 * layered(u, v, cells: 2, octaves: 2, seed: 57))))
        c = mix(c, shadow, smooth(0.08, 0.0, fold) * 0.12)
        // Pores.
        cellsAround(u, v, cells: 22, seed: 61) { dx, dy, cx, cy in
            guard hash(cx, cy, 63) < 0.6 else { return }
            let r = 0.0035 + 0.003 * hash(cx, cy, 64)
            let d = (dx * dx + dy * dy).squareRoot()
            if d < r { c = mix(c, shadow, 0.28 * (1 - d / r)) } else if d < r * 1.6 { c = mix(c, white, 0.12) }
        }
        // Flour dusted on it.
        let dust = layered(u, v, cells: 5, octaves: 3, seed: 67)
        c = mix(c, white, smooth(0.58, 0.82, dust) * 0.55)
        let speck = noise(u, v, cells: 96, seed: 69)
        c = mix(c, white, smooth(0.8, 0.95, speck) * 0.35)
        return c
    }

    // MARK: Icing

    /// Poured icing: a glossy pale coat with broad smooth swirls of a slightly deeper tone where it ran thicker,
    /// bright streaks where the light runs along its surface, and a few air bubbles.
    private static func icing(_ u: Double, _ v: Double, _ b: RGB) -> RGB {
        let warp = layered(u, v, cells: 2, octaves: 2, seed: 71) - 0.5
        let swirl = sin(2 * .pi * (2 * u + 3 * v + 1.4 * warp))
        let deep = mix(b, rgb(KitchenPalette.glazes[2]), 0.55)
        var c = mix(b, deep, (swirl * 0.5 + 0.5) * 0.7)
        // Where it ran thin, the warm cake shows faintly through.
        c = mix(c, warm, smooth(0.35, 0.15, layered(u, v, cells: 3, octaves: 2, seed: 75)) * 0.25)
        // Gloss: thin bright streaks along the swirls.
        let streak = abs(sin(2 * .pi * (2 * u + 3 * v + 1.4 * warp + 0.25)))
        c = mix(c, RGB(1, 1, 1), smooth(0.1, 0.0, streak) * 0.7)
        // A soft sheen patch now and then.
        let sheen = layered(u, v, cells: 3, octaves: 2, seed: 73)
        c = mix(c, RGB(1, 1, 1), smooth(0.62, 0.85, sheen) * 0.3)
        // Bubbles.
        cellsAround(u, v, cells: 12, seed: 79) { dx, dy, cx, cy in
            guard hash(cx, cy, 81) < 0.35 else { return }
            let r = 0.004 + 0.004 * hash(cx, cy, 82)
            let d = (dx * dx + dy * dy).squareRoot()
            if d < r * 0.45 { c = mix(c, RGB(1, 1, 1), 0.85) } else if abs(d - r) < r * 0.25 {
                c = mix(c, deep, 0.5)
            }
        }
        return c
    }

    // MARK: Sprinkles

    /// The muted colours of the sprinkles (players own the bright ones).
    static let sprinkleColours: [HexColor] = [
        KitchenPalette.glazes[0], KitchenPalette.glazes[1], KitchenPalette.glazes[2], KitchenPalette.glazes[3],
        KitchenPalette.chocolate.mixed(with: KitchenPalette.cookie, amount: 0.25), KitchenPalette.chalk,
        KitchenPalette.tomato.mixed(with: KitchenPalette.chalk, amount: 0.35),
    ].map { $0.mixed(with: KitchenPalette.ceramic, amount: 0.15) }

    /// A field of sprinkles: rods scattered thick over a cream base, every one turned its own way, in muted
    /// colours, each with a bright top edge and a small shadow beside it.
    private static func sprinkles(_ u: Double, _ v: Double, _ b: RGB) -> RGB {
        let tone = layered(u, v, cells: 4, octaves: 2, seed: 91)
        var c = mix(b, warm, (tone - 0.5) * 0.25)
        var best: (depth: Double, colour: RGB)?
        var shade = 0.0
        for layer in 0..<2 {
            let seed = UInt32(101 + layer * 17)
            cellsAround(u, v, cells: 20, seed: seed) { dx, dy, cx, cy in
                let angle = hash(cx, cy, seed &+ 3) * .pi
                let along = cos(angle), across = sin(angle)
                let half = 0.016, width = 0.0048
                // Distance to the rod: a capsule `half` long each way, `width` round.
                let t = min(max(dx * along + dy * across, -half), half)
                let ex = dx - along * t, ey = dy - across * t
                let d = (ex * ex + ey * ey).squareRoot()
                // Its shadow, offset away from the light.
                let sx = dx - 0.003, sy = dy - 0.003
                let st = min(max(sx * along + sy * across, -half), half)
                let sd = ((sx - along * st) * (sx - along * st) + (sy - across * st) * (sy - across * st)).squareRoot()
                if sd < width * 1.2 { shade = max(shade, 0.22) }
                guard d < width else { return }
                let pick = sprinkleColours[Int(hash(cx, cy, seed &+ 5) * Double(sprinkleColours.count))
                    % sprinkleColours.count]
                var rod = rgb(pick)
                // Lit along its top edge, darker along its bottom.
                let side = ex * -across + ey * along
                rod = side < 0 ? mix(rod, RGB(1, 1, 1), 0.35 * (1 - d / width)) : mix(rod, shadow, 0.25 * d / width)
                let depth = 1 - d / width + Double(layer)
                if best == nil || depth > best!.depth { best = (depth, rod) }
            }
        }
        c = mix(c, shadow, shade)
        if let best { c = best.colour }
        return c
    }

    // MARK: Rack

    /// A cooling rack's wires: bright round wires both ways over the dark gap beneath (the worktop far below, in
    /// shadow), each wire lit along its middle.
    private static func rack(_ u: Double, _ v: Double, _ b: RGB) -> RGB {
        let gap = mix(rgb(KitchenPalette.woodDark), shadow, 0.55)
        // Distance to the nearest wire each way, in its own width (0 on the middle, 1 at its edge).
        func across(_ x: Double, count: Int, width: Double) -> Double? {
            let f = x * Double(count)
            let d = abs(f - (floor(f) + 0.5)) / width
            return d < 1 ? d : nil
        }
        var c = gap
        if let d = across(v, count: 16, width: 0.16) {
            c = mix(b, RGB(1, 1, 1), 0.5 * (1 - d * d))
            c = mix(c, shadow, 0.3 * d * d)
        }
        if let d = across(u, count: 8, width: 0.12) {
            c = mix(b, RGB(1, 1, 1), 0.55 * (1 - d * d))
            c = mix(c, shadow, 0.25 * d * d)
        }
        return c
    }
}

#if canImport(CoreGraphics)
import CoreGraphics

extension BakeSaleSurfaces {
    /// Draws `look` over a square `s` points across in `ctx` (`RaceSceneSurfaces` calls this inside its texture
    /// drawing). Returns false for a look this doesn't draw.
    @discardableResult
    static func draw(_ look: RaceScene.Surface.Look, in ctx: CGContext, size s: CGFloat, base: HexColor) -> Bool {
        let n = max(1, Int(s.rounded()))
        guard let bytes = pixels(look, size: n, base: base),
              let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent) else { return false }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: s, height: s))
        return true
    }
}
#endif
