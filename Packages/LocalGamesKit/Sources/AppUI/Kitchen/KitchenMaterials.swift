#if os(iOS)
import RealityKit
import UIKit

/// The shared 3D material recipes (docs/ART_DIRECTION.md 8a): glazed ceramics, lacquered toy paint, wood, cloth,
/// steel, food, chalk decals and contact shadows. Every recipe is cached (ask as often as you like, never build
/// materials per frame) and returns `any RealityKit.Material`, so `lite` can swap the whole kit to `SimpleMaterial` when a
/// scene runs hot or PBR misbehaves.
///
///     let mug = ModelEntity(mesh: body, materials: [KitchenMaterial.ceramic(tint: KitchenPalette.glazes[1])])
///     let kart = ModelEntity(mesh: shell, materials: [KitchenMaterial.toyPaint(player: p.colorIndex)])
///     let line = ModelEntity(mesh: stripe, materials: [KitchenMaterial.chalk()])
///
/// Worlds never use pure white or black: white is `KitchenPalette.chalk`, black is `KitchenPalette.rubber`.
///
/// Material richness follows the app-wide graphics tier (`GraphicsSettings.profile.materials`): `simple` on low
/// phones (the old `lite` switch), physically based on standard ones, and physically based with generated normal
/// and roughness detail (cloth weave, wood grain, plaster, stone, glaze ripple) on high ones. One exception: the
/// surfaces with depth (`surface`: a scene's few biggest surfaces, such as Spoon Ball's cloth, bread board,
/// chocolate wall and cookie mound) get their normal maps on the standard tier too, a handful of textures in all
/// (`KitchenTextures.prewarmSurfaces` works them out ahead, off the main thread). Without transparency (low tier)
/// glass and translucent food render opaque.
@MainActor
public enum KitchenMaterial {
    /// Forces a material quality for scenes built from now on (nil: follow the graphics tier). For testing.
    public static var qualityOverride: GraphicsProfile.MaterialQuality?

    /// The material quality in use: `qualityOverride`, else the graphics tier's.
    public static var quality: GraphicsProfile.MaterialQuality {
        qualityOverride ?? GraphicsSettings.profile.materials
    }

    /// True when recipes return `SimpleMaterial`s (no clearcoat, sheen or textures): the low graphics tier, or a
    /// forced override. Kept for older call sites; setting it true forces simple materials and setting it false
    /// returns to the tier's choice. Set it before building a scene (the cache is keyed by it).
    public static var lite: Bool {
        get { quality == .simple }
        set { qualityOverride = newValue ? .simple : nil }
    }

    /// Ceramic roughness. `KitchenLighting` raises it to 0.45 when the scene has no image-based light, so glaze
    /// highlights stay soft.
    public static var ceramicRoughness: Float = 0.35

    /// Wood tones.
    public enum WoodTone: Sendable {
        /// `KitchenPalette.woodLight`: boards, spoons, bats.
        case light
        /// `KitchenPalette.woodDark`: rims, handles, table edges.
        case dark
        /// `KitchenPalette.woodRaw`: end grain, raw boards.
        case raw

        /// The tone's colour.
        public var colour: HexColor {
            switch self {
            case .light: return KitchenPalette.woodLight
            case .dark: return KitchenPalette.woodDark
            case .raw: return KitchenPalette.woodRaw
            }
        }
    }

    private static var cache: [String: any RealityKit.Material] = [:]

    // MARK: Recipes

    /// Glazed ceramic (mugs, plates, bowls): roughness 0.35, clearcoat 0.8 / 0.08, specular 0.5.
    public static func ceramic(tint: HexColor = KitchenPalette.ceramic) -> any RealityKit.Material {
        pbr("ceramic-\(tint.rgb)-\(ceramicRoughness)", tint, roughness: ceramicRoughness, clearcoat: (0.8, 0.08), specular: 0.5)
    }

    /// Unglazed stoneware (foot rings, pots): roughness 0.85. `pot` gives the terracotta pot colour.
    public static func stoneware(pot: Bool = false) -> any RealityKit.Material {
        let c = pot ? KitchenPalette.terracottaPot : KitchenPalette.stoneware
        return pbr("stoneware-\(c.rgb)", c, roughness: 0.85)
    }

    /// Lacquered toy paint in a player's bright colour (figures, kart bodies, pucks): roughness 0.5, clearcoat
    /// 0.6 / 0.2. The signature look. 3D always uses the light-mode bright palette.
    public static func toyPaint(player index: Int) -> any RealityKit.Material { toyPaint(PlayerTint(index: index).hex) }

