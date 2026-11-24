#if os(iOS)
import Foundation
import UIKit
import RealityKit
import AppUI

/// The road surfaces of the scene tracks drawn with depth (docs/ART_DIRECTION.md 8c: a scene's biggest surfaces
/// never read as flat colour): a butcher-block worktop in staves of slightly different woods, an end-grain chopping
/// board with knife marks, kraft paper with fibres and creases, gingham with ironed fold lines, mown lawn, brushed
/// steel, crinkled foil, glaze, a grill grate, suds, gravy and melting ice cream. Each texture is drawn once with
/// CoreGraphics (512 square, 256 scene units across, so a kart is about 28 pixels long on it), tiles exactly and
/// carries a large, soft tone variation as well as its fine detail, so a long straight never shows the repeat.
///
/// The verge beside the road is the same texture a warm shade darker (the tint), not a flat colour. The simple
/// tier keeps flat colours. Materials and textures are cached per tier and built once per circuit.
@MainActor
enum RaceSceneSurfaces {
    /// Scene units across one texture tile (the road's planar texture coordinates are world x and z over this).
    static let tile: Float = 256
    /// Pixels across a texture.
    static let pixels = 512

    private static var textures: [String: TextureResource] = [:]
    private static var materials: [String: any RealityKit.Material] = [:]

    // MARK: Materials

    /// The textured material for `look` (nil for the looks the kit dresses itself: the fondant deck). `shade`
    /// below 0 darkens it warmly (the verge). `check` is the gingham's colour for cloth.
    static func material(_ look: RaceScene.Surface.Look, base: HexColor, check: HexColor, shade: Double)
        -> (any RealityKit.Material)? {
        guard look != .deck else { return nil }
        let quality = KitchenMaterial.quality
        let key = "\(look.rawValue)-\(base.rgb)-\(check.rgb)-\(shade)-\(quality.rawValue)"
        if let hit = materials[key] { return hit }
        let finish = self.finish(look)
        let darker = base.mixed(with: KitchenPalette.contact, amount: -shade * 1.1)
        let material: any RealityKit.Material
        if quality == .simple {
            material = SimpleMaterial(color: (shade < 0 ? darker : base).uiColor,
                                      roughness: .float(finish.roughness), isMetallic: finish.metallic > 0.5)
        } else if let texture = texture(look, base: base, check: check) {
            var m = PhysicallyBasedMaterial()
            // A warm multiply for the verge: the texture's own light and shade stay, a step darker.
            let tint = shade < 0 ? HexColor.white.mixed(with: KitchenPalette.contact.mixed(with: KitchenPalette.woodDark,
                                                                                           amount: 0.5),
                                                        amount: -shade * 1.25) : HexColor.white
            m.baseColor = .init(tint: tint.uiColor, texture: KitchenTextures.repeating(texture))
            m.roughness = .init(floatLiteral: finish.roughness + (shade < 0 ? 0.08 : 0))
            m.metallic = .init(floatLiteral: finish.metallic)
            if let coat = finish.clearcoat {
                m.clearcoat = .init(floatLiteral: coat.0)
                m.clearcoatRoughness = .init(floatLiteral: coat.1)
            }
            if let sheen = finish.sheen { m.sheen = .init(tint: UIColor(white: CGFloat(sheen), alpha: 1)) }
            if quality == .detailed, let detail = finish.detail, let normal = KitchenTextures.detailNormal(detail) {
                m.normal = .init(texture: KitchenTextures.repeating(normal))
            }
            material = m
        } else {
            material = KitchenMaterial.matteFood(shade < 0 ? darker : base)
        }
        materials[key] = material
        return material
    }

    private struct Finish {
        var roughness: Float
        var metallic: Float = 0
        var clearcoat: (Float, Float)?
        var sheen: Float?
        var detail: KitchenTextures.Detail?
    }

    private static func finish(_ look: RaceScene.Surface.Look) -> Finish {
        switch look {
        case .deck: return Finish(roughness: 0.72)
        case .wood: return Finish(roughness: 0.55, clearcoat: (0.25, 0.35), detail: .grain)
        case .board: return Finish(roughness: 0.72, detail: .grain)
        case .paper: return Finish(roughness: 0.92)
        case .cloth: return Finish(roughness: 0.92, sheen: 0.3, detail: .weave)
        case .grass: return Finish(roughness: 0.95)
        case .plastic: return Finish(roughness: 0.4, clearcoat: (0.6, 0.2), detail: .glaze)
        case .steel: return Finish(roughness: 0.36, metallic: 1)
        case .foil: return Finish(roughness: 0.28, metallic: 1)
        case .ceramic: return Finish(roughness: 0.3, clearcoat: (0.8, 0.08), detail: .glaze)
        case .grate: return Finish(roughness: 0.6, metallic: 0.35)
        case .suds: return Finish(roughness: 0.3, clearcoat: (0.6, 0.15))
        case .gravy: return Finish(roughness: 0.25, clearcoat: (0.8, 0.1))
        case .iceCream: return Finish(roughness: 0.45, clearcoat: (0.4, 0.3))
        // The Midnight Snack Cup's (`RaceSurfacePatterns`): frost glints, snow is soft and sparkles under a sheen,
        // milk is glossy, cereal is dry and toasty.
        case .frost: return Finish(roughness: 0.3, clearcoat: (0.7, 0.12), detail: .glaze)
        case .snow: return Finish(roughness: 0.85, sheen: 0.5)
        case .milk: return Finish(roughness: 0.18, clearcoat: (0.9, 0.05))
        case .cereal: return Finish(roughness: 0.7, clearcoat: (0.2, 0.5))
        // The Bake Sale Cup's (`BakeSaleSurfaces`): flour is a dry powder with a soft sheen, dough soft and matte,
        // icing glossy, sprinkles a little shiny, the rack's wires bright steel.
        case .flour: return Finish(roughness: 0.96, sheen: 0.35)
        case .dough: return Finish(roughness: 0.82, sheen: 0.2)
        case .icing: return Finish(roughness: 0.14, clearcoat: (1, 0.04))
        case .sprinkles: return Finish(roughness: 0.5, clearcoat: (0.4, 0.25))
        case .rack: return Finish(roughness: 0.32, metallic: 0.8)
        }
    }

