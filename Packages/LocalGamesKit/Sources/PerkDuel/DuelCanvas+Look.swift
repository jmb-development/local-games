#if os(iOS)
import SwiftUI
import CoreGraphics
import UIKit
import GameCore
import AppUI
import RealtimeKit

// The toy-on-a-kitchen-table finish for the Splat Pack canvas: generated cloth and wood tiles (drawn once with
// CoreGraphics, then filled as tiled images), layered soft shadows, lacquered pea beads, landing splats and the
// set pieces on the wood round the cloth. Everything that can be built once is cached here, so a frame only
// fills shapes. The caches are touched only from the canvas's drawing, which runs on the main thread.

/// Canvas symbol tags besides the avatars (which are tagged by player id).
enum DuelSymbol: Hashable {
    /// A rival's name pill, laid out once instead of resolving text every frame.
    case name(PlayerID)
}

/// A rival's name as a cream pill over the cloth (a canvas symbol).
struct DuelNameTag: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.caption2.weight(.bold))
            .fontDesign(.rounded)
            .lineLimit(1)
            .foregroundStyle(AppTheme.Ink.onFill)
            .padding(.horizontal, 5)
            .background(KitchenPalette.chalk.color.opacity(0.88), in: .capsule)
            .fixedSize()
    }
}

// MARK: - Generated tiles

/// The cloth and wood tiles, drawn once per theme and size and kept as SwiftUI images.
enum DuelTextures {
    nonisolated(unsafe) private static var images: [String: Image] = [:]

    /// Table units one cloth tile spans (one full check repeat for gingham).
    static func clothTile(_ theme: PerkDuel.TableTheme) -> Double {
        let cell = TablePaint.cloth(theme).cell
        return cell > 0 ? cell * 2 : 48
    }

    /// Table units one wood tile spans (four planks).
    static let woodTile: Double = 160

    /// The cloth for `theme`: linen with a fine cross weave and, for gingham, see-through bands that cross darker.
    static func cloth(_ theme: PerkDuel.TableTheme, pixels: Int) -> Image? {
        let key = "cloth-\(theme.rawValue)-\(pixels)"
        if let hit = images[key] { return hit }
        let units = clothTile(theme)
        let paint = clothHex(theme)
        guard let cg = draw(pixels: pixels, { ctx, s in
            fill(ctx, paint.base, alpha: 1, CGRect(x: 0, y: 0, width: s, height: s))
            if paint.opacity > 0 {
                let half = s / 2
                fill(ctx, paint.check, alpha: paint.opacity, CGRect(x: 0, y: 0, width: half, height: s))
                fill(ctx, paint.check, alpha: paint.opacity, CGRect(x: 0, y: 0, width: s, height: half))
            }
            // A thread about every table unit, alternately darker and lighter, both ways.
            let threads = max(Int(units.rounded()), 8)
            let pitch = s / CGFloat(threads)
            let line = max(1, pitch * 0.28)
            for k in 0..<threads {
                let t = CGFloat(k) * pitch
                let a: CGFloat = k % 3 == 0 ? 0.055 : 0.03
                ctx.setFillColor(CGColor(gray: 0.2, alpha: a))
                ctx.fill(CGRect(x: 0, y: t, width: s, height: line))
                ctx.setFillColor(CGColor(gray: 1, alpha: a * 1.4))
                ctx.fill(CGRect(x: t + pitch * 0.5, y: 0, width: line, height: s))
            }
            // Sparse slubs in the weave so the cloth never reads as flat colour.
            var seed: UInt32 = 0x9E37_79B9 &+ UInt32(theme.rawValue)
            func next() -> CGFloat {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                return CGFloat(seed >> 8) / CGFloat(1 << 24)
            }
            for _ in 0..<(threads * 3) {
                let x = next() * s, y = next() * s
                let w = pitch * (1.5 + next() * 2.5)
                ctx.setFillColor(CGColor(gray: next() > 0.5 ? 1 : 0.25, alpha: 0.05))
                ctx.fill(CGRect(x: x, y: y, width: w, height: line))
            }
        }) else { return nil }
        let image = Image(decorative: cg, scale: 1)
        images[key] = image
        return image
    }