    /// Lacquered toy paint in any colour (team colours: `TeamColor.kickabout[0].bright`).
    public static func toyPaint(_ colour: HexColor) -> any RealityKit.Material {
        pbr("toy-\(colour.rgb)", colour, roughness: 0.5, clearcoat: (0.6, 0.2))
    }

    /// Deeper toy paint for bases and trims in a player's deep colour: roughness 0.6, clearcoat 0.4 / 0.3.
    public static func toyPaintDeep(player index: Int) -> any RealityKit.Material { toyPaintDeep(PlayerTint(buttonIndex: index).hex) }

    /// Deeper toy paint in any colour (`TeamStyle.deep`).
    public static func toyPaintDeep(_ colour: HexColor) -> any RealityKit.Material {
        pbr("toydeep-\(colour.rgb)", colour, roughness: 0.6, clearcoat: (0.4, 0.3))
    }

    /// Hard enamel (mark pins, numbers, kettle): roughness 0.3, clearcoat 1.0 / 0.05.
    public static func enamel(tint: HexColor) -> any RealityKit.Material {
        pbr("enamel-\(tint.rgb)", tint, roughness: 0.3, clearcoat: (1.0, 0.05))
    }

    /// Wood: roughness 0.6, clearcoat 0.2 / 0.4, with an optional procedural grain texture tiled `grainRepeats`
    /// times across the mesh's UVs.
    public static func wood(_ tone: WoodTone = .light, grain: Bool = false, grainRepeats: Float = 1) -> any RealityKit.Material {
        let texture = grain ? KitchenTextures.woodGrain(tone.colour) : nil
        return pbr("wood-\(tone.colour.rgb)-\(grain)-\(grainRepeats)", grain ? .white : tone.colour, roughness: 0.6,
                   clearcoat: (0.2, 0.4), texture: texture, repeats: grainRepeats, liteColour: tone.colour,
                   detail: .grain, roughnessDetail: 0.1)
    }

    /// Linen cloth: roughness 0.95, soft sheen, faint weave texture tiled `repeats` times.
    public static func linen(tint: HexColor = KitchenPalette.linen, repeats: Float = 1) -> any RealityKit.Material {
        pbr("linen-\(tint.rgb)-\(repeats)", .white, roughness: 0.95, sheen: 0.3,
            texture: KitchenTextures.linenWeave(base: tint), repeats: repeats, liteColour: tint, detail: .weave)
    }

    /// Gingham cloth: the check texture (one repeat = two cells) tiled `repeats` times, roughness 0.95, sheen.
    public static func gingham(check: HexColor = KitchenPalette.ginghamCheck, repeats: Float = 8) -> any RealityKit.Material {
        pbr("gingham-\(check.rgb)-\(repeats)", .white, roughness: 0.95, sheen: 0.3,
            texture: KitchenTextures.gingham(check: check), repeats: repeats,
            liteColour: KitchenPalette.linen.mixed(with: check, amount: 0.25), detail: .weave)
    }

    /// Painted plaster (the wall above a backsplash): roughness 0.9, soft low bumps on the high tier. `repeats`
    /// tiles the bump detail (one repeat per metre or so reads well).
    public static func plaster(tint: HexColor = KitchenPalette.plaster, repeats: Float = 1) -> any RealityKit.Material {
        pbr("plaster-\(tint.rgb)-\(repeats)", tint, roughness: 0.9, repeats: repeats, detail: .plaster)
    }

    /// Satin painted wood (cabinet doors, shelves): roughness 0.45, clearcoat 0.3 / 0.35.
    public static func paintedWood(tint: HexColor = KitchenPalette.cabinet) -> any RealityKit.Material {
        pbr("painted-\(tint.rgb)", tint, roughness: 0.45, clearcoat: (0.3, 0.35), detail: .glaze)
    }

    /// Glazed brick-laid wall tiles (`KitchenTextures.wallTiles`) tiled `repeats` times: roughness 0.3,
    /// clearcoat 0.7 / 0.08. One repeat is two tiles wide and four tall.
    public static func wallTiles(tile: HexColor = KitchenPalette.ceramic, grout: HexColor = KitchenPalette.grout,
                                 repeats: Float = 1) -> any RealityKit.Material {
        pbr("wallTiles-\(tile.rgb)-\(grout.rgb)-\(repeats)", .white, roughness: 0.3, clearcoat: (0.7, 0.08),
            texture: KitchenTextures.wallTiles(tile: tile, grout: grout), repeats: repeats, liteColour: tile, detail: .glaze)
    }