    // MARK: Textures

    /// The colour texture for `look`, drawn once.
    static func texture(_ look: RaceScene.Surface.Look, base: HexColor, check: HexColor) -> TextureResource? {
        let key = "race-surface-\(look.rawValue)-\(base.rgb)-\(check.rgb)"
        if let hit = textures[key] { return hit }
        guard let image = KitchenTextures.image(size: pixels, draw: { ctx, s in
            var pen = Pen(ctx: ctx, s: s, seed: UInt32(truncatingIfNeeded: look.rawValue &* 7919 &+ 0x2545_F491))
            pen.fill(base)
            switch look {
            case .deck: break
            case .wood: worktop(&pen, base)
            case .board: endGrain(&pen, base)
            case .paper: kraft(&pen, base)
            case .cloth: gingham(&pen, base, check: check)
            case .grass: lawn(&pen, base)
            case .plastic: plastic(&pen, base)
            case .steel: brushed(&pen, base)
            case .foil: foil(&pen, base)
            case .ceramic: glaze(&pen, base)
            case .grate: grate(&pen, base)
            case .suds: suds(&pen, base)
            case .gravy: swirl(&pen, base, light: base.mixed(with: KitchenPalette.syrup, amount: 0.55), specks: false)
            case .iceCream: swirl(&pen, base, light: base.mixed(with: KitchenPalette.chalk, amount: 0.6), specks: true)
            case .frost, .snow, .milk, .cereal: RaceSurfacePatterns.draw(look, in: pen.ctx, size: pen.s, base: base)
            case .flour, .dough, .icing, .sprinkles, .rack: BakeSaleSurfaces.draw(look, in: pen.ctx, size: pen.s, base: base)
            }
        }), let texture = KitchenTextures.texture(image, name: key) else { return nil }
        textures[key] = texture
        return texture
    }

    // MARK: Lawn: the mown path and the rough

    /// Scene units along the road one mown-path texture spans (its u; v runs across the road, 0 to 1).
    static let pathLength: Float = 256

    /// A mown path down a lawn, laid along the road (u along it, `pathLength` units a texture; v across it): the
    /// road on a lawn track, made to read from the chase camera as its own thing (the owner could not tell road
    /// from lawn). Everything here is a kart length or more, so it survives mipmapping at distance: four strong
    /// mower bands along the road alternating light and dark, two worn tyre lines along the racing line with bare
    /// earth showing in patches, big yellower and lusher patches, and only then fine mower streaks.
    static func mownPath(_ base: HexColor) -> TextureResource? {
        let key = "race-mown-\(base.rgb)"
        if let hit = textures[key] { return hit }
        guard let image = KitchenTextures.image(size: pixels, draw: { ctx, s in
            var pen = Pen(ctx: ctx, s: s, seed: 0x3A11_7E55)
            let light = base.mixed(with: KitchenPalette.butter, amount: 0.28).mixed(with: KitchenPalette.chalk, amount: 0.1)
            let dark = base.mixed(with: KitchenPalette.felt, amount: 0.22)
            // The mower bands: four along the road, light and dark in turn, with soft edges.
            let bands = 4
            for b in 0..<bands {
                let y0 = s * CGFloat(b) / CGFloat(bands), h = s / CGFloat(bands)
                pen.ctx.setFillColor((b % 2 == 0 ? light : dark).uiColor.cgColor)
                pen.ctx.fill(CGRect(x: 0, y: y0, width: s, height: h))
            }
            for b in 1..<bands {
                let y = s * CGFloat(b) / CGFloat(bands)
                for k in 0..<6 {
                    let a = 0.12 * (1 - CGFloat(k) / 6)
                    pen.ctx.setFillColor(base.uiColor(alpha: a).cgColor)
                    pen.ctx.fill(CGRect(x: 0, y: y - CGFloat(k + 1) * 2, width: s, height: CGFloat(k + 1) * 4))
                }
            }
            // Big patches, a few kart lengths across: yellower, and lusher.
            pen.mottle(light: KitchenPalette.butter, dark: KitchenPalette.felt, count: 10, alpha: 0.22,
                       size: 0.1...0.22, stretch: 2)
            // Worn tyre lines along the racing line, broken into patches, with bare earth in the worst of them.
            let earth = KitchenPalette.woodDark.mixed(with: KitchenPalette.crust, amount: 0.35)
            let worn = light.mixed(with: KitchenPalette.woodRaw, amount: 0.45)
            for line in [0.38, 0.62] as [CGFloat] {
                var x: CGFloat = 0
                while x < s {
                    let length = pen.range(0.08, 0.2) * s
                    let wobble = pen.range(-0.02, 0.02) * s
                    pen.blotch(CGPoint(x: x + length / 2, y: line * s + wobble), r: length / 2, colour: worn,
                               alpha: 0.75, stretch: 1)
                    if pen.next() < 0.35 {
                        let r = pen.range(10, 20)
                        pen.blotch(CGPoint(x: x + length / 2, y: line * s + wobble), r: r, colour: earth, alpha: 0.85,
                                   stretch: 1.8)
                    }
                    x += length * pen.range(0.8, 1.3)
                }
            }
            // Fine mower streaks along the road.
            for _ in 0..<500 {
                let x = pen.next() * s, y = pen.next() * s, length = pen.range(0.05, 0.2) * s
                let lit = pen.next() < 0.5
                let alpha = pen.range(0.12, 0.25), width = pen.range(0.8, 1.6)
                pen.line(CGPoint(x: x, y: y), CGPoint(x: x + length, y: y), colour: lit ? light : dark, alpha: alpha,
                         width: width)
            }
        }), let texture = KitchenTextures.texture(image, name: key) else { return nil }
        textures[key] = texture
        return texture
    }

