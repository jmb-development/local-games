#if os(iOS)
import RealityKit
import UIKit

/// Depth and air for the 3D kitchen (docs/ART_DIRECTION.md 8d). RealityKit has no fog, so atmosphere is faked
/// with a few see-through unlit surfaces in the wall colour, placed between the camera and what should recede:
///
/// - `hazeSheet`: an upright veil in front of a back wall and its props, so the room sits back and the play area
///   pops. `KitchenRoom` adds one per wall itself.
/// - `hazeCurtain`: an open ring round the whole scene, thickest at the horizon, for open scenes (Racing outdoor
///   themes) where the ground runs a long way.
/// - `lightPool`: a soft warm patch of window light lying on the counter.
/// - `hazed(_:distance:far:)`: build-time colour haze for distant props (cheaper than any surface).
///
/// Every builder returns an empty entity when the graphics tier has no atmosphere (low phones), so scenes can call
/// them unconditionally. None of them cast shadows.
///
///     root.addChild(KitchenAtmosphere.hazeCurtain(radius: 4200, height: 900))
///     let far = KitchenAtmosphere.hazed(KitchenPalette.glazes[1], distance: 3000, far: 4000)
@MainActor
public enum KitchenAtmosphere {
    /// Default strengths (peak opacity) of the veils.
    public nonisolated static let sheetStrength: Float = 0.22
    public nonisolated static let curtainStrength: Float = 0.45
    public nonisolated static let poolStrength: Float = 0.28

    /// Whether this tier builds atmosphere surfaces.
    public static var isEnabled: Bool {
        let p = GraphicsSettings.profile
        return p.atmosphere && p.transparency
    }

    /// An upright veil `width` x `height`, standing on y = 0 and facing +Z (turn it like a wall), in `colour` at
    /// `strength` across its middle and easing to clear at every edge, so it has no visible outline. Put it a
    /// little in front of whatever should recede (a back wall and its props), never in front of the play area.
    public static func hazeSheet(width: Float, height: Float, strength: Float = sheetStrength,
                                 colour: HexColor = KitchenPalette.wall) -> Entity {
        let root = Entity()
        root.name = "hazeSheet"
        guard isEnabled, width > 0, height > 0, strength > 0, let texture = KitchenTextures.hazeSheet(colour) else { return root }
        let sheet = KitchenProps.model(.generatePlane(width: width, height: height),
                                       KitchenMaterial.unlitTexture(texture, opacity: strength, key: "hazeSheet-\(colour.rgb)"),
                                       name: "haze")
        sheet.position = [0, height / 2, 0]
        root.addChild(sheet)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// An open ring of haze of `radius` round the origin, from y = 0 up to `height`, seen from inside: `colour` at
    /// `strength` at its foot, fading to clear at the top. Everything beyond the ring (as seen from inside it)
    /// is softened toward the wall colour, so the ground and far props melt into the sky with no hard horizon.
    /// Keep the play area well inside `radius`.
    public static func hazeCurtain(radius: Float, height: Float, strength: Float = curtainStrength,
                                   colour: HexColor = KitchenPalette.wall, segments: Int = 48) -> Entity {
        let root = Entity()
        root.name = "hazeCurtain"
        guard isEnabled, strength > 0, let texture = KitchenTextures.hazeBand(colour) else { return root }
        let band = KitchenProps.model(KitchenMeshes.innerBand(radius: radius, height: height, segments: segments),
                                      KitchenMaterial.unlitTexture(texture, opacity: strength, key: "hazeBand-\(colour.rgb)"),
                                      name: "haze")
        root.addChild(band)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// A soft pool of light `width` (x) by `depth` (z) lying just above y = 0: `colour` (the window's warm light)
    /// at `strength` in the middle, clear at the rim. Brightens what it lies on a little, as sun through a window.
    public static func lightPool(width: Float, depth: Float, strength: Float = poolStrength,
                                 colour: HexColor = KitchenPalette.window) -> Entity {
        let root = Entity()
        root.name = "lightPool"
        guard isEnabled, width > 0, depth > 0, let texture = KitchenTextures.softSpot() else { return root }
        let pool = KitchenProps.model(.generatePlane(width: width, depth: depth),
                                      KitchenMaterial.unlitTexture(texture, tint: colour, opacity: strength, key: "lightPool"),
                                      name: "pool")
        pool.position = [0, 0.002 * max(width, depth), 0]
        root.addChild(pool)
        KitchenProps.castsShadows(root, false)
        return root
    }

    // MARK: Grounding (faked ambient occlusion)

    /// Default strengths of the grounding shades.
    public nonisolated static let edgeShadeStrength: Float = 0.34
    public nonisolated static let clothFoldStrength: Float = 1

    /// Whether this tier builds the grounding shades (they need see-through surfaces, not the atmosphere flag:
    /// they are part of what makes a thing sit on the table, so the standard tier keeps them).
    public static var groundsEnabled: Bool { GraphicsSettings.profile.transparency }

    /// A soft shade lying along a seam, `length` (x) by `width` (z), just above y = 0: darkest along its middle
    /// line and clear at both long edges (`KitchenTextures.edgeShade`). Centre it on the foot of a wall or the
    /// edge of a board, turned like the edge, so the half under the object is hidden and the other half reads as
    /// the darkening real light leaves in a corner. `width` is about twice how far the shade should reach.
    public static func edgeShade(length: Float, width: Float, strength: Float = edgeShadeStrength) -> Entity {
        let root = Entity()
        root.name = "edgeShade"
        guard groundsEnabled, length > 0, width > 0, strength > 0, let texture = KitchenTextures.edgeShade() else { return root }
        let strip = KitchenProps.model(.generatePlane(width: length, depth: width),
                                       KitchenMaterial.unlitTexture(texture, opacity: strength, key: "edgeShade"),
                                       name: "shade")
        // The texture changes only along v, which runs along `depth` (z) on a generated plane, so the falloff
        // goes across the strip. If a phone ever shows the shade varying along the strip instead, swap here.
        root.addChild(strip)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// The creases and slow light-and-shade mottle of a `side`-square tablecloth folded into `panels` x
    /// `panels` (`KitchenTextures.clothFolds`), as one see-through sheet lying just above y = 0. Lay it a hair
    /// over the cloth, under anything drawn on the cloth.
    public static func clothFolds(side: Float, panels: Int = 4, strength: Float = clothFoldStrength) -> Entity {
        let root = Entity()
        root.name = "clothFolds"
        guard groundsEnabled, side > 0, strength > 0, let texture = KitchenTextures.clothFolds(panels: panels) else { return root }
        let sheet = KitchenProps.model(.generatePlane(width: side, depth: side),
                                       KitchenMaterial.unlitTexture(texture, opacity: strength, key: "clothFolds-\(panels)"),
                                       name: "folds")
        root.addChild(sheet)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// Build-time haze: `colour` moved toward the wall colour for a prop `distance` from the camera's usual spot,
    /// out of a `far` distance (nothing below 60% of `far`, at most 35% at `far`). Works on every tier.
    public nonisolated static func hazed(_ colour: HexColor, distance: Float, far: Float) -> HexColor {
        guard far > 0 else { return colour }
        return colour.tinted(towardHorizon: Double(distance / far))
    }
}
#endif