    /// The wooden table: four planks with wavy grain, a darker seam between them and a few knots. Seamless.
    static func wood(pixels: Int) -> Image? {
        let key = "wood-\(pixels)"
        if let hit = images[key] { return hit }
        let tone = KitchenPalette.woodLight
        guard let cg = draw(pixels: pixels, { ctx, s in
            fill(ctx, tone, alpha: 1, CGRect(x: 0, y: 0, width: s, height: s))
            let planks = 4
            let plank = s / CGFloat(planks)
            let dark = tone.mixed(with: KitchenPalette.chocolate, amount: 0.3)
            let light = tone.mixed(with: KitchenPalette.chalk, amount: 0.16)
            for p in 0..<planks {
                let y0 = CGFloat(p) * plank
                // Each plank a touch lighter or darker than its neighbour.
                fill(ctx, p % 2 == 0 ? light : dark, alpha: 0.12, CGRect(x: 0, y: y0, width: s, height: plank))
                for g in 0..<7 {
                    let base = y0 + plank * (CGFloat(g) + 0.5) / 7
                    let amp = plank * 0.05 * CGFloat(1 + (g + p) % 3)
                    let waves = CGFloat(1 + (g * 3 + p) % 3)
                    let phase = CGFloat(g * 7 + p * 13)
                    ctx.beginPath()
                    var x: CGFloat = 0
                    ctx.move(to: CGPoint(x: 0, y: base + amp * sin(phase)))
                    while x <= s {
                        ctx.addLine(to: CGPoint(x: x, y: base + amp * sin(phase + x / s * .pi * 2 * waves)))
                        x += s / 64
                    }
                    ctx.setStrokeColor((g % 2 == 0 ? dark : light).uiColor(alpha: g % 2 == 0 ? 0.32 : 0.4).cgColor)
                    ctx.setLineWidth(max(1, s / 256 * (g % 3 == 0 ? 1.6 : 1)))
                    ctx.strokePath()
                }
                // The seam between planks.
                fill(ctx, KitchenPalette.chocolate, alpha: 0.35, CGRect(x: 0, y: y0, width: s, height: max(1, s / 256 * 1.5)))
            }
            // Two knots.
            let knots: [(CGFloat, CGFloat)] = [(0.3, 0.37), (0.72, 0.86)]
            for (fx, fy) in knots {
                let c = CGPoint(x: s * fx, y: s * fy)
                for ring in 0..<3 {
                    let r = s * (0.012 + 0.01 * CGFloat(ring))
                    ctx.setStrokeColor(dark.uiColor(alpha: 0.35 - 0.08 * CGFloat(ring)).cgColor)
                    ctx.setLineWidth(max(1, s / 256))
                    ctx.strokeEllipse(in: CGRect(x: c.x - r * 1.8, y: c.y - r, width: r * 3.6, height: r * 2))
                }
            }
        }) else { return nil }
        let image = Image(decorative: cg, scale: 1)
        images[key] = image
        return image
    }

    /// Builds the tiles a screen will need before its first frame.
    static func prewarm(pixels: Int) {
        _ = wood(pixels: pixels)
        for theme in PerkDuel.TableTheme.allCases { _ = cloth(theme, pixels: pixels) }
    }

    private static func clothHex(_ theme: PerkDuel.TableTheme) -> (base: HexColor, check: HexColor, opacity: CGFloat) {
        switch theme {
        case .breakfast:
            return (KitchenPalette.linen, KitchenPalette.ginghamBlue, CGFloat(KitchenPalette.ginghamOpacity2D))
        case .picnic:
            return (KitchenPalette.linen, KitchenPalette.ginghamRed, 0.13)
        case .party:
            return (KitchenPalette.linen.mixed(with: KitchenPalette.glazes[2], amount: 0.14), KitchenPalette.linen, 0)
        }
    }