    /// Printed card (packet labels, recipe cards): `texture` at roughness 0.7, or flat `fallback` on the simple
    /// quality or when the texture is missing. `key` names the texture in the cache.
    public static func printed(_ texture: TextureResource?, fallback: HexColor, key: String) -> any RealityKit.Material {
        pbr("printed-\(key)-\(texture == nil)", texture == nil ? fallback : .white, roughness: 0.7, texture: texture,
            liteColour: fallback)
    }

    /// A pale flecked stone worktop tiled `repeats` times: roughness 0.5, a light clearcoat polish.
    public static func stone(repeats: Float = 1) -> any RealityKit.Material {
        pbr("stone-\(repeats)", .white, roughness: 0.5, clearcoat: (0.3, 0.25), texture: KitchenTextures.stone(),
            repeats: repeats, liteColour: KitchenPalette.stone, detail: .stone, roughnessDetail: 0.08)
    }

    /// Polished steel (cutlery, pans): metallic, roughness 0.22. Looks best with image-based light.
    public static var steel: any RealityKit.Material { pbr("steel", KitchenPalette.steel, roughness: 0.22, metallic: 1) }

    /// Brushed steel (toaster shells): metallic, roughness 0.4.
    public static var steelBrushed: any RealityKit.Material {
        pbr("steelBrushed", KitchenPalette.steelBrushed, roughness: 0.4, metallic: 1)
    }

    /// Glossy food (tomato, butter, jam): roughness 0.25, clearcoat 0.8 / 0.1. Jam and syrup use opacity 0.85.
    public static func glazedFood(_ colour: HexColor, opacity: Float = 1) -> any RealityKit.Material {
        pbr("glazedFood-\(colour.rgb)-\(opacity)", colour, roughness: 0.25, clearcoat: (0.8, 0.1), opacity: opacity)
    }

    /// Matte food (crust, cookie, pea): roughness 0.85.
    public static func matteFood(_ colour: HexColor) -> any RealityKit.Material {
        pbr("matteFood-\(colour.rgb)", colour, roughness: 0.85)
    }

    /// Rubber (tyres, handles): roughness 0.75.
    public static var rubber: any RealityKit.Material { pbr("rubber", KitchenPalette.rubber, roughness: 0.75) }

    /// Clear glass (jars, windscreens): 0.35 opacity, roughness 0.05, clearcoat 1. At most two layers deep; not in
    /// Racing's hot path.
    public static var glass: any RealityKit.Material {
        pbr("glass", KitchenPalette.glass, roughness: 0.05, clearcoat: (1, 0), opacity: 0.35)
    }

    /// Unlit chalk for lines, pads, rings and decals (0.92 opacity). Give the entity
    /// `DynamicLightShadowComponent(castsShadow: false)` (or use `KitchenProps.decal`).
    public static func chalk(opacity: Float = 0.92) -> any RealityKit.Material { unlit(KitchenPalette.chalk, opacity: opacity) }