    /// The rough: long lush grass beside a mown path and over the yard, darker than the path, with big clumps and
    /// patches a kart length or more across (yellow, dark and lush), so it reads as rough from the chase camera.
    /// World-planar, `roughTile` units a texture.
    static let roughTile: Float = 512

    static func rough(_ base: HexColor) -> TextureResource? {
        let key = "race-rough-\(base.rgb)"
        if let hit = textures[key] { return hit }
        guard let image = KitchenTextures.image(size: pixels, draw: { ctx, s in
            var pen = Pen(ctx: ctx, s: s, seed: 0x60F_7A11)
            let deep = base.mixed(with: KitchenPalette.felt, amount: 0.38)
            pen.fill(deep)
            let yellow = base.mixed(with: KitchenPalette.butter, amount: 0.45)
            let lush = base.mixed(with: KitchenPalette.leaf, amount: 0.3)
            let shadow = deep.mixed(with: KitchenPalette.rubber, amount: 0.3)
            // Big patches first (60 to 160 units across), then clumps a kart length across, each lit on one side.
            pen.mottle(light: yellow, dark: lush, count: 16, alpha: 0.5, size: 0.06...0.16)
            for _ in 0..<90 {
                let p = CGPoint(x: pen.next() * s, y: pen.next() * s)
                let r = pen.range(5, 14)
                pen.blotch(CGPoint(x: p.x + r * 0.35, y: p.y - r * 0.35), r: r * 1.2, colour: shadow, alpha: 0.5)
                pen.blotch(p, r: r, colour: lush.mixed(with: KitchenPalette.butter, amount: 0.15), alpha: 0.6)
            }
            // Long blades leaning every way.
            for _ in 0..<1400 {
                let a = CGPoint(x: pen.next() * s, y: pen.next() * s)
                let angle = pen.range(0, 2 * .pi), length = pen.range(3, 8)
                let lit = pen.next() < 0.45
                let alpha = pen.range(0.3, 0.6), width = pen.range(0.9, 1.6)
                pen.line(a, CGPoint(x: a.x + cos(angle) * length, y: a.y + sin(angle) * length),
                         colour: lit ? yellow : shadow, alpha: alpha, width: width)
            }
        }), let texture = KitchenTextures.texture(image, name: key) else { return nil }
        textures[key] = texture
        return texture
    }

