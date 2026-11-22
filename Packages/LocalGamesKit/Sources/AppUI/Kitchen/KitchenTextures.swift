#if os(iOS)
import CoreGraphics
import Metal
import RealityKit
import simd
import UIKit

/// Procedural textures for the 3D kitchen, drawn once with CoreGraphics and cached (no bundled images).
/// Each is a 256 x 256 colour texture with mipmaps; tile it with `KitchenMaterial.tiled(_:repeats:)` or a
/// material's `textureCoordinateTransform.scale`. All are symmetric (or direction-free), so UV orientation never
/// shows. Uses the non-deprecated `TextureResource(image:withName:options:)`.
@MainActor
public enum KitchenTextures {
    /// Side of every generated texture, in pixels.
    public nonisolated static let size = 256

    private static var cache: [String: TextureResource] = [:]

    /// Gingham over linen: one check repeat (two cells of `check` bands crossing) per texture; overlaps are darker
    /// like woven cloth. `opacity` defaults to the 3D value (0.55).
    public static func gingham(check: HexColor = KitchenPalette.ginghamCheck, base: HexColor = KitchenPalette.linen,
                               opacity: Double = KitchenPalette.ginghamOpacity3D) -> TextureResource? {
        cached("gingham-\(check.rgb)-\(base.rgb)-\(opacity)") { ctx, s in
            fill(ctx, base, CGRect(x: 0, y: 0, width: s, height: s))
            let half = s / 2
            ctx.setFillColor(check.uiColor(alpha: CGFloat(opacity * 0.6)).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: half, height: s))
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: half))
            // Weave: faint threads so the cloth is not flat colour.
            ctx.setFillColor(UIColor(white: 1, alpha: 0.05).cgColor)
            var k: CGFloat = 0
            while k < s { ctx.fill(CGRect(x: 0, y: k, width: s, height: 1)); k += 4 }
        }
    }

    /// Plain linen with a soft cross weave (tint it with the material's base colour if you like).
    public static func linenWeave(base: HexColor = KitchenPalette.linen) -> TextureResource? {
        cached("linen-\(base.rgb)") { ctx, s in
            fill(ctx, base, CGRect(x: 0, y: 0, width: s, height: s))
            var k: CGFloat = 0
            var i = 0
            while k < s {
                let a: CGFloat = i % 3 == 0 ? 0.06 : 0.03
                ctx.setFillColor(UIColor(white: 0, alpha: a).cgColor)
                ctx.fill(CGRect(x: 0, y: k, width: s, height: 1))
                ctx.setFillColor(UIColor(white: 1, alpha: a).cgColor)
                ctx.fill(CGRect(x: k, y: 0, width: 1, height: s))
                k += 3
                i += 1
            }
        }
    }

    /// Wood grain: sine-perturbed bands of a darker tone across `tone`. Tiles along both axes.
    public static func woodGrain(_ tone: HexColor = KitchenPalette.woodLight) -> TextureResource? {
        cached("wood-\(tone.rgb)") { ctx, s in
            fill(ctx, tone, CGRect(x: 0, y: 0, width: s, height: s))
            let dark = tone.mixed(with: KitchenPalette.chocolate, amount: 0.22)
            let light = tone.mixed(with: KitchenPalette.chalk, amount: 0.12)
            let bands = 9
            for b in 0..<bands {
                let y0 = CGFloat(b) * s / CGFloat(bands)
                let path = CGMutablePath()
                let phase = Double(b) * 1.7
                path.move(to: CGPoint(x: 0, y: y0 + CGFloat(sin(phase)) * 4))
                var x: CGFloat = 0
                while x <= s {
                    // Whole sine periods across the tile so it repeats without a seam.
                    let y = y0 + CGFloat(sin(Double(x / s) * 2 * .pi * 2 + phase)) * 4
                        + CGFloat(sin(Double(x / s) * 2 * .pi * 5 + phase * 2)) * 1.5
                    path.addLine(to: CGPoint(x: x, y: y))
                    x += 4
                }
                ctx.addPath(path)
                ctx.setStrokeColor((b % 2 == 0 ? dark : light).uiColor(alpha: b % 2 == 0 ? 0.55 : 0.4).cgColor)
                ctx.setLineWidth(b % 3 == 0 ? 3 : 1.5)
                ctx.strokePath()
            }
        }
    }

    /// Tea-towel stripe: linen with two `stripe` bands near each edge of one axis (tile along the other).
    public static func teaTowelStripe(stripe: HexColor = KitchenPalette.tomato,
                                      base: HexColor = KitchenPalette.linen) -> TextureResource? {
        cached("towel-\(stripe.rgb)-\(base.rgb)") { ctx, s in
            fill(ctx, base, CGRect(x: 0, y: 0, width: s, height: s))
            ctx.setFillColor(stripe.uiColor(alpha: 0.75).cgColor)
            for y in [s * 0.12, s * 0.22, s * 0.74, s * 0.84] {
                ctx.fill(CGRect(x: 0, y: y, width: s, height: s * 0.05))
            }
        }
    }

    /// Radial falloff for contact shadows: `KitchenPalette.contact`, a soft round pool with a slightly denser
    /// core that fades smoothly to clear well before the rim (no visible edge, never a hard disc). The material
    /// sets the overall strength.
    public static func contactFalloff() -> TextureResource? {
        cached("contact-soft") { ctx, s in
            radial(ctx, s, colour: KitchenPalette.contact, stops: contactStops)
        }
    }

    /// The contact shadow's alpha by radius (0 centre, 1 rim): (1 - r^2)^2 x (0.55 + 0.45 e^(-6 r^2)).
    nonisolated static var contactStops: [(CGFloat, CGFloat)] {
        (0...12).map { k in
            let r = Double(k) / 12
            let a = pow(1 - r * r, 2) * (0.55 + 0.45 * exp(-6 * r * r))
            return (CGFloat(r), CGFloat(a))
        }
    }

    /// A soft white light pool (radial, gaussian-like, clear at the rim). Tint it with an unlit transparent
    /// material for window light on a counter or a lamp glow.
    public static func softSpot() -> TextureResource? {
        cached("soft-spot") { ctx, s in
            let stops: [(CGFloat, CGFloat)] = (0...10).map { k in
                let r = Double(k) / 10
                return (CGFloat(r), CGFloat(pow(1 - r * r, 2) * exp(-1.5 * r * r)))
            }
            radial(ctx, s, colour: KitchenPalette.chalk, stops: stops)
        }
    }

    /// Brick-laid glazed wall tiles: four rows of two tiles (alternate rows offset by half a tile) in `tile`,
    /// with `grout` lines, a whisper of variation from tile to tile and a soft sheen near the top of each.
    /// One repeat is two tiles wide and four tall.
    public static func wallTiles(tile: HexColor = KitchenPalette.ceramic, grout: HexColor = KitchenPalette.grout) -> TextureResource? {
        cached("wall-tiles-\(tile.rgb)-\(grout.rgb)") { ctx, s in
            fill(ctx, grout, CGRect(x: 0, y: 0, width: s, height: s))
            let rowH = s / 4, tileW = s / 2
            let line = max(2, s * 0.014)
            for row in 0..<4 {
                let offset = row % 2 == 0 ? 0 : tileW / 2
                for k in -1..<3 {
                    let x = offset + CGFloat(k) * tileW
                    let shade = ((row * 5 + k * 3) % 4 + 4) % 4
                    let colour = tile.mixed(with: shade == 0 ? KitchenPalette.chalk : grout, amount: shade == 0 ? 0.25 : 0.04 * Double(shade))
                    let rect = CGRect(x: x + line / 2, y: CGFloat(row) * rowH + line / 2, width: tileW - line, height: rowH - line)
                    ctx.setFillColor(colour.uiColor.cgColor)
                    ctx.fill(rect)
                    ctx.setFillColor(KitchenPalette.chalk.uiColor(alpha: 0.35).cgColor)
                    ctx.fill(CGRect(x: rect.minX + rect.width * 0.06, y: rect.minY + rect.height * 0.62,
                                    width: rect.width * 0.88, height: rect.height * 0.12))
                }
            }
        }
    }

    /// A pale stone worktop: `base` with soft cloudy variation and a scatter of small `fleck` chips. Tiles in
    /// both directions.
    public static func stone(base: HexColor = KitchenPalette.stone, fleck: HexColor = KitchenPalette.stoneFleck) -> TextureResource? {
        cached("stone-\(base.rgb)-\(fleck.rgb)") { ctx, s in
            fill(ctx, base, CGRect(x: 0, y: 0, width: s, height: s))
            var seed: UInt32 = 0x9E37_79B9
            func next() -> CGFloat {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                return CGFloat(seed >> 8) / CGFloat(1 << 24)
            }
            // Clouds: large faint blobs (drawn three times across the seam so the tile repeats cleanly).
            for _ in 0..<14 {
                let c = CGPoint(x: next() * s, y: next() * s), r = (0.08 + next() * 0.16) * s
                let colour = (next() > 0.5 ? KitchenPalette.chalk : fleck).uiColor(alpha: 0.06)
                ctx.setFillColor(colour.cgColor)
                for dx in [-s, 0, s] { for dy in [-s, 0, s] {
                    ctx.fillEllipse(in: CGRect(x: c.x + dx - r, y: c.y + dy - r, width: 2 * r, height: 2 * r))
                } }
            }
            // Flecks.
            for _ in 0..<220 {
                let c = CGPoint(x: next() * s, y: next() * s), r = (0.002 + next() * 0.006) * s
                ctx.setFillColor(fleck.uiColor(alpha: 0.35 + next() * 0.45).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            }
        }
    }

    // MARK: Generated detail maps

    /// Surface detail for `detailNormal(_:)` and `detailRoughness(_:)`. Every pattern tiles in both directions.
    public enum Detail: String, Sendable, CaseIterable {
        /// Fine over-under cloth threads (linen, gingham, tea towels).
        case weave
        /// Wood grain running along the texture's u (x) direction.
        case grain
        /// Soft, low bumps of painted plaster.
        case plaster
        /// Fine pitting of a stone worktop.
        case stone
        /// The gentle ripple of a glaze (tiles, painted cabinets).
        case glaze

        /// The steepest slope of the generated normals.
        var slope: Float {
            switch self {
            case .weave: return 0.45
            case .grain: return 0.3
            case .plaster: return 0.22
            case .stone: return 0.2
            case .glaze: return 0.12
            }
        }
    }

    /// A generated tangent-space normal map for `detail` (semantic `.normal`), at the tier's
    /// `GraphicsProfile.detailTextureSize`. Subtle on purpose: the steepest slope is about 0.2-0.45. Cached.
    /// Only use it on meshes with texture coordinates (all RealityKit primitives and the kit's quads).
    public static func detailNormal(_ detail: Detail) -> TextureResource? {
        let n = GraphicsSettings.profile.detailTextureSize
        let key = "normal-\(detail.rawValue)-\(n)"
        if let hit = cache[key] { return hit }
        let heights = heightField(detail, size: n)
        var steepest: Float = 1e-6
        var gradients = [SIMD2<Float>](repeating: .zero, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let dx = heights[y * n + (x + 1) % n] - heights[y * n + (x + n - 1) % n]
                let dy = heights[((y + 1) % n) * n + x] - heights[((y + n - 1) % n) * n + x]
                let g = SIMD2<Float>(dx, dy)
                gradients[y * n + x] = g
                steepest = max(steepest, max(abs(dx), abs(dy)))
            }
        }
        let scale = detail.slope / steepest
        let image = pixelImage(size: n, linear: true) { x, y in
            let g = gradients[y * n + x] * scale
            let normal = simd_normalize(SIMD3<Float>(-g.x, -g.y, 1))
            return SIMD4<Float>(normal.x * 0.5 + 0.5, normal.y * 0.5 + 0.5, normal.z * 0.5 + 0.5, 1)
        }
        guard let image,
              let tex = try? TextureResource(image: image, withName: "kitchen-\(key)", options: .init(semantic: .normal))
        else { return nil }
        cache[key] = tex
        return tex
    }

    /// A generated roughness map for `detail` (semantic `.raw`): values around `base`, varying by `spread` with
    /// the same pattern as `detailNormal` (wood grain lines a little rougher than the wood between them). Cached.
    public static func detailRoughness(_ detail: Detail, base: Float, spread: Float = 0.1) -> TextureResource? {
        let n = GraphicsSettings.profile.detailTextureSize
        let key = "rough-\(detail.rawValue)-\(n)-\(base)-\(spread)"
        if let hit = cache[key] { return hit }
        let heights = heightField(detail, size: n)
        let lo = heights.min() ?? 0, hi = heights.max() ?? 1
        let range = max(hi - lo, 1e-6)
        let image = pixelImage(size: n, linear: true) { x, y in
            let t = (heights[y * n + x] - lo) / range
            let r = min(max(base + (t - 0.5) * 2 * spread, 0.02), 1)
            return SIMD4<Float>(r, r, r, 1)
        }
        guard let image,
              let tex = try? TextureResource(image: image, withName: "kitchen-\(key)", options: .init(semantic: .raw))
        else { return nil }
        cache[key] = tex
        return tex
    }

    // MARK: Surfaces with depth (KitchenSurfaces)

    /// A colour texture of a `KitchenSurfaces` pattern: `base` blended toward `second` by the pattern's `mix`,
    /// times its baked light and shade. 256 x 256, mipmapped, tiles exactly. Cached; worked out ahead by
    /// `prewarmSurfaces` when that ran first.
    public static func surface(_ pattern: KitchenSurfaces.Pattern, base: HexColor, second: HexColor) -> TextureResource? {
        let key = surfaceKey(pattern, base: base, second: second)
        if let hit = cache[key] { return hit }
        let bytes = surfaceBytes(pattern, base: base, second: second, size: size)
        guard let picture = image(rgba: bytes, size: size, linear: false),
              let tex = texture(picture, name: "kitchen-\(key)") else { return nil }
        cache[key] = tex
        return tex
    }

    /// A tangent-space normal map (semantic `.normal`) from a `KitchenSurfaces` pattern's height, its steepest
    /// slope `slope`, at the tier's `detailTextureSize`. Cached; worked out ahead by `prewarmSurfaces` when that
    /// ran first.
    public static func surfaceNormal(_ pattern: KitchenSurfaces.Pattern, slope: Float) -> TextureResource? {
        let n = GraphicsSettings.profile.detailTextureSize
        let key = surfaceNormalKey(pattern, slope: slope, size: n)
        if let hit = cache[key] { return hit }
        return normalTexture(surfaceNormalBytes(pattern, slope: slope, size: n), size: n, key: key)
    }

    /// One surface `prewarmSurfaces` works out ahead: what `KitchenMaterial.surface` is given.
    public struct SurfaceWork: Sendable, Hashable {
        public var pattern: KitchenSurfaces.Pattern
        public var base: HexColor
        public var second: HexColor
        /// The normal map's steepest slope (0: no normal map).
        public var slope: Float

        public init(_ pattern: KitchenSurfaces.Pattern, base: HexColor, second: HexColor, slope: Float) {
            self.pattern = pattern
            self.base = base
            self.second = second
            self.slope = slope
        }
    }

    /// Works out the textures `KitchenMaterial.surface` will ask for (`work`), the pixels off the main thread and
    /// in parallel (a task each), so a scene built after it finds them cached and doesn't hitch on its first frame (the per-pixel pattern
    /// is the slow part, slowest in a Debug build). Only what the graphics tier draws: nothing on the simple
    /// tier, the colour and the normal maps above it. Await it before building the scene (a `RealityView`'s
    /// make closure); calling it again costs nothing.
    public static func prewarmSurfaces(_ work: [SurfaceWork]) async {
        guard KitchenMaterial.quality != .simple else { return }
        let n = size, detail = GraphicsSettings.profile.detailTextureSize
        let colours = work.filter { cache[surfaceKey($0.pattern, base: $0.base, second: $0.second)] == nil }
        let normals = work.filter {
            $0.slope > 0 && cache[surfaceNormalKey($0.pattern, slope: $0.slope, size: detail)] == nil
        }
        guard !colours.isEmpty || !normals.isEmpty else { return }
        // Every map at once, one child task each (off the main actor: the byte helpers are nonisolated), then the
        // textures made here in the order asked for.
        let pixels = await withTaskGroup(of: (normal: Bool, index: Int, bytes: [UInt8]).self,
                                         returning: (colour: [[UInt8]?], normal: [[UInt8]?]).self) { group in
            for (i, w) in colours.enumerated() {
                group.addTask(priority: .userInitiated) {
                    (false, i, KitchenTextures.surfaceBytes(w.pattern, base: w.base, second: w.second, size: n))
                }
            }
            for (i, w) in normals.enumerated() {
                group.addTask(priority: .userInitiated) {
                    (true, i, KitchenTextures.surfaceNormalBytes(w.pattern, slope: w.slope, size: detail))
                }
            }
            var colour = [[UInt8]?](repeating: nil, count: colours.count)
            var normal = [[UInt8]?](repeating: nil, count: normals.count)
            for await done in group {
                if done.normal { normal[done.index] = done.bytes } else { colour[done.index] = done.bytes }
            }
            return (colour, normal)
        }
        for (w, bytes) in zip(colours, pixels.colour) {
            let key = surfaceKey(w.pattern, base: w.base, second: w.second)
            guard cache[key] == nil, let bytes, let picture = image(rgba: bytes, size: n, linear: false),
                  let tex = texture(picture, name: "kitchen-\(key)") else { continue }
            cache[key] = tex
        }
        for (w, bytes) in zip(normals, pixels.normal) {
            let key = surfaceNormalKey(w.pattern, slope: w.slope, size: detail)
            guard cache[key] == nil, let bytes else { continue }
            _ = normalTexture(bytes, size: detail, key: key)
        }
    }

    private nonisolated static func surfaceKey(_ pattern: KitchenSurfaces.Pattern, base: HexColor,
                                               second: HexColor) -> String {
        "surface-\(pattern.rawValue)-\(base.rgb)-\(second.rgb)"
    }

    private nonisolated static func surfaceNormalKey(_ pattern: KitchenSurfaces.Pattern, slope: Float,
                                                     size n: Int) -> String {
        "surfaceNormal-\(pattern.rawValue)-\(n)-\(slope)"
    }

    /// A surface's colour pixels (RGBA, 8 bits each), `n` x `n`: any thread.
    private nonisolated static func surfaceBytes(_ pattern: KitchenSurfaces.Pattern, base: HexColor, second: HexColor,
                                                 size n: Int) -> [UInt8] {
        let a = SIMD3<Float>(Float(base.red), Float(base.green), Float(base.blue))
        let b = SIMD3<Float>(Float(second.red), Float(second.green), Float(second.blue))
        return rgba(size: n) { x, y in
            let s = KitchenSurfaces.sample(pattern, u: (Float(x) + 0.5) / Float(n), v: (Float(y) + 0.5) / Float(n))
            let c = (a + (b - a) * s.mix) * s.shade
            return SIMD4<Float>(c.x, c.y, c.z, 1)
        }
    }

    /// A surface's normal-map pixels (RGBA, 8 bits each), `n` x `n`: any thread.
    private nonisolated static func surfaceNormalBytes(_ pattern: KitchenSurfaces.Pattern, slope: Float,
                                                       size n: Int) -> [UInt8] {
        var heights = [Float](repeating: 0, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                heights[y * n + x] = KitchenSurfaces.sample(pattern, u: (Float(x) + 0.5) / Float(n),
                                                            v: (Float(y) + 0.5) / Float(n)).height
            }
        }
        var steepest: Float = 1e-6
        var gradients = [SIMD2<Float>](repeating: .zero, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let dx = heights[y * n + (x + 1) % n] - heights[y * n + (x + n - 1) % n]
                let dy = heights[((y + 1) % n) * n + x] - heights[((y + n - 1) % n) * n + x]
                gradients[y * n + x] = SIMD2<Float>(dx, dy)
                steepest = max(steepest, max(abs(dx), abs(dy)))
            }
        }
        let scale = slope / steepest
        return rgba(size: n) { x, y in
            let g = gradients[y * n + x] * scale
            let normal = simd_normalize(SIMD3<Float>(-g.x, -g.y, 1))
            return SIMD4<Float>(normal.x * 0.5 + 0.5, normal.y * 0.5 + 0.5, normal.z * 0.5 + 0.5, 1)
        }
    }

    private static func normalTexture(_ bytes: [UInt8], size n: Int, key: String) -> TextureResource? {
        guard let picture = image(rgba: bytes, size: n, linear: true),
              let tex = try? TextureResource(image: picture, withName: "kitchen-\(key)",
                                             options: .init(semantic: .normal))
        else { return nil }
        cache[key] = tex
        return tex
    }

    // MARK: Atmosphere textures

    /// A haze veil for a vertical sheet: `colour` with alpha 1 across the middle, easing to clear at all four
    /// edges (symmetric, so the sheet's UV orientation never matters). Tint and strength come from the material.
    public static func hazeSheet(_ colour: HexColor = KitchenPalette.wall) -> TextureResource? {
        let key = "haze-sheet-\(colour.rgb)"
        if let hit = cache[key] { return hit }
        let n = 128
        func plateau(_ t: Float) -> Float { smoothstep(0, 0.24, t) * smoothstep(0, 0.24, 1 - t) }
        let image = pixelImage(size: n, linear: false) { x, y in
            let a = plateau((Float(x) + 0.5) / Float(n)) * plateau((Float(y) + 0.5) / Float(n))
            return SIMD4<Float>(Float(colour.red) * a, Float(colour.green) * a, Float(colour.blue) * a, a)
        }
        guard let image, let tex = texture(image, name: "kitchen-\(key)") else { return nil }
        cache[key] = tex
        return tex
    }

    /// A haze band for a curtain: `colour` with alpha 1 along the texture's middle row (v = 0.5), easing to clear
    /// at v = 0 and v = 1 (symmetric, so map the curtain's foot to v = 0.5 and its top to either edge).
    public static func hazeBand(_ colour: HexColor = KitchenPalette.wall) -> TextureResource? {
        let key = "haze-band-\(colour.rgb)"
        if let hit = cache[key] { return hit }
        let n = 128
        let image = pixelImage(size: n, linear: false) { _, y in
            let t = abs((Float(y) + 0.5) / Float(n) - 0.5) * 2
            let a = pow(1 - smoothstep(0, 1, t), 1.6)
            return SIMD4<Float>(Float(colour.red) * a, Float(colour.green) * a, Float(colour.blue) * a, a)
        }
        guard let image, let tex = texture(image, name: "kitchen-\(key)") else { return nil }
        cache[key] = tex
        return tex
    }

    /// A soft shade band for where two things meet (a wall's foot on the cloth, a board's edge on the cloth): the
    /// warm contact brown with alpha 1 along the texture's middle row (v = 0.5), falling off quickly then slowly
    /// to clear at both edges, the way light is blocked most right in the corner. Symmetric, so it works whichever
    /// way a plane's texture coordinates run: centre the strip on the seam and the half under the object is hidden.
    public static func edgeShade(_ colour: HexColor = KitchenPalette.contact) -> TextureResource? {
        let key = "edge-shade-\(colour.rgb)"
        if let hit = cache[key] { return hit }
        let n = 128
        let image = pixelImage(size: n, linear: false) { _, y in
            let t = abs((Float(y) + 0.5) / Float(n) - 0.5) * 2
            // A tight dark core plus a long soft tail, clear at the edge.
            let a = (0.6 * exp(-9 * t * t) + 0.4 * exp(-2.5 * t)) * (1 - smoothstep(0.7, 1, t))
            return SIMD4<Float>(Float(colour.red) * a, Float(colour.green) * a, Float(colour.blue) * a, a)
        }
        guard let image, let tex = texture(image, name: "kitchen-\(key)") else { return nil }
        cache[key] = tex
        return tex
    }

    /// The life in a big tablecloth, laid over it as one see-through sheet: the creases of a cloth that was
    /// ironed and folded into `panels` x `panels` (each a soft shade with a thin catch of light beside it), and a
    /// slow mottle of light and shade across the whole cloth, so a large check never reads as a flat printed
    /// floor. Not tiled: one sheet covers one cloth. Clear at the outer 3% so the sheet has no edge. 512 square.
    public static func clothFolds(panels: Int = 4, shade: HexColor = KitchenPalette.contact,
                                  light: HexColor = KitchenPalette.chalk) -> TextureResource? {
        let key = "cloth-folds-\(panels)-\(shade.rgb)-\(light.rgb)"
        if let hit = cache[key] { return hit }
        let n = 512
        let p = Float(max(panels, 1))
        let tau = 2 * Float.pi
        // Distance (in panels) from `t` (0...1) to the nearest inner crease, signed so the light falls on one side.
        func crease(_ t: Float) -> Float {
            let x = t * p
            let nearest = min(max(x.rounded(), 1), p - 1)
            return p > 1 ? x - nearest : 10
        }
        let image = pixelImage(size: n, linear: false) { x, y in
            let u = (Float(x) + 0.5) / Float(n), v = (Float(y) + 0.5) / Float(n)
            var dark: Float = 0, bright: Float = 0
            for d in [crease(u), crease(v)] {
                // A crease about 2% of a panel wide: a shade just past the fold, a thin catch of light on it.
                dark = max(dark, 0.30 * exp(-pow((d - 0.012) / 0.022, 2)))
                bright = max(bright, 0.26 * exp(-pow((d + 0.006) / 0.008, 2)))
            }
            // The mottle: a few slow waves (whole numbers of cycles, so it never shows a seam), in -1...1.
            let m = (0.5 * sin(tau * (1 * u + 2 * v) + 0.7) + 0.3 * sin(tau * (3 * u - 1 * v) + 2.1)
                     + 0.2 * sin(tau * (2 * u + 3 * v) + 4.0))
            dark = max(dark, 0.16 * max(-m, 0))
            bright = max(bright, 0.10 * max(m, 0))
            let rim = smoothstep(0, 0.03, u) * smoothstep(0, 0.03, 1 - u) * smoothstep(0, 0.03, v) * smoothstep(0, 0.03, 1 - v)
            dark *= rim
            bright *= rim
            // The light over the shade (premultiplied).
            let a = bright + dark * (1 - bright)
            func c(_ l: Double, _ s: Double) -> Float { Float(l) * bright + Float(s) * dark * (1 - bright) }
            return SIMD4<Float>(c(light.red, shade.red), c(light.green, shade.green), c(light.blue, shade.blue), a)
        }
        guard let image, let tex = texture(image, name: "kitchen-\(key)") else { return nil }
        cache[key] = tex
        return tex
    }

    /// Radial horizon fade for the edge of a table: clear inside 65% of the radius, `colour` (default `wall`) at
    /// the rim. Laid over the cloth so the ground melts into the backdrop with no hard edge.
    public static func horizonFade(_ colour: HexColor = KitchenPalette.wall) -> TextureResource? {
        cached("horizon-\(colour.rgb)") { ctx, s in
            radial(ctx, s, colour: colour, stops: [(0, 0), (0.65, 0), (0.92, 1), (1, 1)])
        }
    }

    /// A mark shape (SF Symbol) in white on a clear ground with a soft chalk rim, for ground decals; tint it with
    /// an unlit material.
    public static func markDecal(symbol: String) -> TextureResource? {
        cached("mark-\(symbol)") { ctx, s in
            let config = UIImage.SymbolConfiguration(pointSize: s * 0.62, weight: .bold)
            guard let image = UIImage(systemName: symbol, withConfiguration: config)?
                .withTintColor(.white, renderingMode: .alwaysOriginal),
                let cg = image.cgImage else { return }
            let w = image.size.width, h = image.size.height
            let scale = min(s * 0.8 / w, s * 0.8 / h)
            let rect = CGRect(x: (s - w * scale) / 2, y: (s - h * scale) / 2, width: w * scale, height: h * scale)
            ctx.draw(cg, in: rect)
            // A symbol's `cgImage` is its black template (`withTintColor` is applied only when UIKit draws the
            // image), so paint white through the glyph's own alpha: the material's tint then colours it, instead
            // of multiplying black and drawing a hard black shape.
            ctx.setBlendMode(.sourceIn)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(rect)
        }
    }

    /// Draws an image with CoreGraphics (origin bottom-left, `size` x `size`).
    public static func image(size: Int = KitchenTextures.size, draw: (CGContext, CGFloat) -> Void) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(ctx, CGFloat(size))
        return ctx.makeImage()
    }

    /// A colour texture from a `CGImage` (mipmapped).
    public static func texture(_ image: CGImage, name: String? = nil) -> TextureResource? {
        try? TextureResource(image: image, withName: name, options: .init(semantic: .color))
    }

    /// A cached texture drawn by `draw` the first time `key` is asked for.
    public static func cached(_ key: String, draw: (CGContext, CGFloat) -> Void) -> TextureResource? {
        if let hit = cache[key] { return hit }
        guard let img = image(draw: draw), let tex = texture(img, name: "kitchen-\(key)") else { return nil }
        cache[key] = tex
        return tex
    }

    /// A material texture parameter that repeats (for tiling with `textureCoordinateTransform.scale`).
    public static func repeating(_ resource: TextureResource) -> MaterialParameters.Texture {
        let descriptor = MTLSamplerDescriptor()
        descriptor.sAddressMode = .repeat
        descriptor.tAddressMode = .repeat
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.mipFilter = .linear
        descriptor.maxAnisotropy = 4
        return MaterialParameters.Texture(resource, sampler: .init(descriptor))
    }

    // MARK: Palettes

    /// A palette for a toy painted in a few flat colours with one material: `colours` as equal vertical cells,
    /// left to right (cell i's middle is at u = (i + 0.5) / count; give every vertex of a part its cell's middle,
    /// so filtering never blends two cells). 64 x 64, colour (sRGB). `key` names it in the cache.
    public static func palette(_ key: String, colours: [HexColor]) -> TextureResource? {
        cells("palette-\(key)", count: colours.count, raw: false) { i in
            let c = colours[i]
            return SIMD4<Float>(Float(c.red), Float(c.green), Float(c.blue), 1)
        }
    }

    /// The same cells holding plain numbers in 0...1 (linear, raw): a palette's roughness or clearcoat.
    public static func paletteValues(_ key: String, values: [Float]) -> TextureResource? {
        cells("paletteValues-\(key)", count: values.count, raw: true) { i in
            SIMD4<Float>(values[i], values[i], values[i], 1)
        }
    }

    /// `count` equal vertical cells across a 64 x 64 texture, cell i filled with `cell(i)`: colour (sRGB) or,
    /// `raw`, plain linear numbers.
    private static func cells(_ key: String, count: Int, raw: Bool, cell: (Int) -> SIMD4<Float>) -> TextureResource? {
        if let hit = cache[key] { return hit }
        guard count > 0 else { return nil }
        let n = 64
        let image = pixelImage(size: n, linear: raw) { x, _ in cell(min(x * count / n, count - 1)) }
        guard let image,
              let tex = try? TextureResource(image: image, withName: "kitchen-\(key)",
                                             options: .init(semantic: raw ? .raw : .color))
        else { return nil }
        cache[key] = tex
        return tex
    }

    // MARK: Drawing helpers

    /// Hermite smoothstep: 0 below `e0`, 1 above `e1`.
    nonisolated static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = min(max((x - e0) / max(e1 - e0, 1e-6), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// An RGBA image whose pixels come from `pixel(x, y)` (components 0...1, premultiplied; row 0 is the top).
    /// `linear` stores the values as they are (for normal and roughness data) instead of as sRGB colour.
    private static func pixelImage(size n: Int, linear: Bool, pixel: (Int, Int) -> SIMD4<Float>) -> CGImage? {
        image(rgba: rgba(size: n, pixel: pixel), size: n, linear: linear)
    }

    /// `n` x `n` pixels (RGBA, 8 bits each) from `pixel` (0 ... 1 each): any thread.
    private nonisolated static func rgba(size n: Int, pixel: (Int, Int) -> SIMD4<Float>) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let p = pixel(x, y)
                let i = (y * n + x) * 4
                bytes[i] = UInt8(min(max(p.x, 0), 1) * 255 + 0.5)
                bytes[i + 1] = UInt8(min(max(p.y, 0), 1) * 255 + 0.5)
                bytes[i + 2] = UInt8(min(max(p.z, 0), 1) * 255 + 0.5)
                bytes[i + 3] = UInt8(min(max(p.w, 0), 1) * 255 + 0.5)
            }
        }
        return bytes
    }

    /// An image of `rgba` pixels (`rgba(size:pixel:)`), sRGB or, `linear`, linear.
    private static func image(rgba: [UInt8], size n: Int, linear: Bool) -> CGImage? {
        var bytes = rgba
        let space = (linear ? CGColorSpace(name: CGColorSpace.linearSRGB) : CGColorSpace(name: CGColorSpace.sRGB))
            ?? CGColorSpaceCreateDeviceRGB()
        return bytes.withUnsafeMutableBytes { raw -> CGImage? in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
    }

    /// The height field (any range) behind a detail pattern, `size` x `size`, tiling in both directions.
    private static func heightField(_ detail: Detail, size n: Int) -> [Float] {
        let tau = 2 * Float.pi
        // Fixed waves (integer frequencies, so every pattern repeats exactly across the tile).
        let plaster: [(Float, Float, Float, Float)] = [(2, 1, 1.0, 0.3), (-1, 3, 0.8, 1.9), (3, -2, 0.6, 4.1),
                                                       (5, 4, 0.35, 2.2), (-6, 5, 0.3, 5.3), (7, -3, 0.25, 0.7),
                                                       (-9, -8, 0.15, 3.3), (11, 6, 0.12, 1.1)]
        let stone: [(Float, Float, Float, Float)] = [(13, 7, 0.5, 0.4), (-11, 17, 0.45, 2.0), (19, -14, 0.4, 4.4),
                                                     (-23, -9, 0.35, 1.6), (29, 21, 0.3, 3.7), (-31, 26, 0.25, 5.9),
                                                     (37, -33, 0.2, 2.8), (3, 2, 0.3, 0.9)]
        let glaze: [(Float, Float, Float, Float)] = [(1, 2, 1.0, 0.2), (3, -1, 0.7, 2.5), (-2, 4, 0.5, 4.0), (5, 3, 0.3, 1.2)]
        var h = [Float](repeating: 0, count: n * n)
        for y in 0..<n {
            let v = Float(y) / Float(n)
            for x in 0..<n {
                let u = Float(x) / Float(n)
                var value: Float = 0
                switch detail {
                case .weave:
                    let f: Float = 24
                    value = sin(tau * f * u) * sin(tau * f * v) * 0.6 + sin(tau * f * 2 * u) * 0.15
                case .grain:
                    let wobble = 0.06 * sin(tau * 2 * u + 1.3) + 0.02 * sin(tau * 5 * u + 0.4)
                    value = sin(tau * (7 * v + wobble)) * 0.6
                        + sin(tau * (31 * v + 0.5 * wobble)) * 0.25
                        + sin(tau * (61 * v + 3 * u)) * 0.1
                case .plaster, .stone, .glaze:
                    let waves = detail == .plaster ? plaster : (detail == .stone ? stone : glaze)
                    for w in waves { value += w.2 * sin(tau * (w.0 * u + w.1 * v) + w.3) }
                }
                h[y * n + x] = value
            }
        }
        return h
    }

    private static func fill(_ ctx: CGContext, _ colour: HexColor, _ rect: CGRect) {
        ctx.setFillColor(colour.uiColor.cgColor)
        ctx.fill(rect)
    }

    private static func radial(_ ctx: CGContext, _ s: CGFloat, colour: HexColor, stops: [(CGFloat, CGFloat)]) {
        let colours = stops.map { colour.uiColor(alpha: $0.1).cgColor } as CFArray
        var locations = stops.map(\.0)
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours,
                                        locations: &locations) else { return }
        let c = CGPoint(x: s / 2, y: s / 2)
        ctx.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: s / 2,
                               options: [.drawsAfterEndLocation])
    }
}
#endif
