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
    static let sparks: [HexColor] = [KitchenPalette.chalk, HexColor(0x6FA8F0), HexColor(0xF5A040), HexColor(0xB57BE8)]
    /// The boost flame and the rocket's longer, hotter flame.
    static let flame = HexColor(0xF5A03A)
    static let rocketFlame = HexColor(0xE8553A)
    /// Boost pads: a warm orange strip with chalk arrows.
    static let pad = HexColor(0xF08A3C)
    /// The shield bubble (duck-egg glaze).
    static let shield = DesignTokens.Accent.duckEgg.light
    /// Corks and marbles.
    static let cork = HexColor(0xC7945C)
    static let marble = KitchenPalette.glazes[1]
    /// The gift-wrapped item cubes: pastel pink glaze with a cream ribbon, easy to spot over any road.
    static let gift = KitchenPalette.glazes[2]

    // MARK: Ground

    /// World units per texture repeat for each cloth pattern (a gingham repeat is two checks).
    private static func tileSize(_ pattern: RaceTheme.Pattern) -> Float {
        switch pattern {
        case .checks: return 120
        case .tiles: return 70
        case .stripes: return 40
        }
    }

    /// The texture-coordinate scale for a mesh whose UVs are world x / z (`RaceWorldMesh.strip(uvScale:)`).
    static func uvScale(_ theme: RaceTheme) -> Float { 1 / tileSize(theme.pattern) }

    private static var groundCache: [String: any RealityKit.Material] = [:]

    /// The table under the circuit: a gingham tablecloth (`.checks`), glazed tiles (`.tiles`) or plain linen
    /// weave (`.stripes`, where the mown bands along the road carry the pattern), in the theme's ground colours.
    /// Expects UVs in world units scaled by `uvScale(_:)`. Cached per look.
    static func ground(_ theme: RaceTheme) -> any RealityKit.Material {
        let base = safe(theme.ground), alt = safe(theme.groundAlt)
        let key = "\(theme.pattern.rawValue)-\(base.rgb)-\(alt.rgb)-\(KitchenMaterial.lite)"
        if let hit = groundCache[key] { return hit }
        let material: any RealityKit.Material
        let texture: TextureResource?
        switch theme.pattern {
        case .checks: texture = KitchenTextures.gingham(check: alt, base: base, opacity: 1)
        case .tiles: texture = tiles(base: base, grout: alt.mixed(with: KitchenPalette.chocolate, amount: 0.2))
        case .stripes: texture = KitchenTextures.linenWeave(base: base)
        }
        if KitchenMaterial.lite || texture == nil {
            material = SimpleMaterial(color: base.uiColor, roughness: 0.9, isMetallic: false)
        } else if let texture {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: KitchenTextures.repeating(texture))
            // Tiles are glazed; cloth is soft with a little sheen.
            m.roughness = .init(floatLiteral: theme.pattern == .tiles ? 0.4 : 0.92)
            m.metallic = .init(floatLiteral: 0)
            if theme.pattern == .tiles {
                m.clearcoat = .init(floatLiteral: 0.5)
                m.clearcoatRoughness = .init(floatLiteral: 0.15)
            } else {
                m.sheen = .init(tint: UIColor(white: 0.3, alpha: 1))
            }
            material = m
        } else {
            material = SimpleMaterial(color: base.uiColor, roughness: 0.9, isMetallic: false)
        }
        groundCache[key] = material
        return material
    }

    /// One glazed tile with a grout line round two edges (so tiles meet with one line between them).
    private static func tiles(base: HexColor, grout: HexColor) -> TextureResource? {
        KitchenTextures.cached("race-tiles-\(base.rgb)-\(grout.rgb)") { ctx, s in
            ctx.setFillColor(base.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
            // A faint glaze highlight toward one corner, so tiles are not flat colour.
            ctx.setFillColor(KitchenPalette.chalk.uiColor(alpha: 0.12).cgColor)
            ctx.fill(CGRect(x: s * 0.1, y: s * 0.55, width: s * 0.35, height: s * 0.35))
            let line = max(3, s * 0.035)
            ctx.setFillColor(grout.uiColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: s, height: line))
            ctx.fill(CGRect(x: 0, y: 0, width: line, height: s))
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