    private static func fill(_ ctx: CGContext, _ colour: HexColor, alpha: CGFloat, _ rect: CGRect) {
        ctx.setFillColor(colour.uiColor(alpha: alpha).cgColor)
        ctx.fill(rect)
    }

    private static func draw(pixels: Int, _ body: (CGContext, CGFloat) -> Void) -> CGImage? {
        let n = max(pixels, 32)
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        body(ctx, CGFloat(n))
        return ctx.makeImage()
    }
}

// MARK: - Paint worked out once

/// Gradients and colours built once (a frame only looks them up).
enum DuelLook {
    /// The soft falloff under round pieces: warm contact brown fading to nothing.
    static let shadowFalloff = Gradient(colors: [KitchenPalette.contact.color.opacity(0.26),
                                                 KitchenPalette.contact.color.opacity(0.1),
                                                 KitchenPalette.contact.color.opacity(0)])
    /// Window light across the cloth: a warm bright pool toward the top left, the far corners a touch dimmer.
    static let lightPool = Gradient(stops: [.init(color: KitchenPalette.window.color.opacity(0.32), location: 0),
                                            .init(color: KitchenPalette.window.color.opacity(0), location: 0.5),
                                            .init(color: KitchenPalette.contact.color.opacity(0.07), location: 1)])

    /// Each palette colour as a lacquered bead: a cream highlight, the bright colour, its deep shade at the edge.
    static let beads: [Gradient] = (0..<PlayerPalette.count).map { i in
        let t = PlayerTint(index: i)
        let bright = HexColor(red: t.red, green: t.green, blue: t.blue)
        let deep = HexColor(PlayerTint.deepHex[i % PlayerTint.deepHex.count])
        return Gradient(stops: [.init(color: bright.mixed(with: KitchenPalette.chalk, amount: 0.6).color, location: 0),
                                .init(color: bright.color, location: 0.42),
                                .init(color: deep.color, location: 1)])
    }
    /// A bead in pea green, for a pea with no known shooter.
    static let peaBead = Gradient(stops: [.init(color: KitchenPalette.leaf.mixed(with: KitchenPalette.chalk, amount: 0.6).color, location: 0),
                                          .init(color: KitchenPalette.leaf.color, location: 0.42),
                                          .init(color: KitchenPalette.leaf.mixed(with: KitchenPalette.chocolate, amount: 0.35).color, location: 1)])

    /// Bright and deep colours by palette index (the deep one also edges splats).
    static let bright: [Color] = (0..<PlayerPalette.count).map { Color(paletteIndex: $0) }
    static let deep: [Color] = (0..<PlayerPalette.count).map { Color(buttonPaletteIndex: $0) }

    /// The bead gradient for palette index `index` (nil: pea green).
    static func bead(_ index: Int?) -> Gradient {
        guard let index else { return peaBead }
        return beads[PlayerTint.wrappedIndex(index)]
    }

    // MARK: Splat shapes

    private struct StainKey: Hashable {
        var seed: Int
        var x: Int
        var y: Int
        var size: Int
    }

    nonisolated(unsafe) private static var stainShapes: [StainKey: Path] = [:]

    /// A stain's soft blob (smooth lobes round its centre), built once per stain.
    static func stainShape(_ s: DuelStains.Stain) -> Path {
        let key = StainKey(seed: s.seed, x: Int(s.position.x * 4), y: Int(s.position.y * 4), size: Int(s.size * 4))
        if let hit = stainShapes[key] { return hit }
        if stainShapes.count > DuelStains.cap * 3 { stainShapes.removeAll(keepingCapacity: true) }
        let path = blob(center: s.position, radius: s.size, seed: s.seed, lobes: 9)
        stainShapes[key] = path
        return path
    }