    /// An unlit colour (player rings, markers, eyes). `opacity` < 1 blends.
    public static func unlit(_ colour: HexColor, opacity: Float = 1) -> any RealityKit.Material {
        let key = "unlit-\(colour.rgb)-\(opacity)"
        if let hit = cache[key] { return hit }
        var m = UnlitMaterial(color: colour.uiColor)
        if opacity < 1 { m.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        cache[key] = m
        return m
    }

    /// The soft contact shadow under a moving piece: unlit, a round warm-brown falloff (`KitchenPalette.contact`)
    /// that is see-through everywhere, at `strength` (nil: the tier's `contactShadowOpacity`, about 0.26; stronger
    /// on low phones, which have no cast shadows). Use with `KitchenProps.contactShadow(radius:)`.
    public static func contactShadow(strength: Float? = nil) -> any RealityKit.Material {
        let level = strength ?? GraphicsSettings.profile.contactShadowOpacity
        let key = "contact-\(level)"
        if let hit = cache[key] { return hit }
        var m = UnlitMaterial()
        if let tex = KitchenTextures.contactFalloff() {
            m.color = .init(tint: .white, texture: .init(tex))
        } else {
            m.color = .init(tint: KitchenPalette.contact.uiColor)
        }
        m.blending = .transparent(opacity: .init(floatLiteral: level))
        cache[key] = m
        return m
    }

    /// Toy paint over palette textures, for a toy painted in several flat colours as one material (one draw for
    /// a mesh whose parts sample different cells): `colours` (`KitchenTextures.palette`), each cell with its own
    /// `roughness` and `clearcoat` (`KitchenTextures.paletteValues`; without them toy paint's 0.5 and 0.6), the
    /// clearcoat's roughness toy paint's 0.2. On the simple quality the colours alone. `key` names it in the cache,
    /// or nil keeps it out (for a caller that lets go of old ones).
    public static func palette(_ colours: TextureResource, roughness: TextureResource? = nil,
                               clearcoat: TextureResource? = nil, glow: Float = 0, key: String?) -> any RealityKit.Material {
        let fullKey = key.map { "q\(quality.rawValue)-palette-\($0)-\(glow)" }
        if let fullKey, let hit = cache[fullKey] { return hit }
        let material: any RealityKit.Material
        if quality == .simple, glow == 0 {
            var m = SimpleMaterial()
            m.color = .init(tint: .white, texture: .init(colours))
            m.roughness = .float(0.55)
            m.metallic = .float(0)
            material = m
        } else {
            var m = PhysicallyBasedMaterial()
            m.baseColor = .init(tint: .white, texture: .init(colours))
            if quality == .simple {
                m.roughness = .init(floatLiteral: 0.55)
            } else if let roughness {
                m.roughness = PhysicallyBasedMaterial.Roughness(scale: 1, texture: .init(roughness))
            } else {
                m.roughness = .init(floatLiteral: 0.5)
            }
            m.metallic = .init(floatLiteral: 0)
            if quality == .simple {
                m.clearcoat = .init(floatLiteral: 0)
            } else if let clearcoat {
                m.clearcoat = PhysicallyBasedMaterial.Clearcoat(scale: 1, texture: .init(clearcoat))
            } else {
                m.clearcoat = .init(floatLiteral: 0.6)
            }
            m.clearcoatRoughness = .init(floatLiteral: 0.2)
            if glow > 0 {
                // The colour here adds to the texture's, so black: only its own colours shine.
                m.emissiveColor = .init(color: .black, texture: .init(colours))
                m.emissiveIntensity = glow
            }
            material = m
        }
        if let fullKey { cache[fullKey] = material }
        return material
    }

    /// An unlit material that shows `texture` opaque (no blending; its alpha ignored), for flat markings in a
    /// palette's colours. `key` names it in the cache.
    public static func unlitOpaque(_ texture: TextureResource, key: String) -> any RealityKit.Material {
        let k = "unlitOpaque-\(key)"
        if let hit = cache[k] { return hit }
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(texture))
        cache[k] = m
        return m
    }

    /// An unlit material showing `texture` (with its alpha), tinted by `tint`; for decals, badges and fades.
    public static func unlitTexture(_ texture: TextureResource, tint: HexColor = .white, opacity: Float = 1,
                                    key: String) -> any RealityKit.Material {
        let k = "unlitTex-\(key)-\(tint.rgb)-\(opacity)"
        if let hit = cache[k] { return hit }
        var m = UnlitMaterial()
        m.color = .init(tint: tint.uiColor, texture: .init(texture))
        m.blending = .transparent(opacity: .init(floatLiteral: opacity))
        cache[k] = m
        return m
    }

    /// The outline shell material: unlit rubber with front faces culled (inverted hull).
    public static var outline: any RealityKit.Material {
        if let hit = cache["outline"] { return hit }
        var m = UnlitMaterial(color: KitchenPalette.rubber.uiColor)
        m.faceCulling = .front
        cache["outline"] = m
        return m
    }

