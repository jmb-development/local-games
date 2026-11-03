#if os(iOS)
import CoreGraphics
import Metal
import RealityKit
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

    /// Radial falloff for contact shadows: `KitchenPalette.contact`, opaque at the centre, clear at the rim. The
    /// material sets the overall strength.
    public static func contactFalloff() -> TextureResource? {
        cached("contact") { ctx, s in
            radial(ctx, s, colour: KitchenPalette.contact, stops: [(0, 1), (0.45, 0.7), (1, 0)])
        }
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

    // MARK: Drawing helpers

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
