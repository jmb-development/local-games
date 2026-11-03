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
@MainActor
public enum KitchenMaterial {
    /// When true every recipe returns a `SimpleMaterial` of the same colour and roughness (no clearcoat, sheen or
    /// textures). Set it before building a scene (the cache is keyed by it).
    public static var lite = false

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
                   clearcoat: (0.2, 0.4), texture: texture, repeats: grainRepeats, liteColour: tone.colour)
    }

    /// Linen cloth: roughness 0.95, soft sheen, faint weave texture tiled `repeats` times.
    public static func linen(tint: HexColor = KitchenPalette.linen, repeats: Float = 1) -> any RealityKit.Material {
        pbr("linen-\(tint.rgb)-\(repeats)", .white, roughness: 0.95, sheen: 0.3,
            texture: KitchenTextures.linenWeave(base: tint), repeats: repeats, liteColour: tint)
    }

    /// Gingham cloth: the check texture (one repeat = two cells) tiled `repeats` times, roughness 0.95, sheen.
    public static func gingham(check: HexColor = KitchenPalette.ginghamCheck, repeats: Float = 8) -> any RealityKit.Material {
        pbr("gingham-\(check.rgb)-\(repeats)", .white, roughness: 0.95, sheen: 0.3,
            texture: KitchenTextures.gingham(check: check), repeats: repeats,
            liteColour: KitchenPalette.linen.mixed(with: check, amount: 0.25))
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

    /// The soft contact shadow under a moving piece: unlit, radial falloff in `KitchenPalette.contact` at
    /// `strength` (0.22). Use with `KitchenProps.contactShadow(radius:)`.
    public static func contactShadow(strength: Float = 0.22) -> any RealityKit.Material {
        let key = "contact-\(strength)"
        if let hit = cache[key] { return hit }
        var m = UnlitMaterial()
        if let tex = KitchenTextures.contactFalloff() {
            m.color = .init(tint: .white, texture: .init(tex))
        } else {
            m.color = .init(tint: KitchenPalette.contact.uiColor)
        }
        m.blending = .transparent(opacity: .init(floatLiteral: strength))
        cache[key] = m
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

    /// Forgets every cached material (e.g. after changing `lite` or `ceramicRoughness`).
    public static func clearCache() { cache.removeAll() }

    // MARK: Builder

    private static func pbr(_ key: String, _ colour: HexColor, roughness: Float, metallic: Float = 0,
                            clearcoat: (Float, Float)? = nil, specular: Float? = nil, sheen: Float? = nil,
                            opacity: Float = 1, texture: TextureResource? = nil, repeats: Float = 1,
                            liteColour: HexColor? = nil) -> any RealityKit.Material {
        let fullKey = (lite ? "lite-" : "pbr-") + key
        if let hit = cache[fullKey] { return hit }
        let material: any RealityKit.Material
        if lite {
            material = SimpleMaterial(color: (liteColour ?? colour).uiColor(alpha: CGFloat(opacity)),
                                      roughness: .float(roughness), isMetallic: metallic > 0.5)
        } else {
            var m = PhysicallyBasedMaterial()
            if let texture {
                m.baseColor = .init(tint: colour.uiColor, texture: KitchenTextures.repeating(texture))
                m.textureCoordinateTransform = .init(scale: [repeats, repeats])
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
            if opacity < 1 { m.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
            material = m
        }
        cache[fullKey] = material
        return material
    }
}
#endif