    /// A smooth, lumpy blob: `lobes` points at seeded radii joined by curves through their midpoints.
    static func blob(center p: Vec2, radius: Double, seed: Int, lobes: Int) -> Path {
        let n = max(lobes, 5)
        let turn = Double(seed % 7) * 0.3
        var points: [CGPoint] = []
        points.reserveCapacity(n)
        for k in 0..<n {
            let wob = 0.72 + 0.34 * Double((seed >> (k % 13)) & 3) / 3
            points.append((p + Vec2(angle: Double(k) / Double(n) * 2 * .pi + turn, length: radius * wob)).cgPoint)
        }
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        var path = Path()
        path.move(to: mid(points[n - 1], points[0]))
        for k in 0..<n {
            path.addQuadCurve(to: mid(points[k], points[(k + 1) % n]), control: points[k])
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Drawing

extension DuelRenderer {
    /// A soft round shadow on the cloth under a piece of `radius` at `centre`, cast down and to the right by
    /// `drop` (more for taller or lifted pieces): a wide faint falloff plus a tight contact patch. Low tier: one
    /// flat patch.
    static func softShadow(_ ctx: inout GraphicsContext, centre c: Vec2, radius r: Double, drop: Double,
                           strength: Double = 1, detail: DuelDetail) {
        guard r > 0, strength > 0.01 else { return }
        let offset = Vec2(drop * 0.55, drop)
        if detail.softShadows {
            let far = c + offset * 1.4
            let spread = r * 1.45
            var faint = ctx
            faint.opacity *= strength
            faint.fill(Path(ellipseIn: CGRect(x: far.x - spread, y: far.y - spread * 0.9, width: spread * 2,
                                              height: spread * 1.8)),
                       with: .radialGradient(DuelLook.shadowFalloff, center: far.cgPoint, startRadius: r * 0.45,
                                             endRadius: spread))
            let near = c + offset * 0.45
            faint.fill(Path(ellipseIn: CGRect(x: near.x - r * 0.98, y: near.y - r * 0.9, width: r * 1.96, height: r * 1.8)),
                       with: .color(KitchenPalette.contact.color.opacity(0.16)))
        } else {
            let at = c + offset
            ctx.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)),
                     with: .color(KitchenPalette.contact.color.opacity(0.22 * strength)))
        }
    }

    /// A soft shadow under a box piece: three widening rounded rectangles (no blur filter), or one flat one.
    static func boxShadow(_ ctx: inout GraphicsContext, _ rect: CGRect, corner: CGFloat, detail: DuelDetail) {
        guard detail.softShadows else {
            ctx.fill(Path(roundedRect: rect.offsetBy(dx: 3, dy: 5), cornerRadius: corner), with: .color(TablePaint.shadow))
            return
        }
        let ink = KitchenPalette.contact.color
        ctx.fill(Path(roundedRect: rect.insetBy(dx: -5, dy: -5).offsetBy(dx: 5, dy: 9), cornerRadius: corner + 5),
                 with: .color(ink.opacity(0.06)))
        ctx.fill(Path(roundedRect: rect.insetBy(dx: -2, dy: -2).offsetBy(dx: 4, dy: 6.5), cornerRadius: corner + 2),
                 with: .color(ink.opacity(0.08)))
        ctx.fill(Path(roundedRect: rect.offsetBy(dx: 1.5, dy: 2.5), cornerRadius: corner), with: .color(ink.opacity(0.14)))
    }

    /// The wood under everything on screen, as the generated plank tile (flat wood if the tile is missing).
    static func drawWoodSurface(_ ctx: inout GraphicsContext, visible: AABB, detail: DuelDetail) {
        let rect = CGRect(x: visible.min.x, y: visible.min.y, width: visible.max.x - visible.min.x,
                          height: visible.max.y - visible.min.y)
        guard let tile = DuelTextures.wood(pixels: detail.textureSize) else {
            ctx.fill(Path(rect), with: .color(TablePaint.wood))
            return
        }
        ctx.fill(Path(rect), with: .tiledImage(tile, origin: .zero,
                                               scale: CGFloat(DuelTextures.woodTile) / CGFloat(detail.textureSize)))
    }