    /// A surface with depth drawn in (`KitchenSurfaces`, docs/ART_DIRECTION.md 8c): `base` toward `second` in the
    /// pattern, its light and shade baked into the colour on every tier above simple, tiled `repeats` times. A
    /// normal map from the pattern's relief (steepest slope `slope`) is added on the standard tier too, not only
    /// the detailed one: these are a scene's few biggest surfaces, so it is a handful of textures, not one per
    /// prop. Simple quality: a flat colour at the pattern's average mix. `key` names it in the cache.
    public static func surface(_ pattern: KitchenSurfaces.Pattern, base: HexColor, second: HexColor, roughness: Float,
                               repeats: Float = 1, clearcoat: (Float, Float)? = nil, sheen: Float? = nil,
                               slope: Float = 0.3, key: String) -> any RealityKit.Material {
        let quality = self.quality
        let fullKey = "q\(quality.rawValue)-surface-\(pattern.rawValue)-\(key)-\(repeats)"
        if let hit = cache[fullKey] { return hit }
        let flat = base.mixed(with: second, amount: Double(KitchenSurfaces.meanMix(pattern)))
        let material: any RealityKit.Material
        if quality == .simple {
            material = SimpleMaterial(color: flat.uiColor, roughness: .float(roughness), isMetallic: false)
        } else {
            var m = PhysicallyBasedMaterial()
            if let texture = KitchenTextures.surface(pattern, base: base, second: second) {
                m.baseColor = .init(tint: .white, texture: KitchenTextures.repeating(texture))
            } else {
                m.baseColor = .init(tint: flat.uiColor)
            }
            m.roughness = .init(floatLiteral: roughness)
            m.metallic = .init(floatLiteral: 0)
            if let clearcoat {
                m.clearcoat = .init(floatLiteral: clearcoat.0)
                m.clearcoatRoughness = .init(floatLiteral: clearcoat.1)
            }
            if let sheen { m.sheen = .init(tint: UIColor(white: CGFloat(sheen), alpha: 1)) }
            if slope > 0, let normal = KitchenTextures.surfaceNormal(pattern, slope: slope) {
                m.normal = .init(texture: KitchenTextures.repeating(normal))
            }
            m.textureCoordinateTransform = .init(scale: [repeats, repeats])
            material = m
        }
        cache[fullKey] = material
        return material
    }

    /// Forgets every cached material (e.g. after changing `lite` or `ceramicRoughness`).
    public static func clearCache() { cache.removeAll() }

    // MARK: Builder

    /// The one material factory. `detail` adds the generated normal map (and, with `roughnessDetail` > 0, a
    /// roughness map spreading that much either side of `roughness`) on the detailed quality only; the detail
    /// tiles `repeats` times like the colour texture.
    private static func pbr(_ key: String, _ colour: HexColor, roughness: Float, metallic: Float = 0,
                            clearcoat: (Float, Float)? = nil, specular: Float? = nil, sheen: Float? = nil,
                            opacity: Float = 1, texture: TextureResource? = nil, repeats: Float = 1,
                            liteColour: HexColor? = nil, detail: KitchenTextures.Detail? = nil,
                            roughnessDetail: Float = 0) -> any RealityKit.Material {
        let quality = self.quality
        let seeThrough = GraphicsSettings.profile.transparency
        let alpha = seeThrough ? opacity : 1
        let fullKey = "q\(quality.rawValue)-\(seeThrough ? "t" : "o")-" + key
        if let hit = cache[fullKey] { return hit }
        let material: any RealityKit.Material
        if quality == .simple {
            material = SimpleMaterial(color: (liteColour ?? colour).uiColor(alpha: CGFloat(alpha)),
                                      roughness: .float(roughness), isMetallic: metallic > 0.5)
        } else {
            var m = PhysicallyBasedMaterial()
            if let texture {
                m.baseColor = .init(tint: colour.uiColor, texture: KitchenTextures.repeating(texture))
            } else {
                m.baseColor = .init(tint: colour.uiColor)
            }
            m.roughness = .init(floatLiteral: roughness)
            m.metallic = .init(floatLiteral: metallic)
            if let clearcoat {
                m.clearcoat = .init(floatLiteral: clearcoat.0)
                m.clearcoatRoughness = .init(floatLiteral: clearcoat.1)
            }
            if let specular { m.specular = .init(floatLiteral: specular) }
            if let sheen { m.sheen = .init(tint: UIColor(white: CGFloat(sheen), alpha: 1)) }
            if alpha < 1 { m.blending = .transparent(opacity: .init(floatLiteral: alpha)) }
            var tiles = texture != nil
            if quality == .detailed, let detail {
                if let normal = KitchenTextures.detailNormal(detail) {
                    m.normal = .init(texture: KitchenTextures.repeating(normal))
                    tiles = true
                }
                if roughnessDetail > 0,
                   let map = KitchenTextures.detailRoughness(detail, base: roughness, spread: roughnessDetail) {
                    m.roughness = .init(scale: 1, texture: KitchenTextures.repeating(map))
                    tiles = true
                }
            }
            if tiles { m.textureCoordinateTransform = .init(scale: [repeats, repeats]) }
            material = m
        }
        cache[fullKey] = material
        return material
    }
}
#endif