    /// A lawn material from one of the lawn textures (`mownPath` or `rough`), tinted darker by `shade` below 0.
    static func lawnMaterial(_ texture: TextureResource?, key: String, flat: HexColor) -> any RealityKit.Material {
        let quality = KitchenMaterial.quality
        let fullKey = "lawn-\(key)-\(quality.rawValue)"
        if let hit = materials[fullKey] { return hit }
        let material: any RealityKit.Material
        if quality != .simple, let texture {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: KitchenTextures.repeating(texture))
            m.roughness = .init(floatLiteral: 0.95)
            m.metallic = .init(floatLiteral: 0)
            material = m
        } else {
            material = SimpleMaterial(color: flat.uiColor, roughness: .float(0.95), isMetallic: false)
        }
        materials[fullKey] = material
        return material
    }

    // MARK: The classic circuits

    /// How many track pieces one fondant texture spans along the road (so its tone patches don't repeat every
    /// piece). Set as the material's texture scale along u.
    static let fondantPieces: Float = 3

    /// The classic toy track's fondant ribbon (`RaceKitchen.trackMaterial`): u runs along the road in pieces
    /// (three per texture), v across it. Rolled fondant in `base` with big soft tone patches, rolling-pin ridges
    /// across, fine streaks along where it was rolled, patches of icing-sugar dusting, a few air pits, a darker
    /// rolled edge and a row of piped icing beads along both edges.
    static func fondant(_ base: HexColor) -> TextureResource? {
        let key = "race-fondant3-\(base.rgb)"
        if let hit = textures[key] { return hit }
        guard let image = KitchenTextures.image(size: pixels, draw: { ctx, s in
            var pen = Pen(ctx: ctx, s: s, seed: 0x51F0_DA27)
            pen.fill(base)
            let pieces = CGFloat(fondantPieces)
            // Pixels per scene unit along (u) and across (v): a piece is about 110 long, the road 140 wide.
            let alongScale = s / (110 * pieces), acrossScale = s / 140
            let shade = base.mixed(with: KitchenPalette.chocolate, amount: 0.14)
            let shine = base.mixed(with: KitchenPalette.chalk, amount: 0.55)
            pen.mottle(light: shine, dark: shade, count: 16, alpha: 0.3, size: 0.06...0.16, stretch: 2.6)
            // Rolled streaks along the road.
            for _ in 0..<260 {
                let x = pen.next() * s, y = pen.next() * s, length = pen.range(0.05, 0.3) * s
                let lit = pen.next() < 0.5
                let alpha = pen.range(0.05, 0.12), width = pen.range(0.6, 1.4)
                pen.line(CGPoint(x: x, y: y), CGPoint(x: x + length, y: y), colour: lit ? shine : shade, alpha: alpha,
                         width: width)
            }
            // Rolling-pin ridges across the road: a soft light band, then its shadow.
            let ridges = Int(pieces) * 3
            for k in 0..<ridges {
                let x0 = s * (CGFloat(k) + 0.2 + 0.4 * pen.next()) / CGFloat(ridges)
                for j in 0..<6 {
                    let a = 0.16 * (1 - abs(CGFloat(j) - 2.5) / 3)
                    pen.ctx.setFillColor(shine.uiColor(alpha: a).cgColor)
                    pen.ctx.fill(CGRect(x: x0 + CGFloat(j) * 1.6, y: 0, width: 1.6, height: s))
                }
                pen.ctx.setFillColor(shade.uiColor(alpha: 0.12).cgColor)
                pen.ctx.fill(CGRect(x: x0 + 10, y: 0, width: 3, height: s))
            }
            // Icing-sugar dusting: clusters of fine specks.
            for _ in 0..<26 {
                let c = CGPoint(x: pen.next() * s, y: pen.range(0.12, 0.88) * s)
                let spread = pen.range(10, 30)
                for _ in 0..<40 {
                    let p = CGPoint(x: c.x + pen.range(-1, 1) * spread * 1.6, y: c.y + pen.range(-1, 1) * spread)
                    let r = pen.range(0.6, 1.6)
                    let alpha = pen.range(0.3, 0.7)
                    pen.dot(p, w: r, h: r, colour: KitchenPalette.chalk, alpha: alpha)
                }
            }
            // A few air pits.
            for _ in 0..<14 {
                let p = CGPoint(x: pen.next() * s, y: pen.range(0.15, 0.85) * s)
                let r = pen.range(1.5, 3.5)
                pen.dot(p, w: r * 2, h: r * 2, colour: shade, alpha: 0.35)
                pen.dot(CGPoint(x: p.x - r * 0.3, y: p.y + r * 0.3), w: r, h: r, colour: shine, alpha: 0.5)
            }
            // The rolled edge, a touch darker, then piped icing beads just inside it, round on the road.
            let rim = max(3, s * 0.014)
            pen.ctx.setFillColor(shade.uiColor(alpha: 0.7).cgColor)
            pen.ctx.fill(CGRect(x: 0, y: 0, width: s, height: rim))
            pen.ctx.fill(CGRect(x: 0, y: s - rim, width: s, height: rim))
            let beads = 15 * Int(pieces)
            let w = s / CGFloat(beads) * 0.94
            let h = w / alongScale * acrossScale
            for edge in [0.048, 0.952] as [CGFloat] {
                for i in 0..<beads {
                    let cx = (CGFloat(i) + 0.5) * s / CGFloat(beads), cy = s * edge
                    let bead = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
                    pen.ctx.setFillColor(shade.uiColor(alpha: 0.55).cgColor)
                    pen.ctx.fillEllipse(in: bead.offsetBy(dx: 0.8, dy: -h * 0.12))
                    pen.ctx.setFillColor(RaceTrackLook.icing.uiColor.cgColor)
                    pen.ctx.fillEllipse(in: bead)
                    pen.ctx.setFillColor(KitchenPalette.chalk.uiColor(alpha: 0.9).cgColor)
                    pen.ctx.fillEllipse(in: CGRect(x: cx - w * 0.22, y: cy, width: w * 0.24, height: h * 0.26))
                }
            }
        }), let texture = KitchenTextures.texture(image, name: key) else { return nil }
        textures[key] = texture
        return texture
    }

    /// A glazed tile worktop, four by four tiles a texture: each tile a slightly different glaze, with soft pooling,
    /// a highlight toward one corner and grout lines between, over big soft tone patches.
    static func tiles(base: HexColor, grout: HexColor) -> TextureResource? {
        let key = "race-tiles4-\(base.rgb)-\(grout.rgb)"
        if let hit = textures[key] { return hit }
        guard let image = KitchenTextures.image(size: pixels, draw: { ctx, s in
            var pen = Pen(ctx: ctx, s: s, seed: 0x7113_5EED)
            pen.fill(base)
            let n = 4
            let c = s / CGFloat(n)
            for i in 0..<n {
                for j in 0..<n {
                    let toward = (i + j) % 2 == 0 ? KitchenPalette.chalk : KitchenPalette.stoneware
                    let amount = Double(pen.range(0.04, 0.22))
                    let tone = base.mixed(with: toward, amount: amount)
                    let rect = CGRect(x: CGFloat(i) * c, y: CGFloat(j) * c, width: c, height: c)
                    pen.ctx.setFillColor(tone.uiColor.cgColor)
                    pen.ctx.fill(rect)
                    // Glaze pooled toward the tile's edges, and a soft highlight.
                    pen.ctx.setFillColor(tone.mixed(with: KitchenPalette.woodRaw, amount: 0.3).uiColor(alpha: 0.18).cgColor)
                    pen.ctx.fill(rect.insetBy(dx: c * 0.02, dy: c * 0.02))
                    pen.ctx.setFillColor(tone.uiColor.cgColor)
                    pen.ctx.fill(rect.insetBy(dx: c * 0.07, dy: c * 0.07))
                    pen.blotch(CGPoint(x: rect.minX + c * 0.3, y: rect.minY + c * 0.7), r: c * 0.3,
                               colour: KitchenPalette.chalk, alpha: 0.35)
                }
            }
            pen.mottle(light: KitchenPalette.chalk, dark: grout, count: 10, alpha: 0.12, size: 0.15...0.3)
            let line = max(3, c * 0.05)
            pen.ctx.setFillColor(grout.uiColor.cgColor)
            for k in 0..<n {
                pen.ctx.fill(CGRect(x: 0, y: CGFloat(k) * c, width: s, height: line))
                pen.ctx.fill(CGRect(x: CGFloat(k) * c, y: 0, width: line, height: s))
            }
        }), let texture = KitchenTextures.texture(image, name: key) else { return nil }
        textures[key] = texture
        return texture
    }

    // MARK: Drawing

    /// A seeded drawing helper: fills, soft blotches and strokes that wrap round the tile's edges, so every
    /// texture tiles exactly.
    private struct Pen {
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

        func fill(_ c: HexColor) {
            ctx.setFillColor(c.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        }

        /// Runs `draw` at the point and at its copies one tile over, wherever a shape `reach` across could cross
        /// an edge.
        func wrapped(_ p: CGPoint, reach: CGFloat, _ draw: (CGPoint) -> Void) {
            for dx in [-s, 0, s] where p.x + dx > -reach && p.x + dx < s + reach {
                for dy in [-s, 0, s] where p.y + dy > -reach && p.y + dy < s + reach {
                    draw(CGPoint(x: p.x + dx, y: p.y + dy))
                }
            }
        }

        /// A soft round (or stretched) blotch of `colour` fading to clear at radius `r`.
        func blotch(_ p: CGPoint, r: CGFloat, colour: HexColor, alpha: CGFloat, stretch: CGFloat = 1) {
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let gradient = CGGradient(colorsSpace: space,
                                            colors: [colour.uiColor(alpha: alpha).cgColor,
                                                     colour.uiColor(alpha: alpha * 0.45).cgColor,
                                                     colour.uiColor(alpha: 0).cgColor] as CFArray,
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

        /// `count` large soft blotches, half lighter and half darker: the tone variation seen from across the
        /// table.
        mutating func mottle(light: HexColor, dark: HexColor, count: Int, alpha: CGFloat, size: ClosedRange<CGFloat>,
                             stretch: CGFloat = 1) {
            for k in 0..<count {
                let p = CGPoint(x: next() * s, y: next() * s)
                let r = range(size.lowerBound, size.upperBound) * s
                let a = alpha * range(0.6, 1)
                blotch(p, r: r, colour: k % 2 == 0 ? light : dark, alpha: a, stretch: stretch)
            }
        }

        /// A stroked line from `a` to `b`, wrapped.
        func line(_ a: CGPoint, _ b: CGPoint, colour: HexColor, alpha: CGFloat, width: CGFloat) {
            let reach = max(abs(b.x - a.x), abs(b.y - a.y)) + width
            ctx.setStrokeColor(colour.uiColor(alpha: alpha).cgColor)
            ctx.setLineWidth(width)
            ctx.setLineCap(.round)
            wrapped(a, reach: reach) { q in
                ctx.move(to: q)
                ctx.addLine(to: CGPoint(x: q.x + b.x - a.x, y: q.y + b.y - a.y))
                ctx.strokePath()
            }
        }

        /// A filled ellipse, wrapped.
        func dot(_ p: CGPoint, w: CGFloat, h: CGFloat, colour: HexColor, alpha: CGFloat) {
            ctx.setFillColor(colour.uiColor(alpha: alpha).cgColor)
            wrapped(p, reach: max(w, h)) { q in
                ctx.fillEllipse(in: CGRect(x: q.x - w / 2, y: q.y - h / 2, width: w, height: h))
            }
        }

        /// A ring (an unfilled ellipse), wrapped.
        func ring(_ p: CGPoint, r: CGFloat, colour: HexColor, alpha: CGFloat, width: CGFloat) {
            ctx.setStrokeColor(colour.uiColor(alpha: alpha).cgColor)
            ctx.setLineWidth(width)
            wrapped(p, reach: r + width) { q in
                ctx.strokeEllipse(in: CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2))
            }
        }
    }

    /// The darkest tone the textures use (never pure black in a world).
    private static let black = KitchenPalette.rubber

    /// Butcher-block worktop: staves along the tile of varied widths and tones, each with its own wandering grain
    /// lines, a fine dark joint between staves, and big soft patches where the oil has darkened it.
    private static func worktop(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        var widths: [CGFloat] = []
        var total: CGFloat = 0
        while total < s {
            let w = pen.range(0.045, 0.085) * s
            widths.append(w)
            total += w
        }
        let fit = s / total
        var y: CGFloat = 0
        for (k, w0) in widths.enumerated() {
            let w = w0 * fit
            let toward = k % 3 == 0 ? KitchenPalette.woodDark : (k % 3 == 1 ? KitchenPalette.butter : KitchenPalette.woodRaw)
            let tone = base.mixed(with: toward, amount: Double(pen.range(0.05, 0.22)))
            pen.ctx.setFillColor(tone.uiColor.cgColor)
            pen.ctx.fill(CGRect(x: 0, y: y, width: s, height: w))
            // Grain: thin lines along the stave, wandering in whole waves across the tile so it tiles.
            let lines = Int(w / 3.2)
            for j in 0..<lines {
                let y0 = y + (CGFloat(j) + pen.next() * 0.6) * w / CGFloat(max(1, lines))
                let amp = pen.range(0.4, 2.2), waves = CGFloat(Int(pen.range(1, 4))), phase = pen.next() * 6.28
                let grain = tone.mixed(with: KitchenPalette.woodDark, amount: Double(pen.range(0.25, 0.6)))
                let alpha = pen.range(0.25, 0.55), width = pen.range(0.6, 1.4)
                pen.ctx.setStrokeColor(grain.uiColor(alpha: alpha).cgColor)
                pen.ctx.setLineWidth(width)
                pen.ctx.move(to: CGPoint(x: 0, y: y0 + sin(phase) * amp))
                var x: CGFloat = 0
                while x < s {
                    x = min(s, x + 8)
                    pen.ctx.addLine(to: CGPoint(x: x, y: y0 + sin(phase + x / s * waves * 2 * .pi) * amp))
                }
                pen.ctx.strokePath()
            }
            // A knot now and then.
            if pen.next() < 0.3 {
                let p = CGPoint(x: pen.next() * s, y: y + w / 2)
                for r in stride(from: CGFloat(1.5), through: w * 0.4, by: 1.6) {
                    pen.ring(p, r: r, colour: tone.mixed(with: KitchenPalette.woodDark, amount: 0.5), alpha: 0.3,
                             width: 0.7)
                }
            }
            // The glued joint.
            pen.ctx.setFillColor(base.mixed(with: KitchenPalette.chocolate, amount: 0.55).uiColor(alpha: 0.7).cgColor)
            pen.ctx.fill(CGRect(x: 0, y: y, width: s, height: 1))
            y += w
        }
        pen.mottle(light: KitchenPalette.butter, dark: KitchenPalette.woodDark, count: 14, alpha: 0.16,
                   size: 0.12...0.3, stretch: 2.2)
    }

    /// An end-grain chopping board: a grid of small blocks in alternating tones, each showing the tree's rings as
    /// arcs, criss-crossed with fine knife marks.
    private static func endGrain(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        let cells = 12
        let c = s / CGFloat(cells)
        for i in 0..<cells {
            for j in 0..<cells {
                let shift: CGFloat = j % 2 == 0 ? 0 : c / 2
                let rect = CGRect(x: CGFloat(i) * c + shift, y: CGFloat(j) * c, width: c, height: c)
                let tone = base.mixed(with: (i + j) % 2 == 0 ? KitchenPalette.woodLight : KitchenPalette.chalk,
                                      amount: Double(pen.range(0.05, 0.3)))
                pen.ctx.saveGState()
                // The half-shifted rows wrap round the tile's edge.
                for dx in [0, -s] as [CGFloat] {
                    let r = rect.offsetBy(dx: dx, dy: 0)
                    guard r.maxX > 0, r.minX < s else { continue }
                    pen.ctx.saveGState()
                    pen.ctx.clip(to: r)
                    pen.ctx.setFillColor(tone.uiColor.cgColor)
                    pen.ctx.fill(r)
                    // Rings round a centre off the block's corner.
                    let centre = CGPoint(x: r.minX + (pen.next() < 0.5 ? -0.2 : 1.2) * c,
                                         y: r.minY + pen.range(-0.2, 1.2) * c)
                    let ring = tone.mixed(with: KitchenPalette.woodDark, amount: 0.35)
                    pen.ctx.setStrokeColor(ring.uiColor(alpha: 0.35).cgColor)
                    pen.ctx.setLineWidth(0.9)
                    var radius = c * 0.3
                    while radius < c * 1.8 {
                        pen.ctx.strokeEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius,
                                                         width: radius * 2, height: radius * 2))
                        radius += pen.range(2.5, 4.5)
                    }
                    pen.ctx.restoreGState()
                }
                pen.ctx.restoreGState()
            }
        }
        // Glue lines between the blocks.
        let joint = base.mixed(with: KitchenPalette.woodDark, amount: 0.5)
        for j in 0...cells {
            pen.ctx.setFillColor(joint.uiColor(alpha: 0.5).cgColor)
            pen.ctx.fill(CGRect(x: 0, y: CGFloat(j) * c, width: s, height: 1))
        }
        // Knife marks: fine light scores in every direction.
        for _ in 0..<70 {
            let a = CGPoint(x: pen.next() * s, y: pen.next() * s)
            let angle = pen.next() * .pi, length = pen.range(0.04, 0.16) * s
            let b = CGPoint(x: a.x + cos(angle) * length, y: a.y + sin(angle) * length)
            pen.line(a, b, colour: KitchenPalette.chalk, alpha: 0.35, width: 0.8)
            pen.line(CGPoint(x: a.x + 0.8, y: a.y - 0.8), CGPoint(x: b.x + 0.8, y: b.y - 0.8),
                     colour: KitchenPalette.woodDark, alpha: 0.18, width: 0.6)
        }
        pen.mottle(light: KitchenPalette.chalk, dark: KitchenPalette.woodLight, count: 10, alpha: 0.18,
                   size: 0.14...0.3)
    }

    /// Kraft paper: soft tone patches, short fibres, and two creases where the bag was folded flat.
    private static func kraft(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        pen.mottle(light: KitchenPalette.butter, dark: KitchenPalette.woodDark, count: 16, alpha: 0.22,
                   size: 0.1...0.28)
        for _ in 0..<900 {
            let a = CGPoint(x: pen.next() * s, y: pen.next() * s)
            let angle = pen.next() * .pi, length = pen.range(2, 9)
            let dark = pen.next() < 0.55
            let alpha = pen.range(0.12, 0.3), width = pen.range(0.5, 1)
            pen.line(a, CGPoint(x: a.x + cos(angle) * length, y: a.y + sin(angle) * length),
                     colour: dark ? KitchenPalette.woodDark : KitchenPalette.butter, alpha: alpha, width: width)
        }
        // Creases: a light edge and its shadow, across the whole tile.
        for k in 0..<2 {
            let y = (0.3 + 0.45 * CGFloat(k)) * s
            pen.line(CGPoint(x: 0, y: y), CGPoint(x: s, y: y + 4), colour: KitchenPalette.chalk, alpha: 0.3, width: 2)
            pen.line(CGPoint(x: 0, y: y - 2.2), CGPoint(x: s, y: y + 1.8), colour: KitchenPalette.woodDark,
                     alpha: 0.25, width: 1.6)
        }
        let x = 0.62 * s
        pen.line(CGPoint(x: x, y: 0), CGPoint(x: x + 3, y: s), colour: KitchenPalette.chalk, alpha: 0.25, width: 2)
        pen.line(CGPoint(x: x + 2, y: 0), CGPoint(x: x + 5, y: s), colour: KitchenPalette.woodDark, alpha: 0.2,
                 width: 1.4)
    }

    /// Gingham woven over linen (a check repeat every 32 pixels, about 16 units), a fine weave, and the ironed fold
    /// lines of a tablecloth.
    private static func gingham(_ pen: inout Pen, _ base: HexColor, check: HexColor) {
        let s = pen.s
        let repeatPx: CGFloat = 32, band = repeatPx / 2
        var k: CGFloat = 0
        pen.ctx.setFillColor(check.uiColor(alpha: 0.42).cgColor)
        while k < s {
            pen.ctx.fill(CGRect(x: k, y: 0, width: band, height: s))
            pen.ctx.fill(CGRect(x: 0, y: k, width: s, height: band))
            k += repeatPx
        }
        // Threads: faint light and dark lines both ways.
        var t: CGFloat = 0
        while t < s {
            pen.ctx.setFillColor(UIColor(white: 1, alpha: 0.07).cgColor)
            pen.ctx.fill(CGRect(x: 0, y: t, width: s, height: 1))
            pen.ctx.setFillColor(black.uiColor(alpha: 0.035).cgColor)
            pen.ctx.fill(CGRect(x: t + 1, y: 0, width: 1, height: s))
            t += 3
        }
        // Fold lines: a soft ridge every half tile each way.
        for f in [0.25, 0.75] as [CGFloat] {
            let p = f * s
            pen.ctx.setFillColor(UIColor(white: 1, alpha: 0.16).cgColor)
            pen.ctx.fill(CGRect(x: 0, y: p, width: s, height: 2))
            pen.ctx.fill(CGRect(x: p, y: 0, width: 2, height: s))
            pen.ctx.setFillColor(black.uiColor(alpha: 0.07).cgColor)
            pen.ctx.fill(CGRect(x: 0, y: p - 3, width: s, height: 3))
            pen.ctx.fill(CGRect(x: p + 2, y: 0, width: 3, height: s))
        }
        pen.mottle(light: KitchenPalette.chalk, dark: KitchenPalette.woodDark, count: 10, alpha: 0.1,
                   size: 0.15...0.32)
    }

    /// Mown lawn: big lighter and darker patches, thousands of short blades leaning every way, a little clover.
    private static func lawn(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        let light = base.mixed(with: KitchenPalette.butter, amount: 0.35)
        let dark = base.mixed(with: KitchenPalette.felt, amount: 0.55)
        pen.mottle(light: light, dark: dark, count: 18, alpha: 0.32, size: 0.08...0.24)
        for _ in 0..<2600 {
            let a = CGPoint(x: pen.next() * s, y: pen.next() * s)
            let angle = pen.range(-0.6, 0.6) + (pen.next() < 0.5 ? 0 : .pi / 2)
            let length = pen.range(2.5, 6)
            let lit = pen.next() < 0.5
            let alpha = pen.range(0.35, 0.7), width = pen.range(0.8, 1.5)
            pen.line(a, CGPoint(x: a.x + cos(angle) * length, y: a.y + sin(angle) * length),
                     colour: lit ? light : dark, alpha: alpha, width: width)
        }
        for _ in 0..<40 {
            let p = CGPoint(x: pen.next() * s, y: pen.next() * s)
            for leaf in 0..<3 {
                let a = CGFloat(leaf) * 2.1
                pen.dot(CGPoint(x: p.x + cos(a) * 2.2, y: p.y + sin(a) * 2.2), w: 3.4, h: 3.4, colour: dark,
                        alpha: 0.6)
            }
        }
    }

    /// Picnic plastic: a faint moulded rib every few units and soft sheen patches.
    private static func plastic(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        var y: CGFloat = 0
        while y < s {
            pen.ctx.setFillColor(UIColor(white: 1, alpha: 0.08).cgColor)
            pen.ctx.fill(CGRect(x: 0, y: y, width: s, height: 3))
            pen.ctx.setFillColor(black.uiColor(alpha: 0.06).cgColor)
            pen.ctx.fill(CGRect(x: 0, y: y + 3, width: s, height: 2))
            y += 16
        }
        pen.mottle(light: KitchenPalette.chalk, dark: base.mixed(with: black, amount: 0.4), count: 12, alpha: 0.14,
                   size: 0.12...0.3)
    }

    /// Brushed steel: long fine streaks along the tile and a few soft smudges.
    private static func brushed(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        for _ in 0..<700 {
            let y = pen.next() * s, x = pen.next() * s, length = pen.range(0.1, 0.6) * s
            let lit = pen.next() < 0.5
            let alpha = pen.range(0.05, 0.16), width = pen.range(0.5, 1.2)
            pen.line(CGPoint(x: x, y: y), CGPoint(x: x + length, y: y),
                     colour: lit ? KitchenPalette.chalk : KitchenPalette.castIron, alpha: alpha, width: width)
        }
        pen.mottle(light: KitchenPalette.chalk, dark: KitchenPalette.castIron, count: 12, alpha: 0.12,
                   size: 0.1...0.25, stretch: 1.8)
    }

    /// Kitchen foil: crinkled facets, each a little lighter or darker, and fine creases between them.
    private static func foil(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        for _ in 0..<160 {
            let p = CGPoint(x: pen.next() * s, y: pen.next() * s)
            let r = pen.range(14, 40)
            let corners = (0..<5).map { k -> CGPoint in
                let a = CGFloat(k) / 5 * 2 * .pi + pen.range(-0.4, 0.4)
                let d = r * pen.range(0.6, 1)
                return CGPoint(x: cos(a) * d, y: sin(a) * d)
            }
            let lit = pen.next() < 0.5
            let colour = lit ? KitchenPalette.chalk : KitchenPalette.castIron
            let alpha = pen.range(0.05, 0.16)
            pen.wrapped(p, reach: r) { q in
                pen.ctx.setFillColor(colour.uiColor(alpha: alpha).cgColor)
                pen.ctx.beginPath()
                pen.ctx.move(to: CGPoint(x: q.x + corners[0].x, y: q.y + corners[0].y))
                for c in corners.dropFirst() { pen.ctx.addLine(to: CGPoint(x: q.x + c.x, y: q.y + c.y)) }
                pen.ctx.closePath()
                pen.ctx.fillPath()
                pen.ctx.setStrokeColor(KitchenPalette.castIron.uiColor(alpha: 0.12).cgColor)
                pen.ctx.setLineWidth(0.7)
                pen.ctx.beginPath()
                pen.ctx.move(to: CGPoint(x: q.x + corners[0].x, y: q.y + corners[0].y))
                for c in corners.dropFirst() { pen.ctx.addLine(to: CGPoint(x: q.x + c.x, y: q.y + c.y)) }
                pen.ctx.closePath()
                pen.ctx.strokePath()
            }
        }
    }

    /// Glaze: where it pooled thicker (soft darker patches), a few iron specks, and a gentle light ripple.
    private static func glaze(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        pen.mottle(light: KitchenPalette.chalk, dark: KitchenPalette.stoneware.mixed(with: KitchenPalette.woodRaw,
                                                                                      amount: 0.5),
                   count: 14, alpha: 0.28, size: 0.1...0.26)
        for _ in 0..<90 {
            let p = CGPoint(x: pen.next() * s, y: pen.next() * s)
            let r = pen.range(0.8, 2), alpha = pen.range(0.25, 0.5)
            pen.dot(p, w: r, h: r, colour: KitchenPalette.woodDark, alpha: alpha)
        }
    }

    /// A grill grate: heavy bars across the tile with dark gaps, char marks and a highlight along each bar's top.
    private static func grate(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        let pitch = s / 16
        var y: CGFloat = 0
        let gap = base.mixed(with: black, amount: 0.65)
        let lit = base.mixed(with: KitchenPalette.steelBrushed, amount: 0.35)
        while y < s {
            pen.ctx.setFillColor(gap.uiColor.cgColor)
            pen.ctx.fill(CGRect(x: 0, y: y, width: s, height: pitch * 0.36))
            pen.ctx.setFillColor(lit.uiColor(alpha: 0.7).cgColor)
            pen.ctx.fill(CGRect(x: 0, y: y + pitch * 0.72, width: s, height: pitch * 0.1))
            y += pitch
        }
        for _ in 0..<160 {
            let p = CGPoint(x: pen.next() * s, y: pen.next() * s)
            let w = pen.range(6, 22), h = pen.range(2, 5), alpha = pen.range(0.2, 0.45)
            pen.dot(p, w: w, h: h, colour: KitchenPalette.chocolate, alpha: alpha)
        }
        pen.mottle(light: KitchenPalette.syrup, dark: black, count: 10, alpha: 0.15, size: 0.1...0.25)
    }

    /// Soap suds: bubbles of every size, rings with a bright catch-light, over soft blue-grey patches.
    private static func suds(_ pen: inout Pen, _ base: HexColor) {
        let s = pen.s
        pen.mottle(light: KitchenPalette.chalk, dark: KitchenPalette.windowSky.mixed(with: KitchenPalette.ginghamBlue,
                                                                                      amount: 0.25),
                   count: 14, alpha: 0.35, size: 0.08...0.22)
        for _ in 0..<420 {
            let p = CGPoint(x: pen.next() * s, y: pen.next() * s)
            let big = pen.next()
            let r = 2 + big * big * 16
            pen.ring(p, r: r, colour: KitchenPalette.windowSky.mixed(with: KitchenPalette.ginghamBlue, amount: 0.3),
                     alpha: 0.35, width: 0.9)
            pen.dot(CGPoint(x: p.x - r * 0.35, y: p.y + r * 0.35), w: r * 0.35, h: r * 0.3,
                    colour: KitchenPalette.chalk, alpha: 0.8)
        }
    }

    /// Gravy or melting ice cream: long soft swirls of a lighter and darker tone, and for ice cream a scatter of
    /// berry specks.
    private static func swirl(_ pen: inout Pen, _ base: HexColor, light: HexColor, specks: Bool) {
        let s = pen.s
        let dark = base.mixed(with: KitchenPalette.chocolate, amount: 0.35)
        pen.mottle(light: light, dark: dark, count: 18, alpha: 0.3, size: 0.06...0.18, stretch: 2.5)
        for k in 0..<26 {
            let y0 = pen.next() * s, amp = pen.range(6, 26), phase = pen.next() * 6.28
            let waves = CGFloat(Int(pen.range(1, 4)))
            let alpha = pen.range(0.2, 0.4), width = pen.range(1.5, 4)
            pen.ctx.setStrokeColor((k % 2 == 0 ? light : dark).uiColor(alpha: alpha).cgColor)
            pen.ctx.setLineWidth(width)
            for dy in [-s, 0, s] as [CGFloat] {
                pen.ctx.move(to: CGPoint(x: 0, y: y0 + dy + sin(phase) * amp))
                var x: CGFloat = 0
                while x < s {
                    x = min(s, x + 6)
                    pen.ctx.addLine(to: CGPoint(x: x, y: y0 + dy + sin(phase + x / s * waves * 2 * .pi) * amp))
                }
                pen.ctx.strokePath()
            }
        }
        if specks {
            for _ in 0..<160 {
                let p = CGPoint(x: pen.next() * s, y: pen.next() * s)
                let w = pen.range(1.2, 2.6), h = pen.range(1, 1.8)
                pen.dot(p, w: w, h: h, colour: KitchenPalette.tomato.mixed(with: KitchenPalette.chocolate, amount: 0.4),
                        alpha: 0.55)
            }
        } else {
            // Little rounds of fat catching the light.
            for _ in 0..<70 {
                let p = CGPoint(x: pen.next() * s, y: pen.next() * s)
                let r = pen.range(1.5, 4.5)
                pen.dot(p, w: r, h: r, colour: KitchenPalette.butter, alpha: 0.3)
            }
        }
    }
}
#endif