    /// The cloth's woven surface (the tile), clipped to the cloth and to the screen.
    static func drawClothSurface(_ ctx: inout GraphicsContext, arena: PerkDuel.Arena, theme: PerkDuel.TableTheme,
                                 visible: AABB, detail: DuelDetail) -> Bool {
        guard let tile = DuelTextures.cloth(theme, pixels: detail.textureSize) else { return false }
        let x0 = max(0, visible.min.x), x1 = min(arena.width, visible.max.x)
        let y0 = max(0, visible.min.y), y1 = min(arena.height, visible.max.y)
        guard x1 > x0, y1 > y0 else { return true }
        var c = ctx
        c.clip(to: Path(roundedRect: CGRect(x: 0, y: 0, width: arena.width, height: arena.height), cornerRadius: 10))
        c.fill(Path(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)),
               with: .tiledImage(tile, origin: .zero,
                                 scale: CGFloat(DuelTextures.clothTile(theme)) / CGFloat(detail.textureSize)))
        return true
    }

    /// The warm pool of window light across the cloth (standard and high tiers).
    static func drawLightPool(_ ctx: inout GraphicsContext, arena: PerkDuel.Arena, detail: DuelDetail) {
        guard detail.lightPool else { return }
        let table = CGRect(x: 0, y: 0, width: arena.width, height: arena.height)
        let centre = CGPoint(x: arena.width * 0.36, y: arena.height * 0.3)
        ctx.fill(Path(roundedRect: table, cornerRadius: 10),
                 with: .radialGradient(DuelLook.lightPool, center: centre, startRadius: 0,
                                       endRadius: max(arena.width, arena.height) * 0.78))
    }

    // MARK: Splats

    /// Paint left where peas burst: soft lumpy blobs in the shooter's colour with a deeper pool, a few droplets
    /// and (high tier) a wet gloss that dries. A fresh one lands with a quick grow and throws droplets outward.
    static func drawSplats(_ ctx: inout GraphicsContext, _ stains: [DuelStains.Stain], paletteOf: [Int: Int],
                           time: Double, visible: AABB, detail: DuelDetail) {
        for s in stains {
            let a = DuelStains.opacity(s, at: time)
            guard a > 0.01 else { continue }
            let p = s.position
            let reach = s.size * 3
            guard p.x > visible.min.x - reach, p.x < visible.max.x + reach, p.y > visible.min.y - reach,
                  p.y < visible.max.y + reach else { continue }
            let index = s.seat.flatMap { paletteOf[$0] }
            let bright = index.map { DuelLook.bright[PlayerTint.wrappedIndex($0)] } ?? DuelColors.pea
            let deep = index.map { DuelLook.deep[PlayerTint.wrappedIndex($0)] } ?? KitchenPalette.leaf.mixed(with: KitchenPalette.chocolate, amount: 0.35).color
            let age = time - s.born
            let grow = DuelMotion.splatGrow(age: age)
            var c = ctx
            c.opacity *= a
            if grow != 1 {
                c.translateBy(x: p.x, y: p.y)
                c.scaleBy(x: grow, y: grow)
                c.translateBy(x: -p.x, y: -p.y)
            }
            let shape = DuelLook.stainShape(s)
            // Soft edge: a faint wider rim under the body.
            c.stroke(shape, with: .color(bright.opacity(0.28)), style: StrokeStyle(lineWidth: max(2, s.size * 0.32),
                                                                                      lineJoin: .round))
            c.fill(shape, with: .color(bright.opacity(0.74)))
            c.stroke(shape, with: .color(deep.opacity(0.35)), lineWidth: 1)
            // The thicker pool of paint in the middle.
            let pool = s.size * 0.42
            c.fill(Path(ellipseIn: CGRect(x: p.x - pool, y: p.y - pool * 0.9 + 0.6, width: pool * 2, height: pool * 1.8)),
                   with: .color(deep.opacity(0.22)))
            for k in 0..<3 {
                let ang = Double((s.seed >> (k * 3)) & 31) / 31 * 2 * .pi
                let q = p + Vec2(angle: ang, length: s.size * (1.35 + 0.25 * Double(k)))
                let d = max(1.2, s.size * (0.16 - 0.025 * Double(k)))
                c.fill(Path(ellipseIn: CGRect(x: q.x - d, y: q.y - d, width: d * 2, height: d * 2)),
                       with: .color(bright.opacity(0.8)))
            }
            if detail.wetSheen {
                let wet = DuelMotion.wetness(age: age)
                if wet > 0.02 {
                    let g = CGRect(x: p.x - s.size * 0.55, y: p.y - s.size * 0.62, width: s.size * 0.62, height: s.size * 0.34)
                    c.fill(Path(ellipseIn: g), with: .color(.white.opacity(0.45 * wet)))
                }
            }
            if let t = DuelMotion.splashProgress(age: age) {
                drawSplash(&ctx, s, bright: bright, progress: t, droplets: detail.splashDroplets)
            }
        }
    }

    /// A fresh splat's burst: droplets flying out and shrinking, and a ring spreading and fading.
    private static func drawSplash(_ ctx: inout GraphicsContext, _ s: DuelStains.Stain, bright: Color,
                                   progress t: Double, droplets: Int) {
        let p = s.position
        let ease = 1 - (1 - t) * (1 - t)
        let ring = s.size * (0.9 + 1.3 * ease)
        ctx.stroke(Path(ellipseIn: CGRect(x: p.x - ring, y: p.y - ring, width: ring * 2, height: ring * 2)),
                   with: .color(DuelColors.chalk.opacity(0.85 * (1 - t))), lineWidth: 2.5 * (1 - t) + 0.5)
        for k in 0..<droplets {
            let ang = Double(k) / Double(max(droplets, 1)) * 2 * .pi + Double((s.seed >> (k % 11)) & 7) * 0.13
            let far = s.size * (1.1 + 1.6 * ease) * (0.8 + 0.08 * Double(k % 4))
            let q = p + Vec2(angle: ang, length: far)
            let d = max(0.8, s.size * 0.2 * (1 - t * 0.7))
            ctx.fill(Path(ellipseIn: CGRect(x: q.x - d, y: q.y - d, width: d * 2, height: d * 2)),
                     with: .color(bright.opacity(0.95)))
        }
    }

    // MARK: Set pieces on the wood

    nonisolated(unsafe) private static var edgeCache: (width: Double, height: Double, props: [DuelEdgeProp])?

    /// The cutlery, napkin, bread board, salt dish and mug lying on the wood just past the cloth (those this tier
    /// keeps, and only those near the screen).
    static func drawEdgeProps(_ ctx: inout GraphicsContext, arena: PerkDuel.Arena, theme: PerkDuel.TableTheme,
                              visible: AABB, detail: DuelDetail) {
        let props: [DuelEdgeProp]
        if let cached = edgeCache, cached.width == arena.width, cached.height == arena.height {
            props = cached.props
        } else {
            props = DuelEdgeProps.layout(width: arena.width, height: arena.height)
            edgeCache = (arena.width, arena.height, props)
        }
        for (i, prop) in props.enumerated() where detail.keeps(edgeProp: i) {
            let p = prop.position
            let reach = prop.length
            guard p.x > visible.min.x - reach, p.x < visible.max.x + reach, p.y > visible.min.y - reach,
                  p.y < visible.max.y + reach else { continue }
            var c = ctx
            c.translateBy(x: p.x, y: p.y)
            c.rotate(by: .radians(prop.angle))
            drawEdgeProp(&c, prop, theme: theme, detail: detail)
        }
    }

    /// One set piece in its own frame: centred on the origin, long axis along x.
    private static func drawEdgeProp(_ c: inout GraphicsContext, _ prop: DuelEdgeProp, theme: PerkDuel.TableTheme,
                                     detail: DuelDetail) {
        let l = prop.length
        let steel = TablePaint.steel, edge = TablePaint.steelDark
        let ink = KitchenPalette.contact.color
        func shadow(_ path: Path, dx: CGFloat = 2, dy: CGFloat = 3) {
            c.fill(path.offsetBy(dx: dx, dy: dy), with: .color(ink.opacity(detail.softShadows ? 0.16 : 0.2)))
        }
        switch prop.kind {
        case .knife:
            let handle = Path(roundedRect: CGRect(x: -l / 2, y: -3.2, width: l * 0.4, height: 6.4), cornerRadius: 3.2)
            var blade = Path()
            blade.move(to: CGPoint(x: -l / 2 + l * 0.38, y: -2.6))
            blade.addLine(to: CGPoint(x: l / 2 - 6, y: -2.6))
            blade.addQuadCurve(to: CGPoint(x: l / 2, y: 2.6), control: CGPoint(x: l / 2, y: -2.6))
            blade.addLine(to: CGPoint(x: -l / 2 + l * 0.38, y: 2.6))
            blade.closeSubpath()
            shadow(handle); shadow(blade)
            c.fill(blade, with: .color(steel))
            c.stroke(blade, with: .color(edge), lineWidth: 0.8)
            c.fill(Path(CGRect(x: -l / 2 + l * 0.42, y: -2.1, width: l * 0.5, height: 1.1)), with: .color(.white.opacity(0.6)))
            c.fill(handle, with: .color(TablePaint.woodEdge))
            c.fill(Path(ellipseIn: CGRect(x: -l / 2 + l * 0.1, y: -1, width: 2, height: 2)), with: .color(steel))
            c.fill(Path(ellipseIn: CGRect(x: -l / 2 + l * 0.27, y: -1, width: 2, height: 2)), with: .color(steel))
        case .fork:
            var fork = Path()
            fork.addRoundedRect(in: CGRect(x: -l / 2, y: -2.4, width: l * 0.62, height: 4.8), cornerSize: CGSize(width: 2.4, height: 2.4))
            fork.addRoundedRect(in: CGRect(x: -l / 2 + l * 0.6, y: -5, width: l * 0.12, height: 10), cornerSize: CGSize(width: 3, height: 3))
            for k in 0..<4 {
                let y = -4.4 + Double(k) * 2.9
                fork.addRoundedRect(in: CGRect(x: -l / 2 + l * 0.68, y: y, width: l * 0.32, height: 1.6),
                                    cornerSize: CGSize(width: 0.8, height: 0.8))
            }
            shadow(fork)
            c.fill(fork, with: .color(steel))
            c.stroke(fork, with: .color(edge), lineWidth: 0.6)
        case .spoon:
            let handle = Path(roundedRect: CGRect(x: -l / 2, y: -2.2, width: l * 0.62, height: 4.4), cornerRadius: 2.2)
            let bowl = Path(ellipseIn: CGRect(x: -l / 2 + l * 0.58, y: -6, width: l * 0.42, height: 12))
            shadow(handle); shadow(bowl)
            c.fill(handle, with: .color(steel))
            c.fill(bowl, with: .color(steel))
            c.stroke(bowl, with: .color(edge), lineWidth: 0.8)
            c.fill(Path(ellipseIn: CGRect(x: -l / 2 + l * 0.66, y: -3.6, width: l * 0.18, height: 4)), with: .color(.white.opacity(0.65)))
        case .napkin:
            let square = CGRect(x: -l / 2, y: -l / 2, width: l, height: l)
            let cloth = Path(roundedRect: square, cornerRadius: 3)
            shadow(cloth, dx: 3, dy: 4)
            let tone: Color
            switch theme {
            case .breakfast: tone = KitchenPalette.ginghamBlue.color
            case .picnic: tone = KitchenPalette.ginghamRed.color
            case .party: tone = TablePaint.glaze(2)
            }
            c.fill(cloth, with: .color(TablePaint.chalk))
            c.stroke(Path(roundedRect: square.insetBy(dx: 4, dy: 4), cornerRadius: 2), with: .color(tone.opacity(0.45)),
                     lineWidth: 2)
            var fold = Path()
            fold.move(to: CGPoint(x: -l / 2 + 2, y: -l / 2 + 2))
            fold.addLine(to: CGPoint(x: l / 2 - 2, y: l / 2 - 2))
            c.stroke(fold, with: .color(ink.opacity(0.12)), lineWidth: 1.2)
            c.stroke(cloth, with: .color(TablePaint.outline.opacity(0.6)), lineWidth: 1)
        case .breadBoard:
            let board = CGRect(x: -l / 2, y: -32, width: l, height: 64)
            let shape = Path(roundedRect: board, cornerRadius: 8)
            shadow(shape, dx: 4, dy: 6)
            c.fill(Path(roundedRect: board.offsetBy(dx: 0, dy: 2.5), cornerRadius: 8), with: .color(TablePaint.woodEdge))
            c.fill(shape, with: .color(TablePaint.rawWood))
            var grain = Path()
            for k in 1..<6 {
                let y = board.minY + board.height * Double(k) / 6
                grain.move(to: CGPoint(x: board.minX + 6, y: y))
                grain.addQuadCurve(to: CGPoint(x: board.maxX - 6, y: y + 1.5), control: CGPoint(x: 0, y: y - 2.5))
            }
            c.stroke(grain, with: .color(TablePaint.woodEdge.opacity(0.25)), lineWidth: 1)
            c.fill(Path(ellipseIn: CGRect(x: board.minX + 6, y: -4, width: 8, height: 8)), with: .color(TablePaint.woodEdge))
            for k in 0..<5 {
                let q = CGPoint(x: Double(k) * 7 - 10, y: Double((k * 5) % 9) - 4)
                c.fill(Path(ellipseIn: CGRect(x: q.x, y: q.y, width: 2.2, height: 1.8)), with: .color(TablePaint.crust))
            }
            c.stroke(shape, with: .color(TablePaint.outline.opacity(0.7)), lineWidth: 1)
        case .saltDish:
            let r = l / 2
            let dish = Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            shadow(dish)
            c.fill(dish, with: .color(TablePaint.ceramic))
            c.fill(Path(ellipseIn: CGRect(x: -r * 0.66, y: -r * 0.66, width: r * 1.32, height: r * 1.32)),
                   with: .color(TablePaint.chalk))
            c.stroke(dish, with: .color(TablePaint.glaze(1).opacity(0.8)), lineWidth: 1.5)
            c.stroke(dish, with: .color(TablePaint.outline.opacity(0.6)), lineWidth: 0.8)
        case .mug:
            let r = l / 2
            let body = Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
            let handle = Path(ellipseIn: CGRect(x: -r * 1.45, y: -r * 0.35, width: r * 0.75, height: r * 0.7))
            shadow(body, dx: 3, dy: 5)
            c.stroke(handle, with: .color(TablePaint.glaze(3)), lineWidth: 4)
            c.fill(body, with: .color(TablePaint.glaze(3)))
            c.fill(Path(ellipseIn: CGRect(x: -r + 3.5, y: -r + 3.5, width: r * 2 - 7, height: r * 2 - 7)),
                   with: .color(TablePaint.chocolate))
            c.fill(Path(ellipseIn: CGRect(x: -r * 0.45, y: -r * 0.5, width: r * 0.5, height: r * 0.3)),
                   with: .color(TablePaint.cookie.opacity(0.4)))
            c.stroke(body, with: .color(TablePaint.outline.opacity(0.6)), lineWidth: 1)
        }
    }
}
#endif
