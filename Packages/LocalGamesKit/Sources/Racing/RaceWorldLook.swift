#if os(iOS)
import SwiftUI
import RealityKit
import AppUI

extension HexColor {
    /// A circuit theme colour (from the platform-free game logic) as a design-system colour.
    init(race rgb: RaceRGB) {
        self.init(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

/// How a circuit's theme becomes a Warm Kitchen world (docs/ART_DIRECTION.md 8, 9 "Racing"): the theme colours
/// still come from the host (`RaceTheme`, unchanged on the wire), but every surface is built from the shared
/// kitchen kit's recipes, the sky is warmed toward the window light, the cloth is a real gingham, linen or tiled
/// texture, and the ground melts into the horizon with no hard edge.
@MainActor
enum RaceLook {
    // MARK: Colours

    /// The theme's sky, warmed 10% toward the kitchen window (`KitchenPalette.skyWarmth`).
    static func zenith(_ theme: RaceTheme) -> HexColor {
        HexColor(race: theme.sky).mixed(with: KitchenPalette.skyWarmth, amount: 0.1)
    }

    /// The colour at the horizon: the warmed sky lifted toward the kitchen wall, so the far ground and the sky
    /// meet softly.
    static func horizon(_ theme: RaceTheme) -> HexColor {
        zenith(theme).mixed(with: KitchenPalette.wall, amount: 0.5)
    }

    /// A theme colour made safe for a kitchen world: no pure white (chalk instead) and no pure black (rubber).
    static func safe(_ rgb: RaceRGB) -> HexColor {
        let c = HexColor(race: rgb)
        if c.luminance > 0.8 { return c.mixed(with: KitchenPalette.chalk, amount: 0.5) }
        if c.luminance < 0.02 { return c.mixed(with: KitchenPalette.rubber, amount: 0.6) }
        return c
    }

    /// Set dressing never wears a player's colour at full strength: theme prop colours are softened toward cream.
    static func softened(_ rgb: RaceRGB, amount: Double = 0.22) -> HexColor {
        safe(rgb).mixed(with: KitchenPalette.ceramic, amount: amount)
    }

    // MARK: Effects (shared with the 2D controls, so the Drift button glows the same as the sparks)

    /// Drift sparks: still charging (chalk), then blue, orange and purple.
    static let sparks: [HexColor] = RaceHUDLook.sparks
    /// The boost flame and the rocket's longer, hotter flame.
    static let flame = HexColor(0xF5A03A)
    static let rocketFlame = HexColor(0xE8553A)
    /// The hot core inside both flames (butter, nearly chalk).
    static let flameCore = KitchenPalette.butter.mixed(with: KitchenPalette.chalk, amount: 0.45)
    /// Boost pads: a warm orange strip with chalk arrows.
    static let pad = HexColor(0xF08A3C)
    /// The shield bubble (duck-egg glaze).
    static let shield = DesignTokens.Accent.duckEgg.light
    /// Corks (with the wine-stained top) and marbles.
    static let cork = HexColor(0xC7945C)
    static let corkStain = HexColor(0x7A2E3A)
    static let marble = KitchenPalette.glazes[1]
    /// The item tins: tomato-red enamel with a butter-yellow lid, easy to spot over any road.
    static let tin = KitchenPalette.tomato
    static let tinLid = KitchenPalette.butter

    // MARK: Ground

    /// World units per texture repeat for each surface, at the kitchen's scale of about 6 units per centimetre
    /// (a kart is a 4 cm toy). The textures (`RaceSceneSurfaces`) each hold many repeats plus big soft tone
    /// patches and folds: 16 gingham repeats of two 2.2 cm checks (26 units a repeat), four by four 10 cm tiles,
    /// and the worktop's staves drawn four times bigger as table planks about 10 to 14 cm wide.
    private static func tileSize(_ pattern: RaceTheme.Pattern) -> Float {
        switch pattern {
        case .checks: return 26 * 16
        case .tiles: return 60 * 4
        case .stripes: return RaceSceneSurfaces.tile * 4
        }
    }

    /// The texture-coordinate scale for a mesh whose UVs are world x / z (`RaceWorldMesh.strip(uvScale:)`).
    static func uvScale(_ theme: RaceTheme) -> Float { 1 / tileSize(theme.pattern) }

    private static var groundCache: [String: any RealityKit.Material] = [:]

    /// The table under the circuit, always something a kitchen has, in warm neutrals with the theme's colour as an
    /// accent only (never a bright field that reads as grass): a linen gingham tablecloth checked in the theme's
    /// deeper ground colour (`.checks`), a glazed tile worktop in a pale wash of it (`.tiles`), or a wooden table
    /// of long planks (`.stripes`). Expects UVs in world units scaled by `uvScale(_:)`. Cached per look and tier.
    static func ground(_ theme: RaceTheme) -> any RealityKit.Material {
        let (base, accent) = groundColours(theme)
        let quality = KitchenMaterial.quality
        let key = "\(theme.pattern.rawValue)-\(base.rgb)-\(accent.rgb)-\(quality.rawValue)"
        if let hit = groundCache[key] { return hit }
        // The cloth and the table: woven gingham with ironed folds, or the worktop's staves as planks, with big
        // soft tone patches (`RaceSceneSurfaces`); the checks a little deeper than the theme's, so the cloth reads
        // as checked cloth and not a pale wash.
        switch theme.pattern {
        case .checks:
            let check = accent.mixed(with: KitchenPalette.chocolate, amount: 0.12)
            if quality != .simple, let cloth = RaceSceneSurfaces.material(.cloth, base: base, check: check, shade: 0) {
                groundCache[key] = cloth
                return cloth
            }
        case .stripes:
            if quality != .simple, let table = RaceSceneSurfaces.material(.wood, base: base, check: accent, shade: 0) {
                groundCache[key] = table
                return table
            }
        case .tiles: break
        }
        let material: any RealityKit.Material
        let texture: TextureResource?
        switch theme.pattern {
        case .checks: texture = KitchenTextures.gingham(check: accent, base: base, opacity: 0.85)
        case .tiles: texture = RaceSceneSurfaces.tiles(base: base, grout: accent) ?? tiles(base: base, grout: accent)
        case .stripes: texture = planks(base)
        }
        if quality == .simple || texture == nil {
            // Low phones: one flat colour, about what the pattern averages to.
            let flat = theme.pattern == .checks ? base.mixed(with: accent, amount: 0.25) : base
            material = SimpleMaterial(color: flat.uiColor, roughness: 0.85, isMetallic: false)
        } else if let texture {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: KitchenTextures.repeating(texture))
            m.metallic = .init(floatLiteral: 0)
            switch theme.pattern {
            case .tiles:
                // Glazed.
                m.roughness = .init(floatLiteral: 0.35)
                m.clearcoat = .init(floatLiteral: 0.6)
                m.clearcoatRoughness = .init(floatLiteral: 0.12)
            case .stripes:
                // Oiled wood.
                m.roughness = .init(floatLiteral: 0.6)
                m.clearcoat = .init(floatLiteral: 0.2)
                m.clearcoatRoughness = .init(floatLiteral: 0.4)
            case .checks:
                // Soft cloth with a little sheen.
                m.roughness = .init(floatLiteral: 0.92)
                m.sheen = .init(tint: UIColor(white: 0.3, alpha: 1))
            }
            if quality == .detailed {
                let detail: KitchenTextures.Detail = theme.pattern == .checks ? .weave : (theme.pattern == .tiles ? .glaze : .grain)
                if let normal = KitchenTextures.detailNormal(detail) {
                    m.normal = .init(texture: KitchenTextures.repeating(normal))
                }
            }
            material = m
        } else {
            material = SimpleMaterial(color: base.uiColor, roughness: 0.85, isMetallic: false)
        }
        groundCache[key] = material
        return material
    }

    /// The table's base colour and its accent (the gingham's check, the tiles' grout) for `theme`.
    static func groundColours(_ theme: RaceTheme) -> (base: HexColor, accent: HexColor) {
        let a = safe(theme.ground), b = safe(theme.groundAlt)
        switch theme.pattern {
        case .checks:
            // Linen checked in the deeper of the theme's two ground colours, softened a little toward the linen.
            let check = a.luminance < b.luminance ? a : b
            return (KitchenPalette.linen, check.mixed(with: KitchenPalette.linen, amount: 0.15))
        case .tiles:
            let tile = a.mixed(with: KitchenPalette.ceramic, amount: 0.55)
            return (tile, tile.mixed(with: KitchenPalette.chocolate, amount: 0.22))
        case .stripes:
            return (KitchenPalette.woodLight.mixed(with: a, amount: 0.1).mixed(with: KitchenPalette.woodRaw, amount: 0.25),
                    KitchenPalette.woodDark)
        }
    }

    /// One glazed tile with a grout line round two edges (so tiles meet with one line between them).
    private static func tiles(base: HexColor, grout: HexColor) -> TextureResource? {
        KitchenTextures.cached("race-tiles-\(base.rgb)-\(grout.rgb)") { ctx, s in
            ctx.setFillColor(base.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            // A faint glaze highlight toward one corner, so tiles are not flat colour.
            ctx.setFillColor(KitchenPalette.chalk.uiColor(alpha: 0.12).cgColor)
            ctx.fill(CGRect(x: s * 0.1, y: s * 0.55, width: s * 0.35, height: s * 0.35))
            let line = max(3, s * 0.03)
            ctx.setFillColor(grout.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: line))
            ctx.fill(CGRect(x: 0, y: 0, width: line, height: s))
        }
    }

    /// Two planks of a wooden table (the texture's v runs across them): sine-wobbled grain along each, a dark gap
    /// between them, and an end joint in each at a different place, so the table doesn't read as stripes.
    private static func planks(_ tone: HexColor) -> TextureResource? {
        KitchenTextures.cached("race-planks-\(tone.rgb)") { ctx, s in
            let dark = tone.mixed(with: KitchenPalette.chocolate, amount: 0.2)
            let light = tone.mixed(with: KitchenPalette.chalk, amount: 0.1)
            let gap = tone.mixed(with: KitchenPalette.chocolate, amount: 0.6)
            ctx.setFillColor(tone.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            for plank in 0..<2 {
                let y0 = CGFloat(plank) * s / 2
                // Grain: thin wavy lines along the plank.
                for line in 0..<7 {
                    let base = y0 + s / 2 * (CGFloat(line) + 0.5) / 7
                    let phase = CGFloat(line * 7 + plank * 3)
                    let path = CGMutablePath()
                    path.move(to: CGPoint(x: 0, y: base))
                    var x: CGFloat = 0
                    while x <= s {
                        path.addLine(to: CGPoint(x: x, y: base + sin(x / s * 2 * .pi * 2 + phase) * s * 0.012))
                        x += s / 32
                    }
                    ctx.addPath(path)
                    ctx.setStrokeColor((line % 2 == 0 ? dark : light).uiColor(alpha: 0.5).cgColor)
                    ctx.setLineWidth(max(1, s * 0.006))
                    ctx.strokePath()
                }
                // The gap at the plank's edge and an end joint across it.
                ctx.setFillColor(gap.uiColor.cgColor)
                ctx.fill(CGRect(x: 0, y: y0, width: s, height: max(2, s * 0.012)))
                ctx.fill(CGRect(x: s * (plank == 0 ? 0.3 : 0.78), y: y0, width: max(2, s * 0.01), height: s / 2))
            }
        }
    }

    /// A lit material drawn from both sides (barriers, the crust sides of a hill): `toyPaint`-like gloss when
    /// `glossy`, matte otherwise. Cached.
    static func doubleSided(_ colour: HexColor, glossy: Bool) -> any RealityKit.Material {
        let key = "double-\(colour.rgb)-\(glossy)-\(KitchenMaterial.lite)"
        if let hit = groundCache[key] { return hit }
        let material: any RealityKit.Material
        if KitchenMaterial.lite {
            var m = SimpleMaterial(color: colour.uiColor, roughness: .float(glossy ? 0.5 : 0.85), isMetallic: false)
            m.faceCulling = .none
            material = m
        } else {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: colour.uiColor)
            m.roughness = .init(floatLiteral: glossy ? 0.5 : 0.85)
            m.metallic = .init(floatLiteral: 0)
            if glossy {
                m.clearcoat = .init(floatLiteral: 0.6)
                m.clearcoatRoughness = .init(floatLiteral: 0.2)
            }
            m.faceCulling = .none
            material = m
        }
        groundCache[key] = material
        return material
    }

    // MARK: Sky

    private static var skyMaterials: [UInt32: UnlitMaterial] = [:]

    /// The backdrop: an unlit dome of `radius` shading from the horizon colour up to the warmed theme sky (and
    /// the horizon colour below), in a few latitude bands. Seen from inside; casts no shadow.
    static func skyDome(_ theme: RaceTheme, radius: Float, bands: Int = 6) -> Entity {
        let root = Entity()
        root.name = "raceSky"
        let low = horizon(theme), high = zenith(theme)
        root.addChild(skyBand(radius: radius, from: -.pi / 2, to: 0, colour: low))
        for b in 0..<bands {
            let from = Float(b) / Float(bands) * .pi / 2, to = Float(b + 1) / Float(bands) * .pi / 2
            // Most of the change happens near the horizon, like a real sky.
            let t = sqrt((Double(b) + 0.5) / Double(bands))
            root.addChild(skyBand(radius: radius, from: from, to: to, colour: low.mixed(with: high, amount: t)))
        }
        KitchenProps.castsShadows(root, false)
        return root
    }

    private static func skyBand(radius: Float, from: Float, to: Float, colour: HexColor) -> ModelEntity {
        // The profile runs downward so the lathe's front faces point inward (seen from inside the dome).
        var profile: [SIMD2<Float>] = []
        let steps = 4
        for k in 0...steps {
            let a = to - (to - from) * Float(k) / Float(steps)
            profile.append(SIMD2<Float>(radius * cos(a), radius * sin(a)))
        }
        let material: UnlitMaterial
        if let hit = skyMaterials[colour.rgb] {
            material = hit
        } else {
            material = UnlitMaterial(color: colour.uiColor)
            skyMaterials[colour.rgb] = material
        }
        return KitchenProps.model(KitchenMeshes.lathe(profile: profile, segments: 32), material, name: "skyBand")
    }

    /// The far ground's veil: a flat ring from `inner` to `outer` around `centre` whose colour fades in from
    /// clear to `colour` (the horizon), so the cloth melts into the sky. Only the ring is drawn, so the blended
    /// pixels stay in the distance.
    static func horizonVeil(centre: SIMD2<Float>, inner: Float, outer: Float, y: Float, colour: HexColor,
                            segments: Int = 48) -> ModelEntity? {
        guard let fade = KitchenTextures.horizonFade(colour) else { return nil }
        var positions: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for j in 0...segments {
            let a = Float(j) / Float(segments) * 2 * .pi
            let d = SIMD2<Float>(cos(a), sin(a))
            for r in [inner, outer] {
                let p = centre + d * r
                positions.append(SIMD3<Float>(p.x, y, p.y))
                // Planar UVs over the whole disc, so the radial texture lines up with the ring.
                let uv = d * (r / outer) * 0.5 + SIMD2<Float>(0.5, 0.5)
                uvs.append(SIMD2<Float>(uv.x, 1 - uv.y))
            }
        }
        for j in 0..<segments {
            let a = UInt32(j * 2), b = a + 2
            // Wound so cross(b - a, c - a) points up (+Y), the same convention as the road strips.
            indices += [a, b, a + 1, b, b + 1, a + 1]
        }
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: positions.count))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        let veil = ModelEntity(mesh: mesh, materials: [KitchenMaterial.unlitTexture(fade, key: "race-horizon-\(colour.rgb)")])
        veil.name = "horizonVeil"
        veil.components.set(DynamicLightShadowComponent(castsShadow: false))
        return veil
    }
}
#endif
